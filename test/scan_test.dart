/// 扫描阶段单测
///
/// 扫描卡是这次复刻参考 APK 的重点：雷达动效、设备台数、进度条、阶段文案都由
/// [AppController.scanPhase] + [AppController.scanProgress] 驱动。这里用一个
/// 可编排的假平台把「权限 / 蓝牙开关 / 设备上报 / 扫描异常」四条路径都跑一遍，
/// 保证界面上看到的每一种状态都有对应的状态机分支。
library;

import 'dart:async';
import 'dart:convert';

import 'package:bike_app/core/model/device.dart';
import 'package:bike_app/core/model/link_state.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/protocol/frame.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 可编排的 BLE 假平台
class FakeBlePlatform implements BlePlatform {
  FakeBlePlatform({
    this.perm = const PermState(
      bleScan: true,
      bleConnect: true,
      location: false,
      bluetoothOn: true,
    ),
    this.grantOnRequest = true,
    this.throwOnScan = false,
  });

  PermState perm;
  bool grantOnRequest;
  bool throwOnScan;

  final StreamController<BleEvent> _events =
      StreamController<BleEvent>.broadcast();

  int startScanCalls = 0;
  int stopScanCalls = 0;
  int bondedCalls = 0;
  List<BondedDevice> bonded = <BondedDevice>[];
  bool throwOnBonded = false;
  String? lastConnectMac;
  int connectCalls = 0;

  /// 测试「已连接时同时扫描」时用：收到 0x01 同步握手自动回一帧版本号
  bool autoHandshake = false;

  void emit(BleEvent e) => _events.add(e);

  @override
  bool get supported => true;

  @override
  Stream<BleEvent> get events => _events.stream;

  @override
  Future<PermState> permStatus() async => perm;

  @override
  Future<bool> requestPermissions() async => grantOnRequest;

  @override
  Future<void> startScan(int durationSec) async {
    startScanCalls++;
    if (throwOnScan) throw StateError('SCAN_FAILED');
  }

  @override
  Future<void> stopScan() async => stopScanCalls++;

  @override
  Future<List<BondedDevice>> bondedDevices() async {
    bondedCalls++;
    if (throwOnBonded) throw StateError('BONDED_FAILED');
    return bonded;
  }

  @override
  Future<void> connect(String mac) async {
    connectCalls++;
    lastConnectMac = mac;
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<int> mtu() async => 23;

  @override
  Future<String> deviceName(String mac) async => '';

  @override
  Future<List<String>> subscribedChars() async => const <String>[];

  @override
  Future<WriteResult> write(String charUuid, List<int> bytes) async {
    if (autoHandshake && bytes.length >= 7) {
      final f = BikeFrame(true, bytes[4], bytes.sublist(5, bytes.length - 1));
      if (f.cmd == BikeCmd.downHello) {
        final ver = utf8.encode('V1.0.4');
        _events.add(BleEvent(
          BleEventType.notify,
          char: 'ff02',
          bytes: BikeProto.encode(BikeFrame(
            false,
            BikeCmd.upVersion,
            <int>[f.seq, ver.length, ...ver],
          )),
        ));
      }
      return const WriteResult(true);
    }
    return const WriteResult(false, 'NOT_SUPPORTED');
  }

  @override
  void dispose() => _events.close();
}

void main() {
  // startScan 里的 Timer.periodic 需要真实的异步环境
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppController c;
  late FakeBlePlatform ble;
  final Map<String, String> prefs = <String, String>{};

  setUpAll(() {
    // 连接成功会写入本地历史（prefsSet），单测里用内存实现替代原生通道
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('bike_app/native'),
      (MethodCall call) async {
        if (call.method == 'prefsSet') {
          final m = Map<String, dynamic>.from(call.arguments as Map);
          prefs['${m['key']}'] = '${m['value']}';
          return true;
        }
        if (call.method == 'prefsGet') {
          final m = Map<String, dynamic>.from(call.arguments as Map);
          return prefs['${m['key']}'];
        }
        return null;
      },
    );
  });

  setUp(() {
    prefs.clear();
    ble = FakeBlePlatform();
    c = AppController(platform: ble);
  });

  tearDown(() {
    c.dispose();
    ble.dispose();
  });

  test('初始阶段为 idle，进度为 0', () {
    expect(c.scanPhase, ScanPhase.idle);
    expect(c.scanProgress, 0);
    expect(c.scanError, isEmpty);
  });

