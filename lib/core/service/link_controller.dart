/// 链路控制器：把「BLE 传输」与「协议帧」之间的编排集中在一处
///
/// 职责：
/// * 扫描 / 连接 / 断开的状态机（含超时、异常、自动清理）
/// * 帧编解码（[BikeDecoder]）、SEQ 分配、请求-应答匹配与重传
/// * 握手（0x01）与心跳（0x02，1 秒一次，次数从 0 开始）
/// * 收发帧与原始收包记录，供「工厂模式」页展示
///
/// 不承担业务语义（车辆数据、参数、故障、升级各自有对应服务），
/// 业务层通过 [onFrame] 订阅上行帧。
library;

import 'dart:async';

import '../../platform/ble.dart';
import '../../sim/simulator.dart';
import '../model/device.dart';
import '../model/link_state.dart';
import '../model/log_entry.dart';
import '../protocol/builders.dart';
import '../protocol/commands.dart';
import '../protocol/frame.dart';
import '../protocol/parsers.dart';

/// 一次收发记录
class FrameRecord {
  final BikeFrame frame;
  final bool tx;
  final DateTime at;

  FrameRecord(this.frame, {required this.tx}) : at = DateTime.now();

  String get timeText => '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
      '${(at.millisecond ~/ 10).toString().padLeft(2, '0')}';
}

/// 一次通知到达的原始字节块
class RawChunk {
  final List<int> bytes;
  final String char;
  final int frames;
  final int noise;
  final DateTime at;

  RawChunk(this.bytes, this.char, this.frames, this.noise)
      : at = DateTime.now();

  bool get recognized => frames > 0;

  String get hex => bytes.map((e) => BikeProto.hex2(e)).join(' ');

  String get timeText => '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
      '${(at.millisecond ~/ 10).toString().padLeft(2, '0')}';
}

class _Pending {
  final Completer<BikeFrame> completer = Completer<BikeFrame>();
  Timer? timer;
  int attempts = 0;
  bool Function(BikeFrame)? accept;

  /// 对应请求的命令码（终端不回显 SEQ 时按命令码兜底匹配）
  int cmd = 0;
}

class LinkController {
  final BlePlatform platform;
  final void Function(LogLevel level, String module, String message,
      {String source}) log;

  LinkController({
    required this.platform,
    required this.log,
    ProtocolConfig config = ProtocolConfig.standard,
  }) : config = config {
    _sub = platform.events.listen(_onBleEvent);
  }

  /// 协议差异项的集中开关（故障码命令等）
  final ProtocolConfig config;

  /* ------------------------------ 状态 ------------------------------ */

  LinkState _state = LinkState.idle;
  LinkState get state => _state;

  DeviceItem? _device;
  DeviceItem? get device => _device;

  int _mtu = 23;
  int get mtu => _mtu;

  String _writeChar = 'ff21';
  String get writeChar => _writeChar;

  bool _writeFallback = false;
  bool get writeFallback => _writeFallback;

  String _version = '';
  String get version => _version;

  /// 升级成功后回写终端版本号（界面显示与下一次升级的版本校验以它为准）
  void updateVersion(String v) {
    final nv = v.trim();
    if (nv.isEmpty || nv == _version) return;
    _version = nv;
    log(LogLevel.info, '升级', '终端版本已更新为 $nv', source: LogSource.terminal);
    _notify();
  }

  int _rssi = 0;
  int get rssi => _rssi;

  String _lastError = '';
  String get lastError => _lastError;

  bool get handshaked => _state == LinkState.connected;
  bool get isDemo => _demo;

  /// 是否正在扫描（与连接状态相互独立：已连接时也可同时扫描附近设备）
  bool _scanning = false;
  bool get scanning => _scanning;

  /// 通知特征订阅情况（诊断用）
  List<String> subscribedChars = const <String>[];
  String _subscribedNote = '';
  String get subscribedNote => _subscribedNote;

