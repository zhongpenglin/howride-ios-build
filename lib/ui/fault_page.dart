/// P05 故障诊断：读取 / 清除故障码，故障列表与排查详情
///
/// 数据链路：APP 下发「请求故障码」→ 终端按帧上报（类别 + 代码）
/// → 与本地知识库 [FaultCatalog] 匹配 → 展示排查建议。
///
/// 协议只定义「类别 + 代码」，没有 E 码概念；匹配不到的代码不会丢弃，
/// 而是按类别给出可参考的排查条目（见《交付说明》第 4.3 节）。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/i18n/i18n.dart';
import '../core/model/fault_def.dart';
import '../core/model/link_state.dart';
import '../core/protocol/commands.dart';
import '../core/service/app_controller.dart';
import 'theme.dart';
import 'widgets.dart';

class FaultPage extends StatelessWidget {
  const FaultPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final ready = c.link.state.ready;

    return Scaffold(
      appBar: AppBar(
        title: Text(T('故障诊断')),
        actions: <Widget>[
          IconButton(
            tooltip: T('清除故障码'),
            onPressed: ready ? () => _clear(context, c) : null,
            icon: const Icon(Icons.delete_sweep_outlined, size: 20),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: <Widget>[
          PageHead(
            title: T('故障诊断'),
            sub: T('读取终端当前故障码，按知识库给出可能原因与排查步骤。'),
          ),
          if (!ready)
            InfoBanner(
              text: c.link.state.isBusy
                  ? T('正在{state}，请稍候…',
                      <String, String>{'state': T(c.link.state.label)})
                  : T('未连接设备，无法读取故障码。可返回主页连接终端或使用演示设备。'),
              tone: BannerTone.warn,
            ),
          _controlCard(context, c, ready),
          SectionHead(T('故障列表')),
          if (c.faultReading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 26),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
            )
          else if (!c.faultLoaded)
            EmptyState(
              title: T('尚未读取'),
              desc: T('点击上方「读取故障码」，APP 会下发请求并汇总终端上报的故障'),
            )
          else if (c.faults.isEmpty)
            EmptyState(
              title: T('当前无故障'),
              desc: T('终端未上报任何故障码；如怀疑异常，可复测一次或查看运行日志'),
            )
          else
            ...c.faults.asMap().entries.map(
                  (e) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _faultTile(context, c, e.key + 1, e.value),
                  ),
                ),
          if (c.faultLoaded && c.faults.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => _clear(context, c),
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: Text(T('清除故障码')),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              T('故障码由终端上报，清除指令仅通知终端清理记录，不会修复实际故障；' '同一故障在原因未排除时会再次出现。'),
              style: AppText.meta,
            ),
          ),
        ],
      ),
    );
  }

  /* ------------------------------ 读取控制 ------------------------------ */

  Widget _controlCard(BuildContext context, AppController c, bool ready) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(T('终端故障码'), style: AppText.meta),
                    const SizedBox(height: 3),
                    Text(
                      !c.faultLoaded
                          ? T('未读取')
                          : (c.faults.isEmpty
                              ? T('无故障')
                              : T('{n} 条故障',
                                  <String, String>{'n': '${c.faults.length}'})),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              Tag(
                c.faultReading ? T('读取中') : (c.faults.isEmpty ? T('正常') : T('异常')),
                tone: c.faultReading
                    ? TagTone.brand
                    : (c.faults.isEmpty && c.faultLoaded
                        ? TagTone.ok
                        : TagTone.err),
              ),
            ],
          ),
          const Divider(height: 20),
          Row(
            children: <Widget>[
              Expanded(
                child: KvLine(T('最后读取'), c.faultLoaded ? c.faultTime : '--'),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: ready ? () => _clear(context, c) : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                  ),
                  child: Text(T('清除故障码')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: (!ready || c.faultReading)
                      ? null
                      : () => _read(context, c),
                  child: Text(c.faultReading ? T('读取中…') : T('读取故障码')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _read(BuildContext context, AppController c) async {
    final err = await c.readFaults();
    if (!context.mounted) return;
    if (err != null) {
      showToast(context, err, error: true);
      return;
    }
    showToast(
      context,
      c.faults.isEmpty
          ? T('读取完成，终端未上报故障码')
          : T('读取完成，共 {n} 条故障',
              <String, String>{'n': '${c.faults.length}'}),
    );
  }

  Future<void> _clear(BuildContext context, AppController c) async {
    if (!c.link.state.ready) {
      showToast(context, T('未连接设备，清除指令未下发'), error: true);
      return;
    }
    final ok = await confirmDialog(
      context,
      title: T('清除终端故障码？'),
      content: T('清除后终端故障记录会被清空，实际故障原因不会因此消失。' '建议先记录或导出当前故障再清除。'),
      confirmText: T('清除'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final err = await c.clearFaults();
    if (!context.mounted) return;
    showToast(context, err ?? T('清除指令已下发'), error: err != null);
  }

  /* ------------------------------ 列表项 ------------------------------ */

  Widget _faultTile(
      BuildContext context, AppController c, int index, FaultItem item) {
    final color = _severityColor(item.severity);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(0, 0, 12, 0),
      onTap: () => showAppSheet<void>(
        context,
        child: _FaultDetailSheet(item: item, index: index, c: c),
      ),
      // 左侧色条需要纵向填满，但列表项高度不确定：先用 IntrinsicHeight
      // 给 Row 一个确定高度，否则 stretch 在无界高度下会断言失败。
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 左侧严重度色条：一眼区分严重 / 一般 / 提示
            Container(
              width: 4,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(AppRadius.md),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 0, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(item.displayCode,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: color,
                            )),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Tag(T(item.severity.label),
                            tone: _severityTone(item.severity)),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(item.desc,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.meta),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        Tag(T('协议 0x{c} / 0x{d}', <String, String>{
                          'c': _hex2(item.category),
                          'd': _hex2(item.code),
                        })),
                        const SizedBox(width: 6),
                        Tag(T(item.categoryName), tone: TagTone.info),
                        const Spacer(),
                        Text(T('详情 ›'), style: AppText.meta),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _hex2(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');

  static Color _severityColor(FaultSeverity s) {
    switch (s) {
      case FaultSeverity.high:
        return AppColors.danger;
      case FaultSeverity.mid:
        return AppColors.warn;
      case FaultSeverity.low:
        return AppColors.info;
    }
  }

  static TagTone _severityTone(FaultSeverity s) {
    switch (s) {
      case FaultSeverity.high:
        return TagTone.err;
      case FaultSeverity.mid:
        return TagTone.warn;
      case FaultSeverity.low:
        return TagTone.info;
    }
  }
}

/* ------------------------------ 详情弹层 ------------------------------ */

class _FaultDetailSheet extends StatelessWidget {
  final FaultItem item;
  final int index;
  final AppController c;

  const _FaultDetailSheet({
    required this.item,
    required this.index,
    required this.c,
  });

  @override
  Widget build(BuildContext context) {
    final def = item.def;
    final suggestions =
        def == null ? c.suggestionsFor(item) : <FaultDef>[];

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 22),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(item.displayCode,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: FaultPage._severityColor(item.severity),
                            )),
                        const SizedBox(width: 8),
                        Tag(T(item.severity.label),
                            tone: FaultPage._severityTone(item.severity)),
                        const SizedBox(width: 6),
                        Tag(T(item.categoryName), tone: TagTone.info),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(item.name,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(item.desc, style: AppText.body),
          if (def != null) ...<Widget>[
            const SizedBox(height: 12),
            AppCard(
              color: AppColors.surface2,
              child: Column(
                children: <Widget>[
                  KvLine(T('故障类别'), def.category),
                  KvLine(T('严重等级'), T(def.severity.label)),
                  KvLine(T('触发条件'), def.when),
                  KvLine(T('关联参数'), def.params),
                  KvLine(
                      T('协议编码'),
                      '0x${FaultPage._hex2(item.category)} / '
                          '0x${FaultPage._hex2(item.code)}',
                      mono: true),
                ],
              ),
            ),
            SectionHead(T('可能原因')),
            _bullets(def.causes, AppColors.warn),
            SectionHead(T('排查步骤')),
            _steps(def.steps),
          ] else ...<Widget>[
            InfoBanner(
              text: T(
                  '终端上报的代码（类别 0x{c} / 代码 0x{d}）未在本地知识库登记，以下按同类别故障给出通用排查方向。',
                  <String, String>{
                'c': FaultPage._hex2(item.category),
                'd': FaultPage._hex2(item.code),
              }),
              tone: BannerTone.warn,
            ),
            if (suggestions.isEmpty)
              EmptyState(
                title: T('暂无同类参考'),
                desc: T('该类别下还没有可参考的排查条目，请结合终端手册或联系厂家确认'),
              )
            else
              ...suggestions.map(
                (s) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    color: AppColors.surface2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('${s.code} ${s.name}',
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(s.desc, style: AppText.meta),
                        const SizedBox(height: 6),
                        Text(T('关联参数：{p}',
                            <String, String>{'p': s.params}),
                            style: AppText.meta),
                      ],
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 18),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    await c.exportLogs();
                    if (!context.mounted) return;
                    showToast(context, T('运行日志已导出'));
                  },
                  child: Text(T('导出运行日志')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bullets(List<String> items, Color color) {
    return AppCard(
      color: AppColors.surface2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: items
            .map(
              (t) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 5, right: 8),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(t,
                          style: const TextStyle(fontSize: 12.5, height: 1.5)),
                    ),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _steps(List<String> items) {
    return AppCard(
      color: AppColors.surface2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: items.asMap().entries.map((e) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 18,
                  height: 18,
                  margin: const EdgeInsets.only(right: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.brandTint,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '${e.key + 1}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.brand,
                      height: 1.1,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(e.value,
                      style: const TextStyle(fontSize: 12.5, height: 1.5)),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// 供表格/日志复用的故障类别名（避免页面里重复写映射）
String faultCategoryLabel(int category) => FaultCategory.nameOf(category);
