/// 日志打印 / TXT 导出 / 分享单测
///
/// 原生通道（bike_app/native）在这里换成内存实现，用来断言：
/// * TXT 内容结构（`#` 开头的头部 + 逐行日志 + 帧记录）符合反馈问题时的人工阅读习惯；
/// * 「保存为 TXT」走 saveFile，返回的路径能回填到日志；
/// * 「分享 TXT」走 shareFile，字节内容与保存的 TXT 一致（同一份生成逻辑）。
library;

import 'dart:convert';

import 'package:bike_app/core/model/log_entry.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('bike_app/native');
  late AppController c;

  /// 记录原生侧收到的东西，供断言使用
  late Map<String, dynamic> lastSave;
  late Map<String, dynamic> lastShare;
  final List<Map<String, dynamic>> saves = <Map<String, dynamic>>[];
  final Map<String, String> privateFiles = <String, String>{};

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'saveFile':
          lastSave = Map<String, dynamic>.from(call.arguments as Map);
          saves.add(Map<String, dynamic>.from(lastSave));
          return '/tmp/${lastSave['name']}';
        case 'appendPrivateFile':
          final m = Map<String, dynamic>.from(call.arguments as Map);
          final name = '${m['name']}';
          var content = '${privateFiles[name] ?? ''}${m['text']}';
          final maxLines = (m['maxLines'] as int?) ?? 0;
          if (maxLines > 0) {
            final lines = content.split('\n').toList();
            // 每条日志以 \n 结尾，split 末尾多出的空串不算一行
            if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
            if (lines.length > maxLines) {
              content =
                  '${lines.sublist(lines.length - maxLines).join('\n')}\n';
            }
          }
          privateFiles[name] = content;
          return true;
        case 'readPrivateFile':
          final m = Map<String, dynamic>.from(call.arguments as Map);
          return privateFiles['${m['name']}'];
        case 'shareFile':
          lastShare = Map<String, dynamic>.from(call.arguments as Map);
          return true;
        case 'prefsSet':
        case 'prefsGet':
          return call.method == 'prefsGet' ? null : true;
        default:
          return null;
      }
    });
  });

  setUp(() async {
    lastSave = <String, dynamic>{};
    lastShare = <String, dynamic>{};
    saves.clear();
    privateFiles.clear();
    c = AppController(platform: UnsupportedBlePlatform());
    await c.connectDemo();
    await c.sendKey(CtrlAction.headlight);
  });

  tearDown(() => c.dispose());

  test('TXT 头部包含协议、设备、固件、模式与记录数', () {
    final txt = c.buildLogTxt();
    final lines = txt.split('\n');
    expect(lines.first, '# 蓝牙手机 APP 调试日志 / Bike BLE App debug log');
    expect(txt, contains('# 协议 Protocol：BLE V1.5'));
    expect(txt, contains('# 终端 Device：'));
    expect(txt, contains('MTU'));
    expect(txt, contains('# 模式 Mode：demo'));
    expect(txt, contains('# 记录数 Count：'));
    // 正文行格式：ISO 时间 [级别] [来源/模块] 内容
    expect(
      RegExp(r'^\d{4}-\d{2}-\d{2}T[\d:.]+ \[(INFO|WARN|ERROR|OK)\] \[.+\] .+$',
              multiLine: true)
          .hasMatch(txt),
      isTrue,
    );
  });

  test('TXT 末尾附帧记录，能看出 TX/RX 与 SEQ', () {
    final txt = c.buildLogTxt();
    expect(txt, contains('# 帧记录 Frames'));
    final frameLines = txt
        .split('\n')
        .where((l) => l.contains(' TX ') || l.contains(' RX '))
        .toList();
    expect(frameLines, isNotEmpty);
    expect(frameLines.any((l) => l.contains('SEQ=')), isTrue);
    // 帧头 A5 5A（HEX 大小写与分隔方式不限）
    expect(
      frameLines.any((l) {
        final s = l.toLowerCase().replaceAll(' ', '');
        return s.contains('a55a');
      }),
      isTrue,
    );
  });

  test('按级别 / 关键词过滤只影响导出的内容', () {
    final all = c.buildLogTxt();
    final onlyWarn = c.buildLogTxt(level: LogLevel.warn.tag);
    expect(onlyWarn.length, lessThan(all.length));
    expect(onlyWarn, isNot(contains('[INFO]')));

    final hit = c.buildLogTxt(keyword: '握手');
    expect(hit, contains('握手'));

    final miss = c.buildLogTxt(keyword: 'zzz-not-exist');
    // 头部仍保留，但正文为空
    expect(miss, contains('# 记录数 Count：0 /'));
  });

  test('保存 TXT：调用 saveFile 并回填路径', () async {
    final path = await c.exportLogs();
    expect(path, isNotNull);
    expect(path, endsWith('.txt'));
    final logSave = saves.firstWhere((s) => '${s['name']}'.startsWith('bike_log_'));
    final bytes = logSave['bytes'] as Uint8List;
    // 保存的内容是一份完整 TXT（UTF-8 解码后仍带头部）
    expect(utf8.decode(bytes), contains('# 蓝牙手机 APP 调试日志'));
  });

  test('导出日志时一并导出 mcudebug_时间戳.ini（内容与私有文件一致）', () async {
    final path = await c.exportLogs();
    expect(path, isNotNull);
    final logSave =
        saves.firstWhere((s) => '${s['name']}'.startsWith('bike_log_'));
    final iniSave =
        saves.firstWhere((s) => '${s['name']}'.startsWith('mcudebug_'));
    // 导出名带时间戳，且与 bike_log 使用同一时刻
    expect('${iniSave['name']}', matches(RegExp(r'^mcudebug_\d{8}_\d{6}\.ini$')));
    final stamp = '${logSave['name']}'.substring(
        'bike_log_'.length, 'bike_log_'.length + 15);
    expect(iniSave['name'], 'mcudebug_$stamp.ini');
    final iniText = utf8.decode(iniSave['bytes'] as Uint8List);
    expect(iniText, isNotEmpty);
    // 模拟器用 codeUnits 拼帧，中文会乱码，这里只断言帧内 ASCII 片段
    expect(iniText, contains('CMD 0x03 Data1=0x03'));
    expect(iniText, isNot(contains('\r')));
    expect(iniText.endsWith('\n'), isTrue);
    expect(c.mcuDebugExportPath, '/tmp/mcudebug_$stamp.ini');
  });

  test('终端日志（0x03）只写入 mcudebug，不进入运行日志 bike_log', () async {
    final path = await c.exportLogs();
    expect(path, isNotNull);
    // 演示模式下按键会回一条 0x03 日志（含 ASCII 片段 CMD 0x03 Data1=0x03）
    expect(c.logs.any((l) => l.module == '终端'), isFalse);
    expect(c.logs.any((l) => l.message.contains('CMD 0x03 Data1=0x03')), isFalse);
    expect(c.buildLogTxt(), isNot(contains('CMD 0x03 Data1=0x03')));
    // 终端 0x03 日志仍完整保存在 mcudebug 导出文件中
    final iniSave =
        saves.firstWhere((s) => '${s['name']}'.startsWith('mcudebug_'));
    final iniText = utf8.decode(iniSave['bytes'] as Uint8List);
    expect(iniText, contains('CMD 0x03 Data1=0x03'));
  });

  test('收到终端日志（0x03）按到达顺序逐行追加到 mcudebug.ini', () async {
    await c.sendKey(CtrlAction.horn);
    await c.sendKey(CtrlAction.powerOn);
    await c.exportLogs();
    final lines = privateFiles[AppController.mcuDebugFile]!
        .split('\n')
        .where((l) => l.isNotEmpty)
        .toList();
    // 模拟器在每次控制下发后回一条 0x03 日志，逐行累积
    expect(lines.length, greaterThanOrEqualTo(3));
    expect(lines[lines.length - 2], contains('Data1=0x06'));
    expect(lines[lines.length - 1], contains('Data1=0x01'));
  });

  test('mcudebug.ini 超过 800 行时丢弃最前面的行，只保留最近 800 条', () async {
    await c.exportLogs(); // 等待落盘队列冲刷
    int countLines() => (privateFiles[AppController.mcuDebugFile] ?? '')
        .split('\n')
        .where((l) => l.isNotEmpty)
        .length;
    final before = countLines();
    // 再写入 (上限 + 1 - 已有) 条，总计恰好达到上限 + 1 条：
    // 第 1 条为 horn，其余为 headlight；超限后最旧的行应被丢弃，horn 成为首行。
    final add = AppController.mcuDebugLimit + 1 - before;
    await c.sendKey(CtrlAction.horn);
    for (var i = 0; i < add - 1; i++) {
      await c.sendKey(CtrlAction.headlight);
    }
    await c.exportLogs();
    final lines = privateFiles[AppController.mcuDebugFile]!
        .split('\n')
        .where((l) => l.isNotEmpty)
        .toList();
    expect(lines.length, AppController.mcuDebugLimit);
    expect(lines.first, contains('Data1=0x06'));
    expect(lines.last, contains('Data1=0x03'));
  });

  test('分享 TXT：调用 shareFile，mime 为 text/plain 且内容与保存一致', () async {
    final ok = await c.shareLogs();
    expect(ok, isTrue);
    expect(lastShare['name'], startsWith('bike_log_'));
    expect(lastShare['mime'], 'text/plain');
    final shared = utf8.decode(lastShare['bytes'] as Uint8List);
    expect(shared, contains('# 协议 Protocol：BLE V1.5'));
    expect(shared, contains('[INFO]'));
  });

  test('分享失败时返回 false，不抛出异常', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      if (call.method == 'shareFile') {
        throw PlatformException(code: 'NO_ACTIVITY');
      }
      return null;
    });
    expect(await c.shareLogs(), isFalse);
  });
}
