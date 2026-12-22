///
/// 升级流程（协议 V1.5 3.1.1 / 3.2.1 的 0xE1–0xE4）逐字节与端到端验证：
/// * 帧布局：LEN / SEQ / 大端总长度与块号 / 128 字节分块 / 校验和
/// * 应答 SEQ 回显：APP 0xE3 数据块必须回显 MCU 0xE2 索块请求的 SEQ
/// * 多块包完整下发、结果回执、版本回写
/// * 中止：立即以 0xE4(1) 异常退出
/// * 内置模拟终端会拒收缺块的数据包（防止传输循环提前结束的回归）
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bike_app/core/model/log_entry.dart';
import 'package:bike_app/core/model/ota_package.dart';
import 'package:bike_app/core/protocol/builders.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/protocol/frame.dart';
import 'package:bike_app/core/protocol/parsers.dart';
import 'package:bike_app/core/service/link_controller.dart';
import 'package:bike_app/core/service/ota_service.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:flutter_test/flutter_test.dart';

/// 可脚本化的 BLE 假平台：收到 APP 下行帧后按 [reply] 回通知帧
class _ScriptedBlePlatform implements BlePlatform {
  _ScriptedBlePlatform(this.reply);

  final List<List<int>> Function(BikeFrame f) reply;
  final StreamController<BleEvent> _events =
      StreamController<BleEvent>.broadcast();

  void emit(BleEvent e) => _events.add(e);

  @override
  bool get supported => true;

  @override
  Stream<BleEvent> get events => _events.stream;

  @override
  Future<PermState> permStatus() async => const PermState(
        bleScan: true,
        bleConnect: true,
        location: false,
        bluetoothOn: true,
      );

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> startScan(int durationSec) async {}

  @override
  Future<void> stopScan() async {}

  @override
  Future<List<BondedDevice>> bondedDevices() async => const <BondedDevice>[];

  @override
  Future<void> connect(String mac) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<int> mtu() async => 512;

  @override
  Future<String> deviceName(String mac) async => '';

  @override
  Future<List<String>> subscribedChars() async => const <String>['ff02'];

  @override
  Future<WriteResult> write(String charUuid, List<int> bytes) async {
    if (bytes.length >= 7) {
      final f = BikeFrame(true, bytes[4], bytes.sublist(5, bytes.length - 1));
      for (final r in reply(f)) {
        _events.add(BleEvent(BleEventType.notify, char: 'ff02', bytes: r));
      }
    }
    return const WriteResult(true);
  }

  @override
  void dispose() => _events.close();
}

