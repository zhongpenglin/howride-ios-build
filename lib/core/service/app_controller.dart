/// 应用状态与业务编排（单一数据源）
///
/// 分层：
///   LinkController  —— 连接、帧收发、握手/心跳（协议无关的业务语义不在这里）
///   OtaService      —— 升级时序
///   AppController   —— 页面需要的全部状态与动作（本文件）
///
/// 页面只依赖本类：通过 [AnimatedBuilder] 订阅，调用方法触发动作，不直接碰 BLE。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../platform/ble.dart';
import '../../platform/native_bridge.dart';
import '../../sim/simulator.dart';
import '../i18n/i18n.dart';
import '../model/device.dart';
import '../model/fault_def.dart';
import '../model/link_state.dart';
import '../model/live_data.dart';
import '../model/log_entry.dart';
import '../model/ota_package.dart';
import '../model/param_def.dart';
import '../protocol/builders.dart';
import '../protocol/commands.dart';
import '../protocol/frame.dart';
import '../protocol/parsers.dart';
import '../vehicle/vehicle_common.dart';
import '../vehicle/vehicle_registry.dart';
import 'link_controller.dart';
import 'ota_service.dart';

/// 一条故障（协议原始数据 + 知识库条目）
class FaultItem {
  final int category;
  final int code;
  final FaultDef? def;

  const FaultItem({
    required this.category,
    required this.code,
    this.def,
  });

  String get displayCode => def?.code ?? '0x${BikeProto.hex2(code)}';

  String get name => def?.name ?? '${FaultCategory.nameOf(category)}故障（未登记代码）';

  String get categoryName => def?.category ?? FaultCategory.nameOf(category);

  FaultSeverity get severity => def?.severity ?? FaultSeverity.mid;

  String get desc => def?.desc ?? '终端上报了未在知识库登记的故障代码，请结合类别排查。';
}

/// 扫描阶段：蓝牙页据此渲染雷达动画、进度条与主按钮文案
enum ScanPhase {
  /// 未开始
  idle,

  /// 扫描中
  scanning,

  /// 扫描完成且有设备
  done,

  /// 扫描完成但没有设备
  empty,

  /// 扫描失败
  failed,

  /// 缺少权限
  needPermission,

  /// 系统蓝牙未开启
  btOff,
}

class AppController extends ChangeNotifier {
  AppController({BlePlatform? platform})
      : platform = platform ?? createBlePlatform() {
    link = LinkController(platform: this.platform, log: _logFromLink);
    ota = OtaService(link);
    link.onChanged = _onLinkChanged;
    link.onDeviceFound = _onDeviceFound;
    link.onFrame = _onFrame;
    link.onTelemetry = _onTelemetry;
    link.onBondChanged = () {
      refreshBondedDevices();
    };
    _params = ParamCatalog.defaults();
    // 基线取出厂默认值：协议未定义参数读取，界面初始值就是出厂默认，
    // 因此「没改过」= 等于默认。若把基线留空，导入一份与当前完全相同的配置
    // 也会被标成 18 项待保存，看起来像被改乱了。
    _saved = ParamCatalog.defaults();
  }

  /// 当前语言的文案（key 为简体中文原文；缺词回退英文，不会残留中文）
  String t(String zh, [Map<String, String>? args]) => translate(_lang, zh, args);

  void _onLinkChanged() {
    // 链路层结束扫描（超时/停止/蓝牙关闭）时，把扫描阶段一并收尾，
    // 否则 UI 会停在「扫描中」的进度条上。
    // 已连接时扫描不改 LinkState，所以必须看 link.scanning 而不是 link.state。
    if (_scanPhase == ScanPhase.scanning &&
        !link.scanning &&
        link.state != LinkState.scanning) {
      _finishScan();
    }
    notifyListeners();
  }

  static const String appVersion = 'V1.0.1';

  /// 终端日志（0x03）逐行落盘的文件名，导出日志时一并导出
  static const String mcuDebugFile = 'mcudebug.ini';

  /// mcudebug.ini 行数上限：超过后丢弃最前面的行，只保留最近 800 条
  static const int mcuDebugLimit = 800;

  final BlePlatform platform;
  late final LinkController link;
  late final OtaService ota;

  /* ============================== 扫描与设备 ============================== */

  final List<DeviceItem> _devices = <DeviceItem>[];
  List<DeviceItem> get devices => List<DeviceItem>.unmodifiable(_devices);

  final List<DeviceItem> _history = <DeviceItem>[];
  List<DeviceItem> get history => List<DeviceItem>.unmodifiable(_history);

  /// 系统蓝牙设置里已配对的设备（不含扫描结果，单独展示）
  final List<DeviceItem> _bonded = <DeviceItem>[];
  List<DeviceItem> get bondedDevices => List<DeviceItem>.unmodifiable(_bonded);

  /// 系统已配对设备类型（MAC → BondedDevice.type）
  final Map<String, int> _bondedTypes = <String, int>{};

  /// 是否纯经典蓝牙（耳机/音箱等，无法建立 BLE GATT 连接，界面置灰不可点）
  bool isClassicBonded(DeviceItem d) =>
      _bondedTypes[d.mac] == BondedDevice.typeClassic;

  bool _bondedLoaded = false;
  bool get bondedLoaded => _bondedLoaded;

  /// 用户在本次会话手动断开过：断开后不再自动重连，直到用户重新手动连接或重启 App
  bool _manualDisconnect = false;

  /// 自动连接进行中，避免启动/回到前台/页面进入重复触发
  bool _autoConnectBusy = false;

  /// 读取系统蓝牙已配对设备：只刷新列表，不影响原有扫描流程；
  /// 未授权/不支持时静默保持空列表（Android 12+ 需 BLUETOOTH_CONNECT）
  Future<void> refreshBondedDevices() async {
    if (link.isDemo) return;
    try {
      final list = await platform.bondedDevices();
      _bonded
        ..clear()
        ..addAll(list.map((e) => DeviceItem(
              id: e.mac,
              name: e.name,
              mac: e.mac,
              rssi: -99,
            )));
      _bondedTypes
        ..clear()
        ..addEntries(list.map((e) => MapEntry<String, int>(e.mac, e.type)));
    } catch (_) {
      // 平台通道不可用（测试/桌面/权限不足）时保留现有列表
    }
    _bondedLoaded = true;
    notifyListeners();
  }

