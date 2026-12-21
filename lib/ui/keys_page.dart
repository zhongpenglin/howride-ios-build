/// P03 按键操作：8 个基本按键 + 设备绑定/解绑 + 复位，含二次确认与发送历史
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/i18n/i18n.dart';
import '../core/model/link_state.dart';
import '../core/model/log_entry.dart';
import '../core/protocol/commands.dart';
import '../core/service/app_controller.dart';
import '../core/vehicle/vehicle_registry.dart';
import 'theme.dart';
import 'widgets.dart';

class KeysPage extends StatefulWidget {
  const KeysPage({super.key});

  @override
  State<KeysPage> createState() => _KeysPageState();
}

class _KeysPageState extends State<KeysPage> {
  int _tab = 0;

  List<List<Object>> get _keys => <List<Object>>[
    <Object>[CtrlAction.powerOn, T('开机'), Icons.power_settings_new, false],
    <Object>[CtrlAction.powerOff, T('关机'), Icons.power_off, true],
    <Object>[CtrlAction.walk, T('推行模式'), Icons.directions_walk, false],
    <Object>[CtrlAction.headlight, T('大灯开关'), Icons.lightbulb_outline, false],
    <Object>[CtrlAction.cruise, T('定速巡航'), Icons.speed, false],
    <Object>[CtrlAction.gearUp, T('档位 +'), Icons.add_circle_outline, false],
    <Object>[CtrlAction.gearDown, T('档位 −'), Icons.remove_circle_outline, false],
    <Object>[CtrlAction.horn, T('喇叭'), Icons.volume_up_outlined, false],
    <Object>[CtrlAction.bind, T('设备绑定'), Icons.link, false],
    <Object>[CtrlAction.unbind, T('设备解绑'), Icons.link_off, false],
  ];

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final ready = c.link.state.ready;

