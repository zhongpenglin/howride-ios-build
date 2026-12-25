/// P07 系统设置：通用 / 存储 / 调试 / 设备信息 / 权限 / 关于
///
/// 设置项都落在本地偏好（`bike_app_prefs` / `UserDefaults`），
/// 不依赖账号与云端，卸载即清除。
///
/// 语言切换会立即重建整棵树（[AppController] 是 ChangeNotifier），
/// 本页自身的文案也随之切换，不需要重启应用。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/i18n/i18n.dart';
import '../core/model/link_state.dart';
import '../core/model/param_def.dart';
import '../core/service/app_controller.dart';
import '../core/vehicle/vehicle_registry.dart';
import '../platform/native_bridge.dart';
import 'theme.dart';
import 'widgets.dart';

class MePage extends StatefulWidget {
  const MePage({super.key});

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> {
  bool _keepScreen = false;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: <Widget>[
          PageHead(
            title: c.t('系统设置'),
            sub: c.t('通用偏好、数据导出、调试选项与权限管理，全部保存在本机。'),
          ),
          ..._general(context, c),
          ..._storage(context, c),
          ..._debug(context, c),
          ..._device(context, c),
          ..._permission(context, c),
          ..._about(context, c),
        ],
      ),
    );
  }

  /* ------------------------------ 通用 ------------------------------ */

  List<Widget> _general(BuildContext context, AppController c) {
    final t = c.t;
    final langName = c.currentLang.name;
    return <Widget>[
      SectionHead(t('通用')),
      AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          children: <Widget>[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('语言 / Language'),
                  style: const TextStyle(fontSize: 13.5)),
              subtitle: Text(t('默认简体中文，共 16 种可选'),
                  style: AppText.meta),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(langName,
                      style: const TextStyle(
                          fontSize: 12.5, color: AppColors.ink2)),
                  const Icon(Icons.chevron_right,
                      size: 18, color: AppColors.ink3),
                ],
              ),
              onTap: () => _pickLang(context, c),
            ),
            const Divider(height: 1),
            SwitchRow(
              title: t('记录运行日志'),
              hint: t('关闭后仍可收发，但不再留存记录'),
              value: c.logEnabled,
              onChanged: (v) => c.logEnabled = v,
            ),
            const Divider(height: 1),
            SwitchRow(
              title: t('调试时保持屏幕常亮'),
              hint: t('仅本页开关生效，退出即恢复'),
              value: _keepScreen,
              onChanged: (v) async {
                setState(() => _keepScreen = v);
                await NativeBridge.keepScreenOn(v);
              },
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
        child: Text(
          t('当前版本对简体中文、繁體中文、English 提供完整文案；'
              '其余语言提供常用界面文案，未覆盖部分回退英文。'),
          style: AppText.meta,
        ),
      ),
    ];
  }

  Future<void> _pickLang(BuildContext context, AppController c) async {
    final t = c.t;
    final picked = await showAppSheet<AppLang>(
      context,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          children: <Widget>[
            Text(t('选择语言'),
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(t('选择后立即生效，并保存到本机偏好。'), style: AppText.meta),
            const SizedBox(height: 10),
            ...kAppLangs.map((l) {
              final on = c.lang == l.code;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.name, style: const TextStyle(fontSize: 14)),
                subtitle: Text(l.english, style: AppText.meta),
                trailing: on
                    ? const Icon(Icons.check, size: 18, color: AppColors.brand)
                    : null,
                onTap: () => Navigator.of(context).pop(l),
              );
            }),
          ],
        ),
      ),
    );
    if (picked == null) return;
    c.lang = picked.code;
    if (!context.mounted) return;
    // 用切换后的语言提示，验证「立即生效」
    showToast(context, c.t('已切换为 {name}', <String, String>{
      'name': picked.name,
    }));
  }

  /* ------------------------------ 存储 ------------------------------ */

  List<Widget> _storage(BuildContext context, AppController c) {
    final t = c.t;
    return <Widget>[
      SectionHead(t('存储管理')),
      AppCard(
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                _metric(t('运行日志'),
                    '${c.logs.length} / ${AppController.logLimit}'),
                _metric(t('收发帧'), '${c.link.frames.length}'),
                _metric(t('发送记录'), '${c.sends.length}'),
              ],
            ),
            const Divider(height: 20),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final p = await c.exportLogs();
                      if (!context.mounted) return;
                      final q = c.mcuDebugExportPath;
                      showToast(
                        context,
                        p == null
                            ? t('导出失败，请检查存储权限')
                            : (q == null
                                ? t('日志已导出：{p}', <String, String>{'p': p})
                                : '${t('日志已导出：{p}', <String, String>{'p': p})}\n'
                                    '${t('mcudebug.ini 已导出：{p}', <String, String>{'p': q})}'),
                        error: p == null,
                      );
                    },
                    child: Text(t('导出日志')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final p = await c.exportFrames();
                      if (!context.mounted) return;
                      showToast(
                        context,
                        p == null
                            ? t('导出失败，请检查存储权限')
                            : t('协议数据已导出：{p}', <String, String>{'p': p}),
                        error: p == null,
                      );
                    },
                    child: Text(t('导出协议数据')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final ok = await confirmDialog(
                        context,
                        title: t('清空运行日志？'),
                        content: t('清空后不可恢复，已导出的文件不受影响。'),
                        confirmText: t('清空'),
                        danger: true,
                      );
                      if (!ok) return;
                      c.clearLogs();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    child: Text(t('清空日志')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final ok = await confirmDialog(
                        context,
                        title: t('清空发送历史？'),
                        content: t('仅清除本机按键下发记录，不影响终端状态。'),
                        confirmText: t('清空'),
                        danger: true,
                      );
                      if (!ok) return;
                      c.clearSends();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                    ),
                    child: Text(t('清空发送历史')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
        child: Text(
          t('日志与收发帧为内存环形缓冲，达到上限后自动丢弃最旧记录；'
              '导出文件保存在系统「下载/文档」目录。'),
          style: AppText.meta,
        ),
      ),
    ];
  }

  Widget _metric(String k, String v) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(k, style: AppText.meta),
          const SizedBox(height: 2),
          Text(v,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  /* ------------------------------ 调试 ------------------------------ */

  List<Widget> _debug(BuildContext context, AppController c) {
    final t = c.t;
    final cfg = c.link.config;
    return <Widget>[
      SectionHead(t('调试设置')),
      AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          children: <Widget>[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('车身协议'), style: const TextStyle(fontSize: 13.5)),
              subtitle: Text(
                '${VehicleRegistry.nameOf(c.protocolMode)} · '
                '${VehicleRegistry.parsers.length} ${t('种解析器')}',
                style: AppText.meta,
              ),
              trailing: const Icon(Icons.chevron_right,
                  size: 18, color: AppColors.ink3),
              onTap: () => _pickProtocol(context, c),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('演示模式'), style: const TextStyle(fontSize: 13.5)),
              subtitle: Text(
                c.isDemo
                    ? t('当前为演示模式，数据由内置模拟终端生成')
                    : t('无真机时用内置模拟终端跑通全流程'),
                style: AppText.meta,
              ),
              trailing: SizedBox(
                height: 32,
                child: OutlinedButton(
                  onPressed: () async {
                    if (c.isDemo) {
                      await c.disconnect();
                      if (!context.mounted) return;
                      showToast(context, t('已退出演示模式'));
                    } else {
                      await c.connectDemo();
                      if (!context.mounted) return;
                      showToast(context, t('已进入演示模式'));
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(72, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: Text(c.isDemo ? t('退出') : t('进入')),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      AppCard(
        color: AppColors.surface2,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(t('协议命令配置'),
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            KvLine(
                t('请求故障码'),
                'CMD 0x${_hex(cfg.faultRequestCmd)} · '
                    '${t('类别')} 0x${_hex(cfg.faultRequestAllCat)}',
                mono: true),
            KvLine(
                t('清除故障码命令'),
                'CMD 0x${_hex(cfg.faultClearCmd)} · '
                    'Data ${cfg.faultClearData.map(_hex).join(' ')}',
                mono: true),
            KvLine(
                t('车辆设置命令'),
                'CMD 0x${_hex(cfg.paramsCmd)} · '
                    '${t('每帧 {n} 项', <String, String>{'n': '${cfg.paramsPerFrame}'})}',
                mono: true),
            KvLine(t('请求命令'), 'CMD 0x${_hex(cfg.requestCmd)}',
                mono: true),
            const SizedBox(height: 6),
            Text(
              t('协议 V1.5 已把所有帧的数据域首字节统一为 SEQ（0x04/0x05/0x06 '
                  '下行帧均携带 SEQ，上行 0x06 为车辆设置整包 19 字段）；终端另有约定时可在 '
                  'core/protocol/commands.dart 的 ProtocolConfig 中调整。'),
              style: AppText.meta,
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _pickProtocol(BuildContext context, AppController c) async {
    final t = c.t;
    final options = <String>[VehicleRegistry.auto] +
        VehicleRegistry.parsers.map((p) => p.id).toList();
    final picked = await showAppSheet<String>(
      context,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(t('选择车身协议'),
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(t('自动识别按帧结构打分，匹配不到时会给出具体原因。'),
                style: AppText.meta),
            const SizedBox(height: 10),
            ...options.map((id) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(VehicleRegistry.nameOf(id),
                      style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    id == VehicleRegistry.auto
                        ? t('按置信度自动匹配')
                        : (VehicleRegistry.byId(id)?.hint ?? ''),
                    style: AppText.meta,
                  ),
                  trailing: c.protocolMode == id
                      ? const Icon(Icons.check,
                          size: 18, color: AppColors.brand)
                      : null,
                  onTap: () => Navigator.of(context).pop(id),
                )),
          ],
        ),
      ),
    );
    if (picked != null) c.setProtocol(picked);
  }

  /* ------------------------------ 设备信息 ------------------------------ */

  List<Widget> _device(BuildContext context, AppController c) {
    final t = c.t;
    final link = c.link;
    return <Widget>[
      SectionHead(t('设备信息')),
      AppCard(
        child: Column(
          children: <Widget>[
            KvLine(t('APP 版本'), AppController.appVersion),
            KvLine(t('系统平台'), c.platformText.isEmpty ? '--' : c.platformText),
            const Divider(height: 16),
            KvLine(t('链路状态'), t(link.state.label)),
            KvLine(t('终端名称'), link.device?.displayName ?? '--'),
            KvLine(t('终端地址'), link.device?.mac ?? '--', mono: true),
            KvLine(t('终端版本'), link.version.isEmpty ? '--' : link.version),
            KvLine('MTU / ${t('写通道')}',
                '${link.mtu} / ${link.writeChar.toUpperCase()}',
                mono: true),
            KvLine(
                t('通知通道'),
                link.subscribedChars.isEmpty
                    ? '--'
                    : link.subscribedChars.join(', '),
                mono: true),
            if (link.writeFallback)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(t('写通道为回退结果（终端无 FF21），功能不受影响。'),
                    style: AppText.meta),
              ),
            const Divider(height: 16),
            KvLine(
                t('参数项 / 故障条目'),
                '${ParamCatalog.all.length} / 10'),
            if (link.state.ready)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () async {
                      final ok = await confirmDialog(
                        context,
                        title: t('重新握手？'),
                        content: t('将停止心跳并重新请求终端版本号，期间指令会短暂不可用。'),
                        confirmText: t('重新握手'),
                      );
                      if (!ok) return;
                      await c.link.rehandshake();
                      if (!context.mounted) return;
                      final connected = c.link.state == LinkState.connected;
                      showToast(
                        context,
                        connected
                            ? t('握手完成，终端版本 {v}',
                                <String, String>{'v': c.link.version})
                            : t('握手失败：{e}',
                                <String, String>{'e': c.link.lastError}),
                        error: !connected,
                      );
                    },
                    child: Text(t('重新握手')),
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  /* ------------------------------ 权限 ------------------------------ */

  List<Widget> _permission(BuildContext context, AppController c) {
    final t = c.t;
    final p = c.perms;
    final androidQ = c.platformText.toLowerCase().contains('android');
    return <Widget>[
      SectionHead(t('权限管理')),
      AppCard(
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(t('当前状态'), style: AppText.meta),
                ),
                Tag(p.text,
                    tone:
                        p.bluetoothOn && p.granted ? TagTone.ok : TagTone.warn),
              ],
            ),
            const SizedBox(height: 8),
            _permRow(t('蓝牙扫描权限'), p.bleScan, t),
            _permRow(t('蓝牙连接权限'), p.bleConnect, t),
            _permRow(
              androidQ
                  ? t('精确定位（Android 7–11 扫描必需）')
                  : t('定位权限'),
              p.location,
              t,
            ),
            _permRow(t('系统蓝牙开关'), p.bluetoothOn, t),
            const Divider(height: 18),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final ok = await c.requestPermissions();
                      if (!context.mounted) return;
                      showToast(
                        context,
                        ok
                            ? t('权限已授予')
                            : t('权限被拒绝，可到系统设置手动开启'),
                        error: !ok,
                      );
                    },
                    child: Text(t('重新申请')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => c.openAppSettings(),
                    child: Text(t('应用设置')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => c.openBluetoothSettings(),
                child: Text(t('打开系统蓝牙设置')),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
        child: Text(
          t('Android 12 及以上使用「附近的设备」权限；Android 7–11 扫描 BLE 还需定位权限并开启定位服务。'
              'iOS 需允许「蓝牙」权限，无需定位。'),
          style: AppText.meta,
        ),
      ),
    ];
  }

  Widget _permRow(
      String label, bool ok, String Function(String, [Map<String, String>?]) t) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Icon(
            ok ? Icons.check_circle_outline : Icons.remove_circle_outline,
            size: 15,
            color: ok ? AppColors.ok : AppColors.ink3,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12.5)),
          ),
          Text(ok ? t('已授予') : t('未授予'),
              style: TextStyle(
                fontSize: 11.5,
                color: ok ? AppColors.ok : AppColors.ink3,
              )),
        ],
      ),
    );
  }

  /* ------------------------------ 关于 ------------------------------ */

  List<Widget> _about(BuildContext context, AppController c) {
    final t = c.t;
    return <Widget>[
      SectionHead(t('关于')),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.brandTint,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: const Icon(Icons.pedal_bike,
                      size: 22, color: AppColors.brand),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Ride Manager',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700)),
                ),
                const Tag(AppController.appVersion, tone: TagTone.brand),
              ],
            ),
            const Divider(height: 20),
            // V2.0：关于区只保留版本号与开发方，协议依据 / 需求依据 / 技术栈等一律移除
            KvLine(t('版本号'), AppController.appVersion),
            const SizedBox(height: 10),
            Text(t('此软件由深圳市浩科智联有限公司开发'), style: AppText.meta),
          ],
        ),
      ),
    ];
  }

  static String _hex(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');
}