  /* ------------------------------ 记录 ------------------------------ */

  final List<FrameRecord> frames = <FrameRecord>[];
  final List<RawChunk> rawChunks = <RawChunk>[];

  /// 帧列表上限（超出丢弃最旧的，避免长时间运行内存增长）
  static const int frameLimit = 500;
  static const int rawLimit = 200;

  /// 上行帧回调（业务层在此解析车辆数据/故障/日志）
  void Function(BikeFrame frame)? onFrame;

  /// 上行帧广播流（多个订阅者：故障读取、升级、日志）
  final StreamController<BikeFrame> _uplink =
      StreamController<BikeFrame>.broadcast();

  Stream<BikeFrame> get uplink => _uplink.stream;

  /// 状态变化回调（UI 刷新用）
  void Function()? onChanged;

  /// 演示模式的遥测回调
  void Function(Telemetry telemetry)? onTelemetry;

  /// 扫描到设备（业务层负责去重、排序与历史记录）
  void Function(DeviceItem device)? onDeviceFound;

  /// 系统配对列表发生变化（配对完成/忘记设备），业务层据此刷新「系统已配对」
  void Function()? onBondChanged;

  /* ------------------------------ 内部 ------------------------------ */

  final BikeDecoder _decoder = BikeDecoder();
  final Map<int, _Pending> _pending = <int, _Pending>{};
  StreamSubscription<BleEvent>? _sub;

  int _seq = 0;
  Timer? _heartbeat;
  int _hbCount = 0;
  Timer? _scanTimer;

  bool _demo = false;
  SimulatedPeripheral? _sim;
  Timer? _simTimer;

  /// 无应答命令（如 0x05 车辆设置、0x06 请求命令）的静默超时
  static const Duration defaultTimeout = Duration(milliseconds: 900);
  static const int defaultRetries = 3;

  int nextSeq() {
    _seq = (_seq + 1) & 0xFF;
    return _seq;
  }

  void _notify() {
    onChanged?.call();
  }

  void _setState(LinkState s) {
    if (_state == s) return;
    _state = s;
    _notify();
  }

  void _error(String msg, {String module = '连接'}) {
    _lastError = msg;
    log(LogLevel.error, module, msg, source: LogSource.ble);
    _notify();
  }

  /* ------------------------------ 扫描 ------------------------------ */

  Future<bool> startScan({int seconds = 15}) async {
    // 已连接时也允许扫描附近设备：不改 LinkState（保持 connected），
    // 扫描状态单独记在 _scanning，心跳与指令下发照常进行。
    if (_state == LinkState.connecting ||
        _state == LinkState.handshaking ||
        _state == LinkState.disconnecting) {
      return false;
    }
    if (!platform.supported) {
      _error('当前平台不支持蓝牙，可切换演示模式体验', module: '扫描');
      return false;
    }
    final perm = await platform.permStatus();
    if (!perm.bluetoothOn) {
      _error('蓝牙未开启，请在系统设置中打开蓝牙', module: '扫描');
      return false;
    }
    if (!perm.granted) {
      final ok = await platform.requestPermissions();
      if (!ok) {
        _error('蓝牙权限未授予，无法扫描附近设备', module: '扫描');
        return false;
      }
    }
    _scanning = true;
    if (_state == LinkState.idle) {
      _setState(LinkState.scanning);
    } else {
      _notify();
    }
    log(LogLevel.info, '扫描', '开始扫描 BLE 设备（${seconds}s）', source: LogSource.ble);
    _scanTimer?.cancel();
    _scanTimer = Timer(Duration(seconds: seconds + 1), () {
      _scanning = false;
      if (_state == LinkState.scanning) {
        _setState(LinkState.idle);
      } else {
        _notify();
      }
    });
    try {
      await platform.startScan(seconds);
    } catch (_) {
      _scanTimer?.cancel();
      _scanTimer = null;
      _scanning = false;
      if (_state == LinkState.scanning) {
        _setState(LinkState.idle);
      } else {
        _notify();
      }
      rethrow;
    }
    return true;
  }

