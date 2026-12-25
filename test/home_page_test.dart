/// 主界面与「关于」结构单测（V2.0 引入，V2.1 起版本断言跟随 appVersion）
///
/// 对应 V2.0 五条改动中与界面相关的四条：
/// 1. TITLE 文案改为「主界面」且靠左对齐；
/// 2. 主界面不再有「日志打印」模块入口（只在工厂模式内）；
/// 3. 工厂模式入口需要密码 1206，错误有明确提示、正确才跳转；
/// 4. 关于区只保留版本号 + 开发方，协议/需求依据、技术栈等全部移除。
/// V2.1 追加：主界面在 360×640 逻辑像素下不滚动即可看全（一页显示）。
/// 另外验证应用名与版本的展示（Ride Manager / 当前版本）与语言切换。
library;

import 'package:bike_app/app.dart';
import 'package:bike_app/core/service/app_controller.dart';
import 'package:bike_app/platform/ble_types.dart';
import 'package:bike_app/ui/home_page.dart';
import 'package:bike_app/ui/me_page.dart';
import 'package:bike_app/ui/password_gate.dart';
import 'package:bike_app/ui/vendor_page.dart';
// Flutter 3.47+ 把 material.dart 标记为弃用（建议迁移到 material_ui），
// 本工程需兼容更早的 Flutter 版本，暂不迁移。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('bike_app/native'),
            (MethodCall call) async {
      return null;
    });
  });

  late AppController c;

  setUp(() {
    c = AppController(platform: UnsupportedBlePlatform());
  });

  tearDown(() => c.dispose());

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      AppScope(
        controller: c,
        child: const MaterialApp(home: Scaffold(body: HomePage())),
      ),
    );
    await tester.pump();
  }

  Future<void> pumpMe(WidgetTester tester) async {
    await tester.pumpWidget(
      AppScope(
        controller: c,
        child: const MaterialApp(home: Scaffold(body: MePage())),
      ),
    );
    await tester.pump();
  }
  /// 小屏下入口与页尾都在首屏之外，先滚到目标可见再断言
  Future<void> scrollTo(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(f, 240,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
  }


  /* ------------------------------ TITLE 条 ------------------------------ */

  testWidgets('TITLE 显示「主界面」并靠左对齐，右侧有状态胶囊', (tester) async {
    await pumpHome(tester);
    final title = find.text('主界面');
    expect(title, findsOneWidget);
    // 靠左：文本左边缘贴近屏幕左侧（16 内边距 + 2 微调 ≈ 18）
    expect(tester.getTopLeft(title).dx, lessThan(40));
    expect(find.textContaining('BLE 通讯协议 V1.5'), findsOneWidget);
    expect(find.text('未连接'), findsWidgets);
  });

  testWidgets('自行车卡片下方不再有「扫描并连接」按钮', (tester) async {
    await pumpHome(tester);
    expect(find.text('扫描并连接'), findsNothing);
    expect(find.text('蓝牙连接'), findsWidgets);
  });

  testWidgets('主界面没有「日志打印」模块入口，其余 5 个入口仍在', (tester) async {
    await pumpHome(tester);
    expect(find.text('日志打印'), findsNothing);
    for (final name in <String>[
      '蓝牙连接',
      '按键操作',
      '车辆设置',
      '软件升级',
      '故障诊断',
    ]) {
      expect(find.text(name), findsWidgets, reason: '缺少模块入口：$name');
    }
  });

  testWidgets('主界面在 360×640 下无需滚动即可看全（一页显示）', (tester) async {
    tester.view.physicalSize = const Size(1080, 1920); // 360×640 @3x
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpHome(tester);

    final scrollable =
        tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scrollable.position.maxScrollExtent, 0,
        reason: '内容应完整落在一屏内，不应出现滚动');
    // 六项功能入口与页尾版本号都在首屏内
    for (final name in <String>['蓝牙连接', '按键操作', '车辆设置', '软件升级', '故障诊断', '工厂模式']) {
      expect(find.text(name), findsWidgets, reason: '缺少模块入口：$name');
      expect(tester.getBottomLeft(find.text(name).first).dy, lessThanOrEqualTo(640));
    }
    expect(
        tester.getBottomLeft(find.textContaining('Ride Manager ')).dy,
        lessThanOrEqualTo(640));
  });

  testWidgets('底部展示应用名 Ride Manager 与当前版本号', (tester) async {
    await pumpHome(tester);
    final foot =
        find.textContaining('Ride Manager ${AppController.appVersion}');
    await scrollTo(tester, foot);
    expect(foot, findsOneWidget);
  });

  /* ------------------------------ 密码校验 ------------------------------ */

  testWidgets('工厂模式：密码错误时给出明确提示且不跳转', (tester) async {
    await pumpHome(tester);
    await scrollTo(tester, find.text('工厂模式'));
    await tester.tap(find.text('工厂模式'));
    await tester.pumpAndSettle();

    expect(find.text('该模块用于协议级调试，请输入密码后进入。'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('进入'));
    await tester.pumpAndSettle();

    expect(find.text('密码错误，请重新输入'), findsOneWidget);
    expect(find.byType(VendorPage), findsNothing);
    // 弹框不关闭，可继续重试
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('工厂模式：密码正确后进入模块', (tester) async {
    await pumpHome(tester);
    await scrollTo(tester, find.text('工厂模式'));
    await tester.tap(find.text('工厂模式'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), kVendorPassword);
    await tester.tap(find.text('进入'));
    await tester.pumpAndSettle();

    expect(find.byType(VendorPage), findsOneWidget);
    expect(find.text('密码错误，请重新输入'), findsNothing);
  });

  testWidgets('工厂模式：取消不进入', (tester) async {
    await pumpHome(tester);
    await scrollTo(tester, find.text('工厂模式'));
    await tester.tap(find.text('工厂模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('密码框只接受数字输入', (tester) async {
    await pumpHome(tester);
    await scrollTo(tester, find.text('工厂模式'));
    await tester.tap(find.text('工厂模式'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ab12cd');
    await tester.pumpAndSettle();
    // 非数字被格式化器过滤，只剩数字
    expect(find.text('12'), findsOneWidget);
  });

  /* ------------------------------ 关于 ------------------------------ */

  testWidgets('关于区只保留版本号与开发方', (tester) async {
    await pumpMe(tester);
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text('此软件由深圳市浩科智联有限公司开发'));
    expect(find.text('关于'), findsWidgets);
    expect(find.text('版本号'), findsOneWidget);
    expect(find.text(AppController.appVersion), findsWidgets);
    expect(find.text('此软件由深圳市浩科智联有限公司开发'), findsOneWidget);
    // 已移除的内容
    expect(find.text('协议依据'), findsNothing);
    expect(find.text('需求依据'), findsNothing);
    expect(find.text('技术栈'), findsNothing);
    expect(find.text('开源与合规说明'), findsNothing);
  });

  /* ------------------------------ 多语言 ------------------------------ */

  testWidgets('切换英文后 TITLE 与模块名同步为英文', (tester) async {
    await pumpHome(tester);
    expect(find.text('主界面'), findsOneWidget);

    c.lang = 'en-US';
    await tester.pump();

    expect(find.text('主界面'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Bluetooth'), findsWidgets);
  });
}
