/// 升级服务：按协议 3.2.1.5–3.2.1.8 驱动四阶段升级
///
/// 时序（与协议一致）：
///   APP 0xE1 → MCU 0xE1(0x88 允许)
///   APP 0xE2(总长度 + CRC) → MCU 0xE2(索要第 N 块) → APP 0xE3(块号 + 128 B) …
///   APP 0xE4(0 完成) → MCU 0xE3(1 成功 / 2 CRC 错 / 3 其他)
///
/// SEQ 规则（协议每张表均注明「应答须与请求一致」）：
/// * APP 0xE1 的 MCU 应答应回显请求 SEQ（由 LinkController.request 按 SEQ 匹配）；
/// * APP 0xE3 数据块是对 MCU 0xE2 索块请求的应答，SEQ 必须回显该请求的 SEQ；
/// * APP 0xE4 结束帧的 MCU 0xE3 回执也应按请求 SEQ 返回（监听时保持宽松兼容）。
///
/// 阶段划分（准备 / 传输 / 校验 / 激活）对齐 UI 说明 7.4 节：
/// 协议本身没有独立的「校验/激活」命令，这两段是等待 MCU 侧处理与回执的时间窗，
/// 界面按阶段提示，避免用户以为卡死。
library;

import 'dart:async';

import '../model/ota_package.dart';
import '../protocol/builders.dart';
import '../protocol/commands.dart';
import '../protocol/frame.dart';
import '../protocol/parsers.dart';
import 'link_controller.dart';

enum OtaStage { idle, prepare, transfer, verify, activate, done, failed }

extension OtaStageText on OtaStage {
  String get label {
    switch (this) {
      case OtaStage.idle:
        return '准备';
      case OtaStage.prepare:
        return '准备';
      case OtaStage.transfer:
        return '传输';
      case OtaStage.verify:
        return '校验';
      case OtaStage.activate:
        return '激活';
      case OtaStage.done:
        return '完成';
      case OtaStage.failed:
        return '失败';
    }
  }
}

class OtaProgress {
  final OtaStage stage;
  final int percent;
  final int sentBytes;
  final int totalBytes;
  final String message;

  const OtaProgress({
    required this.stage,
    required this.percent,
    required this.sentBytes,
    required this.totalBytes,
    this.message = '',
  });

  static const OtaProgress idle = OtaProgress(
    stage: OtaStage.idle,
    percent: 0,
    sentBytes: 0,
    totalBytes: 0,
  );
}

class OtaResult {
  final bool ok;
  final String message;
  final String? newVersion;

  const OtaResult({required this.ok, required this.message, this.newVersion});
}

/// MCU 0xE2 索块请求（块号 + 请求 SEQ）
class _BlockReq {
  final int block;
  final int seq;

  const _BlockReq(this.block, this.seq);
}

/// 用户主动中止（与协议/链路异常区分）
class _OtaAborted implements Exception {
  const _OtaAborted();
  @override
  String toString() => '用户已中止升级';
}

class OtaService {
  OtaService(this.link);

  final LinkController link;

  bool _running = false;
  bool _abort = false;
  Completer<void>? _abortSignal;

  bool get running => _running;

  /// 连续写失败达到该次数才终止升级（单次失败等待终端重新索块后重发）
  static const int _maxBlockFailures = 5;

  /// 中止标记：置位后立即唤醒等待中的索块/回执，并按协议发 0xE4(1) 异常退出
  void abort() {
    _abort = true;
    final s = _abortSignal;
    if (s != null && !s.isCompleted) s.complete();
  }