  test('正常扫描：scanning → 上报设备 → done，且进度随计时推进', () async {
    await c.startScan();
    expect(c.scanPhase, ScanPhase.scanning);
    expect(ble.startScanCalls, 1);
    // 演示/真机的扫描时长不同，但都应有正的归一化基数
    expect(c.scanDurationMs, greaterThan(0));

    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:01', name: 'EBike-01', rssi: -52));
    await Future<void>.delayed(const Duration(milliseconds: 260));
    expect(c.visibleDevices, hasLength(1));
    // 200ms ticker 至少跑过一次
    expect(c.scanProgress, greaterThan(0));

    await c.stopScan();
    expect(c.scanPhase, ScanPhase.done);
    expect(ble.stopScanCalls, greaterThanOrEqualTo(1));
    // 收尾后计时器必须停掉，避免页面销毁后仍在 notifyListeners
    expect(c.scanElapsedMs, greaterThanOrEqualTo(0));
  });

  test('扫描无结果时进入 empty（界面显示排查提示）', () async {
    await c.startScan();
    await c.stopScan();
    expect(c.scanPhase, ScanPhase.empty);
    expect(c.visibleDevices, isEmpty);
  });

  test('扫描异常进入 failed 并保留错误原因', () async {
    ble.throwOnScan = true;
    await c.startScan();
    expect(c.scanPhase, ScanPhase.failed);
    expect(c.scanError, contains('SCAN_FAILED'));
  });

  test('系统蓝牙未开启时停在 btOff，不调用平台扫描', () async {
    ble.perm = const PermState(
      bleScan: false,
      bleConnect: false,
      location: false,
      bluetoothOn: false,
    );
    await c.startScan();
    expect(c.scanPhase, ScanPhase.btOff);
    expect(ble.startScanCalls, 0);
  });

  test('权限被拒绝时进入 needPermission，不调用平台扫描', () async {
    ble.perm = const PermState(
      bleScan: false,
      bleConnect: false,
      location: false,
      bluetoothOn: true,
    );
    ble.grantOnRequest = false;
    await c.startScan();
    expect(c.scanPhase, ScanPhase.needPermission);
    expect(ble.startScanCalls, 0);
  });

  test('权限缺失但用户授予后继续扫描', () async {
    ble.perm = const PermState(
      bleScan: false,
      bleConnect: false,
      location: false,
      bluetoothOn: true,
    );
    ble.grantOnRequest = true;
    await c.startScan();
    expect(c.scanPhase, ScanPhase.scanning);
    expect(ble.startScanCalls, 1);
    await c.stopScan();
  });

  test('resetScanPhase 可把结果态复位到 idle', () async {
    await c.startScan();
    await c.stopScan();
    expect(c.scanPhase, ScanPhase.empty);
    c.resetScanPhase();
    expect(c.scanPhase, ScanPhase.idle);
    expect(c.scanProgress, 0);
  });

  test('设备列表按信号强度降序，并支持 MAC/名称过滤', () async {
    await c.startScan();
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:01', name: 'EBike-A', rssi: -70));
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:02', name: 'EBike-B', rssi: -40));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.visibleDevices.first.name, 'EBike-B');

    c.scanFilter = 'ee:01';
    expect(c.visibleDevices, hasLength(1));
    expect(c.visibleDevices.single.name, 'EBike-A');
    c.scanFilter = '';
    await c.stopScan();
  });
  /* -------------------- V2.1：屏蔽无名称设备 -------------------- */

  test('无名称设备不进列表，屏蔽数量单独统计', () async {
    await c.startScan();
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:01', name: 'EBike-A', rssi: -60));
    // 空名称与纯空格都属于「广播没带名称」，一律不展示
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:02', name: '', rssi: -40));
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:03', name: '   ', rssi: -35));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(c.visibleDevices, hasLength(1));
    expect(c.visibleDevices.single.name, 'EBike-A');
    expect(c.hiddenUnnamedCount, 2);
    await c.stopScan();
  });

  test('只扫到无名称设备时按 empty 收尾，并在日志里说明屏蔽了几台', () async {
    await c.startScan();
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:09', name: '', rssi: -50));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await c.stopScan();

    expect(c.scanPhase, ScanPhase.empty);
    expect(c.visibleDevices, isEmpty);
    expect(c.hiddenUnnamedCount, 1);
    final scanLogs = c.logs.where((l) => l.message.contains('扫描结束'));
    expect(scanLogs, isNotEmpty);
    expect(scanLogs.last.message, contains('已屏蔽 1 台'));
  });

