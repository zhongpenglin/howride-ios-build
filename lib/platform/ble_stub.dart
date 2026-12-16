/// 非 IO 平台（Web / 桌面）的占位实现
library;

import 'ble_types.dart';

BlePlatform createBlePlatform() => UnsupportedBlePlatform();