  Future<OtaResult> run(
    OtaPackage pkg, {
    void Function(OtaProgress progress)? onProgress,
  }) async {
    if (_running) {
      return const OtaResult(ok: false, message: '升级正在进行中');
    }
    if (!link.handshaked) {
      return const OtaResult(ok: false, message: '请先连接设备并完成握手');
    }
    if (pkg.size <= 0) {
      return const OtaResult(ok: false, message: '升级包为空');
    }
    // 单块 0xE3 整帧 = 帧头2 + LEN1 + TYPE1 + CMD1 + SEQ1 + 块号4 + 128B + CHK1 = 139 B
    // BLE 单次写入上限为 MTU-3，因此要求 MTU >= 142（无应用层分片时）
    const blockFrameBytes = BikeProto.otaChunkSize + 11;
    if (link.mtu - 3 < blockFrameBytes) {
      return OtaResult(
        ok: false,
        message: '蓝牙 MTU 过小（当前 ${link.mtu}，至少需要 ${blockFrameBytes + 3}），'
            '无法发送 128 字节升级块',
      );
    }

    _running = true;
    _abort = false;
    final abortSignal = Completer<void>();
    _abortSignal = abortSignal;

    const chunkSize = BikeProto.otaChunkSize;
    final blocks = (pkg.size + chunkSize - 1) ~/ chunkSize;
    final done = <int>{}; // 已成功下发的块号（重传不重复计数）
    var sent = 0; // 已下发的有效字节数
    var entered = false; // MCU 已允许进入升级模式
    var endSent = false; // 已发出 0xE4(0) 或终端已主动结束升级，之后无需再补发 0xE4(1)
    var blockFailures = 0; // 连续下发失败次数（成功一次清零），达到上限才判定异常

    void report(OtaStage stage, int percent, String msg) {
      onProgress?.call(OtaProgress(
        stage: stage,
        percent: percent.clamp(0, 100),
        sentBytes: sent,
        totalBytes: pkg.size,
        message: msg,
      ));
    }

    final queue = <_BlockReq>[];
    Completer<_BlockReq>? waiter;
    var awaitingResult = false;
    final resultReady = Completer<int>();
    // 传输途中终端主动上报的结果码（如固件写 flash 失败），说明它已自行退出升级模式
    final earlyResult = Completer<int>();

    final sub = link.uplink.listen((f) {
      if (f.toMcu) return;
      if (f.cmd == BikeCmd.upOtaBlock) {
        final m = BikeParsers.otaBlockReq(f);
        if (m == null) return;
        final req = _BlockReq(m['block'] as int, (m['seq'] as int?) ?? 0);
        if (waiter != null && !waiter!.isCompleted) {
          waiter!.complete(req);
          waiter = null;
        } else {
          queue.add(req);
        }
      } else if (f.cmd == BikeCmd.upOtaResult) {
        final m = BikeParsers.otaResult(f);
        if (m == null) return;
        final code = m['code'] as int;
        if (!awaitingResult) {
          // 还没发 0xE4 就收到升级结果：终端在传输途中主动报错并退出了升级模式。
          // 必须立即以真实原因失败（此前直接丢弃，只能等 nextBlock 8 秒超时）；
          // 只在已进入升级模式后采信，避免把上一轮残留帧误判成此次失败。
          if (!entered || earlyResult.isCompleted) return;
          endSent = true; // 终端已自行结束升级，catch 里不再补发 0xE4(1)
          earlyResult.complete(code);
          return;
        }
        if (!resultReady.isCompleted) resultReady.complete(code);
      }
    });

    BikeProtoException resultFailure(int code) => BikeProtoException(
          code == OtaResultCode.ok
              ? '终端提前结束升级'
              : '终端返回失败：${OtaResultCode.textOf(code)}',
        );
    final earlyFailFuture = earlyResult.future.then<_BlockReq>((code) {
      throw resultFailure(code);
    });

    Future<_BlockReq> nextBlock(Duration timeout) {
      if (earlyResult.isCompleted) return earlyFailFuture;
      if (queue.isNotEmpty) return Future<_BlockReq>.value(queue.removeAt(0));
      final w = Completer<_BlockReq>();
      waiter = w;
      final t = Timer(timeout, () {
        if (!w.isCompleted) {
          w.completeError(const BikeProtoException('终端未请求数据块（超时）'));
        }
      });
      return Future.any<_BlockReq>(<Future<_BlockReq>>[
        w.future,
        abortSignal.future.then<_BlockReq>((_) => throw const _OtaAborted()),
        earlyFailFuture,
      ]).whenComplete(() {
        t.cancel();
        if (waiter == w) waiter = null;
      });
    }

    Future<int> waitResult(Duration timeout) {
      final t = Timer(timeout, () {
        if (!resultReady.isCompleted) resultReady.complete(-1);
      });
      return Future.any<int>(<Future<int>>[
        resultReady.future,
        abortSignal.future.then<int>((_) => throw const _OtaAborted()),
      ]).whenComplete(t.cancel);
    }

    try {
      // ---- 准备：请求进入升级 ----
      report(OtaStage.prepare, 1, '请求进入升级模式');
      final allow = await link.request(
        BikeBuilders.otaEnter(link.nextSeq()),
        timeout: const Duration(milliseconds: 1500),
        retries: 3,
        accept: (f) => f.cmd == BikeCmd.upOtaAllow,
      );
      final m = BikeParsers.otaAllow(allow);
      if (m == null || m['allowed'] != true) {
        throw const BikeProtoException('终端拒绝进入升级模式');
      }
      entered = true;
      report(OtaStage.prepare, 4, '终端已进入升级模式');

      // ---- 传输：文件头 + 按请求逐块下发 ----
      final crc = int.parse(pkg.crc, radix: 16);
      final headerOk = await link.send(BikeBuilders.otaHeader(
        link.nextSeq(),
        total: pkg.size,
        crc: crc,
      ));
      if (!headerOk) {
        throw const BikeProtoException('文件头下发失败，链路可能已断开');
      }
      report(OtaStage.transfer, 6, '已下发文件头 ${pkg.size} 字节');

      while (done.length < blocks) {
        if (_abort) throw const _OtaAborted();
        final req = await nextBlock(const Duration(seconds: 8));
        final block = req.block;
        if (block < 0 || block >= blocks) {
          throw BikeProtoException('终端请求了越界块号 $block（共 $blocks 块）');
        }
        final from = block * chunkSize;
        final to = from + chunkSize > pkg.size ? pkg.size : from + chunkSize;
        final chunk = pkg.bytes.sublist(from, to);
        // 协议：0xE3 是 MCU 0xE2 索块请求的应答，SEQ 须原样回显请求 SEQ
        final ok = await link.send(BikeBuilders.otaData(req.seq, block, chunk));
        if (!ok) {
          // 单次下发失败（典型场景：Android GATT 写忙、写回调超时）不立即终止：
          // 终端在几百毫秒后会重新请求同一块，届时重发即可；连续失败才判定异常。
          blockFailures++;
          if (blockFailures >= _maxBlockFailures) {
            throw const BikeProtoException('数据块连续下发失败，链路可能已断开');
          }
          report(
            OtaStage.transfer,
            6 + (sent * 84 / pkg.size).floor(),
            '第 ${block + 1}/$blocks 块下发失败，等待终端重试',
          );
          continue;
        }
        blockFailures = 0;
        final first = done.add(block);
        if (first) sent += chunk.length;
        final pct = 6 + (sent * 84 / pkg.size).floor();
        report(
          OtaStage.transfer,
          pct,
          first
              ? '已传 $sent / ${pkg.size} 字节（第 ${block + 1}/$blocks 块）'
              : '第 ${block + 1}/$blocks 块重传完成（已传 $sent / ${pkg.size} 字节）',
        );
      }

      // ---- 校验：发送结束标记，等待终端校验结果 ----
      report(OtaStage.verify, 92, '数据发送完成，等待终端校验');
      awaitingResult = true;
      final endOk = await link.send(BikeBuilders.otaEnd(link.nextSeq()));
      if (!endOk) {
        throw const BikeProtoException('结束帧下发失败，链路可能已断开');
      }
      endSent = true;

      final code = await waitResult(const Duration(seconds: 12));
      if (code == -1) {
        throw const BikeProtoException('等待升级结果超时（终端未回执）');
      }
      if (code != OtaResultCode.ok) {
        throw BikeProtoException('终端返回失败：${OtaResultCode.textOf(code)}');
      }

      // ---- 激活：终端重启新固件，重新握手确认版本 ----
      report(OtaStage.activate, 96, '终端校验通过，正在激活新固件');
      String? newVersion;
      try {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        newVersion = await link.handshake();
        // 新版本回写链路状态，界面与下一次升级的版本兼容性校验都以它为准
        link.updateVersion(newVersion);
      } catch (_) {
        // 激活阶段终端可能正在重启，握手失败不算升级失败
        newVersion = null;
      }
      report(OtaStage.done, 100, '升级完成');

      return OtaResult(
        ok: true,
        message: newVersion == null
            ? '升级成功，终端正在重启，请稍后重新连接确认版本'
            : '升级成功，当前版本 $newVersion',
        newVersion: newVersion,
      );
    } catch (e) {
      final aborted = e is _OtaAborted;
      // 已进入升级但还没发 0xE4：补发 0xE4(1) 异常退出，避免终端停在升级模式。
      // 失败瞬间 GATT 可能仍在忙，立即补发会再次失败，所以间隔重试几次。
      if (entered && !endSent) {
        for (var i = 0; i < 3; i++) {
          try {
            final endOk = await link.send(
              BikeBuilders.otaEnd(link.nextSeq(), aborted: true),
            );
            if (endOk) break;
          } catch (_) {
            // 链路已断开时无法通知终端，保留原始错误
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
      final msg = aborted
          ? '用户已中止升级'
          : (e is BikeProtoException ? e.message : '$e');
      report(OtaStage.failed, 0, msg);
      return OtaResult(ok: false, message: msg);
    } finally {
      _running = false;
      _abortSignal = null;
      waiter = null;
      await sub.cancel();
    }
  }
}
