/// P02 蓝牙连接：扫描（含雷达动效与进度）、连接、断开、历史设备
///
/// 交互对齐参考实现：一个"扫描卡"承担全部反馈——
/// 扫描前是静态图标与「开始扫描」，扫描中是雷达旋转 + 已发现台数 + 进度条，
/// 结束后给出「扫描完成/N 台」「未发现设备」等结论，按钮随阶段切换。
///
/// 另加「系统已配对设备」区块（仅 Android）：读取系统蓝牙设置中已配对的 BLE 设备，
/// 可直接点击连接（仍由 App 建立 GATT，跳过扫描），原有扫描流程保持不变。
/// iOS 无系统配对列表 API，该区块不展示（自动连接由 App 历史记录/系统已连接外设支撑）。
library;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/model/device.dart';
import '../core/model/link_state.dart';
import '../core/service/app_controller.dart';
import 'scan_indicator.dart';
import 'theme.dart';
import 'widgets.dart';

class BlePage extends StatefulWidget {
  const BlePage({super.key});

  @override
  State<BlePage> createState() => _BlePageState();
}

class _BlePageState extends State<BlePage> with WidgetsBindingObserver {
  late final TextEditingController _filter;

  @override
  void initState() {
    super.initState();
    _filter = TextEditingController();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.of(context).refreshBondedDevices();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 用户去系统蓝牙设置配对后切回 App：自动刷新已配对列表
    if (state == AppLifecycleState.resumed && mounted) {
      AppScope.of(context).refreshBondedDevices();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final link = c.link;
    final connected = link.state.ready;
    final phase = c.scanPhase;
    final t = c.t;

    return Scaffold(
      appBar: AppBar(
        title: Text(t('蓝牙连接')),
        actions: <Widget>[
          IconButton(
            tooltip: t('重新扫描'),
            onPressed: phase == ScanPhase.scanning || link.state.isBusy
                ? null
                : () => c.startScan(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: <Widget>[
          PageHead(
            title: t('蓝牙连接'),
            sub: t('搜索并连接附近的终端，连接成功后即可读取数据、下发指令。'),
          ),
          if (!c.perms.bluetoothOn)
            InfoBanner(
              text: t('系统蓝牙未开启，无法扫描设备'),
              tone: BannerTone.err,
              actionLabel: t('打开设置'),
              onAction: c.openBluetoothSettings,
            )
          else if (!c.perms.granted)
            InfoBanner(
              text: t('缺少蓝牙权限，请授权后重新扫描'),
              tone: BannerTone.warn,
              actionLabel: t('去授权'),
              onAction: () async {
                final ok = await c.requestPermissions();
                if (ok) {
                  // 授权成功后刷新已配对列表，并尝试自动连接
                  await c.autoConnectIfPossible();
                  return;
                }
                if (!context.mounted) return;
                showToast(context, t('权限被拒绝，可到系统设置中手动开启'),
                    error: true);
              },
            ),
          if (link.lastError.isNotEmpty &&
              !connected &&
              phase != ScanPhase.scanning)
            InfoBanner(text: link.lastError, tone: BannerTone.warn),
          if (connected || link.state.isBusy) ...<Widget>[
            SectionHead(t('当前连接')),
            _connectedCard(context, c),
          ],
          _scanCard(context, c),
          // iOS 没有系统配对列表 API（CoreBluetooth 无法枚举），不展示该区块
          if (defaultTargetPlatform != TargetPlatform.iOS)
            _bondedSection(context, c),
          if (c.visibleDevices.isNotEmpty ||
              phase == ScanPhase.scanning) ...<Widget>[
            SectionHead(t('设备列表'), trailing: t('{n} 台', <String, String>{
              'n': '${c.visibleDevices.length}',
            })),
            TextField(
              controller: _filter,
              decoration: InputDecoration(
                hintText: t('按设备名称或 MAC 过滤'),
                prefixIcon: const Icon(Icons.search, size: 18),
              ),
              onChanged: (v) => c.scanFilter = v,
            ),
            const SizedBox(height: 6),
            SwitchRow(
              title: t('显示广播数据 / 服务 UUID'),
              value: c.showBroadcast,
              onChanged: (v) => c.showBroadcast = v,
            ),
            // V2.1：列表只显示广播带名称的设备，被屏蔽的要明确告知，
            // 否则现场会以为「明明有设备却没显示」。
            if (c.hiddenUnnamedCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 2),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.filter_alt_off_outlined,
                        size: 13, color: AppColors.ink3),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        t('已屏蔽 {n} 台无名称设备（列表只显示有名称的设备）',
                            <String, String>{'n': '${c.hiddenUnnamedCount}'}),
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.ink3),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            ...c.visibleDevices.map((d) => _deviceTile(context, c, d)),
          ],
          if (c.history.isNotEmpty && c.visibleDevices.isEmpty) ...<Widget>[
            const SizedBox(height: 6),
            SectionHead(t('最近连接'), trailing: t('{n} 台', <String, String>{
              'n': '${c.history.length}',
            })),
            ...c.history.map((d) => _historyTile(context, c, d)),
          ],
          const SizedBox(height: 18),
          Center(
            child: TextButton.icon(
              onPressed: connected || link.state.isBusy
                  ? null
                  : () => _startDemo(context, c),
              icon: const Icon(Icons.play_circle_outline, size: 18),
              label: Text(t('无真机？使用内置演示设备')),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              t('演示模式由 APP 内置模拟终端响应协议帧，不连接真实蓝牙；'
                  '界面会明确标注「演示」，数据不代表真机状态。'),
              style: AppText.meta,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _startDemo(BuildContext context, AppController c) async {
    await c.connectDemo();
    if (!context.mounted) return;
    if (c.link.state.ready) {
      showToast(context,
          c.t('已进入演示模式，终端版本 {v}', <String, String>{'v': c.link.version}));
    } else {
      showToast(
        context,
        c.link.lastError.isEmpty ? c.t('演示连接失败') : c.link.lastError,
        error: true,
      );
    }
  }

  /* ------------------------------ 扫描卡 ------------------------------ */

  Widget _scanCard(BuildContext context, AppController c) {
    final phase = c.scanPhase;
    final t = c.t;

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      child: Column(
        children: <Widget>[
          ScanRadar(
            active: phase == ScanPhase.scanning,
            size: 132,
            center: phase == ScanPhase.scanning
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '${c.visibleDevices.length}',
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          color: AppColors.brand,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        t('台设备'),
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.ink2),
                      ),
                    ],
                  )
                : Icon(
                    _phaseIcon(phase),
                    size: 38,
                    color: _phaseColor(phase),
                  ),
          ),
          const SizedBox(height: 14),
          Text(
            _phaseTitle(c, phase),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: phase == ScanPhase.failed ? AppColors.danger : AppColors.ink1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _phaseSub(c, phase),
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 12.5, color: AppColors.ink2, height: 1.5),
          ),
          if (phase == ScanPhase.scanning) ...<Widget>[
            const SizedBox(height: 16),
            ScanProgress(
              progress: c.scanProgress,
              label: t('正在搜索附近的蓝牙设备…'),
              sub: t('已发现 {n} 台 · 已用时 {s}s / {t}s', <String, String>{
                'n': '${c.visibleDevices.length}',
                's': (c.scanElapsedMs / 1000).toStringAsFixed(0),
                't': (c.scanDurationMs / 1000).toStringAsFixed(0),
              }),
            ),
          ],
          if (phase == ScanPhase.empty) ...<Widget>[
            const SizedBox(height: 12),
            _emptyTips(c),
          ],
          if (phase == ScanPhase.failed && c.scanError.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                c.scanError,
                style: const TextStyle(
                    fontSize: 11.5, color: AppColors.danger, height: 1.4),
              ),
            ),
          ],
          const SizedBox(height: 18),
          _primaryButton(context, c, phase),
        ],
      ),
    );
  }