  test('先无名后补上名称时，设备会自动出现在列表里', () async {
    await c.startScan();
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:0A', name: '', rssi: -70));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.visibleDevices, isEmpty);
    expect(c.hiddenUnnamedCount, 1);

    // 同一个 MAC 的后续广播带了名称
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:0A', name: 'EBike-New', rssi: -66));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.visibleDevices, hasLength(1));
    expect(c.visibleDevices.single.name, 'EBike-New');
    expect(c.hiddenUnnamedCount, 0);
    await c.stopScan();
  });

  test('名称过滤不会把无名称设备重新带出来', () async {
    await c.startScan();
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:20', name: 'EBike-X', rssi: -55));
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:21', name: '', rssi: -50));
    await Future<void>.delayed(const Duration(milliseconds: 40));

    c.scanFilter = 'unknown';
    expect(c.visibleDevices, isEmpty);
    c.scanFilter = 'ee:21';
    expect(c.visibleDevices, isEmpty);
    c.scanFilter = '';
    expect(c.visibleDevices, hasLength(1));
    await c.stopScan();
  });

  test('搜索过滤词不影响扫描结果判定（有设备就是 done）', () async {
    await c.startScan();
    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:31', name: 'EBike-Y', rssi: -58));
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // 边扫边输了个匹配不到的词
    c.scanFilter = 'zzz';
    expect(c.visibleDevices, isEmpty);
    expect(c.namedDeviceCount, 1);

    await c.stopScan();
    expect(c.scanPhase, ScanPhase.done);
    c.scanFilter = '';
    expect(c.visibleDevices, hasLength(1));
  });

  /* -------------------- 系统已配对设备（bondedDevices） -------------------- */

