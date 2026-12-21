/// 原生能力桥：权限 / 文件选择与保存 / 分享 / 系统设置 / 屏幕常亮 / 偏好存储
///
/// Android 与 iOS 共用同一套通道协议（bike_app/native），方法名一一对应，
/// 具体实现见 android/.../MainActivity.kt 与 ios/Runner/AppDelegate.swift。
library;

import 'dart:convert';

import 'package:flutter/services.dart';

const MethodChannel _ch = MethodChannel('bike_app/native');

class FilePickResult {
  final bool cancelled;
  final String? uri;
  final String? name;
  final int size;

  const FilePickResult({
    required this.cancelled,
    this.uri,
    this.name,
    this.size = 0,
  });
}

class NativeBridge {
  NativeBridge._();

  static Future<bool> requestPermissions() async {
    final ok = await _ch.invokeMethod<bool>('requestPermissions');
    return ok ?? false;
  }

  static Future<FilePickResult> pickFile() async {
    final r = await _ch.invokeMapMethod<String, dynamic>('pickFile');
    if (r == null) return const FilePickResult(cancelled: true);
    return FilePickResult(
      cancelled: r['cancelled'] == true,
      uri: r['uri'] as String?,
      name: r['name'] as String?,
      size: (r['size'] as num?)?.toInt() ?? 0,
    );
  }

  /// 读取用户选择文件的原始字节（升级包）
  static Future<Uint8List> readFileBytes(String uri) async {
    final b = await _ch.invokeMethod<Uint8List>('readFileBytes', {'uri': uri});
    return b ?? Uint8List(0);
  }

  static Future<String?> saveFile(String name, List<int> bytes) async {
    try {
      return await _ch.invokeMethod<String>('saveFile', {
        'name': name,
        'bytes': Uint8List.fromList(bytes),
      });
    } on PlatformException {
      return null;
    }
  }

  static Future<void> shareText(String text) async {
    await _ch.invokeMethod('shareText', {'text': text});
  }

  /// 把字节写成临时文件并调起系统分享面板（分享 TXT / CSV）
  ///
  /// Android 侧用自建 ContentProvider 提供 `content://` 授权访问，
  /// iOS 侧把文件写入临时目录后用 UIActivityViewController 分享。
  /// 返回是否成功唤起面板。
  static Future<bool> shareFile(String name, List<int> bytes,
      {String mime = 'text/plain'}) async {
    try {
      final ok = await _ch.invokeMethod<bool>('shareFile', {
        'name': name,
        'bytes': Uint8List.fromList(bytes),
        'mime': mime,
      });
      return ok ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> openAppSettings() async {
    await _ch.invokeMethod('openAppSettings');
  }

  static Future<void> openBluetoothSettings() async {
    await _ch.invokeMethod('openBluetoothSettings');
  }

  static Future<void> keepScreenOn(bool on) async {
    await _ch.invokeMethod('keepScreenOn', {'on': on});
  }

  static Future<String> platformInfo() async {
    try {
      final s = await _ch.invokeMethod<String>('platformInfo');
      return s ?? '';
    } on PlatformException {
      return '';
    }
  }

  /// 读偏好（无值返回 null）
  static Future<String?> prefsGet(String key) async {
    try {
      return await _ch.invokeMethod<String>('prefsGet', {'key': key});
    } on PlatformException {
      return null;
    }
  }

  static Future<void> prefsSet(String key, String value) async {
    try {
      await _ch.invokeMethod('prefsSet', {'key': key, 'value': value});
    } on PlatformException {
      // 偏好写入失败不影响主流程
    }
  }

  /// 追加写入应用私有目录文件（不存在时新建），返回是否成功
  ///
  /// 用于持续记录终端下发的调试日志（mcudebug.ini），不依赖公共存储权限。
  /// [maxLines] > 0 时限制文件总行数：超过后丢弃最前面的行，只保留最近 [maxLines] 行。
  static Future<bool> appendPrivateFile(String name, String text,
      {int maxLines = 0}) async {
    try {
      final ok = await _ch.invokeMethod<bool>('appendPrivateFile', {
        'name': name,
        'text': text,
        'maxLines': maxLines,
      });
      return ok ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 读取应用私有目录文件全文；不存在或读取失败返回空串
  static Future<String> readPrivateFile(String name) async {
    try {
      return await _ch.invokeMethod<String>('readPrivateFile', {'name': name}) ??
          '';
    } on PlatformException {
      return '';
    } on MissingPluginException {
      return '';
    }
  }

  /// 导出文本文件（CSV / JSON），返回保存路径
  static Future<String?> exportText(String name, String content) =>
      saveFile(name, utf8.encode(content));
}