  Widget _primaryButton(
      BuildContext context, AppController c, ScanPhase phase) {
    final t = c.t;
    switch (phase) {
      case ScanPhase.scanning:
        return SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => c.stopScan(),
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: Text(t('停止扫描')),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.ink2,
              side: const BorderSide(color: AppColors.line),
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
          ),
        );
      case ScanPhase.needPermission:
        return SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => c.requestPermissions(),
            icon: const Icon(Icons.lock_open, size: 18),
            label: Text(t('授予蓝牙权限')),
          ),
        );
      case ScanPhase.btOff:
        return SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => c.openBluetoothSettings(),
            icon: const Icon(Icons.bluetooth, size: 18),
            label: Text(t('去打开蓝牙')),
          ),
        );
      case ScanPhase.idle:
        return SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => c.startScan(),
            icon: const Icon(Icons.search, size: 18),
            label: Text(t('开始扫描')),
          ),
        );
      case ScanPhase.done:
      case ScanPhase.empty:
      case ScanPhase.failed:
        return SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => c.startScan(),
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(phase == ScanPhase.failed ? t('重新扫描') : t('再次扫描')),
          ),
        );
    }
  }

  Widget _emptyTips(AppController c) {
    final t = c.t;
    final tips = <String>[
      t('确认仪表已上电，指示灯处于闪烁（广播）状态'),
      t('手机与仪表的距离保持在 3 米以内'),
      t('若设备已被其他手机连接，请先断开那边'),
      t('列表只显示广播带名称的设备；终端名称为空时不会出现在列表中'),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.warnTint,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            t('可以这样排查：'),
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.warn),
          ),
          const SizedBox(height: 6),
          ...tips.map(
            (tip) => Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('· ', style: TextStyle(color: AppColors.warn)),
                  Expanded(
                    child: Text(
                      tip,
                      style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.ink2,
                          height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 系统已配对 ------------------------------ */

  Widget _bondedSection(BuildContext context, AppController c) {
    final t = c.t;
    final list = c.bondedDevices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SectionHead(
          t('系统已配对设备'),
          trailing: list.isEmpty
              ? null
              : t('{n} 台', <String, String>{'n': '${list.length}'}),
          action: TextButton.icon(
            onPressed: () => c.refreshBondedDevices(),
            icon: const Icon(Icons.refresh, size: 15),
            label: Text(t('刷新')),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
        if (list.isEmpty)
          AppCard(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    t('暂无系统已配对设备。在手机蓝牙设置中配对仪表后，回到本页即可直接连接。'),
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.ink2, height: 1.45),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: c.openBluetoothSettings,
                  child: Text(t('打开系统蓝牙设置')),
                ),
              ],
            ),
          )
        else
          ...list.map((d) => _bondedTile(context, c, d)),
      ],
    );
  }

  Widget _bondedTile(BuildContext context, AppController c, DeviceItem d) {
    final t = c.t;
    final classic = c.isClassicBonded(d);
    final isConnecting = c.link.state == LinkState.connecting &&
        c.link.device?.mac == d.mac;
    final isConnected = c.link.device?.mac == d.mac && c.link.state.ready;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // 经典蓝牙（耳机等）无法走 BLE GATT 连接：整卡置灰，按钮不可点
      child: Opacity(
        opacity: classic ? 0.5 : 1,
        child: AppCard(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: classic ? AppColors.line : AppColors.brandTint,
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: Icon(Icons.bluetooth,
                    size: 18,
                    color: classic ? AppColors.ink3 : AppColors.brand),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            d.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                        ),
                        const SizedBox(width: 6),
                        classic
                            ? Tag(t('经典蓝牙'), tone: TagTone.gray)
                            : Tag(t('系统已配对'), tone: TagTone.info),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(d.mac, style: AppText.mono),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (classic)
                SizedBox(
                  height: 32,
                  child: FilledButton(
                    onPressed: null,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(t('不可用'),
                        style: const TextStyle(fontSize: 12.5)),
                  ),
                )
              else if (isConnecting)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              else if (isConnected)
                Tag(t('当前'), tone: TagTone.ok)
              else
                SizedBox(
                  height: 32,
                  child: FilledButton(
                    onPressed: c.link.state.isBusy || c.link.state.ready
                        ? null
                        : () => c.connect(d),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(t('连接'),
                        style: const TextStyle(fontSize: 12.5)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /* ------------------------------ 连接卡 ------------------------------ */

  Widget _connectedCard(BuildContext context, AppController c) {
    final link = c.link;
    final t = c.t;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.okTint,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: const Icon(Icons.bluetooth_connected,
                    color: AppColors.ok, size: 21),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      link.device?.displayName ?? t('未知设备'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(link.device?.mac ?? '--', style: AppText.mono),
                  ],
                ),
              ),
              Tag(t(link.state.label),
                  tone: link.state.ready ? TagTone.ok : TagTone.brand),
            ],
          ),
          const Divider(height: 18),
          Row(
            children: <Widget>[
              _kv(t('固件版本'),
                  link.version.isEmpty ? t('未获取') : link.version),
              _kv('MTU', '${link.mtu}'),
              _kv(t('下行写通道'), link.writeChar.toUpperCase()),
            ],
          ),
          if (link.writeFallback)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(t('写通道为回退结果（终端无 FF21），功能不受影响。'),
                  style: AppText.meta),
            ),
          if (link.subscribedNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(link.subscribedNote, style: AppText.meta),
            ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => c.disconnect(),
                  icon: const Icon(Icons.link_off, size: 17),
                  label: Text(t('断开')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: const BorderSide(color: AppColors.line),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: link.state.ready ? () => link.rehandshake() : null,
                  icon: const Icon(Icons.sync, size: 17),
                  label: Text(t('重新握手')),
                  style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 11)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(k, style: AppText.meta),
          const SizedBox(height: 2),
          Text(v,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  /* ------------------------------ 设备项 ------------------------------ */

  Widget _deviceTile(BuildContext context, AppController c, DeviceItem d) {
    final t = c.t;
    final isConnecting = c.link.state == LinkState.connecting &&
        c.link.device?.mac == d.mac;
    final isConnected = c.link.device?.mac == d.mac && c.link.state.ready;
    final rssiColor = d.rssi >= -60
        ? AppColors.ok
        : (d.rssi >= -75 ? AppColors.warn : AppColors.ink3);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.brandTint,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: const Icon(Icons.directions_bike,
                  size: 18, color: AppColors.brand),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          d.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('${d.rssi} dBm',
                          style: TextStyle(fontSize: 10.5, color: rssiColor)),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    c.showBroadcast && d.hasAdv
                        ? '${d.mac} · ${t('含广播数据')}'
                        : d.mac,
                    style: AppText.mono,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isConnecting)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              )
            else if (isConnected)
              Tag(t('当前'), tone: TagTone.ok)
            else
              SizedBox(
                height: 32,
                child: FilledButton(
                  onPressed: c.link.state.isBusy || c.link.state.ready
                      ? null
                      : () => c.connect(d),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(t('连接'), style: const TextStyle(fontSize: 12.5)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _historyTile(BuildContext context, AppController c, DeviceItem d) {
    final t = c.t;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(d.displayName,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500)),
                  Text('${d.mac} · ${t('上次连接')}', style: AppText.mono),
                ],
              ),
            ),
            SizedBox(
              height: 32,
              child: TextButton(
                onPressed: c.link.state.isBusy || c.link.state.ready
                    ? null
                    : () => c.connect(d),
                child: Text(t('连接')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /* ------------------------------ 文案映射 ------------------------------ */

  IconData _phaseIcon(ScanPhase p) {
    switch (p) {
      case ScanPhase.idle:
        return Icons.bluetooth;
      case ScanPhase.scanning:
        return Icons.bluetooth_searching;
      case ScanPhase.done:
        return Icons.check_circle_outline;
      case ScanPhase.empty:
        return Icons.search_off;
      case ScanPhase.failed:
        return Icons.error_outline;
      case ScanPhase.needPermission:
        return Icons.lock_outline;
      case ScanPhase.btOff:
        return Icons.bluetooth_disabled;
    }
  }

  Color _phaseColor(ScanPhase p) {
    switch (p) {
      case ScanPhase.done:
        return AppColors.ok;
      case ScanPhase.empty:
      case ScanPhase.needPermission:
      case ScanPhase.btOff:
        return AppColors.warn;
      case ScanPhase.failed:
        return AppColors.danger;
      case ScanPhase.idle:
      case ScanPhase.scanning:
        return AppColors.brand;
    }
  }

  String _phaseTitle(AppController c, ScanPhase p) {
    final t = c.t;
    switch (p) {
      case ScanPhase.idle:
        return t('尚未开始扫描');
      case ScanPhase.scanning:
        return t('正在搜索附近的蓝牙设备…');
      case ScanPhase.done:
        return t('扫描完成，发现 {n} 台设备',
            <String, String>{'n': '${c.visibleDevices.length}'});
      case ScanPhase.empty:
        return t('扫描完成，未发现设备');
      case ScanPhase.failed:
        return t('扫描失败');
      case ScanPhase.needPermission:
        return t('缺少蓝牙权限');
      case ScanPhase.btOff:
        return t('蓝牙未开启');
    }
  }

  String _phaseSub(AppController c, ScanPhase p) {
    final t = c.t;
    switch (p) {
      case ScanPhase.idle:
        return c.isDemo
            ? t('当前为演示模式，将扫描到 3 台虚拟仪表')
            : t('点击下方按钮，搜索附近全部蓝牙设备');
      case ScanPhase.scanning:
        return t('正在搜索附近全部蓝牙设备，请稍候');
      case ScanPhase.done:
        return t('选择下方设备进行连接，连接后自动握手');
      case ScanPhase.empty:
        return t('本次扫描未发现任何蓝牙设备，请确认设备已上电并处于广播状态');
      case ScanPhase.failed:
        return t('扫描过程中出现异常，请重试');
      case ScanPhase.needPermission:
        return t('Android 12 及以上需要「附近的设备」权限');
      case ScanPhase.btOff:
        return t('打开系统蓝牙后返回本页重新扫描');
    }
  }
}