  /// 自动连接系统已配对设备（无需扫描、无需手动点连接）：
  /// 触发时机：App 启动 init、回到前台、授权成功后。
  /// 目标选择：优先“上次连接过的设备”（历史记录）且仍在系统已配对列表中；
  /// 否则若系统已配对 BLE 设备只有 1 台就直接连它；多台且无历史时不猜。
  /// 用户手动断开后不自动重连；已有连接/正在扫描/演示模式时不动。
  Future<void> autoConnectIfPossible() async {
    if (link.isDemo || _autoConnectBusy) return;
    _autoConnectBusy = true;
    try {
      await refreshBondedDevices();
      if (_manualDisconnect) return;
      if (link.state.ready || link.state.isBusy || link.scanning) {
        return;
      }
      if (_bonded.isEmpty) return;
      // 经典蓝牙（耳机等）无法建立 GATT 连接，不参与自动连接
      final connectable = _bonded.where((d) => !isClassicBonded(d)).toList();
      if (connectable.isEmpty) return;
      DeviceItem? target;
      if (_history.isNotEmpty) {
        final mac = _history.first.mac.toUpperCase();
        for (final d in connectable) {
          if (d.mac.toUpperCase() == mac) {
            // 系统侧暂时取不到名称时用历史里的名字兜底
            target = d.name.trim().isEmpty && _history.first.name.trim().isNotEmpty
                ? DeviceItem(
                    id: d.mac,
                    name: _history.first.name,
                    mac: d.mac,
                    rssi: d.rssi,
                  )
                : d;
            break;
          }
        }
      }
      if (target == null && connectable.length == 1) target = connectable.single;
      if (target == null) return;
      // 双重检查：读取已配对列表期间用户可能已发起扫描/连接
      if (link.state.ready || link.state.isBusy || link.scanning) {
        return;
      }
      _log(
        LogLevel.info,
        '连接',
        '自动连接系统已配对设备 ${target.displayName}（${target.mac}）',
        source: LogSource.ble,
      );
      await connect(target);
    } finally {
      _autoConnectBusy = false;
    }
  }

  String _scanFilter = '';
  String get scanFilter => _scanFilter;
  set scanFilter(String v) {
    _scanFilter = v;
    notifyListeners();
  }

  bool _showBroadcast = false;
  bool get showBroadcast => _showBroadcast;
  set showBroadcast(bool v) {
    _showBroadcast = v;
    notifyListeners();
  }

  bool get scanning => link.scanning;

  /* ------------------------------ 扫描阶段 ------------------------------ */

  ScanPhase _scanPhase = ScanPhase.idle;
  ScanPhase get scanPhase => _scanPhase;

  int _scanElapsedMs = 0;
  int get scanElapsedMs => _scanElapsedMs;

  int _scanDurationMs = 15000;
  int get scanDurationMs => _scanDurationMs;

  String _scanError = '';
  String get scanError => _scanError;

  Timer? _scanTicker;
  DateTime? _scanStartAt;

  /// 进度 0~1（扫描时长按 [scanDurationMs] 归一）
  double get scanProgress => _scanDurationMs == 0
      ? 0
      : (_scanElapsedMs / _scanDurationMs).clamp(0.0, 1.0);

  /// 过滤后的设备列表（按信号强度降序）
  ///
  /// V2.1：只保留广播带名称的设备——无名 BLE 外设（手环、灯泡等）不展示，
  /// 避免现场几十台「未知设备」把目标终端淹没。被屏蔽的数量见
  /// [hiddenUnnamedCount]，界面据此给一行提示，不让人误以为漏扫。
  List<DeviceItem> get visibleDevices {
    final kw = _scanFilter.trim().toLowerCase();
    final list = _devices.where((d) => d.hasName).where((d) {
      if (kw.isEmpty) return true;
      return d.displayName.toLowerCase().contains(kw) ||
          d.mac.toLowerCase().contains(kw);
    }).toList();
    list.sort((a, b) => b.rssi.compareTo(a.rssi));
    return list;
  }

  /// 有名称的设备数量（**不受搜索过滤词影响**）
  ///
  /// 扫描结果判定必须用它：若拿 [visibleDevices] 判空，用户边扫边输过滤词
  /// 会让结果误判成「没扫到设备」。
  int get namedDeviceCount => _devices.where((d) => d.hasName).length;

  /// 本次扫描里被屏蔽掉的无名称设备数量
  int get hiddenUnnamedCount => _devices.length - namedDeviceCount;

  void _onDeviceFound(DeviceItem dev) {
    final i = _devices.indexWhere((d) => d.mac == dev.mac);
    if (i >= 0) {
      _devices[i] = mergeScanResult(_devices[i], dev);
    } else {
      _devices.add(dev);
    }
    notifyListeners();
  }