    return Scaffold(
      appBar: AppBar(title: Text(T('按键操作'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: <Widget>[
          PageHead(
            title: T('按键操作'),
            sub: T('按当前协议下发指令，单次下发，不提供长按连发。'),
          ),
          if (!ready)
            InfoBanner(
              text: c.link.state.isBusy
                  ? T('正在{state}，请稍候…',
                      <String, String>{'state': T(c.link.state.label)})
                  : T('未连接设备，点击按键会提示「未下发」，不会伪造执行结果。'),
              tone: BannerTone.warn,
              actionLabel: T('去连接'),
              onAction: () => Navigator.of(context).pop(),
            ),
          AppCard(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(T('当前协议'), style: AppText.meta),
                      const SizedBox(height: 2),
                      Text(VehicleRegistry.nameOf(c.protocolMode),
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => _pickProtocol(context, c),
                  child: Text(T('切换协议')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SegBar(
            items: <String>[T('基本按键'), T('自定义'), T('发送历史')],
            index: _tab,
            onChanged: (i) => setState(() => _tab = i),
          ),
          const SizedBox(height: 12),
          if (_tab == 0)
            _basicPanel(context, c)
          else if (_tab == 1)
            _customPanel(context)
          else
            _historyPanel(context, c),
        ],
      ),
    );
  }

  /* ------------------------------ 基本按键 ------------------------------ */

  Widget _basicPanel(BuildContext context, AppController c) {
    return Column(
      children: <Widget>[
        LayoutBuilder(
          builder: (ctx, cons) {
            final w = (cons.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _keys.map((k) {
                return SizedBox(
                  width: w,
                  child: _keyButton(
                    context,
                    c,
                    action: k[0] as int,
                    name: k[1] as String,
                    icon: k[2] as IconData,
                    confirm: k[3] as bool,
                  ),
                );
              }).toList(),
            );
          },
        ),
        const SizedBox(height: 10),
        AppCard(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          onTap: () => _press(context, c, CtrlAction.reset, T('复位'), true),
          child: Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppColors.dangerTint,
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: const Icon(Icons.restart_alt,
                    size: 18, color: AppColors.danger),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(T('复位（扩展命令）'),
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(T('CMD 0x03 · 0xF0 · 需确认'), style: AppText.mono),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: AppColors.ink3),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10, left: 2, right: 2),
          child: Text(
            T('当前版本为单次下发，不提供长按连发；关机与复位会影响终端运行，需二次确认。'),
            style: AppText.meta,
          ),
        ),
      ],
    );
  }

  Widget _keyButton(
    BuildContext context,
    AppController c, {
    required int action,
    required String name,
    required IconData icon,
    required bool confirm,
  }) {
    final ready = c.link.state.ready;
    final danger = confirm;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      onTap: () => _press(context, c, action, name, confirm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon,
                  size: 20, color: danger ? AppColors.danger : AppColors.brand),
              const Spacer(),
              if (confirm) Tag(T('需确认'), tone: TagTone.warn),
            ],
          ),
          const SizedBox(height: 10),
          Text(name,
              style:
                  const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(
              'CMD 0x03 · 0x${action.toRadixString(16).toUpperCase().padLeft(2, '0')}',
              style: AppText.mono),
          if (!ready)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(T('未连接，点击仅提示'), style: AppText.meta),
            ),
        ],
      ),
    );
  }

  Future<void> _press(
    BuildContext context,
    AppController c,
    int action,
    String name,
    bool confirm,
  ) async {
    if (!c.link.state.ready) {
      c.logAction(T('按键'), T('{name} 未下发：设备未连接', <String, String>{'name': name}),
          level: LogLevel.warn);
      showToast(context, T('未连接设备，{name} 指令未下发', <String, String>{'name': name}),
          error: true);
      return;
    }
    if (confirm) {
      final ok = await confirmDialog(
        context,
        title: T('确认执行「{name}」？', <String, String>{'name': name}),
        content: action == CtrlAction.reset
            ? T('复位会让终端恢复初始状态，正在进行的操作会被中断。')
            : T('关机后终端将停止输出，需要重新上电才能继续调试。'),
        confirmText: name,
        danger: true,
      );
      if (!ok) return;
    }
    final err = await c.sendKey(action);
    if (!context.mounted) return;
    showToast(
      context,
      err ??
          T('{name} 已下发{note}', <String, String>{
            'name': name,
            'note': c.isDemo ? T('（演示）') : '',
          }),
      error: err != null,
    );
  }

  /* ------------------------------ 自定义 ------------------------------ */

  Widget _customPanel(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(T('自定义按键'),
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            T('自定义命令、图标与发送内容属后续增强能力，当前版本未实现；' '八个基本按键与复位命令的动作码由协议固定。'),
            style: AppText.meta,
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: null,
            child: Text(T('新增按键（未开放）')),
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 发送历史 ------------------------------ */

  Widget _historyPanel(BuildContext context, AppController c) {
    if (c.sends.isEmpty) {
      return EmptyState(
        title: T('暂无发送记录'),
        desc: T('下发按键后在此查看时间、命令与结果'),
      );
    }
    return Column(
      children: <Widget>[
        ...c.sends.map((s) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text('${s.name}${s.demo ? '（演示）' : ''}',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text('${s.timeText} · ${s.hex}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.mono),
                        ],
                      ),
                    ),
                    Tag(s.ok ? T('成功') : T('失败'),
                        tone: s.ok ? TagTone.ok : TagTone.err),
                  ],
                ),
              ),
            )),
        OutlinedButton(
          onPressed: () async {
            final ok = await confirmDialog(
              context,
              title: T('清空发送历史？'),
              content: T('清空后不可恢复，已导出的文件不受影响。'),
              confirmText: T('清空'),
              danger: true,
            );
            if (!ok) return;
            c.clearSends();
          },
          child: Text(T('清空历史')),
        ),
      ],
    );
  }

  /* ------------------------------ 协议选择 ------------------------------ */

  Future<void> _pickProtocol(BuildContext context, AppController c) async {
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
            Text(T('选择车身协议'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(T('自动识别按帧结构打分，匹配不到时会提示具体原因。'), style: AppText.meta),
            const SizedBox(height: 10),
            ...options.map((id) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(VehicleRegistry.nameOf(id),
                      style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    id == VehicleRegistry.auto
                        ? T('按置信度自动匹配')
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
}
