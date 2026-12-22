/// 车辆设置页的配置导入导出界面单测（V2.1）
///
/// 验证界面层不只有按钮，而是真的接上了能力：
/// * 三枚入口存在且可点；
/// * 「保存 TXT」把内容交给原生 saveFile；
/// * 「导入 TXT」后数字输入框显示的是文件里的新值（Controller 缓存必须手动同步，
///   这是最容易漏的一步——不复位就会「导入了但界面还是旧值」）；
/// * 修改单项参数立即下发对应协议帧（协议 V1.5 3.2.1.5 一帧一项），
///   「保存设置」按钮暂时隐藏。
library;

import 'dart:convert';

import 'package:bike_app/app.dart';
import 'package:bike_app/core/protocol/commands.dart';
import 'package:bike_app/core/protocol/frame.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:bike_app/ui/vehicle_page.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('bike_app/native');
  late AppController c;
  late Map<String, dynamic> lastSave;
  Uint8List? pickBytes;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'saveFile':
          lastSave = Map<String, dynamic>.from(call.arguments as Map);
          return '/tmp/${lastSave['name']}';
        case 'shareFile':
          return true;
        case 'pickFile':
          if (pickBytes == null) return <String, dynamic>{'cancelled': true};
          return <String, dynamic>{
            'cancelled': false,
            'uri': 'content://test/p.txt',
            'name': 'p.txt',
            'size': pickBytes!.length,
          };
        case 'readFileBytes':
          return pickBytes ?? Uint8List(0);
        default:
          return null;
      }
    });
  });

  setUp(() async {
    lastSave = <String, dynamic>{};
    pickBytes = null;
    c = AppController(platform: UnsupportedBlePlatform());
    await c.connectDemo(); // 有连接才会自动同步与即时下发，也让页面不显示未连接横幅
  });

  tearDown(() => c.dispose());

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      AppScope(controller: c, child: const MaterialApp(home: VehiclePage())),
    );
    // 首帧之后页面会自动下发 0x06 同步请求。上行帧要经过广播流才送达业务层，
    // 因此分三步推进：出一帧 → 让事件落地 → 走完 600 ms 静默窗口，
    // 否则测试结束时会留下 syncSettings 的定时器（A Timer is still pending）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 900));
    // 静默窗口在上一帧的计时器里收尾，业务层的 await 链还要再走一轮微任务
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('配置卡提供保存 / 导入 / 分享三个 TXT 入口', (tester) async {
    await pumpPage(tester);
    expect(find.text('配置导入导出'), findsOneWidget);
    expect(find.text('保存 TXT'), findsOneWidget);
    expect(find.text('导入 TXT'), findsOneWidget);
    expect(find.text('分享 TXT'), findsOneWidget);
  });

  testWidgets('保存 TXT 把配置交给 saveFile 并提示路径', (tester) async {
    c.setParamValue('P05', 31);
    await pumpPage(tester);
    await tester.tap(find.text('保存 TXT'));
    await tester.pumpAndSettle();

    expect(lastSave['name'], startsWith('howride_params_'));
    final text = utf8.decode(lastSave['bytes'] as Uint8List);
    expect(text, contains('P05=31'));
    expect(find.textContaining('已保存：'), findsOneWidget);
  });

  testWidgets('导入 TXT 后输入框显示文件里的新值', (tester) async {
    // 一份只改限速的配置（其余项沿用默认值，避免被拒）
    final source = c.buildParamsTxt().replaceFirst('P05=25', 'P05=33');
    pickBytes = Uint8List.fromList(utf8.encode(source));
    await pumpPage(tester);

    await tester.tap(find.text('导入 TXT'));
    await tester.pumpAndSettle();

    final field = find.byKey(const ValueKey<String>('param_P05'));
    await tester.scrollUntilVisible(field, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, '33');
    // 控制器里的值也同步了，后续保存才能下发新值
    expect(c.valueOf('P05'), 33);
    // 已连接：导入后的变更项立即逐项下发（P05=33 一帧，其余项与当前一致）
    final downs = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .map((r) => r.frame)
        .toList();
    expect(downs, hasLength(1));
    expect(downs.first.body, <int>[5, 33]);
    expect(c.hasDirty, isFalse);
  });

  testWidgets('导入含越界值时报「导入结果」并列出原因', (tester) async {
    pickBytes = Uint8List.fromList(utf8.encode('P02=9\nP05=30\n'));
    await pumpPage(tester);

    await tester.tap(find.text('导入 TXT'));
    await tester.pumpAndSettle();

    expect(find.text('导入结果'), findsOneWidget);
    expect(find.textContaining('P02'), findsWidgets);
    expect(c.valueOf('P05'), 30);
    // 合法项 P05=30 已立即下发，被拒的 P02 不发帧
    final downs = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .map((r) => r.frame)
        .toList();
    expect(downs, hasLength(1));
    expect(downs.first.body, <int>[5, 30]);
  });

  testWidgets('未连接时导入只更新界面并提示暂未下发', (tester) async {
    await c.disconnect();
    final source = c.buildParamsTxt().replaceFirst('P05=25', 'P05=33');
    pickBytes = Uint8List.fromList(utf8.encode(source));
    await pumpPage(tester);

    await tester.tap(find.text('导入 TXT'));
    await tester.pumpAndSettle();

    expect(c.valueOf('P05'), 33);
    expect(c.dirtyCodes, contains('P05'));
    expect(
      c.link.frames.where((r) => r.tx && r.frame.cmd == BikeCmd.downParams),
      isEmpty,
    );
    expect(find.textContaining('未连接终端，暂未下发'), findsOneWidget);
  });

  testWidgets('「保存设置」按钮暂时隐藏，底部说明文字仍在', (tester) async {
    await pumpPage(tester);
    expect(find.textContaining('保存设置'), findsNothing);

    // 按钮隐藏后说明文字上移，滚动到底部可见
    final tip = find.textContaining('回传值以终端为准');
    await tester.scrollUntilVisible(tip, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    expect(tip, findsOneWidget);
  });

  testWidgets('用户取消选择时不提示、不改值', (tester) async {
    pickBytes = null; // pickFile 返回 cancelled
    await pumpPage(tester);
    await tester.tap(find.text('导入 TXT'));
    await tester.pumpAndSettle();
    expect(find.text('导入结果'), findsNothing);
    expect(c.valueOf('P05'), 25);
  });

  /* ------------------------------ 修改即下发（协议 V1.5 3.2.1.5） ------------------------------ */

  testWidgets('界面修改背光亮度：点选即下发对应协议帧（一帧一项）', (tester) async {
    await pumpPage(tester);

    // 滚动到「单位与显示」分组的背光亮度 P02（默认 4 最亮）
    final p02 = find.textContaining('背光亮度', findRichText: true);
    await tester.scrollUntilVisible(p02, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();

    // 从 4 改 1：立即下发 P02=1
    final opt1 = find.text('1');
    await tester.ensureVisible(opt1);
    await tester.tap(opt1);
    await tester.pumpAndSettle();
    // 从 1 改 3：立即下发 P02=3
    final opt3 = find.text('3');
    await tester.ensureVisible(opt3);
    await tester.tap(opt3);
    await tester.pumpAndSettle();

    expect(c.valueOf('P02'), 3);
    expect(c.hasDirty, isFalse);

    // frames 为时间倒序（最新在前）：先发 1，再发 3
    final downs = c.link.frames
        .where((r) => r.tx && r.frame.cmd == BikeCmd.downParams)
        .map((r) => r.frame)
        .toList();
    expect(downs, hasLength(2));
    expect(downs[1].body, <int>[2, 1]);
    expect(downs[0].body, <int>[2, 3]);
  });

  /* ------------------------------ 进入页面同步（协议 V1.5 0x06） ------------------------------ */

  testWidgets('进入页面即下发 0x06 请求命令并回填终端设置', (tester) async {
    await pumpPage(tester);

    // 下发的帧为协议 V1.5 3.2.1.6 的请求命令：SEQ + 2(车辆设置) + 1(开始)，LEN=6
    final reqs = c.link.frames
        .where((r) => r.tx && r.frame.cmd == 0x06)
        .map((r) => r.frame)
        .toList();
    expect(reqs, isNotEmpty, reason: '进入页面应向终端索取车辆设置');
    final req = reqs.first;
    expect(req.hasSeq, isTrue);
    expect(req.body, <int>[2, 1]);
    expect(req.len, 6);
    expect(req.total, 9);
    expect(BikeProto.verify(BikeProto.encode(req)), isTrue);

    // 演示终端以 V1.5 整包回传 17 项可读设置（P06 油门类型无读取字段），
    // 界面与基线都应以回传值为准
    expect(c.lastSyncCount, 17);
    expect(c.lastSyncSkipped, 0);
    expect(c.hasDirty, isFalse, reason: '同步不应把回传值误标成「已修改」');
    expect(find.text('已同步终端设置 17 项'), findsOneWidget);
  });

  testWidgets('同步不覆盖用户正在编辑的项', (tester) async {
    c.setParamValue('P05', 31); // 进页面前已修改，标脏
    await pumpPage(tester);

    expect(c.valueOf('P05'), 31, reason: '用户输入优先于终端回传');
    expect(c.lastSyncSkipped, 1);
    expect(c.lastSyncCount, 16);
  });

  testWidgets('未连接时不发请求，状态条提示无法同步', (tester) async {
    await c.disconnect();
    await pumpPage(tester);
    expect(find.text('未连接终端，无法同步设置'), findsOneWidget);
    expect(c.link.frames.where((r) => r.frame.cmd == 0x06), isEmpty);
  });

  testWidgets('窄屏 320dp 下配置卡不溢出', (tester) async {
    tester.view.physicalSize = const Size(960, 1920);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpPage(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('保存 TXT'), findsOneWidget);
    expect(find.text('分享 TXT'), findsOneWidget);
  });
}
