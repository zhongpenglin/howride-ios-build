/// BLE 平台抽象：事件模型与接口
///
/// Android / iOS 均通过原生通道实现（见 ble_io.dart），Web 与桌面端走空实现，
/// App 自动切换到演示模式，保证同一套 Dart 代码在各平台都能编译运行。
library;

enum BleEventType {
  scanResult,
  scanStopped,
  bluetoothOff,
  connected,
  connectTimeout,
  connectError,
  disconnected,
  notify,
  writeError,

  /// 单个通知特征的 CCCD 订阅结果（ok=false 表示收不到通知）
  subscribed,

  /// 连接建立后读到的真实 RSSI
  rssi,

  /// 系统蓝牙配对状态变化（Android：配对完成/失败/被忘记）
  bondChanged,

  /// 原生层诊断事件（系统蓝牙/ACL/GATT 回调），仅用于写入 App 日志
  sysEvent,
}

class BleEvent {
  final BleEventType type;
  final String? mac;
  final String? name;
  final int? rssi;
  final int? model;
  final int? state;
  final int? battery;
  final bool? hasAdv;
  final int? mtu;

  /// 通知来源特征（短 UUID，小写）
  final String? char;
  final List<int>? bytes;
  final String? reason;

  /// 已订阅成功的通知通道（connected / subscribed 事件携带）
  final List<String>? chars;

  /// subscribed 事件：本次订阅是否成功
  final bool? ok;

  /// connected 事件：本次实际使用的下行写通道（如 ff21）
  final String? writeChar;

  /// connected 事件：写通道是否为回退结果（不是首选 ff21）
  final bool? writeFallback;

  const BleEvent(
    this.type, {
    this.mac,
    this.name,
    this.rssi,
    this.model,
    this.state,
    this.battery,
    this.hasAdv,
    this.mtu,
    this.char,
    this.bytes,
    this.reason,
    this.chars,
    this.ok,
    this.writeChar,
    this.writeFallback,
  });
}

/// 系统蓝牙设置里已配对的设备（Android bondedDevices）
class BondedDevice {
  final String mac;
  final String name;

  /// 0 未知 / 1 经典蓝牙 / 2 BLE / 3 双模（Android BluetoothDevice.type）
  final int type;

  const BondedDevice({required this.mac, required this.name, this.type = 0});

  /// Android BluetoothDevice.type 取值
  static const int typeUnknown = 0;
  static const int typeClassic = 1;
  static const int typeBle = 2;
  static const int typeDual = 3;

  /// 纯经典蓝牙（耳机/音箱等），无法走 BLE GATT 连接
  bool get isClassic => type == typeClassic;
}

class PermState {
  final bool bleScan;
  final bool bleConnect;
  final bool location;
  final bool bluetoothOn;

  const PermState({
    required this.bleScan,
    required this.bleConnect,
    required this.location,
    required this.bluetoothOn,
  });

  static const PermState unknown = PermState(
    bleScan: false,
    bleConnect: false,
    location: false,
    bluetoothOn: false,
  );

  bool get granted => bleScan && bleConnect;

  String get text {
    if (!bluetoothOn) return '蓝牙未开启';
    if (!granted) return '蓝牙权限未授予';
    return '权限正常';
  }
}

class WriteResult {
  final bool ok;
  final String? reason;

  const WriteResult(this.ok, [this.reason]);

  String get text {
    if (ok) return '写入成功';
    switch (reason) {
      case 'NOT_CONNECTED':
        return '未连接设备';
      case 'CHAR_MISSING':
        return '写特征不存在';
      case 'BAD_HEX':
        return '数据格式错误';
      case 'TOO_LONG':
        return '数据超过 MTU 限制';
      default:
        return reason ?? '写入失败';
    }
  }
}

abstract class BlePlatform {
  /// 平台是否支持 BLE
  bool get supported;

  Future<PermState> permStatus();
  Future<bool> requestPermissions();

  Future<void> startScan(int durationSec);
  Future<void> stopScan();

  /// 读取系统蓝牙中已配对的设备列表（Android；其他平台返回空列表）
  Future<List<BondedDevice>> bondedDevices();

  Future<void> connect(String mac);
  Future<void> disconnect();

  /// 实际可用 MTU（不含 3 字节 ATT 头）
  Future<int> mtu();

  /// 读取系统侧已知的设备名
  Future<String> deviceName(String mac);

  /// 当前已订阅成功的通知通道
  Future<List<String>> subscribedChars();

  Future<WriteResult> write(String charUuid, List<int> bytes);

  Stream<BleEvent> get events;

  void dispose();
}

/// 不支持 BLE 的平台（Web / 桌面）
class UnsupportedBlePlatform implements BlePlatform {
  @override
  bool get supported => false;

  @override
  Stream<BleEvent> get events => const Stream<BleEvent>.empty();

  @override
  Future<PermState> permStatus() async => PermState.unknown;

  @override
  Future<bool> requestPermissions() async => false;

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
  Future<int> mtu() async => 23;

  @override
  Future<String> deviceName(String mac) async => '';

  @override
  Future<List<String>> subscribedChars() async => const <String>[];

  @override
  Future<WriteResult> write(String charUuid, List<int> bytes) async =>
      const WriteResult(false, 'NOT_SUPPORTED');

  @override
  void dispose() {}
}
