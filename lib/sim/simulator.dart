/// 内置模拟终端：在没有真机时跑通完整链路（演示模式与自动化测试共用）
///
/// 它实现的是「外设侧」行为：收到下行帧后按协议回上行帧，
/// 因此 APP 侧的编码、校验、解码、解析全都被真实执行，而不是绕过协议直接造 UI 数据。
library;

import 'dart:math' as math;

import '../core/model/param_def.dart';
import '../core/protocol/commands.dart';
import '../core/protocol/frame.dart';

/// 演示遥测（主页 6 项指标）
class Telemetry {
  final double speed;
  final double volt;
  final double soc;
  final double amp;
  final double odo;
  final double trip;

  const Telemetry({
    required this.speed,
    required this.volt,
    required this.soc,
    required this.amp,
    required this.odo,
    required this.trip,
  });
}

class SimulatedPeripheral {
  /// 上行字节出口（交给 LinkController 的解码器）
  final void Function(List<int> bytes) emit;

  /// 遥测出口（演示模式的实时数据）
  final void Function(Telemetry telemetry)? onTelemetry;

  SimulatedPeripheral({required this.emit, this.onTelemetry});

  final BikeDecoder _decoder = BikeDecoder();

  int _seq = 0;
  int _tickCount = 0;

  String _version = 'V3.0.2';
  double _odo = 1286.4;
  double _trip = 3.2;
  double _soc = 78;

  /// 车辆设置写入记录（演示模式下「保存后重进页面」能看到值）
  final Map<int, int> params = <int, int>{};

  /// 升级状态
  int _otaTotal = 0;
  int _otaBlocks = 0;
  int _otaNext = 0;
  int _otaReqSeq = 0;
  bool _otaActive = false;
  final Set<int> _otaSeen = <int>{};
  int _otaBytes = 0;

  static const int chunkSize = 128;

  /* ------------------------------ 下行处理 ------------------------------ */

  void feed(List<int> bytes) {
    _decoder.push(bytes, _handle);
  }

  void _handle(BikeFrame f) {
    if (!f.toMcu) return;
    switch (f.cmd) {
      case BikeCmd.downHello:
        _replyVersion(f.seq);
        break;
      case BikeCmd.downHeartbeat:
        // 心跳不回包（协议未定义应答），仅在演示日志中体现频率
        if (_tickCount % 10 == 0) {
          _log('心跳 #${BikeProto.u32be(f.body, 0)}');
        }
        break;
      case BikeCmd.downControl:
        _handleControl(f);
        break;
      case BikeCmd.downParams:
        _handleParams(f);
        break;
      case BikeCmd.downFaultReq:
        _handleFaultRequest(f);
        break;
      case BikeCmd.downRequest:
        _handleRequest(f);
        break;
      case BikeCmd.downOtaEnter:
        _handleOtaEnter(f);
        break;
      case BikeCmd.downOtaHeader:
        _handleOtaHeader(f);
        break;
      case BikeCmd.downOtaData:
        _handleOtaData(f);
        break;
      case BikeCmd.downOtaEnd:
        _handleOtaEnd(f);
        break;
    }
  }

  /// 0x06 请求命令（V1.5）：Data1 决定回哪类数据（SEQ 已由 body 去掉）
  void _handleRequest(BikeFrame f) {
    final target = f.body.isEmpty ? 0 : f.body[0];
    final start = f.body.length > 1 ? f.body[1] : 1;
    if (start == 0) {
      _log('停止上报 ${RequestTarget.nameOf(target)}');
      return;
    }
    switch (target) {
      case RequestTarget.settings:
        _reportSettings();
        break;
      case RequestTarget.logs:
        _log('终端日志已按请求开始上报');
        break;
      case RequestTarget.bodyFrame:
        _sendBodyFrame(18);
        break;
      default:
        _log('请求电量速度信息（演示模式按 2 s 周期推送）');
    }
  }