  Future<void> stopScan() async {
    _scanTimer?.cancel();
    _scanTimer = null;
    await platform.stopScan();
    _scanning = false;
    if (_state == LinkState.scanning) {
      _setState(LinkState.idle);
    } else {
      _notify();
    }
  }

  /* ------------------------------ 连接 ------------------------------ */

  Future<void> connect(DeviceItem dev) async {
    if (_state == LinkState.connected || _state == LinkState.connecting) return;
    // 连接前结束仍在进行的扫描（已连接时的后台扫描不会走到这里）
    if (_scanning || _state == LinkState.scanning) {
      _scanTimer?.cancel();
      _scanTimer = null;
      _scanning = false;
      try {
        await platform.stopScan();
      } catch (_) {}
    }
    _device = dev;
    _rssi = dev.rssi;
    _version = '';
    _lastError = '';
    _decoder.reset();
    _setState(LinkState.connecting);
    log(LogLevel.info, '连接', '正在连接 ${dev.displayName}（${dev.mac}）',
        source: LogSource.ble);
    await platform.connect(dev.mac);
  }

  /// 演示模式：不依赖真实蓝牙，用内置外设跑通完整链路
  Future<void> connectDemo() async {
    await disconnect(silent: true);
    _demo = true;
    _device = const DeviceItem(
      id: 'DEMO',
      name: 'HowRide-Debug-01（演示）',
      mac: 'C8:2B:96:1F:0A:11',
      rssi: -48,
      hasAdv: true,
    );
    _rssi = -48;
    _mtu = 185;
    _writeChar = 'ff21';
    _writeFallback = false;
    _version = '';
    _lastError = '';
    _decoder.reset();
    _setState(LinkState.connecting);
    log(LogLevel.info, '连接', '已进入演示模式（不连接真实设备）', source: LogSource.ble);

    _sim = SimulatedPeripheral(
      emit: _onNotifyBytes,
      onTelemetry: (t) => onTelemetry?.call(t),
    );
    _setState(LinkState.handshaking);
    await _handshake();
    _startSimLoop();
  }

  void _startSimLoop() {
    _simTimer?.cancel();
    _simTimer = Timer.periodic(const Duration(milliseconds: 600), (_) {
      _sim?.tick(0.6);
    });
  }

  Future<void> disconnect({bool silent = false}) async {
    if (_state == LinkState.idle) return;
    final wasScanning = _scanning || _state == LinkState.scanning;
    _scanning = false;
    _setState(LinkState.disconnecting);
    _stopHeartbeat();
    _scanTimer?.cancel();
    _scanTimer = null;
    if (wasScanning) {
      try {
        await platform.stopScan();
      } catch (_) {}
    }
    _simTimer?.cancel();
    _simTimer = null;
    _sim = null;
    _failPending('链路已断开');
    if (!_demo) {
      await platform.disconnect();
    }
    _demo = false;
    _setState(LinkState.idle);
    if (!silent) {
      log(LogLevel.info, '连接', '已断开连接', source: LogSource.ble);
    }
    _notify();
  }