void main() {
  group('升级帧编码与解析（协议 V1.5 3.1.1 / 3.2.1）', () {
    test('0xE1 请求进入升级：LEN=5，SEQ + 0x88', () {
      final f = BikeBuilders.otaEnter(0x01);
      expect(f.len, 5);
      expect(f.total, 8);
      expect(f.data, <int>[0x01, 0x88]);
      expect(BikeProto.verify(BikeProto.encode(f)), isTrue);
      expect(BikeProto.hex(BikeProto.encode(f)), 'A5 5A 05 EA E1 01 88 54');
    });

    test('0xE2 升级文件头：LEN=12，总长度与 CRC 大端', () {
      final f = BikeBuilders.otaHeader(0x02, total: 300, crc: 0x89ABCDEF);
      expect(f.len, 12);
      expect(f.total, 15);
      expect(f.data.length, 9); // SEQ + 4 字节总长 + 4 字节 CRC
      expect(f.data[0], 0x02);
      expect(BikeProto.u32be(f.data, 1), 300);
      expect(BikeProto.u32be(f.data, 5), 0x89ABCDEF);
      expect(BikeProto.verify(BikeProto.encode(f)), isTrue);
    });

    test('0xE3 升级数据块：SEQ + 块号大端 + 128 字节，LEN=136', () {
      final chunk = List<int>.generate(128, (i) => i);
      final f = BikeBuilders.otaData(0x03, 5, chunk);
      expect(f.len, 136);
      expect(f.total, 139);
      expect(f.data[0], 0x03);
      expect(BikeProto.u32be(f.data, 1), 5);
      expect(f.data.sublist(5), chunk);
      expect(BikeProto.verify(BikeProto.encode(f)), isTrue);
      expect(() => BikeBuilders.otaData(1, 0, List<int>.filled(129, 0)),
          throwsA(isA<BikeProtoException>()));
      expect(() => BikeBuilders.otaData(1, 0, const <int>[]),
          throwsA(isA<BikeProtoException>()));
    });

    test('0xE4 发送状态：LEN=5，0 完成 / 1 异常退出', () {
      final done = BikeBuilders.otaEnd(0x04);
      expect(done.len, 5);
      expect(done.total, 8);
      expect(done.data, <int>[0x04, 0x00]);
      expect(BikeBuilders.otaEnd(0x04, aborted: true).data, <int>[0x04, 0x01]);
      expect(BikeProto.verify(BikeProto.encode(done)), isTrue);
    });

    test('0xE2 上行索块：LEN=8，解析出块号与请求 SEQ', () {
      const f = BikeFrame(false, BikeCmd.upOtaBlock,
          <int>[0x77, 0x00, 0x00, 0x00, 0x05]);
      expect(f.len, 8);
      final m = BikeParsers.otaBlockReq(f)!;
      expect(m['seq'], 0x77);
      expect(m['block'], 5);
      expect(BikeParsers.otaBlockReq(
          const BikeFrame(false, BikeCmd.upOtaBlock, <int>[0x77, 0, 0])),
          isNull);
    });

    test('0xE1 应答与 0xE3 结果码解析', () {
      final allow = BikeParsers.otaAllow(
          const BikeFrame(false, BikeCmd.upOtaAllow, <int>[0x11, 0x88]))!;
      expect(allow['allowed'], isTrue);
      expect(
          BikeParsers.otaAllow(
              const BikeFrame(false, BikeCmd.upOtaAllow, <int>[0x11, 0x00]))!['allowed'],
          isFalse);
      expect(
          BikeParsers.otaResult(
              const BikeFrame(false, BikeCmd.upOtaResult, <int>[1, 3]))!['text'],
          OtaResultCode.textOf(3));
    });
  });

  group('升级流程（演示终端闭环）', () {
    late LinkController link;

    setUp(() async {
      link = LinkController(
        platform: UnsupportedBlePlatform(),
        log: (level, module, message, {source = LogSource.app}) {},
      );
      await link.connectDemo();
      expect(link.handshaked, isTrue);
      expect(link.version, 'V3.0.2');
    });

    tearDown(() async {
      await link.disconnect(silent: true);
      link.dispose();
    });

    test('300 字节包完整下发 3 块，SEQ 回显请求，升级后回写版本', () async {
      final bytes = Uint8List.fromList(List<int>.generate(300, (i) => i & 0xFF));
      final pkg = OtaPackage.fromBytes('KM5S_Display_V3.0.3.bin', bytes);
      final ota = OtaService(link);

      final reqFrames = <BikeFrame>[];
      final sub = link.uplink.listen((f) {
        if (!f.toMcu && f.cmd == BikeCmd.upOtaBlock) reqFrames.add(f);
      });

      final progress = <OtaProgress>[];
      final r = await ota.run(pkg, onProgress: progress.add);
      await sub.cancel();

      expect(r.ok, isTrue, reason: r.message);
      expect(r.newVersion, 'V3.0.3');
      expect(link.version, 'V3.0.3');
      expect(progress.last.stage, OtaStage.done);
      expect(progress.last.percent, 100);
      expect(
          progress.any(
              (p) => p.stage == OtaStage.transfer && p.sentBytes == 300),
          isTrue);

      // 文件头：总长度 300、CRC 为包 CRC32 的大端值
      final header = link.frames
          .firstWhere((x) => x.tx && x.frame.cmd == BikeCmd.downOtaHeader)
          .frame;
      expect(header.len, 12);
      expect(BikeProto.u32be(header.data, 1), 300);
      expect(BikeProto.u32be(header.data, 5), int.parse(pkg.crc, radix: 16));

      // 逐块下发：3 块、块号 0/1/2，E3 的 SEQ 回显各自 MCU 索块请求的 SEQ
      final txData = link.frames
          .where((x) => x.tx && x.frame.cmd == BikeCmd.downOtaData)
          .map((x) => x.frame)
          .toList()
          .reversed
          .toList();
      expect(txData, hasLength(3));
      expect(reqFrames, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(txData[i].seq, reqFrames[i].seq);
        expect(BikeProto.u32be(txData[i].data, 1), i);
        expect(txData[i].data.sublist(5), i == 2
            ? bytes.sublist(256, 300)
            : bytes.sublist(i * 128, (i + 1) * 128));
      }
      expect(txData.last.body.length, 4 + 44); // 末块 44 字节
      expect(txData.last.total, 55); // 2 帧头 + LEN + TYPE + CMD + SEQ + 块号4 + 44 + CHK

      // 结束帧只有一帧且为「完成 0」
      final endFrames = link.frames
          .where((x) => x.tx && x.frame.cmd == BikeCmd.downOtaEnd)
          .map((x) => x.frame)
          .toList();
      expect(endFrames, hasLength(1));
      expect(endFrames.single.len, 5);
      expect(endFrames.single.data[1], 0x00);
    });

    test('传输中 abort：不发 E4(0)、补发 E4(1) 且不更新版本', () async {
      final bytes = Uint8List.fromList(List<int>.generate(300, (i) => i & 0xFF));
      final pkg = OtaPackage.fromBytes('KM5S_Display_V3.0.3.bin', bytes);
      final ota = OtaService(link);
      var aborted = false;
      final sw = Stopwatch()..start();

      final r = await ota.run(pkg, onProgress: (p) {
        if (p.stage == OtaStage.transfer && p.sentBytes >= 128 && !aborted) {
          aborted = true;
          ota.abort();
        }
      });
      sw.stop();
      await Future<void>.delayed(Duration.zero);

      expect(r.ok, isFalse);
      expect(r.message, contains('中止'));
      // 不应卡在 8 s 索块超时
      expect(sw.elapsedMilliseconds, lessThan(5000));
      expect(ota.running, isFalse);

      final ends = link.frames
          .where((x) => x.tx && x.frame.cmd == BikeCmd.downOtaEnd)
          .map((x) => x.frame)
          .toList();
      expect(ends, hasLength(1));
      expect(ends.single.data[1], 0x01); // 异常退出
      expect(link.version, 'V3.0.2');
    });

    test('终端拒收缺块的包：0xE4(0) 回结果码 3，版本不变', () async {
      expect(await link.send(BikeBuilders.otaEnter(link.nextSeq())), isTrue);
      expect(
          await link.send(BikeBuilders.otaHeader(link.nextSeq(), total: 300, crc: 0)),
          isTrue);
      final req = link.frames
          .firstWhere((x) => !x.tx && x.frame.cmd == BikeCmd.upOtaBlock)
          .frame;
      expect(BikeProto.u32be(req.body, 0), 0);

      // 只发第 0 块（128 字节），共 300 字节 / 3 块
      expect(
          await link.send(
              BikeBuilders.otaData(req.seq, 0, Uint8List(128))),
          isTrue);
      final endSeq = link.nextSeq();
      expect(await link.send(BikeBuilders.otaEnd(endSeq)), isTrue);

      final res = link.frames
          .firstWhere((x) => !x.tx && x.frame.cmd == BikeCmd.upOtaResult)
          .frame;
      expect(res.seq, endSeq);
      expect(BikeParsers.otaResult(res)!['code'], OtaResultCode.other);
      expect(link.version, 'V3.0.2');
    });

    test('终端传输途中上报 0xE3(3) 错误：立即失败、显示真实原因且不补发 E4', () async {
      var mcuSeq = 0x80;
      final ble = _ScriptedBlePlatform((f) {
        switch (f.cmd) {
          case BikeCmd.downHello:
            return <List<int>>[
              BikeProto.encode(BikeFrame(false, BikeCmd.upVersion, <int>[
                f.seq,
                7,
                ...utf8.encode('V3.0.2'),
              ])),
            ];
          case BikeCmd.downOtaEnter:
            return <List<int>>[
              BikeProto.encode(BikeFrame(false, BikeCmd.upOtaAllow,
                  <int>[f.seq, 0x88])),
            ];
          case BikeCmd.downOtaHeader:
            final d = <int>[mcuSeq = (mcuSeq + 1) & 0xFF];
            BikeProto.pushU32be(d, 0);
            return <List<int>>[
              BikeProto.encode(BikeFrame(false, BikeCmd.upOtaBlock, d)),
            ];
          case BikeCmd.downOtaData:
            // 模拟实机：收到第 0 块后终端在传输途中直接报错（其他错误）并退出升级模式
            final d = <int>[mcuSeq = (mcuSeq + 1) & 0xFF, OtaResultCode.other];
            return <List<int>>[
              BikeProto.encode(BikeFrame(false, BikeCmd.upOtaResult, d)),
            ];
        }
        return const <List<int>>[];
      });
      final link = LinkController(
        platform: ble,
        log: (level, module, message, {source = LogSource.app}) {},
      );
      ble.emit(const BleEvent(BleEventType.connected,
          mtu: 512, writeChar: 'ff21', chars: <String>['ff02']));
      final sw = Stopwatch()..start();
      while (!link.handshaked && sw.elapsedMilliseconds < 2000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(link.handshaked, isTrue, reason: '握手未完成（${link.version}）');

      final bytes =
          Uint8List.fromList(List<int>.generate(300, (i) => i & 0xFF));
      final pkg = OtaPackage.fromBytes('AB202X.fot', bytes);
      final ota = OtaService(link);
      sw.reset();
      final r = await ota.run(pkg);
      sw.stop();

      expect(r.ok, isFalse);
      expect(r.message, contains(OtaResultCode.textOf(OtaResultCode.other)));
      // 不应卡在 8 s 索块超时
      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(
          link.frames
              .where((x) => x.tx && x.frame.cmd == BikeCmd.downOtaData)
              .length,
          1);
      // 终端已自行退出升级模式，不应再补发 0xE4(1)
      expect(
          link.frames
              .where((x) => x.tx && x.frame.cmd == BikeCmd.downOtaEnd)
              .isEmpty,
          isTrue);
      await link.disconnect(silent: true);
      link.dispose();
    });

    test('数据块 SEQ 不回显时模拟终端重新索块，不会误判成功', () async {
      expect(await link.send(BikeBuilders.otaEnter(link.nextSeq())), isTrue);
      expect(
          await link.send(BikeBuilders.otaHeader(link.nextSeq(), total: 128, crc: 0)),
          isTrue);
      final req = link.frames
          .firstWhere((x) => !x.tx && x.frame.cmd == BikeCmd.upOtaBlock)
          .frame;
      // 故意用错误 SEQ 发第 0 块
      final badSeq = (req.seq + 1) & 0xFF;
      await link.send(BikeBuilders.otaData(badSeq, 0, Uint8List(128)));
      final reqs = link.frames
          .where((x) => !x.tx && x.frame.cmd == BikeCmd.upOtaBlock)
          .toList();
      expect(reqs.length, 2); // 终端重新请求第 0 块
      expect(BikeProto.u32be(reqs.first.frame.body, 0), 0);
      expect(reqs.first.frame.seq, isNot(req.seq));
    });
  });

  group('升级包校验（.fot 与设备型号）', () {
    Uint8List binary(int n) {
      final b = Uint8List(n);
      // 模拟 .fot 容器：POT 文件头 + 小端 payload 长度（文件大小 - 8）+ 二进制载荷
      b[0] = 0x50;
      b[1] = 0x4F;
      b[2] = 0x54;
      b[3] = 0x00;
      final payload = n - 8;
      b[4] = payload & 0xFF;
      b[5] = (payload >> 8) & 0xFF;
      b[6] = (payload >> 16) & 0xFF;
      b[7] = (payload >> 24) & 0xFF;
      for (var i = 8; i < n; i++) {
        b[i] = (i * 7 + 3) & 0xFF;
      }
      return b;
    }

    test('.fot 包通过格式与协议校验，无可阻塞项', () {
      final pkg = OtaPackage.fromBytes('AB202X.fot', binary(4096));
      expect(pkg.version, isNull);
      final checks = pkg.checks(
        deviceModel: OtaPackage.deviceModelFromName('IOT_4142CF5981FD'),
        currentVersion: 'HK35L2-V9.1.0',
      );
      final fmt = checks.firstWhere((c) => c.name == '包格式');
      expect(fmt.state, CheckState.pass);
      expect(fmt.detail, contains('POT'));
      final model = checks.firstWhere((c) => c.name == '设备型号');
      expect(model.state, CheckState.pass);
      expect(model.detail, contains('AB202X'));
      expect(checks.where((c) => c.blocking), isEmpty);
    });

    test('前缀匹配：文件名前六位为 AB202X 即可（如 AB202X_35L2_v1.02.fot）', () {
      for (final name in <String>[
        'AB202X_35L2_v1.02.fot',
        'AB202X_v2.0.1.fot',
        'ab202x_35L2_v1.02.fot',
        'Ab202X.fot',
      ]) {
        final pkg = OtaPackage.fromBytes(name, binary(4096));
        final model = pkg.checks().firstWhere((c) => c.name == '设备型号');
        expect(model.state, CheckState.pass, reason: name);
        expect(model.detail, contains('AB202X'), reason: name);
        expect(pkg.checks().where((c) => c.blocking), isEmpty, reason: name);
      }
    });

    test('前缀不符或文件名不足六位，设备型号校验失败', () {
      for (final name in <String>[
        'AB202Y_35L2_v1.02.fot',
        'AB202.fot',
        'AB202',
        'XAB202X_1.fot',
      ]) {
        final pkg = OtaPackage.fromBytes(name, binary(4096));
        final model = pkg.checks().firstWhere((c) => c.name == '设备型号');
        expect(model.state, CheckState.fail, reason: name);
        expect(model.detail, contains('AB202X'), reason: name);
        expect(pkg.checks().where((c) => c.blocking), isNotEmpty, reason: name);
      }
    });

    test('设备名型号提取：十六进制设备 ID 不当作型号', () {
      expect(OtaPackage.deviceModelFromName('IOT_4142CF5981FD'), isNull);
      expect(OtaPackage.deviceModelFromName('HowRide-Debug-01'), isNull);
      expect(OtaPackage.deviceModelFromName('KM5S-EU-01'), 'KM5S');
      expect(OtaPackage.deviceModelFromName('AB202X'), 'AB202X');
    });

    test('设备型号匹配通过/不匹配', () {
      final pkg = OtaPackage.fromBytes('KM5S_Display_V3.0.3.fot', binary(4096));
      OtaCheck pick(String m) => pkg
          .checks(deviceModel: m, currentVersion: 'V3.0.2')
          .firstWhere((c) => c.name == '设备型号');
      expect(pick('KM5S').state, CheckState.pass);
      expect(pick('AB202X').state, CheckState.fail);
    });

    test('文本改后缀 .fot 被拦截：包格式与协议类型均失败', () {
      final text =
          Uint8List.fromList(utf8.encode('# 仪表APP调试日志\n# 协议 BLE V1.5\n' * 20));
      final pkg = OtaPackage.fromBytes('11111.fot', text);
      final checks = pkg.checks();
      expect(checks.firstWhere((c) => c.name == '包格式').state,
          CheckState.fail);
      expect(checks.firstWhere((c) => c.name == '协议类型').state,
          CheckState.fail);
      expect(checks.where((c) => c.blocking), isNotEmpty);
    });

    test('.fot 头部长度与文件大小不符时判失败', () {
      final b = binary(4096);
      b[4] ^= 0xFF;
      final pkg = OtaPackage.fromBytes('AB202X.fot', b);
      final fmt = pkg.checks().firstWhere((c) => c.name == '包格式');
      expect(fmt.state, CheckState.fail);
      expect(fmt.detail, contains('POT'));
    });

    test('.bin / .hex 不再支持：包格式校验失败', () {
      for (final name in <String>['fw.bin', 'fw.hex']) {
        final pkg = OtaPackage.fromBytes(name, binary(4096));
        final fmt = pkg.checks().firstWhere((c) => c.name == '包格式');
        expect(fmt.state, CheckState.fail, reason: name);
        expect(fmt.detail, contains('.fot'));
        expect(pkg.checks().where((c) => c.blocking), isNotEmpty);
      }
    });

    test('真 .fot 内容但文件名前六位不是 AB202X，设备型号校验失败', () {
      final pkg = OtaPackage.fromBytes('11111.fot', binary(4096));
      final model = pkg.checks().firstWhere((c) => c.name == '设备型号');
      expect(model.state, CheckState.fail);
      expect(model.detail, contains('AB202X'));
      expect(pkg.checks().where((c) => c.blocking), isNotEmpty);
    });
  });
}
