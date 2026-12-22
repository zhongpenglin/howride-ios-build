/// 车辆配置 TXT 导入 / 导出 / 分享单测（V2.1）
///
/// 覆盖三件事：
/// 1) 生成的 TXT 既人可读（分组 + 名称 + 单位 + 范围）又机可解析（`Pxx=值`）；
/// 2) 导入能把参数完整恢复；importParamsTxt 只改界面值，由 pushDirtyParams 逐项下发；
/// 3) 保存 / 分享分别走 saveFile / shareFile，内容同源。
///
/// 原生通道（bike_app/native）在这里换成内存实现。
library;

import 'dart:convert';

import 'package:bike_app/core/model/param_def.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('bike_app/native');
  late AppController c;
  late Map<String, dynamic> lastSave;
  late Map<String, dynamic> lastShare;

  /// pickFile 返回的字节；为 null 时模拟「用户取消」
  Uint8List? pickBytes;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'saveFile':
          lastSave = Map<String, dynamic>.from(call.arguments as Map);
          return '/tmp/${lastSave['name']}';
        case 'shareFile':
          lastShare = Map<String, dynamic>.from(call.arguments as Map);
          return true;
        case 'pickFile':
          if (pickBytes == null) return <String, dynamic>{'cancelled': true};
          return <String, dynamic>{
            'cancelled': false,
            'uri': 'content://test/params.txt',
            'name': 'params.txt',
            'size': pickBytes!.length,
          };
        case 'readFileBytes':
          return pickBytes ?? Uint8List(0);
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
    pickBytes = null;
    c = AppController(platform: UnsupportedBlePlatform());
    await c.connectDemo();
  });

  tearDown(() => c.dispose());

  /* ------------------------------ 导出格式 ------------------------------ */

  test('TXT 头部写明格式、协议、终端与参数项数', () {
    final txt = c.buildParamsTxt();
    expect(txt.split('\n').first, startsWith('# HowRide 车辆设置'));
    expect(txt, contains('# 格式 Format：${ParamCatalog.txtFormat}'));
    expect(txt, contains('# 协议 Protocol：BLE V1.5'));
    expect(txt, contains('# APP：${AppController.appVersion}'));
    expect(txt, contains('# 参数项 Count：18'));
    // 演示连接下应带上终端标识
    expect(txt, contains('# 终端 Device：'));
  });

  test('每一项都占一行，且 `=` 后可被解析', () {
    final txt = c.buildParamsTxt();
    final lines = txt
        .split('\n')
        .where((l) => RegExp(r'^P\d{2}=').hasMatch(l))
        .toList();
    expect(lines, hasLength(18));
    // 行内带名称与单位的注释，方便人工核对
    expect(lines.first, contains('单位设置'));
    expect(lines.first, contains('公制'));
  });

  test('分组标题随参数组出现，可读性不依赖语言', () {
    final txt = c.buildParamsTxt();
    expect(txt, contains('# ---- 单位与显示 ----'));
    expect(txt, contains('# ---- 电压与协议 ----'));
  });

  /* ------------------------------ 导入恢复 ------------------------------ */

  test('往返：导出 → 重置 → 导入，18 项全部恢复', () {
    c.setParamValue('P04', 27.5); // 保留一位小数
    c.setParamValue('P05', 32);
    c.setParamValue('P22', 42.5);
    c.setParamValue('P01', 1); // 英制
    final dumped = c.buildParamsTxt();

    c.resetParams();
    expect(c.valueOf('P04'), 26);
    expect(c.hasDirty, isFalse);

    final r = c.importParamsTxt(dumped);
    expect(r.applied, 18);
    expect(r.errors, isEmpty);
    expect(c.valueOf('P04'), 27.5);
    expect(c.valueOf('P05'), 32);
    expect(c.valueOf('P22'), 42.5);
    expect(c.valueOf('P01'), 1);
  });

  test('导入只改界面值：标脏但不下发任何帧', () async {
    final txt = c
        .buildParamsTxt()
        .replaceFirst('P05=25', 'P05=35'); // 只改限速
    final before = c.link.frames.length;

    final r = c.importParamsTxt(txt);
    expect(r.applied, 18);
    expect(c.valueOf('P05'), 35);
    expect(c.dirtyCodes, contains('P05'));
    // importParamsTxt 本身不向终端写任何帧（下发由界面调用 pushDirtyParams 完成）
    expect(c.link.frames.length, before);
  });

  test('pushDirtyParams：导入的变更项按 P 码升序逐项下发', () async {
    c.importParamsTxt('P05=35\nP02=2\n');
    expect(c.dirtyCodes, containsAll(<String>['P05', 'P02']));
    expect(
      c.link.frames.where((r) => r.tx && r.frame.cmd == BikeCmd.downParams),
      isEmpty,
    );

    final err = await c.pushDirtyParams();
    expect(err, isNull);
    expect(c.hasDirty, isFalse);
    expect(c.savingParams, isFalse);

    // frames 为时间倒序（最新在前），反转后按发送顺序：P02 先于 P05
    final tx = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .map((r) => r.frame)
        .toList()
        .reversed
        .toList();
    expect(tx.map((f) => f.body).toList(), <List<int>>[
      <int>[2, 2],
      <int>[5, 35],
    ]);
    for (final f in tx) {
      expect(f.hasSeq, isTrue);
      expect(f.len, 6);
    }
  });

  test('与当前已保存值相同的导入不会产生脏项', () {
    final r = c.importParamsTxt(c.buildParamsTxt());
    expect(r.applied, 18);
    expect(c.hasDirty, isFalse);
  });

  test('越界值被拒绝并给出原因，其余项照常应用', () {
    // P02 背光亮度上限 4，这里给 9
    final r = c.importParamsTxt('P02=9\nP05=30\n');
    expect(r.applied, 1);
    expect(c.valueOf('P05'), 30);
    expect(c.valueOf('P02'), 4); // 保持原值
    expect(r.errors, hasLength(1));
    expect(r.errors.first, contains('P02'));
    expect(r.skipped, 1);
  });

  test('P22 交叉校验：超出 P21−12 ~ P21 时被拒', () {
    // 默认 P21=48 → P22 必须落在 36 ~ 48
    final r = c.importParamsTxt('P22=20\n');
    expect(r.applied, 0);
    expect(r.errors.first, contains('P22'));
    expect(c.valueOf('P22'), 40);
  });

  test('P21 先于 P22 应用，换电压类型后 P22 仍能通过校验', () {
    // 48V → 36V：P22=30 只在新电压下合法
    final r = c.importParamsTxt('P22=30\nP21=36\n');
    expect(r.errors, isEmpty);
    expect(c.valueOf('P21'), 36);
    expect(c.valueOf('P22'), 30);
  });

  test('未知编号记入 unknownKeys，不影响已知项', () {
    final r = c.importParamsTxt('P99=1\nP01=1\n');
    expect(r.applied, 1);
    expect(r.unknownKeys, contains('P99'));
    expect(c.valueOf('P01'), 1);
  });

  test('容错：BOM / CRLF / P1 简写 / 行尾注释 / 无关文字', () {
    const txt = '\uFEFF# 手写配置\r\n'
        '这是说明文字，应被跳过\r\n'
        'P1 = 1   # 单位：英制\r\n'
        'P03=12\n'
        'P05=abc\n' // 值非法，整行忽略
        'P06=1\r\n';
    final r = c.importParamsTxt(txt);
    expect(c.valueOf('P01'), 1);
    expect(c.valueOf('P03'), 12);
    expect(c.valueOf('P05'), 25); // 未被破坏
    expect(c.valueOf('P06'), 1);
    expect(r.applied, 3);
  });

  test('同一编号出现多次时以最后一次为准', () {
    c.importParamsTxt('P05=20\nP05=33\n');
    expect(c.valueOf('P05'), 33);
  });

  test('空文件或没有参数行时给出明确错误', () {
    final r = c.importParamsTxt('# 只有注释\n\n');
    expect(r.applied, 0);
    expect(r.ok, isFalse);
    expect(r.errors, isNotEmpty);
  });

  /* ------------------------------ 落盘与分享 ------------------------------ */

  test('保存 TXT：调用 saveFile，文件名前缀 howride_params_', () async {
    final path = await c.exportParams();
    expect(path, isNotNull);
    expect(path, endsWith('.txt'));
    expect(lastSave['name'], startsWith('howride_params_'));
    final text = utf8.decode(lastSave['bytes'] as Uint8List);
    expect(text, contains('# 格式 Format：'));
    expect(text, contains('P01='));
  });

  test('分享 TXT：走 shareFile，mime 为 text/plain 且内容与保存一致', () async {
    final ok = await c.shareParams();
    expect(ok, isTrue);
    expect(lastShare['name'], startsWith('howride_params_'));
    expect(lastShare['mime'], 'text/plain');
    final shared = utf8.decode(lastShare['bytes'] as Uint8List);
    expect(shared, contains('# 参数项 Count：18'));
    expect(shared, contains('P05='));
  });

  test('从文件导入：用户取消返回 null', () async {
    pickBytes = null;
    expect(await c.importParamsFromFile(), isNull);
  });

  test('从文件导入：读到的内容按 TXT 解析并恢复', () async {
    c.setParamValue('P07', 18); // 10 ~ 20
    pickBytes = Uint8List.fromList(utf8.encode(c.buildParamsTxt()));
    c.resetParams();

    final r = await c.importParamsFromFile();
    expect(r, isNotNull);
    expect(r!.applied, 18);
    expect(c.valueOf('P07'), 18);
  });

  test('从文件导入：空文件给出错误而不是静默成功', () async {
    pickBytes = Uint8List(0);
    final r = await c.importParamsFromFile();
    expect(r, isNotNull);
    expect(r!.ok, isFalse);
    expect(r.errors, isNotEmpty);
  });

  test('从文件导入：超大文件被直接拒绝，不占内存', () async {
    pickBytes = Uint8List(2 * 1024 * 1024);
    final r = await c.importParamsFromFile();
    expect(r, isNotNull);
    expect(r!.ok, isFalse);
    expect(r.errors.first, contains('1 MB'));
  });
}