  void _onBleEvent(BleEvent e) {
    switch (e.type) {
      case BleEventType.scanResult:
        // 扫描结果交给业务层汇总（去重、排序、历史记录都在 AppController）
        final mac = e.mac ?? '';
        if (mac.isNotEmpty) {
          onDeviceFound?.call(DeviceItem(
            id: mac,
            name: e.name ?? '',
            mac: mac,
            rssi: e.rssi ?? -99,
            hasAdv: e.hasAdv ?? false,
            model: e.model,
            state: e.state,
            battery: e.battery,
          ));
        }
        break;
      case BleEventType.scanStopped:
        final wasScanning = _scanning || _state == LinkState.scanning;
        _scanning = false;
        if (_state == LinkState.scanning) {
          _setState(LinkState.idle);
        } else if (wasScanning) {
          _notify();
        }
        if (wasScanning) {
          log(LogLevel.info, '扫描', '扫描结束', source: LogSource.ble);
        }
        if (e.reason != null && e.reason!.startsWith('NO_PERMISSION')) {
          _error('缺少蓝牙扫描权限', module: '扫描');
        }
        break;
      case BleEventType.bluetoothOff:
        _error('蓝牙已关闭', module: '连接');
        _scanning = false;
        if (_state != LinkState.idle) {
          // 系统关闭蓝牙时可能不回调 GATT DISCONNECTED：这里直接收尾，
          // 避免界面停在「已连接」或卡在连接中
          _stopHeartbeat();
          _failPending('链路已断开');
          _setState(LinkState.idle);
        } else {
          _notify();
        }
        break;
      case BleEventType.connected:
        _mtu = e.mtu ?? 23;
        _writeChar = e.writeChar ?? 'ff21';
        _writeFallback = e.writeFallback ?? false;
        if (e.chars != null) subscribedChars = e.chars!;
        log(
          LogLevel.info,
          '连接',
          'GATT 已连接 · MTU $_mtu · 写通道 $_writeChar'
              '${_writeFallback ? '（回退）' : ''}',
          source: LogSource.ble,
        );
        _setState(LinkState.handshaking);
        _handshake();
        break;
      case BleEventType.connectTimeout:
        _error('连接超时，请靠近设备后重试', module: '连接');
        _setState(LinkState.idle);
        break;
      case BleEventType.connectError:
        _error('连接失败：${e.reason ?? '未知原因'}', module: '连接');
        _setState(LinkState.idle);
        break;
      case BleEventType.disconnected:
        final wasReady = _state != LinkState.idle;
        final reason = e.reason ?? 'lost';
        _stopHeartbeat();
        _failPending('链路已断开');
        _setState(LinkState.idle);
        if (wasReady) {
          final text = switch (reason) {
            'manual' => '连接已断开（手动）',
            'bt_off' => '系统蓝牙已关闭，连接已断开',
            'unbonded' => '系统已忘记该设备，连接已断开',
            'acl_lost' => '系统已断开蓝牙连接，请重连',
            _ => '连接意外断开，请重连',
          };
          log(LogLevel.warn, '连接', text, source: LogSource.ble);
        }
        break;
      case BleEventType.notify:
        _onNotifyBytes(e.bytes ?? const <int>[], char: e.char ?? 'ff02');
        break;
      case BleEventType.writeError:
        _error('写入失败：${e.reason ?? '未知原因'}', module: '连接');
        break;
      case BleEventType.subscribed:
        if (e.chars != null) subscribedChars = e.chars!;
        if (e.ok == true) {
          _subscribedNote = '已订阅 ${subscribedChars.join('、')}';
          log(LogLevel.info, '连接', _subscribedNote, source: LogSource.ble);
        } else {
          _subscribedNote = '订阅失败：${e.reason ?? e.char ?? ''}';
          log(LogLevel.warn, '连接', _subscribedNote, source: LogSource.ble);
        }
        break;
      case BleEventType.rssi:
        if (e.rssi != null) {
          _rssi = e.rssi!;
          _notify();
        }
        break;
      case BleEventType.bondChanged:
        final mac = e.mac ?? '';
        final text = switch (e.reason) {
          'bonded' => '系统配对完成',
          'failed' => '系统配对未完成',
          _ => '系统已忘记设备',
        };
        log(LogLevel.info, '连接', '$text：$mac', source: LogSource.ble);
        onBondChanged?.call();
        break;
      case BleEventType.sysEvent:
        final msg = e.reason ?? '';
        if (msg.isNotEmpty) {
          log(LogLevel.info, '连接', msg, source: LogSource.ble);
        }
        break;
    }
  }

