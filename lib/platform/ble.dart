/// BLE 平台工厂：原生平台走 MethodChannel，其余平台走空实现
library;

export 'ble_stub.dart' if (dart.library.io) 'ble_io.dart';
export 'ble_types.dart';