  /// 开始扫描：先判权限/蓝牙开关，再进扫描阶段并启动进度计时
  /// 已连接（ready）时也允许扫描附近设备，连接、心跳与指令下发不受影响
  Future<void> startScan() async {
    if (link.state.isBusy || link.isDemo) return;

    _scanError = '';
    if (!link.isDemo) {
      try {
        final perm = await platform.permStatus();
        if (!perm.bluetoothOn) {
          _scanPhase = ScanPhase.btOff;
          notifyListeners();
          _log(LogLevel.warn, t('扫描'), t('蓝牙未开启'), source: LogSource.ble);
          return;
        }
        if (!perm.granted) {
          final ok = await platform.requestPermissions();
          if (!ok) {
            _scanPhase = ScanPhase.needPermission;
            notifyListeners();
            _log(LogLevel.warn, t('扫描'), t('缺少蓝牙权限'),
                source: LogSource.ble);
            return;
          }
        }
      } catch (_) {
        // 平台不支持时降级为通用扫描流程，由 LinkController 统一报错
      }
    }

    _devices.clear();
    _scanPhase = ScanPhase.scanning;
    _scanError = '';
    _scanElapsedMs = 0;
    _scanDurationMs = link.isDemo ? 6000 : 15000;
    _scanStartAt = DateTime.now();
    notifyListeners();

    _scanTicker?.cancel();
    _scanTicker = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      final start = _scanStartAt;
      if (start == null) return;
      _scanElapsedMs = DateTime.now().difference(start).inMilliseconds;
      if (_scanElapsedMs >= _scanDurationMs) {
        timer.cancel();
        _scanTicker = null;
        link.stopScan();
        _finishScan();
      } else {
        notifyListeners();
      }
    });

    try {
      await link.startScan(seconds: _scanDurationMs ~/ 1000);
    } catch (e) {
      _scanTicker?.cancel();
      _scanTicker = null;
      _scanStartAt = null;
      _scanPhase = ScanPhase.failed;
      _scanError = '$e';
      notifyListeners();
    }
  }

  Future<void> stopScan() async {
    if (_scanPhase != ScanPhase.scanning) return;
    _scanTicker?.cancel();
    _scanTicker = null;
    try {
      await link.stopScan();
    } catch (_) {}
    _finishScan();
  }

  void _finishScan() {
    _scanTicker?.cancel();
    _scanTicker = null;
    _scanStartAt = null;
    if (_scanPhase != ScanPhase.scanning) return;
    // V2.1：判空看「有名称的设备」，不能看原始收包数——
    // 否则只扫到一堆无名外设时会显示「已完成 / 0 台」却不给排查提示。
    final shown = namedDeviceCount;
    final hidden = hiddenUnnamedCount;
    _scanPhase = shown == 0 ? ScanPhase.empty : ScanPhase.done;
    _log(
      shown == 0 ? LogLevel.warn : LogLevel.info,
      t('扫描'),
      shown == 0
          ? (hidden > 0
              ? t('扫描结束：未发现带名称的设备（已屏蔽 {n} 台无名称设备）',
                  <String, String>{'n': '$hidden'})
              : t('扫描结束：未发现设备'))
          : t('扫描结束：共发现 {n} 台设备', <String, String>{'n': '$shown'}),
      source: LogSource.ble,
    );
    notifyListeners();
  }

  /// 停止扫描阶段（不触发链路动作），用于断开连接后清理 UI
  void resetScanPhase() {
    _scanTicker?.cancel();
    _scanTicker = null;
    _scanStartAt = null;
    _scanPhase = ScanPhase.idle;
    _scanElapsedMs = 0;
    notifyListeners();
  }

  Future<void> connect(DeviceItem dev) async {
    _manualDisconnect = false;
    _resetScanUi();
    _faults.clear();
    _faultLoaded = false;
    await link.connect(dev);
    _rememberDevice(dev);
  }

  void _resetScanUi() {
    if (_scanPhase == ScanPhase.scanning) {
      _scanTicker?.cancel();
      _scanTicker = null;
      _scanStartAt = null;
      _scanPhase = ScanPhase.idle;
    }
  }

  Future<void> connectDemo() async {
    _manualDisconnect = false;
    _resetScanUi();
    _faults.clear();
    _faultLoaded = false;
    await link.connectDemo();
  }

  Future<void> disconnect() async {
    _manualDisconnect = true;
    await link.disconnect();
    _live = _live.cleared();
    _faults.clear();
    _faultLoaded = false;
    notifyListeners();
  }

  void _rememberDevice(DeviceItem dev) {
    _history.removeWhere((d) => d.mac == dev.mac);
    _history.insert(0, dev);
    if (_history.length > 6) _history.removeLast();
    _persistHistory();
  }

  Future<void> _persistHistory() async {
    final raw = jsonEncode(_history.map((e) => e.toJson()).toList());
    await NativeBridge.prefsSet('history', raw);
  }

  Future<void> _loadHistory() async {
    final raw = await NativeBridge.prefsGet('history');
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        for (final e in list) {
          if (e is Map) {
            final d = DeviceItem.fromJson(Map<String, dynamic>.from(e));
            if (d != null && _history.length < 6) _history.add(d);
          }
        }
      }
    } catch (_) {
      // 历史记录损坏时忽略，不影响主流程
    }
  }

  /* ============================== 实时数据 ============================== */

  LiveData _live = LiveData.empty;
  LiveData get live => _live;

  String _protocolMode = VehicleRegistry.auto;
  String get protocolMode => _protocolMode;
  set protocolMode(String v) {
    _protocolMode = v;
    _log(LogLevel.info, '协议', '车身协议切换为 ${VehicleRegistry.nameOf(v)}',
        source: LogSource.app);
    notifyListeners();
  }

  bool get isDemo => link.isDemo;

  /// 轮径（P04）用于车速换算
  double get _wheelInch => (_params['P04'] ?? 26).toDouble();

  void _onTelemetry(Telemetry t) {
    _live = _live.mergeDemo(
      speed: t.speed,
      volt: t.volt,
      soc: t.soc,
      amp: t.amp,
      odo: t.odo,
      trip: t.trip,
      vehicleId: 'DEMO-KM5S',
    );
    notifyListeners();
  }

  /* ============================== 帧处理 ============================== */

  void _onFrame(BikeFrame f) {
    if (f.toMcu) return;
    switch (f.cmd) {
      case BikeCmd.upLog:
        final m = BikeParsers.logText(f);
        final text = (m?['text'] as String?) ?? '';
        if (text.isNotEmpty) {
          // 协议 V1.5 3.1.1.3 终端日志只落盘到 mcudebug.ini，不再写入运行日志 bike_log
          _appendMcuDebug(text);
        }
        break;
      case BikeCmd.upBodyFrame:
        _onBodyFrame(f);
        break;
      case BikeCmd.upBasic:
        _onBasicInfo(f);
        break;
      case BikeCmd.upFault:
        final items = BikeParsers.faultReport(f) ?? const <FaultRaw>[];
        for (final i in items) {
          _log(
              LogLevel.warn,
              '故障',
              '上报 ${FaultCategory.nameOf(i.category)} '
                  '0x${BikeProto.hex2(i.code)}',
              source: LogSource.terminal,
              notify: false);
        }
        break;
      case BikeCmd.upMac:
        final m = BikeParsers.mac(f);
        if (m != null) {
          final bound = m['bound'] == true ? '已绑定' : '未绑定';
          _log(LogLevel.info, '连接', '终端绑定信息：$bound · MAC ${m['mac']}',
              source: LogSource.terminal, notify: false);
        }
        break;
      case BikeCmd.upSettings:
        // 协议 V1.5：终端可主动上报车辆设置整包（19 字段）
        final r = BikeParsers.vehicleSettings(f);
        if (r != null) {
          final st = _applyParamMap(r.toParamValues());
          if (st.applied > 0) {
            _log(
              LogLevel.info,
              '设置',
              '收到终端车辆设置：已应用 ${st.applied} 项'
                  '${st.skipped > 0 ? '（跳过 ${st.skipped} 项）' : ''}',
              source: LogSource.terminal,
              notify: false,
            );
            notifyListeners();
          }
        }
        break;
    }
  }

  void _onBodyFrame(BikeFrame f) {
    final m = BikeParsers.bodyFrame(f);
    if (m == null) return;
    final bytes = (m['bytes'] as List).cast<int>();
    if (bytes.isEmpty) return;
    final r = VehicleRegistry.parse(_protocolMode, bytes);
    lastVehicle = r;
    if (r.ok) {
      _live = _live.mergeVehicle(r, wheelInch: _wheelInch);
      // 演示模式的指标由模拟器直接给出，避免与车身解析互相覆盖
      if (link.isDemo) return;
      notifyListeners();
    }
  }

  /// 0x07 车辆基础信息（V1.5）：刷新主页六项指标（电流不在 0x07 内，保持原值）
  void _onBasicInfo(BikeFrame f) {
    final m = BikeParsers.basicInfo(f);
    if (m == null) return;
    // 演示模式的指标由模拟器直接给出，避免被真实报文覆盖
    if (link.isDemo) return;
    _live = _live.mergeBasic(
      speed: (m['speed'] as num).toDouble(),
      volt: (m['volt'] as num).toDouble(),
      soc: (m['soc'] as num).toDouble(),
      odo: (m['odo'] as num).toDouble(),
      trip: (m['trip'] as num).toDouble(),
      vehicleId: link.version.isEmpty ? null : link.version,
    );
    notifyListeners();
  }

  VehicleParseResult? lastVehicle;

  /* ============================== 按键 ============================== */

  final List<SendRecord> _sends = <SendRecord>[];
  List<SendRecord> get sends => List<SendRecord>.unmodifiable(_sends);

  /// 下发按键动作；未连接时直接返回失败原因，由界面提示（不伪造成功）
  Future<String?> sendKey(int action) async {
    if (!link.handshaked) {
      _log(LogLevel.warn, '按键', '未连接，${CtrlAction.nameOf(action)} 未下发',
          source: LogSource.app);
      return '请先连接设备并完成握手';
    }
    final f = BikeBuilders.control(link.nextSeq(), action);
    final ok = await link.send(f);
    _sends.insert(
      0,
      SendRecord(
        name: CtrlAction.nameOf(action),
        hex: f.hex,
        at: DateTime.now(),
        ok: ok,
        demo: link.isDemo,
      ),
    );
    if (_sends.length > 100) _sends.removeLast();
    _log(
      ok ? LogLevel.info : LogLevel.error,
      '按键',
      '${CtrlAction.nameOf(action)} ${ok ? '已下发' : '下发失败'}',
      source: LogSource.app,
    );
    notifyListeners();
    return ok ? null : '下发失败，请检查连接状态';
  }

  void clearSends() {
    _sends.clear();
    notifyListeners();
  }

  /* ============================== 车辆设置 ============================== */

  late Map<String, num> _params;
  late Map<String, num> _saved;
  final Set<String> _dirty = <String>{};
  bool _savingParams = false;

  Map<String, num> get params => Map<String, num>.unmodifiable(_params);
  Set<String> get dirtyCodes => Set<String>.unmodifiable(_dirty);
  bool get savingParams => _savingParams;
  bool get hasDirty => _dirty.isNotEmpty;

  num valueOf(String code) => _params[code] ?? 0;

  /// 修改参数（仅记录，不下发；界面请用 [applyParam] 实现「修改即下发」）
  String? setParamValue(String code, num value) {
    final err = _applyParam(code, value);
    notifyListeners();
    return err;
  }

  /// 未连接设备时修改参数留给界面的提示（界面据此区分普通提示与错误 Toast）
  static const String offlineParamMsg = '未连接设备，修改未下发';

  /// 修改单项参数并立即下发对应协议帧（协议 V1.5 3.2.1.5 一帧一项）
  ///
  /// * 值未变化不重复下发；改回终端已有值（撤销修改）也不需要下发；
  /// * 未连接/未握手时只更新界面值并标脏，返回 [offlineParamMsg]；
  /// * 下发成功后更新基线并清掉脏标记，失败则保留脏标记并返回错误。
  Future<String?> applyParam(String code, num value) async {
    final def = ParamCatalog.byCode(code);
    if (def == null) return '未知参数 $code';
    final prev = _params[code];
    final err = _applyParam(code, value);
    if (err != null) return err;
    if (prev == value) return null; // 值未变化，不重复下发
    if (_saved[code] == value) return null; // 改回终端已有值，无需下发
    if (!link.handshaked) return offlineParamMsg;
    return _sendParam(def);
  }

  /// 下发单项参数并同步基线（调用方保证参数值合法）
  Future<String?> _sendParam(ParamDef def) async {
    final value = _params[def.code]!;
    final ok = await link.setParam(def.index, def.encode(value));
    if (!ok) {
      _log(LogLevel.error, '设置', '${def.code} ${def.name} 下发失败',
          source: LogSource.app);
      notifyListeners();
      return '下发失败，请检查连接状态';
    }
    // 下发期间若用户又改了值，交给后一次下发去更新基线
    if (_params[def.code] == value) {
      _saved[def.code] = value;
      _dirty.remove(def.code);
    }
    _log(LogLevel.info, '设置',
        '${def.code} ${def.name} 已下发：${def.format(value)}',
        source: LogSource.app);
    notifyListeners();
    return null;
  }

  /// 写入单项参数但不发通知（导入时批量调用，末尾统一刷新一次）
  String? _applyParam(String code, num value) {
    final def = ParamCatalog.byCode(code);
    if (def == null) return '未知参数 $code';
    if (!def.valid(value)) {
      return '${def.code} ${def.name} 取值范围 ${def.min} ~ ${def.max}${def.unit}';
    }
    if (code == 'P22') {
      final p21 = _params['P21'] ?? 48;
      if (value < p21 - 12 || value > p21) {
        return 'P22 欠压值须在 ${p21 - 12} ~ $p21 V 之间';
      }
    }
    _params[code] = value;
    if (_saved[code] != value) {
      _dirty.add(code);
    } else {
      _dirty.remove(code);
    }
    return null;
  }

  /// 界面值恢复出厂默认（不下发）
  ///
  /// 与 [_saved] 比较后重算脏项：默认值若不同于终端上的值就必须标脏，
  /// 否则界面会显示「无修改」，而终端实际仍是旧值。
  void resetParams() {
    _params = ParamCatalog.defaults();
    _dirty
      ..clear()
      ..addAll(_params.entries
          .where((e) => _saved[e.key] != e.value)
          .map((e) => e.key));
    notifyListeners();
  }

  /// 把当前所有变更项按参数编号升序逐项下发（协议 V1.5 3.2.1.5 一帧一项）
  ///
  /// 供导入 TXT 后自动下发与「保存」入口复用。单帧失败即中断并保留剩余脏项；
  /// 返回 null 表示全部下发成功。单帧之间留 120 ms，避免终端写参数区来不及响应。
  Future<String?> pushDirtyParams() async {
    if (_dirty.isEmpty) return null;
    if (!link.handshaked) return offlineParamMsg;
    final errs = ParamCatalog.validate(_params);
    if (errs.isNotEmpty) return errs.first;

    final codes = _dirty.toList()
      ..sort((a, b) => (ParamCatalog.byCode(a)?.index ?? 0)
          .compareTo(ParamCatalog.byCode(b)?.index ?? 0));
    _savingParams = true;
    notifyListeners();

    String? firstErr;
    for (var i = 0; i < codes.length; i++) {
      final def = ParamCatalog.byCode(codes[i]);
      if (def == null) continue;
      firstErr = await _sendParam(def);
      if (firstErr != null) break;
      // 一帧一项：给终端留出写参数区的时间，避免连发丢帧
      if (i < codes.length - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }

    _savingParams = false;
    final done = codes.where((code) => !_dirty.contains(code)).toList();
    final pending = codes.length - done.length;
    _log(
      firstErr == null ? LogLevel.info : LogLevel.error,
      '设置',
      firstErr == null
          ? '车辆设置下发完成：${done.join('/')}'
          : '车辆设置下发中断，失败 $pending 项',
      source: LogSource.app,
    );
    notifyListeners();
    return firstErr;
  }

  /// 保存：仅下发发生变更的项（协议 V1.5 3.2.1.5 一帧一项）
  ///
  /// 界面已改为「修改即下发」，「保存设置」按钮暂时隐藏；保留该入口供复用。
  Future<String> saveParams() async {
    if (!link.handshaked) return '请先连接设备并完成握手';
    if (_dirty.isEmpty) return '没有需要保存的修改';
    final err = await pushDirtyParams();
    return err ?? '';
  }

  /* ---------------------- 终端设置同步（协议 V1.5 · 0x06） ---------------------- */

  bool _syncingParams = false;
  int _lastSyncCount = 0;
  int _lastSyncSkipped = 0;
  DateTime? _lastSyncAt;
  String _syncError = '';

  /// 正在等待终端回传设置
  bool get syncingParams => _syncingParams;

  /// 最近一次同步成功应用的项数
  int get lastSyncCount => _lastSyncCount;

  /// 最近一次同步被跳过的项数（越界、交叉校验不过、或正被用户编辑）
  int get lastSyncSkipped => _lastSyncSkipped;

  /// 最近一次同步完成时间（null = 从未成功同步）
  DateTime? get lastSyncAt => _lastSyncAt;

  /// 最近一次同步的失败原因（空串 = 无错误）
  String get syncError => _syncError;

  /// 批量应用终端回传的设置（同步请求与终端主动上报共用）
  ///
  /// 规则：
  /// * 只接受 [ParamCatalog] 中定义的 P 码；
  /// * 越界值丢弃并计 skipped；
  /// * 正被用户编辑（已标脏）的项不覆盖，计 skipped；
  /// * 按 P 码升序应用，保证 P21 先于 P22 做交叉校验。
  _ParamApplyStats _applyParamMap(Map<int, num> map) {
    final st = _ParamApplyStats();
    final entries = map.entries
        .where((e) => ParamCatalog.byIndex(e.key) != null)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    for (final e in entries) {
      final def = ParamCatalog.byIndex(e.key)!;
      final v = e.value;
      if (!def.valid(v)) {
        st.skipped++;
        continue;
      }
      if (_dirty.contains(def.code)) {
        st.skipped++;
        continue;
      }
      if (def.code == 'P22') {
        final p21 = _params['P21'] ?? 48;
        if (v < p21 - 12 || v > p21) {
          st.skipped++;
          continue;
        }
      }
      _params[def.code] = v;
      _saved[def.code] = v;
      st.applied++;
    }
    return st;
  }

  /// 进入车辆设置页时向终端索取车辆设置并回填界面
  ///
  /// 协议 V1.5 3.2.1.6「请求命令」：Data1 = 2（车辆设置信息）、Data2 = 1（开始），
  /// 终端随后以 3.1.1.6 的 0x06 整包（19 字段）帧回传。
  ///
  /// 回填规则：
  /// * 用终端值同时刷新「当前值」与「基线」，因此同步完不会误标「已修改」；
  /// * 正在编辑（已标脏）的项不覆盖，避免用户刚输入的数值被回传冲掉；
  /// * 越界的回传值丢弃并计数，界面不会出现 0 V 欠压这类非法值。
  Future<int> syncParamsFromDevice() async {
    if (!link.handshaked) {
      _syncError = t('未连接终端，无法同步设置');
      notifyListeners();
      return 0;
    }
    if (_syncingParams) return 0;

    _syncingParams = true;
    _syncError = '';
    notifyListeners();

    var applied = 0;
    try {
      final map = await link.syncSettings();
      final st = _applyParamMap(map);
      applied = st.applied;
      _lastSyncCount = st.applied;
      _lastSyncSkipped = st.skipped;
      if (applied > 0) {
        _lastSyncAt = DateTime.now();
      } else {
        _syncError = t('终端未回传设置（固件可能不支持读取）');
      }
      _log(
        applied > 0 ? LogLevel.info : LogLevel.warn,
        '设置',
        applied > 0
            ? '已从终端同步 $applied 项设置${_lastSyncSkipped > 0 ? '（跳过 $_lastSyncSkipped 项）' : ''}'
            : '车辆设置同步未获取到数据，终端可能不支持读取',
        source: LogSource.app,
      );
    } catch (e) {
      _syncError = t('同步失败：{e}', <String, String>{'e': '$e'});
      _lastSyncCount = 0;
      _log(LogLevel.error, '设置', _syncError, source: LogSource.app);
    } finally {
      _syncingParams = false;
      notifyListeners();
    }
    return applied;
  }

  /* ---------------------- 配置 TXT（V2.1） ---------------------- */

  /// 配置文件上限（1 MB）——正常配置只有几 KB
  static const int _kParamsTxtMaxBytes = 1024 * 1024;

  /// 生成车辆配置 TXT：文件头写上下文，正文一组一段 `P01=0  # 名称 · 显示值`。
  ///
  /// 既给人看（名称、单位、取值范围都在注释里），也给程序读（`=` 后的数值），
  /// 且不含任何语言相关内容——换手机、换界面语言后导入结果都一致。
  String buildParamsTxt() {
    final d = link.device;
    final b = StringBuffer();
    b.writeln('# HowRide 车辆设置 / Vehicle parameters');
    b.writeln('# 格式 Format：${ParamCatalog.txtFormat}');
    b.writeln('# 协议 Protocol：BLE V1.5');
    b.writeln('# 导出时间 Exported：${DateTime.now().toIso8601String()}');
    b.writeln('# APP：$appVersion  |  语言 Lang：$lang');
    b.writeln('# 终端 Device：'
        '${d == null ? '--' : '${d.displayName}（${d.mac}）'}');
    b.writeln('# 参数项 Count：${ParamCatalog.all.length}');
    b.writeln('#');
    b.writeln('# 说明：每行「P编号=数值」，= 后为界面值（P04/P22 保留一位小数）；');
    b.writeln('#      行尾 # 之后是注释，导入时忽略；同一编号出现多次以最后一次为准。');
    b.writeln('#      导入后变更项会立即逐项下发到终端（一帧一项）。');
    b.writeln();
    b.write(ParamCatalog.encodeTxt(_params));
    return b.toString();
  }

  /// 保存配置为 TXT（系统「下载 / 文档」目录），返回落盘路径
  Future<String?> exportParams() async {
    final name = 'howride_params_${_stamp()}.txt';
    final path = await NativeBridge.exportText(name, buildParamsTxt());
    _log(
      path == null ? LogLevel.error : LogLevel.info,
      t('存储'),
      path == null
          ? t('车辆配置保存失败，请检查存储权限')
          : t('车辆配置已保存：{p}', <String, String>{'p': path}),
      source: LogSource.app,
    );
    return path;
  }

  /// 生成 TXT 并调起系统分享面板（微信 / 邮件 / 隔空投送等）
  Future<bool> shareParams() async {
    final name = 'howride_params_${_stamp()}.txt';
    final ok = await NativeBridge.shareFile(
      name,
      utf8.encode(buildParamsTxt()),
      mime: 'text/plain',
    );
    _log(
      ok ? LogLevel.info : LogLevel.warn,
      t('存储'),
      ok ? t('车辆配置已分享') : t('分享失败，请改用「保存 TXT」'),
      source: LogSource.app,
    );
    return ok;
  }

  /// 解析一段配置 TXT 并写入界面值（本函数不下发；界面导入后调用 [pushDirtyParams] 逐项下发）
  ///
  /// 按参数编号升序应用，保证 P21（电压类型）先于 P22（欠压值）落位，
  /// 否则 P22 的交叉校验会拿旧的 P21 去比对。
  ParamsImportResult importParamsTxt(String text) {
    final parsed = ParamCatalog.parseTxt(text);
    if (parsed.values.isEmpty) {
      return ParamsImportResult(
        applied: 0,
        errors: <String>[t('文件里没有可识别的参数行（示例：P01=0）')],
      );
    }

    final codes = parsed.values.keys.toList()
      ..sort((a, b) => (ParamCatalog.byCode(a)?.index ?? 0)
          .compareTo(ParamCatalog.byCode(b)?.index ?? 0));

    var applied = 0;
    final errors = <String>[];
    for (final code in codes) {
      final err = _applyParam(code, parsed.values[code]!);
      if (err == null) {
        applied++;
      } else {
        errors.add(err);
      }
    }
    notifyListeners();
    _log(
      applied > 0 ? LogLevel.info : LogLevel.error,
      t('设置'),
      applied > 0
          ? t('已导入车辆配置 {n} 项',
              <String, String>{'n': '$applied'})
          : t('车辆配置导入失败：没有可应用的参数'),
      source: LogSource.app,
    );
    return ParamsImportResult(
      applied: applied,
      matched: codes.length,
      unknownKeys: parsed.unknownCodes,
      errors: errors,
    );
  }

  /// 选 TXT → 读取 → 解析应用；用户取消选择时返回 null
  Future<ParamsImportResult?> importParamsFromFile() async {
    final pick = await NativeBridge.pickFile();
    if (pick.cancelled || pick.uri == null) return null;
    final bytes = await NativeBridge.readFileBytes(pick.uri!);
    if (bytes.isEmpty) {
      return ParamsImportResult(
        applied: 0,
        errors: <String>[t('文件为空或无法读取')],
      );
    }
    // 配置文件正常只有几 KB。选了升级包 / 视频这类大文件时直接拒绝，
    // 避免整份读进内存再去做 UTF-8 解码。
    if (bytes.length > _kParamsTxtMaxBytes) {
      return ParamsImportResult(
        applied: 0,
        errors: <String>[t('文件过大（超过 1 MB），不像是配置文件')],
      );
    }
    // allowMalformed：现场用记事本另存为 GBK 时不至于整份读不出，坏字节替换为占位
    final text = utf8.decode(bytes, allowMalformed: true);
    return importParamsTxt(text);
  }

  /* ============================== 故障诊断 ============================== */

  final List<FaultItem> _faults = <FaultItem>[];
  List<FaultItem> get faults => List<FaultItem>.unmodifiable(_faults);

  bool _faultLoaded = false;
  bool get faultLoaded => _faultLoaded;

  bool _faultReading = false;
  bool get faultReading => _faultReading;

  String _faultTime = '--';
  String get faultTime => _faultTime;

  Future<String?> readFaults() async {
    if (!link.handshaked) return '请先连接设备并完成握手';
    if (_faultReading) return null;
    _faultReading = true;
    notifyListeners();
    try {
      final raws = await link.requestFaults();
      _faults
        ..clear()
        ..addAll(raws.map((r) => FaultItem(
              category: r.category,
              code: r.code,
              def: FaultCatalog.byWire(r.category, r.code),
            )));
      _faultLoaded = true;
      _faultTime = _nowText();
      _log(
        LogLevel.info,
        '故障',
        raws.isEmpty ? '读取完成，无故障' : '读取完成，共 ${raws.length} 条',
        source: LogSource.app,
      );
      return null;
    } catch (e) {
      _log(LogLevel.error, '故障', '读取失败：$e', source: LogSource.app);
      return '读取失败：$e';
    } finally {
      _faultReading = false;
      notifyListeners();
    }
  }

  /// 清除故障码（界面负责二次确认）
  Future<String?> clearFaults() async {
    if (!link.handshaked) return '请先连接设备并完成握手';
    final ok = await link.clearFaults();
    if (!ok) return '清除指令下发失败';
    _faults.clear();
    _faultLoaded = true;
    _faultTime = _nowText();
    _log(LogLevel.info, '故障', '已下发清除故障码指令', source: LogSource.app);
    notifyListeners();
    return null;
  }

  /// 未登记故障码的排查建议
  List<FaultDef> suggestionsFor(FaultItem item) =>
      FaultCatalog.suggestionsFor(item.category);

  /* ============================== 软件升级 ============================== */

  OtaPackage? _pkg;
  OtaPackage? get pkg => _pkg;

  List<OtaCheck> _checks = const <OtaCheck>[];
  List<OtaCheck> get checks => _checks;

  bool _otaAgree = false;
  bool get otaAgree => _otaAgree;
  void toggleAgree() {
    _otaAgree = !_otaAgree;
    notifyListeners();
  }

  OtaProgress _progress = OtaProgress.idle;
  OtaProgress get progress => _progress;

  OtaResult? _otaResult;
  OtaResult? get otaResult => _otaResult;

  bool get otaRunning => ota.running;

  bool get otaReady =>
      link.handshaked &&
      _pkg != null &&
      _checks.isNotEmpty &&
      !_checks.any((c) => c.blocking) &&
      _otaAgree &&
      !ota.running;

  /// 升级前置条件不满足时的唯一一条提示（对齐 UI 说明 7.5 节）
  String get otaBlockReason {
    if (!link.handshaked) return '需先连接设备并完成握手。';
    if (_pkg == null) return '需先选择升级包。';
    final fail = _checks.where((c) => c.blocking).toList();
    if (fail.isNotEmpty) return '升级包校验未通过：${fail.first.name}。';
    if (!_otaAgree) return '请勾选「我已了解上述注意事项」。';
    return '';
  }

  Future<String?> pickPackage() async {
    try {
      final r = await NativeBridge.pickFile();
      if (r.cancelled) return null;
      if (r.uri == null) return '未获取到文件';
      final bytes = await NativeBridge.readFileBytes(r.uri!);
      if (bytes.isEmpty) return '文件为空或无法读取';
      final name = r.name ?? 'firmware.fot';
      _pkg = OtaPackage.fromBytes(name, bytes);
      _otaAgree = false;
      _otaResult = null;
      _progress = OtaProgress.idle;
      _refreshChecks();
      _log(
        LogLevel.info,
        '升级',
        '已选择升级包 $name（${_pkg!.sizeText}）CRC ${_pkg!.crc}',
        source: LogSource.app,
      );
      notifyListeners();
      return null;
    } catch (e) {
      return '选择文件失败：$e';
    }
  }

  void clearPackage() {
    _pkg = null;
    _checks = const <OtaCheck>[];
    _otaAgree = false;
    _otaResult = null;
    _progress = OtaProgress.idle;
    notifyListeners();
  }

  void _refreshChecks() {
    final p = _pkg;
    if (p == null) {
      _checks = const <OtaCheck>[];
      return;
    }
    _checks = p.checks(
      deviceModel: _deviceModel,
      currentVersion: link.version.isEmpty ? null : link.version,
    );
  }

  /// 终端型号：从广播名/设备名中提取型号片段；
  /// `IOT_4142CF5981FD` 这类纯十六进制设备 ID 不会被误判为型号
  String? get _deviceModel =>
      OtaPackage.deviceModelFromName(link.device?.displayName ?? '');

  Future<void> startOta() async {
    final p = _pkg;
    if (p == null || !otaReady) return;
    _otaResult = null;
    _progress = OtaProgress(
      stage: OtaStage.prepare,
      percent: 0,
      sentBytes: 0,
      totalBytes: p.size,
    );
    notifyListeners();
    final r = await ota.run(p, onProgress: (prog) {
      _progress = prog;
      notifyListeners();
    });
    _otaResult = r;
    if (r.ok) {
      // 升级后终端版本已变化，重新计算版本兼容性，避免同一包被重复升级
      _refreshChecks();
      _log(LogLevel.info, '升级', r.message, source: LogSource.app);
    } else {
      _log(LogLevel.error, '升级', r.message, source: LogSource.app);
    }
    notifyListeners();
  }

  void abortOta() {
    ota.abort();
    _log(LogLevel.warn, '升级', '用户请求中止升级', source: LogSource.app);
  }

  /* ============================== 日志 ============================== */

  final List<LogEntry> _logs = <LogEntry>[];
  List<LogEntry> get logs => List<LogEntry>.unmodifiable(_logs);

  static const int logLimit = 800;

  bool _logEnabled = true;
  bool get logEnabled => _logEnabled;
  set logEnabled(bool v) {
    _logEnabled = v;
    NativeBridge.prefsSet('logEnabled', v ? '1' : '0');
    notifyListeners();
  }

  bool _logPaused = false;
  bool get logPaused => _logPaused;
  set logPaused(bool v) {
    _logPaused = v;
    notifyListeners();
  }

  void _logFromLink(LogLevel level, String module, String message,
      {String source = LogSource.app}) {
    _log(level, module, message, source: source);
  }

  void _log(LogLevel level, String module, String message,
      {String source = LogSource.app, bool notify = true}) {
    if (!_logEnabled) return;
    if (_logs.length >= logLimit) _logs.removeLast();
    _logs.insert(
      0,
      LogEntry(
        at: DateTime.now(),
        level: level,
        source: source,
        module: module,
        message: message,
      ),
    );
    if (notify) notifyListeners();
  }

  /// 手动记录一条 APP 日志（界面上的操作提示同步进日志）
  void logAction(String module, String message,
      {LogLevel level = LogLevel.info}) {
    _log(level, module, message, source: LogSource.app);
  }

  void clearLogs() {
    _logs.clear();
    notifyListeners();
  }

  /// 过滤后的日志（按来源 / 级别 / 关键字）
  List<LogEntry> filteredLogs(
      {String source = '', String level = '', String keyword = ''}) {
    final kw = keyword.trim().toLowerCase();
    return _logs.where((l) {
      if (source.isNotEmpty && l.source != source) return false;
      if (level.isNotEmpty && l.level.tag != level) return false;
      if (kw.isNotEmpty &&
          !'${l.message}${l.module}'.toLowerCase().contains(kw)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// 生成可读的 TXT 日志（头部带设备与版本信息，便于直接邮件反馈）
  ///
  /// 与 CSV 不同，TXT 面向人工阅读：一行一条，字段用 `[ ]` 分列。
  String buildLogTxt(
      {String source = '', String level = '', String keyword = ''}) {
    final list = filteredLogs(source: source, level: level, keyword: keyword);
    final b = StringBuffer();
    b.writeln('# 蓝牙手机 APP 调试日志 / Bike BLE App debug log');
    b.writeln('# 协议 Protocol：BLE V1.5');
    b.writeln('# 导出时间 Exported：${DateTime.now().toIso8601String()}');
    b.writeln('# APP：$appVersion  |  语言 Lang：$lang');
    if (_platformText.isNotEmpty) b.writeln('# 平台 Platform：$_platformText');
    final d = link.device;
    if (d != null) {
      b.writeln('# 终端 Device：${d.displayName}（${d.mac}）');
      b.writeln(
          '# 固件 Firmware：${link.version.isEmpty ? '--' : link.version}'
          '  |  MTU ${link.mtu}  |  写通道 ${link.writeChar.toUpperCase()}');
      b.writeln('# 模式 Mode：${link.isDemo ? 'demo' : 'live'}');
    } else {
      b.writeln('# 终端 Device：--');
    }
    b.writeln('# 记录数 Count：${list.length} / ${_logs.length}');
    b.writeln();
    for (final l in list.reversed) {
      b.writeln('${l.at.toIso8601String()} [${l.level.tag}] '
          '[${l.source}/${l.module}] ${l.message}');
    }
    if (link.frames.isNotEmpty) {
      b.writeln();
      b.writeln('# 帧记录 Frames（最近 ${link.frames.length} 条）');
      for (final r in link.frames.reversed) {
        final f = r.frame;
        b.writeln('${r.at.toIso8601String()} '
            '${r.tx ? 'TX' : 'RX'} ${bikeCmdName(f.cmd, toMcu: f.toMcu)} '
            'SEQ=${f.seq} ${f.hex}');
      }
    }
    return b.toString();
  }

  /// CSV（协议帧导出，供表格软件分析）
  String buildFrameText() {
    final b = StringBuffer('时间,方向,命令,SEQ,数据,HEX\n');
    for (final r in link.frames) {
      final f = r.frame;
      b.writeln('"${r.at.toIso8601String()}","${r.tx ? 'APP→MCU' : 'MCU→APP'}",'
          '"${bikeCmdName(f.cmd, toMcu: f.toMcu)}","${f.seq}",'
          '"${BikeProto.hex(f.data)}","${f.hex}"');
    }
    return b.toString();
  }

  /// 终端日志（0x03）落盘队列：串行追加，保证按到达顺序逐行写入 mcudebug.ini
  Future<void> _mcuDebugWrite = Future<void>.value();

  void _appendMcuDebug(String text) {
    final body = text.trim();
    if (body.isEmpty) return;
    // 一条日志写一行；文本自带换行时按行规整为 \n，保证行号连续
    final data = '${body.replaceAll(RegExp(r'\r\n?'), '\n')}\n';
    _mcuDebugWrite = _mcuDebugWrite.then((_) async {
      try {
        await NativeBridge.appendPrivateFile(mcuDebugFile, data,
            maxLines: mcuDebugLimit);
      } catch (_) {
        // 写私有文件失败不影响主流程，运行日志仍会保留
      }
    });
  }

  /// 保存日志为 TXT 文件（系统「下载/文档」目录），同时导出 mcudebug.ini
  String? _mcuDebugExportPath;
  String? get mcuDebugExportPath => _mcuDebugExportPath;

  Future<String?> exportLogs() async {
    final stamp = _stamp();
    final name = 'bike_log_$stamp.txt';
    final path = await NativeBridge.exportText(name, buildLogTxt());
    if (path == null) {
      _mcuDebugExportPath = null;
      return null;
    }
    // 等队列落盘后再读，避免刚收到的日志漏导
    await _mcuDebugWrite;
    _mcuDebugExportPath = await _exportMcuDebug(stamp);
    _log(LogLevel.info, t('存储'), '${t('日志已导出：{p}', <String, String>{'p': path})}',
        source: LogSource.app);
    return path;
  }

  /// 把应用私有目录的 mcudebug.ini 导出到公共目录（无内容时不导出）
  ///
  /// 导出文件名带时间戳（`mcudebug_yyyyMMdd_HHmmss.ini`），与 bike_log 同一时刻戳。
  Future<String?> _exportMcuDebug(String stamp) async {
    final content = await NativeBridge.readPrivateFile(mcuDebugFile);
    if (content.isEmpty) return null;
    final path =
        await NativeBridge.exportText('mcudebug_$stamp.ini', content);
    if (path != null) {
      _log(
          LogLevel.info,
          t('存储'),
          t('mcudebug.ini 已导出：{p}', <String, String>{'p': path}),
          source: LogSource.app,
          notify: false);
    }
    return path;
  }

  /// 生成 TXT 并调用系统分享面板（微信 / 邮件 / 隔空投送等）
  Future<bool> shareLogs() async {
    final name = 'bike_log_${_stamp()}.txt';
    final ok = await NativeBridge.shareFile(
      name,
      utf8.encode(buildLogTxt()),
      mime: 'text/plain',
    );
    if (ok) {
      _log(LogLevel.info, t('存储'), t('日志已分享'), source: LogSource.app);
    }
    return ok;
  }

  Future<String?> exportFrames() async {
    final name = 'bike_frames_${_stamp()}.csv';
    final path = await NativeBridge.exportText(name, buildFrameText());
    if (path != null) {
      _log(LogLevel.info, t('存储'),
          t('协议数据已导出：{p}', <String, String>{'p': path}),
          source: LogSource.app);
    }
    return path;
  }

  /* ============================== 偏好与系统 ============================== */

  String _lang = 'zh-CN';
  String get lang => _lang;
  AppLang get currentLang => langOf(_lang);

  /// 切换语言：立即通知全树重建（所有页面文案同步切换），并持久化
  set lang(String v) {
    if (_lang == v) return;
    _lang = v;
    currentLangCode = v;
    NativeBridge.prefsSet('lang', v);
    _log(LogLevel.info, t('系统'),
        t('已切换为 {name}', <String, String>{'name': langOf(v).name}),
        source: LogSource.app, notify: false);
    notifyListeners();
  }

  String _platformText = '';
  String get platformText => _platformText;

  PermState _perms = PermState.unknown;
  PermState get perms => _perms;

  Future<void> init() async {
    _platformText = await NativeBridge.platformInfo();
    try {
      _perms = await platform.permStatus();
    } catch (_) {
      _perms = PermState.unknown;
    }
    final lang = await NativeBridge.prefsGet('lang');
    if (lang != null && lang.isNotEmpty) {
      _lang = lang;
      currentLangCode = lang;
    }
    final proto = await NativeBridge.prefsGet('protocol');
    if (proto != null && proto.isNotEmpty) _protocolMode = proto;
    final logSw = await NativeBridge.prefsGet('logEnabled');
    if (logSw != null) _logEnabled = logSw != '0';
    await _loadHistory();
    _log(LogLevel.info, '系统', 'APP $appVersion 启动，$_platformText',
        source: LogSource.app);
    notifyListeners();
    // 启动自动连接系统已配对设备（未授权/未配对时静默跳过）
    await autoConnectIfPossible();
  }

  Future<bool> requestPermissions() async {
    final ok = await NativeBridge.requestPermissions();
    _perms = await platform.permStatus();
    notifyListeners();
    return ok;
  }

  Future<void> openAppSettings() => NativeBridge.openAppSettings();
  Future<void> openBluetoothSettings() => NativeBridge.openBluetoothSettings();

  void setProtocol(String id) {
    _protocolMode = id;
    NativeBridge.prefsSet('protocol', id);
    notifyListeners();
  }

  /* ============================== 工具 ============================== */

  String _nowText() {
    final t = DateTime.now();
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  String _stamp() {
    final t = DateTime.now();
    return '${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  @override
  void dispose() {
    _scanTicker?.cancel();
    _scanTicker = null;
    link.dispose();
    super.dispose();
  }
}

/// 一次终端设置回填的统计（应用 / 跳过项数）
class _ParamApplyStats {
  int applied = 0;
  int skipped = 0;
}