  /* ------------------------------ 收包 ------------------------------ */

  void _onNotifyBytes(List<int> bytes, {String char = 'ff02'}) {
    if (bytes.isEmpty) return;
    var produced = 0;
    _decoder.push(bytes, (f) {
      produced++;
      _pushFrame(FrameRecord(f, tx: false));
      final hit = _matchPending(f);
      if (hit != null && !hit.value.completer.isCompleted) {
        final p = hit.value;
        final ok = p.accept?.call(f) ?? true;
        if (ok) {
          p.timer?.cancel();
          _pending.remove(hit.key);
          p.completer.complete(f);
        }
      }
      onFrame?.call(f);
      if (!_uplink.isClosed) _uplink.add(f);
    });
    _rawChunksPush(RawChunk(bytes, char, produced, _decoder.noise));
    if (produced == 0) {
      log(LogLevel.debug, '协议', '收到 ${bytes.length} 字节但未识别出完整帧（校验/长度不匹配）',
          source: LogSource.ble);
    }
    _notify();
  }

  /// 找到与上行帧匹配的等待中请求
  ///
  /// 优先按 SEQ 精确匹配；若终端不回显 SEQ（例如部分固件 0x01 应答固定回 00），
  /// 退而寻找命令码相同且唯一等待中的请求，避免收到应答包也匹配不上。
  MapEntry<int, _Pending>? _matchPending(BikeFrame f) {
    final direct = _pending[f.seq];
    if (direct != null) return MapEntry<int, _Pending>(f.seq, direct);
    MapEntry<int, _Pending>? only;
    var count = 0;
    for (final e in _pending.entries) {
      if (e.value.cmd == f.cmd && !e.value.completer.isCompleted) {
        count++;
        only = e;
      }
    }
    return count == 1 ? only : null;
  }

  void _pushFrame(FrameRecord r) {
    frames.insert(0, r);
    if (frames.length > frameLimit) frames.removeLast();
  }

  void _rawChunksPush(RawChunk c) {
    rawChunks.insert(0, c);
    if (rawChunks.length > rawLimit) rawChunks.removeLast();
  }

  /* ------------------------------ 发送 ------------------------------ */

  Future<WriteResult> _write(List<int> bytes) async {
    if (_demo) {
      _sim?.feed(bytes);
      return const WriteResult(true);
    }
    return platform.write(_writeChar, bytes);
  }

  /// 单发（不等应答），用于心跳、控制等协议未定义应答的指令
  Future<bool> send(BikeFrame f) async {
    if (_state != LinkState.connected && _state != LinkState.handshaking) {
      return false;
    }
    _pushFrame(FrameRecord(f, tx: true));
    final r = await _write(BikeProto.encode(f));
    if (!r.ok) {
      _error('下发失败：${r.text}', module: '协议');
    }
    _notify();
    return r.ok;
  }

  /// 手动发送原始字节（工厂模式页「手动发送」使用）
  ///
  /// 不做协议封装，调用方需给出完整帧；仅保证链路已就绪，写入结果原样返回，
  /// 便于定位「帧合法但终端不响应」这类问题。
  Future<WriteResult> sendRaw(List<int> bytes) async {
    if (_state != LinkState.connected && _state != LinkState.handshaking) {
      return const WriteResult(false, 'NOT_CONNECTED');
    }
    if (bytes.isEmpty) return const WriteResult(false, 'BAD_HEX');
    return _write(bytes);
  }

