/// 应用骨架：状态注入 + 主题 + 底部导航
///
/// 状态注入用 [InheritedNotifier]：控制器实现 ChangeNotifier，
/// 任何页面调用 `AppScope.of(context)` 即自动订阅，不需要引入状态管理库。
library;

// Flutter 3.47+ 把 package:flutter/material.dart 标记为弃用（建议迁移到
// package:material_ui）。本工程需兼容 Flutter 3.6 及以上全部版本，暂不迁移。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'core/service/app_controller.dart';
import 'ui/home_page.dart';
import 'ui/me_page.dart';
import 'ui/theme.dart';

/// 把 [AppController] 注入 widget 树（订阅式）
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({
    super.key,
    required AppController controller,
    required super.child,
  }) : super(notifier: controller);

  /// 读取并订阅（页面 build 里用）
  static AppController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope 未挂载：请确认根节点是 BikeApp');
    return scope!.notifier!;
  }
}

/// 根 Widget
class BikeApp extends StatelessWidget {
  final AppController controller;

  const BikeApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: controller,
      child: MaterialApp(
        title: 'Ride Manager',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        // 说明：未引入 flutter_localizations（保持零插件依赖），
        // 系统级控件文案跟随 Flutter 内置默认值；应用自身文案全部中文。
        home: const AppShell(),
      ),
    );
  }
}

/// 底部导航：主页 / 系统设置
///
/// 用 IndexedStack 保留两页滚动位置与页内状态（设置页开关等）。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _index = 0;
  AppController? _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = AppScope.of(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 切回前台：系统已配对设备自动重连（手动断开过的除外，未配对/未授权时静默跳过）
    if (state == AppLifecycleState.resumed && mounted) {
      _controller?.autoConnectIfPossible();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 订阅控制器：语言切换后底栏文案立即跟着变
    final c = AppScope.of(context);
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const <Widget>[
          HomePage(),
          MePage(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.line)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 56,
            child: Row(
              children: <Widget>[
                _item(0, Icons.pedal_bike_outlined, Icons.pedal_bike, c.t('主页')),
                _item(1, Icons.settings_outlined, Icons.settings, c.t('系统设置')),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(int i, IconData icon, IconData active, String label) {
    final on = _index == i;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _index = i),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              on ? active : icon,
              size: 21,
              color: on ? AppColors.brand : AppColors.ink3,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                color: on ? AppColors.brand : AppColors.ink3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
