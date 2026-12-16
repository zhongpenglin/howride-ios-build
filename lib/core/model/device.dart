/// 扫描到的设备与历史设备
library;

/// 广播中没有携带名称时的占位（原生层同样使用该文案）
const String kUnknownDeviceName = '未知设备';

class DeviceItem {
  /// Android 为 MAC；iOS 为 CBPeripheral.identifier（同机稳定）
  final String id;
  final String name;
  final String mac;
  final int rssi;
  final bool hasAdv;

  /// 广播中的厂商数据（0x0A0B）解析结果，可能为空
  final int? model;
  final int? state;
  final int? battery;

  const DeviceItem({
    required this.id,
    required this.name,
    required this.mac,
    required this.rssi,
    this.hasAdv = false,
    this.model,
    this.state,
    this.battery,
  });

  String get shortMac =>
      mac.length > 11 ? '…${mac.substring(mac.length - 8)}' : mac;

  String get displayName => name.trim().isEmpty ? kUnknownDeviceName : name;

  /// 广播里是否带了**有效名称**
  ///
  /// V2.1 起扫描列表只展示有名称的设备：现场周边常有大量无名 BLE 外设
  /// （手环、灯泡、共享设备），混在列表里会让人找不到自己的终端。
  /// 无名称的设备仍会被收进 [AppController.devices]（后续广播补上名称时可自动升级
  /// 为可见项），只是不在列表里显示。
  bool get hasName {
    final n = name.trim();
    return n.isNotEmpty && n != kUnknownDeviceName;
  }

  /// 信号强度分档，用于列表着色
  String get rssiLabel {
    if (rssi >= -55) return '强';
    if (rssi >= -70) return '中';
    if (rssi >= -85) return '弱';
    return '很弱';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'mac': mac,
        'rssi': rssi,
        'hasAdv': hasAdv,
      };

  static DeviceItem? fromJson(Map<String, dynamic> m) {
    final mac = '${m['mac'] ?? ''}';
    if (mac.isEmpty) return null;
    return DeviceItem(
      id: '${m['id'] ?? mac}',
      name: '${m['name'] ?? ''}',
      mac: mac,
      rssi: (m['rssi'] as num?)?.toInt() ?? -99,
      hasAdv: m['hasAdv'] == true,
    );
  }
}

/// 合并同一设备的两次扫描结果
///
/// 广播包不一定每次都带名称，后到的一条若拿不到名称，用占位文案覆盖已知名称
/// 会让列表越扫越差，这里保留先前解析到的名称。
DeviceItem mergeScanResult(DeviceItem prev, DeviceItem next) {
  final n = next.name.trim();
  final lostName = n.isEmpty || n == kUnknownDeviceName;
  final keepName = lostName &&
      prev.name.trim().isNotEmpty &&
      prev.name != kUnknownDeviceName;
  if (!keepName) return next;
  return DeviceItem(
    id: next.id,
    name: prev.name,
    mac: next.mac,
    rssi: next.rssi,
    hasAdv: next.hasAdv,
    model: next.model ?? prev.model,
    state: next.state,
    battery: next.battery,
  );
}