  /// 请求-应答：按 SEQ 匹配，超时重传
  Future<BikeFrame> request(
    BikeFrame f, {
    Duration timeout = defaultTimeout,
    int retries = defaultRetries,
    bool Function(BikeFrame)? accept,
  }) async {
    final seq = f.seq;
    final p = _Pending()
      ..accept = accept
      ..cmd = f.cmd;
    _pending[seq] = p;

    Future<void> attempt() async {
      if (p.completer.isCompleted) return;
      p.attempts++;
      _pushFrame(FrameRecord(f, tx: true));
      final r = await _write(BikeProto.encode(f));
      if (p.completer.isCompleted) return;
      p.timer?.cancel();
      p.timer = Timer(timeout, () {
        if (p.completer.isCompleted) return;
        if (p.attempts > retries) {
          _pending.remove(seq);
          p.completer.completeError(
            BikeProtoException(
              '等待 CMD 0x${BikeProto.hex2(f.cmd)} 应答超时'
              '（已重传 ${p.attempts - 1} 次）',
            ),
          );
        } else {
          attempt();
        }
      });
      if (!r.ok && !p.completer.isCompleted) {
        p.timer?.cancel();
        _pending.remove(seq);
        p.completer.completeError(BikeProtoException('下发失败：${r.text}'));
      }
    }

    await attempt();
    try {
      return await p.completer.future;
    } finally {
      p.timer?.cancel();
      _pending.remove(seq);
    }
  }

  void _failPending(String reason) {
    for (final p in _pending.values) {
      p.timer?.cancel();
      if (!p.completer.isCompleted) {
        p.completer.completeError(BikeProtoException(reason));
      }
    }
    _pending.clear();
  }

  /* ------------------------------ 握手 / 心跳 ------------------------------ */

  Future<void> _handshake() async {
    try {
      final v = await handshake();
      _version = v;
      _setState(LinkState.connected);
      _startHeartbeat();
      log(LogLevel.info, '连接', '握手成功，终端版本 $v', source: LogSource.terminal);
    } catch (e) {
      _error('握手失败：$e', module: '连接');
      await disconnect(silent: true);
      _setState(LinkState.idle);
    }
    _notify();
  }

  /// 0x01 同步握手，返回终端版本号
  Future<String> handshake() async {
    final f = BikeBuilders.hello(nextSeq());
    final r = await request(
      f,
      timeout: const Duration(milliseconds: 1200),
      retries: 3,
      accept: (x) => x.cmd == BikeCmd.upVersion,
    );
    final m = BikeParsers.version(r);
    final v = ((m?['version'] as String?) ?? '').trim();
    if (v.isEmpty) throw const BikeProtoException('握手应答版本号为空');
    return v;
  }

  /// 手动重新握手（界面「重新握手」按钮）
  Future<void> rehandshake() async {
    if (_state != LinkState.connected && _state != LinkState.handshaking) {
      return;
    }
    _stopHeartbeat();
    _setState(LinkState.handshaking);
    await _handshake();
  }