  /// 3.1.1.6 车辆设置信息（V1.5）：SEQ + Data1..Data19 整包一帧
  ///
  /// 演示模式把「写入过的参数」换算回协议字段，因此进页面 → 改值 → 保存 →
  /// 再进来，能看到刚写下去的值，与实机行为一致。
  void _reportSettings() {
    const voltageOptions = <int, int>{0: 36, 1: 48, 2: 52};
    final p01 = _wireOf(1);
    final p02 = _wireOf(2);
    final p03 = _wireOf(3);
    final p04 = _wireOf(4);
    final p05 = _wireOf(5);
    final p07 = _wireOf(7);
    final p08 = _wireOf(8);
    final p09 = _wireOf(9);
    final p10 = _wireOf(10);
    final p21 = _wireOf(21);
    final p22 = _wireOf(22);
    final p23 = _wireOf(23);
    final p24 = _wireOf(24);
    final p25 = _wireOf(25);
    final p27 = _wireOf(27);
    final p28 = _wireOf(28);
    final p29 = _wireOf(29);
    final volt = voltageOptions[p21] ?? 48;
    final flags = (p01 & 0x01) | ((p08 == 1 ? 0 : 1) << 1);
    final fields = <int>[
      p21, // Data1 电压类型
      (volt - p22).clamp(0, 0xFF), // Data2 欠压差值
      p23, // Data3 磁盘类型
      (p04 * 2).clamp(0, 0xFF), // Data4 轮径（精度 0.5）
      p25, // Data5 磁钢数量
      p24, // Data6 助力灵敏度
      p27, // Data7 通讯协议
      p28, // Data8 启动模式
      p29, // Data9 里程清零
      p03, // Data10 自动休眠
      p02.clamp(0, 0xFF), // Data11 亮度（与 P02 直通，与实机回传一致）
      flags, // Data12 标志位
      p05, // Data13 限速
      p09, // Data14 驱动方式
      p10, // Data15 档位模式
      0, // Data16 当前档位
      0, // Data17 氛围灯模式
      p07, // Data18 限流值
      0, // Data19 预留
    ];
    _send(BikeFrame(false, BikeCmd.upSettings, <int>[_next(), ...fields]));
    _log('按请求上报车辆设置整包（19 字段）');
  }

  /// 参数的实际下发值（已写入值优先，否则取默认值的协议编码）
  int _wireOf(int index) {
    final v = params[index];
    if (v != null) return v;
    final def = ParamCatalog.byIndex(index);
    return def == null ? 0 : def.encode(def.defaultValue);
  }

  int _next() {
    _seq = (_seq + 1) & 0xFF;
    return _seq;
  }

  void _send(BikeFrame f) => emit(BikeProto.encode(f));

  void _replyVersion(int seq) {
    final text = _version.codeUnits;
    _send(
        BikeFrame(false, BikeCmd.upVersion, <int>[seq, text.length, ...text]));
  }

  void _handleControl(BikeFrame f) {
    final action = f.body.isEmpty ? 0 : f.body[0];
    _log(
        '执行动作 ${CtrlAction.nameOf(action)}（CMD 0x03 Data1=0x${BikeProto.hex2(action)}）');
    if (action == CtrlAction.reset) {
      _trip = 0;
    }
  }

  void _handleParams(BikeFrame f) {
    if (f.body.length < 2) return;
    final code = f.body[0];
    final value = f.body[1];
    params[code] = value;
    _log('参数 P${code.toString().padLeft(2, '0')} 写入 $value');
  }

  void _handleFaultRequest(BikeFrame f) {
    final cat = f.body.isEmpty ? FaultCategory.all : f.body[0];
    if (cat == 0x00) {
      // 清除指令（ProtocolConfig 约定）
      _log('故障码已清除');
      return;
    }
    // 演示故障集：E01/E03/E05/E09 有协议类别对应，其余类别无映射见交付说明
    const active = <List<int>>[
      <int>[0x01, 0x01], // 电池 · 欠压 → E01
      <int>[0x02, 0x01], // 电机 · 霍尔 → E03
      <int>[0x03, 0x01], // 电源 · 输出异常 → E05
      <int>[0x07, 0x01], // 总线 · 通讯超时 → E09
    ];
    for (final a in active) {
      _send(BikeFrame(false, BikeCmd.upFault, <int>[_next(), a[0], a[1]]));
    }
    _log('上报 ${active.length} 条故障码');
  }

  /* ------------------------------ 升级 ------------------------------ */

  void _handleOtaEnter(BikeFrame f) {
    _otaActive = true;
    _otaNext = 0;
    _otaTotal = 0;
    _otaBlocks = 0;
    _otaBytes = 0;
    _otaSeen.clear();
    _send(BikeFrame(false, BikeCmd.upOtaAllow, <int>[f.seq, 0x88]));
    _log('进入升级模式');
  }

  void _handleOtaHeader(BikeFrame f) {
    // 协议 3.2.1.6：数据域为 SEQ + 总长度 4B + CRC 4B，共 8 字节
    if (f.body.length < 8) return;
    _otaTotal = BikeProto.u32be(f.body, 0);
    _otaBlocks = (_otaTotal + chunkSize - 1) ~/ chunkSize;
    _otaNext = 0;
    _otaBytes = 0;
    _otaSeen.clear();
    _log('升级文件 ${_otaTotal} 字节 · $_otaBlocks 块');
    if (_otaBlocks > 0) _requestBlock(0);
  }

