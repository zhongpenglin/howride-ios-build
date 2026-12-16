/// 入口：初始化绑定、系统栏样式与本地偏好，再启动应用
library;

// Flutter 3.47+ 把 package:flutter/material.dart 标记为弃用（建议迁移到
// package:material_ui）。本工程需兼容 Flutter 3.6 及以上全部版本，暂不迁移。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/model/log_entry.dart';
import 'core/service/app_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 浅色主题下状态栏用深色图标，避免白底白字
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.white,
    systemNavigationBarIconBrightness: Brightness.dark,
  ));

  final controller = AppController();

  // 偏好读取失败不应阻塞启动：失败时用默认值继续，日志里留痕
  try {
    await controller.init();
  } catch (e) {
    controller.logAction('系统', '初始化失败，使用默认配置：$e', level: LogLevel.warn);
  }

  runApp(BikeApp(controller: controller));
}