  void _startHeartbeat() {
    _stopHeartbeat();
    _hbCount = 0;
    _heartbeat = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_state != LinkState.connected) return;
      // 协议：发送次数每次连接从 0 开始
      send(BikeBuilders.heartbeat(nextSeq(), _hbCount));
      _hbCount++;
    });
  }

  void _stopHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = null;
  }

  int get heartbeatCount => _hbCount;

  /* ------------------------------ 业务指令 ------------------------------ */

  /// 0x03 仪表控制（协议未定义应答，按单发处理）
  Future<bool> control(int action) =>
      send(BikeBuilders.control(nextSeq(), action));

  /// 0x05 车辆设置（单参数下发：SEQ + P 码 + 参数值，协议 V1.5 3.2.1.5）
  Future<bool> setParam(int index, int value) =>
      send(BikeBuilders.paramSet(nextSeq(), index, value, config: config));

  /// 请求故障码（SEQ + 类别，协议 V1.5 3.2.1.4）：发一帧，等待若干上行 0x05，
  /// 直到静默或超时
  ///
  /// 返回本次收到的故障条目；超时无任何应答时抛异常，由业务层提示「未读取到故障码」。
  Future<List<FaultRaw>> requestFaults({
    Duration idle = const Duration(milliseconds: 700),
    Duration total = const Duration(seconds: 3),
  }) async {
    final collected = <FaultRaw>[];
    final done = Completer<void>();
    var lastAt = DateTime.now();

    final sub = uplink.listen((f) {
      if (f.toMcu || f.cmd != BikeCmd.upFault) return;
      final items = BikeParsers.faultReport(f);
      if (items != null) collected.addAll(items);
      lastAt = DateTime.now();
    });

    final ticker = Timer.periodic(const Duration(milliseconds: 150), (_) {
      final silent = DateTime.now().difference(lastAt);
      if (silent >= idle && collected.isNotEmpty && !done.isCompleted) {
        done.complete();
      }
    });
    final guard = Timer(total, () {
      if (!done.isCompleted) done.complete();
    });

    try {
      final ok = await send(BikeBuilders.faultRequest(
        nextSeq(),
        config.faultRequestAllCat,
        config: config,
      ));
      if (!ok) throw const BikeProtoException('故障码请求下发失败');
      await done.future;
      return collected;
    } finally {
      await sub.cancel();
      ticker.cancel();
      guard.cancel();
    }
  }

  /// 清除故障码（按 ProtocolConfig 约定下发，二次确认由界面负责）
  Future<bool> clearFaults() =>
      send(BikeBuilders.faultClear(nextSeq(), config: config));

  /// 0x06 请求命令（SEQ + 请求内容 + 开始/关闭，协议 V1.5 3.2.1.6）：单发
  Future<bool> requestInfo(int target) =>
      send(BikeBuilders.requestInfo(nextSeq(), target, config: config));

  /// 同步终端车辆设置：下发 0x06 请求命令（Data1 = 2 车辆设置信息），
  /// 收集终端回传的上行 0x06 整包设置帧
  ///
  /// 协议 V1.5 3.1.1.6 改为整包 19 字段单帧上报，正常收到一帧即结束；
  /// [idle] 静默窗口作为终端可能分多帧发送时的兼容，[total] 是整体兜底，
  /// 避免终端一帧不回时界面永远停在「同步中」。
  /// 返回 参数编号 → 界面值；空表表示终端未应答（或固件未实现该命令）。
  Future<Map<int, num>> syncSettings({
    Duration idle = const Duration(milliseconds: 600),
    Duration total = const Duration(seconds: 3),
  }) async {
    final collected = <int, num>{};
    final done = Completer<void>();
    const period = Duration(milliseconds: 150);
    // 静默计数按「心跳格数」算而不是 DateTime.now()：
    // widget 测试里时钟是假的，DateTime.now() 不会随 pump 前进。
    final idleTicks = (idle.inMilliseconds / period.inMilliseconds).ceil();
    var silent = 0;

    final sub = uplink.listen((f) {
      if (f.toMcu || f.cmd != BikeCmd.upSettings) return;
      final r = BikeParsers.vehicleSettings(f);
      if (r == null) return;
      collected.addAll(r.toParamValues());
      silent = 0;
    });

    final ticker = Timer.periodic(period, (_) {
      if (done.isCompleted) return;
      silent++;
      if (collected.isNotEmpty && silent >= idleTicks) done.complete();
    });
    final guard = Timer(total, () {
      if (!done.isCompleted) done.complete();
    });

    try {
      final ok = await send(
        BikeBuilders.requestInfo(nextSeq(), RequestTarget.settings,
            config: config),
      );
      if (!ok) throw const BikeProtoException('车辆设置同步请求下发失败');
      await done.future;
      return collected;
    } finally {
      // 订阅取消不 await：这里只是清理，等一下会多压一轮微任务，
      // 反而让 widget 测试里的 await 链迟迟不落地。
      unawaited(sub.cancel());
      ticker.cancel();
      guard.cancel();
    }
  }

  void dispose() {
    _stopHeartbeat();
    _scanTimer?.cancel();
    _simTimer?.cancel();
    _failPending('链路已释放');
    _sub?.cancel();
    _uplink.close();
    platform.dispose();
  }
}
