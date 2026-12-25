/// P01 主界面：TITLE 条 + 车辆展示 + 六项实时数据 + 五个模块入口
///
/// TITLE 条：左侧「主界面」+ 协议/模式副标题（整体左对齐），右侧状态胶囊实时反映
/// 未连接 / 扫描中 / 连接中 / 已连接 / 演示。
/// V2.0 调整：
/// * TITLE 文案由「蓝牙手机APP主界面」改为「主界面」；
/// * 移除「日志打印」模块入口——日志功能只在「工厂模式 → 日志打印」页签里使用；
/// * 「工厂模式」入口增加密码校验（见 `password_gate.dart`）。
///
/// V2.1（本次）：
/// * 一页显示：留白与字号整体收紧，车身图高度吃掉剩余空间
///   （见 [_kFixedRowsHeight]），360×640 逻辑像素下无需滚动即可看全六项功能；
/// * 副标题协议版本随通讯升级改为 V1.5；
/// * 「厂家调试」更名为「工厂模式」（功能、入口、密码均不变）。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/model/link_state.dart';
import '../core/service/app_controller.dart';
import 'ble_page.dart';
import 'fault_page.dart';
import 'keys_page.dart';
import 'ota_page.dart';
import 'password_gate.dart';
import 'theme.dart';
import 'vehicle_page.dart';
import 'vendor_page.dart';
import 'widgets.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  /// 除车身图之外所有行的固定占位高度总和（dp，按 1.0 字体缩放实测）
  ///
  /// 用于把「屏幕剩余高度」让给车身图：功能项、排版结构与交互都不动，
  /// 只是收缩留白与字号，使 360×640 逻辑像素下也能一页放下、不出现滚动。
  /// 改这里的行高样式时要同步更新本常量，`test/home_page_test.dart` 会在
  /// 360×640 下断言 `maxScrollExtent == 0`，漏改会直接失败。
  static const double _kFixedRowsHeight = 486;

  static const double _kMinBikeHeight = 54;
  static const double _kMaxBikeHeight = 128;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final link = c.link;
    final connected = link.state.ready;
    final t = c.t;

    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (ctx, cons) {
          // 余下空间全给车身图，避免正常手机上出现半行卡片需要滚动
          final bikeH = (cons.maxHeight - _kFixedRowsHeight)
              .clamp(_kMinBikeHeight, _kMaxBikeHeight);
          return ListView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            children: <Widget>[
              _titleBar(context, c),
              _bikeCard(context, c, connected, bikeH),
              SectionHead(t('信息显示'),
                  dense: true,
                  trailing: '${t('车辆ID')}: ${c.live.vehicleId ?? '--'}'),
              _metrics(c, connected),
              SectionHead(t('功能模块'),
                  dense: true,
                  trailing: connected ? t('已连接终端') : t('未连接设备')),
              _tiles(context, c),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'Ride Manager ${AppController.appVersion} · '
                  '${c.isDemo ? t('演示模式') : t('实机模式')}',
                  style: AppText.meta,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /* ------------------------------ TITLE 条 ------------------------------ */

  Widget _titleBar(BuildContext context, AppController c) {
    final link = c.link;
    final t = c.t;

    // 状态优先级：已连接 > 握手中 > 连接中 > 扫描中 > 演示 > 未连接
    late final String label;
    late final Color color;
    late final Color bg;
    if (link.state.ready) {
      label = t('已连接');
      color = AppColors.ok;
      bg = AppColors.okTint;
    } else if (link.state == LinkState.handshaking) {
      label = t('握手中');
      color = AppColors.warn;
      bg = AppColors.warnTint;
    } else if (link.state.isBusy) {
      label = t('连接中');
      color = AppColors.warn;
      bg = AppColors.warnTint;
    } else if (c.scanPhase == ScanPhase.scanning) {
      label = t('扫描中');
      color = AppColors.brand;
      bg = AppColors.brandTint;
    } else if (c.isDemo) {
      label = t('演示模式');
      color = AppColors.info;
      bg = AppColors.infoTint;
    } else {
      label = t('未连接');
      color = AppColors.ink2;
      bg = AppColors.grayTint;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  t('主界面'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink1,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${t('BLE 通讯协议 V1.5')} · '
                  '${c.isDemo ? t('演示模式') : t('实机模式')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11, color: AppColors.ink2, height: 1.2),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                      fontSize: 11.5, color: color, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 车辆卡片 ------------------------------ */

  Widget _bikeCard(
      BuildContext context, AppController c, bool connected, double bikeH) {
    final demo = c.isDemo;
    final link = c.link;
    final t = c.t;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: bikeH,
            child: Center(
              child: Opacity(
                opacity: connected || demo ? 1 : 0.55,
                child: ColorFiltered(
                  colorFilter: connected || demo
                      ? const ColorFilter.mode(
                          Colors.transparent, BlendMode.dst)
                      : const ColorFilter.matrix(<double>[
                          0.2126, 0.7152, 0.0722, 0, 0, //
                          0.2126, 0.7152, 0.0722, 0, 0, //
                          0.2126, 0.7152, 0.0722, 0, 0, //
                          0, 0, 0, 1, 0, //
                        ]),
                  child: Image.asset(
                    'assets/images/bike.webp',
                    height: bikeH - 6,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Tag(t(link.state.label),
                  tone: connected
                      ? TagTone.ok
                      : (link.state.isBusy ? TagTone.brand : TagTone.gray)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  connected
                      ? '${link.device?.displayName ?? t('终端')} · ${link.version}'
                      : demo
                          ? t('演示数据（未连接真实终端）')
                          : t('未连接终端，实时数据不可用'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.meta,
                ),
              ),
              if (connected)
                Text('RSSI ${link.rssi} dBm', style: AppText.meta),
            ],
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 六项指标 ------------------------------ */

  Widget _metrics(AppController c, bool connected) {
    final live = c.live;
    final t = c.t;
    final items = <List<String>>[
      <String>[t('电量'), live.socText, '%'],
      <String>[t('速度'), live.speedText, 'km/h'],
      <String>[t('总里程'), live.odoText, 'km'],
      <String>[t('小计里程'), live.tripText, 'km'],
      <String>[t('电压'), live.voltText, 'V'],
      <String>[t('电流'), live.ampText, 'A'],
    ];
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: items.map((it) {
          return Expanded(
            child: Column(
              children: <Widget>[
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    it[1],
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink1,
                      height: 1.05,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(it[2],
                    style: const TextStyle(
                        fontSize: 9, color: AppColors.ink3, height: 1.05)),
                const SizedBox(height: 2),
                Text(it[0],
                    style: const TextStyle(
                        fontSize: 10, color: AppColors.ink2, height: 1.05)),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  /* ------------------------------ 模块入口 ------------------------------ */

  Widget _tiles(BuildContext context, AppController c) {
    final link = c.link;
    final connected = link.state.ready;
    final t = c.t;
    final tiles = <_TileData>[
      _TileData(
        icon: Icons.bluetooth,
        name: t('蓝牙连接'),
        sub: connected
            ? '${t('已连接')} · RSSI ${link.rssi}'
            : (c.scanPhase == ScanPhase.scanning
                ? t('扫描中')
                : t('搜索并连接终端')),
        tag: connected ? t('已连接') : null,
        tone: TagTone.ok,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const BlePage())),
      ),
      _TileData(
        icon: Icons.touch_app_outlined,
        name: t('按键操作'),
        sub: t('8 个基本按键 + 复位'),
        tag: null,
        tone: TagTone.brand,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const KeysPage())),
      ),
      _TileData(
        icon: Icons.tune,
        name: t('车辆设置'),
        sub: t('车身参数 P01～P29'),
        tag: c.hasDirty
            ? t('{n} 项待保存', <String, String>{'n': '${c.dirtyCodes.length}'})
            : null,
        tone: TagTone.warn,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const VehiclePage())),
      ),
      _TileData(
        icon: Icons.system_update_alt,
        name: t('软件升级'),
        sub: connected
            ? t('当前版本 {v}', <String, String>{'v': link.version})
            : t('导入升级包并校验'),
        tag: c.otaResult?.ok == true ? t('已完成') : null,
        tone: TagTone.ok,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const OtaPage())),
      ),
      _TileData(
        icon: Icons.build_outlined,
        name: t('故障诊断'),
        sub: !c.faultLoaded
            ? t('读取终端故障码')
            : (c.faults.isEmpty
                ? t('当前无故障')
                : t('{n} 条故障待处理',
                    <String, String>{'n': '${c.faults.length}'})),
        tag: c.faultLoaded && c.faults.isNotEmpty
            ? t('{n} 条', <String, String>{'n': '${c.faults.length}'})
            : null,
        tone: TagTone.err,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const FaultPage())),
      ),
      _TileData(
        icon: Icons.terminal,
        name: t('工厂模式'),
        sub: t('协议解析 · 日志打印'),
        tag: t('需密码'),
        tone: TagTone.warn,
        onTap: () => _openVendor(context, c),
      ),
    ];

    return LayoutBuilder(
      builder: (ctx, cons) {
        final w = (cons.maxWidth - 8) / 2;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: tiles
              .map((tile) => SizedBox(width: w, child: _tile(context, tile)))
              .toList(),
        );
      },
    );
  }

  /// 进入工厂模式：先做本地口令校验，密码正确才跳转
  ///
  /// 控制器由 build 传入（不在回调里重新 dependOnInheritedWidget，避免副作用）。
  Future<void> _openVendor(BuildContext context, AppController c) async {
    final ok = await showPasswordGate(
      context,
      title: c.t('工厂模式'),
      summary: c.t('该模块用于协议级调试，请输入密码后进入。'),
    );
    if (!ok || !context.mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const VendorPage()));
  }

  Widget _tile(BuildContext context, _TileData t) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
      onTap: t.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppColors.brandTint,
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: Icon(t.icon, size: 16, color: AppColors.brand),
              ),
              const Spacer(),
              if (t.tag != null) Tag(t.tag!, tone: t.tone),
            ],
          ),
          const SizedBox(height: 6),
          Text(t.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink1,
                  height: 1.15)),
          const SizedBox(height: 2),
          Text(t.sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10.5, color: AppColors.ink2, height: 1.15)),
        ],
      ),
    );
  }
}

class _TileData {
  final IconData icon;
  final String name;
  final String sub;
  final String? tag;
  final TagTone tone;
  final VoidCallback onTap;

  _TileData({
    required this.icon,
    required this.name,
    required this.sub,
    required this.tag,
    required this.tone,
    required this.onTap,
  });
}