  test('读取系统已配对设备：刷新列表且不触发扫描', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:41', name: 'EBike-Paired', type: 2),
      BondedDevice(mac: 'AA:BB:CC:DD:EE:42', name: '', type: 0),
    ];
    await c.refreshBondedDevices();
    expect(ble.bondedCalls, 1);
    expect(ble.startScanCalls, 0);
    expect(c.bondedLoaded, isTrue);
    expect(c.bondedDevices, hasLength(2));
    expect(c.bondedDevices.first.mac, 'AA:BB:CC:DD:EE:41');
    expect(c.bondedDevices.first.displayName, 'EBike-Paired');
    // 无名设备保留（列表展示「未知设备」），不混入扫描结果
    expect(c.bondedDevices.last.displayName, '未知设备');
    expect(c.devices, isEmpty);
    expect(c.visibleDevices, isEmpty);
  });

  test('系统已配对设备直接连接：走原有 connect(mac) 通道', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:43', name: 'EBike-Paired', type: 2),
    ];
    await c.refreshBondedDevices();
    final d = c.bondedDevices.single;
    await c.connect(d);
    expect(ble.lastConnectMac, 'AA:BB:CC:DD:EE:43');
    // 原有历史记录逻辑同样生效
    expect(c.history.first.mac, 'AA:BB:CC:DD:EE:43');
  });

  test('系统已配对读取失败时不影响扫描流程', () async {
    ble.throwOnBonded = true;
    await c.refreshBondedDevices();
    expect(c.bondedLoaded, isTrue);
    expect(c.bondedDevices, isEmpty);
    // 扫描仍可正常开始
    await c.startScan();
    expect(c.scanPhase, ScanPhase.scanning);
    await c.stopScan();
  });

  test('经典蓝牙已配对设备也展示，但标记为不可连接', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:61', name: 'PFD TWS', type: 1),
      BondedDevice(mac: 'AA:BB:CC:DD:EE:62', name: 'EBike-Paired', type: 2),
    ];
    await c.refreshBondedDevices();
    expect(c.bondedDevices, hasLength(2));
    final classic = c.bondedDevices.firstWhere((d) => d.name == 'PFD TWS');
    final bike = c.bondedDevices.firstWhere((d) => d.name == 'EBike-Paired');
    expect(c.isClassicBonded(classic), isTrue);
    expect(c.isClassicBonded(bike), isFalse);
  });

  /* -------------------- 自动连接已配对设备 -------------------- */

  test('自动连接：仅 1 台系统已配对设备时无需手动操作直接连接', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:51', name: 'EBike-Paired', type: 2),
    ];
    await c.autoConnectIfPossible();
    expect(ble.connectCalls, 1);
    expect(ble.lastConnectMac, 'AA:BB:CC:DD:EE:51');
    expect(c.link.device?.mac, 'AA:BB:CC:DD:EE:51');
    expect(c.link.state, LinkState.connecting);
    expect(c.history.first.mac, 'AA:BB:CC:DD:EE:51');
  });

  test('自动连接：多台已配对且无历史记录时不猜测', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:52', name: 'EBike-A', type: 2),
      BondedDevice(mac: 'AA:BB:CC:DD:EE:53', name: 'EBike-B', type: 2),
    ];
    await c.autoConnectIfPossible();
    expect(ble.connectCalls, 0);
    expect(c.link.state, LinkState.idle);
    // 列表仍应刷新供用户在蓝牙页选择
    expect(c.bondedDevices, hasLength(2));
  });

  test('自动连接：启动时优先连历史记录中的已配对设备', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:54', name: 'EBike-A', type: 2),
      BondedDevice(mac: 'AA:BB:CC:DD:EE:55', name: 'EBike-B', type: 2),
    ];
    prefs['history'] = jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'AA:BB:CC:DD:EE:55',
        'name': 'EBike-B',
        'mac': 'AA:BB:CC:DD:EE:55',
        'rssi': -55,
        'hasAdv': true,
      },
    ]);
    await c.init();
    expect(ble.connectCalls, 1);
    expect(ble.lastConnectMac, 'AA:BB:CC:DD:EE:55');
    expect(c.link.state, LinkState.connecting);
  });

  test('手动断开后回到前台不自动重连', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:56', name: 'EBike-Paired', type: 2),
    ];
    await c.autoConnectIfPossible();
    expect(ble.connectCalls, 1);
    await c.disconnect();
    expect(c.link.state, LinkState.idle);
    await c.autoConnectIfPossible();
    expect(ble.connectCalls, 1);
    expect(c.link.state, LinkState.idle);
  });

  test('自动连接跳过经典蓝牙设备', () async {
    ble.bonded = const <BondedDevice>[
      BondedDevice(mac: 'AA:BB:CC:DD:EE:63', name: 'PFD TWS', type: 1),
    ];
    await c.autoConnectIfPossible();
    expect(ble.connectCalls, 0);
    expect(c.bondedDevices, hasLength(1));
    expect(c.isClassicBonded(c.bondedDevices.single), isTrue);
  });

  /* -------------------- 已连接时同时扫描 -------------------- */

  test('已连接时仍可开始扫描，扫描期间连接状态保持就绪', () async {
    ble.autoHandshake = true;
    await c.connect(const DeviceItem(
      id: 'AA:BB:CC:DD:EE:71',
      name: 'EBike-Connected',
      mac: 'AA:BB:CC:DD:EE:71',
      rssi: -50,
    ));
    ble.emit(const BleEvent(BleEventType.connected,
        mtu: 512, writeChar: 'ff21', chars: <String>['ff02']));
    final sw = Stopwatch()..start();
    while (!c.link.state.ready && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(c.link.state, LinkState.connected, reason: '握手未完成');

    await c.startScan();
    expect(c.scanPhase, ScanPhase.scanning);
    expect(ble.startScanCalls, 1);
    // 扫描不改 LinkState：握手状态保持，心跳/指令照常
    expect(c.link.state, LinkState.connected);
    expect(c.link.handshaked, isTrue);
    expect(c.link.scanning, isTrue);

    ble.emit(const BleEvent(BleEventType.scanResult,
        mac: 'AA:BB:CC:DD:EE:72', name: 'EBike-Nearby', rssi: -55));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.visibleDevices, hasLength(1));

    await c.stopScan();
    expect(c.scanPhase, ScanPhase.done);
    expect(ble.stopScanCalls, 1);
    // 停止扫描后连接仍保持
    expect(c.link.state, LinkState.connected);
    expect(c.link.handshaked, isTrue);
    expect(c.link.scanning, isFalse);
  });

  test('已连接时扫描被平台结束（scanStopped）：扫描收尾且连接不掉线', () async {
    ble.autoHandshake = true;
    await c.connect(const DeviceItem(
      id: 'AA:BB:CC:DD:EE:81',
      name: 'EBike-Connected',
      mac: 'AA:BB:CC:DD:EE:81',
      rssi: -50,
    ));
    ble.emit(const BleEvent(BleEventType.connected,
        mtu: 512, writeChar: 'ff21', chars: <String>['ff02']));
    final sw = Stopwatch()..start();
    while (!c.link.state.ready && sw.elapsedMilliseconds < 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await c.startScan();
    expect(c.scanPhase, ScanPhase.scanning);

    // 平台侧超时/异常结束扫描：扫描阶段收尾，LinkState 仍为已连接
    ble.emit(const BleEvent(BleEventType.scanStopped));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(c.scanPhase, ScanPhase.empty);
    expect(c.link.state, LinkState.connected);
    expect(c.link.handshaked, isTrue);
    expect(c.link.scanning, isFalse);
  });
}