  void _handleOtaData(BikeFrame f) {
    if (!_otaActive || f.body.length < 4) return;
    final block = BikeProto.u32be(f.body, 0);
    // 协议：0xE3 是对 MCU 0xE2 索块请求的应答，SEQ 须与请求一致；
    // 不一致按丢包处理，重新请求当前块
    if (f.seq != _otaReqSeq) {
      _log('数据块 SEQ 不匹配（请求 0x${BikeProto.hex2(_otaReqSeq)}，'
          '收到 0x${BikeProto.hex2(f.seq)}），重新请求');
      _requestBlock(_otaNext);
      return;
    }
    if (block != _otaNext || block < 0 || block >= _otaBlocks) {
      _log('数据块块号异常（期望 $_otaNext，收到 $block），重新请求');
      _requestBlock(_otaNext);
      return;
    }
    final chunkLen = f.body.length - 4;
    final expectLen =
        block == _otaBlocks - 1 ? _otaTotal - block * chunkSize : chunkSize;
    if (chunkLen != expectLen) {
      _log('数据块长度异常（期望 $expectLen，收到 $chunkLen），重新请求');
      _requestBlock(_otaNext);
      return;
    }
    if (_otaSeen.add(block)) {
      _otaBytes += chunkLen;
    }
    final next = _firstMissingBlock();
    if (next >= 0) _requestBlock(next);
  }

  int _firstMissingBlock() {
    for (var i = 0; i < _otaBlocks; i++) {
      if (!_otaSeen.contains(i)) return i;
    }
    return -1;
  }

  void _handleOtaEnd(BikeFrame f) {
    final aborted = f.body.isNotEmpty && f.body[0] == 0x01;
    _otaActive = false;
    if (aborted) {
      _send(BikeFrame(false, BikeCmd.upOtaResult, <int>[f.seq, 0x03]));
      _log('升级异常退出');
      return;
    }
    final complete = _otaBlocks > 0 &&
        _otaSeen.length == _otaBlocks &&
        _otaBytes == _otaTotal;
    if (!complete) {
      final missing = _otaBlocks - _otaSeen.length;
      _send(BikeFrame(false, BikeCmd.upOtaResult, <int>[f.seq, 0x03]));
      _log('升级数据不完整（缺 $missing 块，已收 $_otaBytes / $_otaTotal 字节），拒绝写入');
      return;
    }
    _version = 'V3.0.3';
    _send(BikeFrame(false, BikeCmd.upOtaResult, <int>[f.seq, 0x01]));
    _log('升级完成，版本更新为 $_version');
  }

  void _requestBlock(int block) {
    _otaNext = block;
    _otaReqSeq = _next();
    final d = <int>[_otaReqSeq];
    BikeProto.pushU32be(d, block);
    _send(BikeFrame(false, BikeCmd.upOtaBlock, d));
  }

  /* ------------------------------ 周期上报 ------------------------------ */

  /// 由外部定时器驱动，[dt] 为间隔秒数
  void tick(double dt) {
    _tickCount++;
    // 车速按正弦缓慢变化，便于观察界面刷新
    final t = _tickCount * dt;
    final speed = 18 + 6 * math.sin(t / 3);
    final volt = 47.6 - (78 - _soc) * 0.02;
    final amp = 3.2 + speed / 12;
    _odo += speed * dt / 3600;
    _trip += speed * dt / 3600;
    _soc = math.max(5, _soc - speed * dt / 36000);

    onTelemetry?.call(Telemetry(
      speed: speed,
      volt: volt,
      soc: _soc,
      amp: amp,
      odo: _odo,
      trip: _trip,
    ));

    // 每 2 秒补一帧车身协议原始数据（KM5S 回复帧），让「车身解析」有内容
    if (_tickCount % 4 == 0) {
      _sendBodyFrame(speed);
    }
    // 每 5 秒一条终端日志
    if (_tickCount % 9 == 0) {
      _log('控制器运行正常，速度 ${speed.toStringAsFixed(1)} km/h');
    }
  }

  void _sendBodyFrame(double speedKmh) {
    // KM5S 'R' 回复：3A 1A 52 05 d0 d1 d2 d3 d4 sumL sumH 0D 0A
    final ms = speedKmh <= 0.1
        ? 0
        : (3.1415926 * 26 * 0.0254 / (speedKmh / 3.6) * 1000).round();
    final d = <int>[
      120, // 最大 PWM
      0x80, // 大灯开
      (ms >> 8) & 0xFF,
      ms & 0xFF,
      0x00, // 无故障
    ];
    var sum = 0;
    final head = <int>[0x1A, 0x52, 0x05, ...d];
    for (final b in head) {
      sum += b;
    }
    final frame = <int>[
      0x3A,
      ...head,
      sum & 0xFF,
      (sum >> 8) & 0xFF,
      0x0D,
      0x0A,
    ];
    _sendRaw(frame);
  }

  /// 把车身原始帧封装成 0x02 上行帧：SEQ + 长度 + 数据
  void _sendRaw(List<int> body) {
    _send(BikeFrame(
      false,
      BikeCmd.upBodyFrame,
      <int>[_next(), body.length, ...body],
    ));
  }

  void _log(String text) {
    final bytes = text.codeUnits;
    // 协议 V1.5 3.1.1.3：日志字符信息长度上限 140
    final take = bytes.length > 140 ? bytes.sublist(0, 140) : bytes;
    _send(
        BikeFrame(false, BikeCmd.upLog, <int>[_next(), take.length, ...take]));
  }
}
