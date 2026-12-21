/// 日志面板：来源/级别筛选、关键字搜索、记录开关、TXT 导出与分享
///
/// 结构与交互对齐参考实现：右上角菜单 = 分享日志（TXT 文件）/ 保存为 TXT / 清空日志，
/// 顶部两枚下拉做来源与级别筛选，下面是搜索框、条数与记录开关、日志列表。
///
/// V2.0 起不再有独立的「日志打印」页面入口：主界面移除了该模块卡片，
/// 日志功能只作为「工厂模式 → 日志打印」页签使用（见 `vendor_page.dart`），
/// 因此这里只保留可嵌入的 [LogPanel] 与 [LogMenuButton]。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/model/log_entry.dart';
import '../core/service/app_controller.dart';
import 'theme.dart';
import 'widgets.dart';

/// 右上角「分享 / 保存 / 清空」菜单
class LogMenuButton extends StatefulWidget {
  final AppController c;
  const LogMenuButton({super.key, required this.c});

  @override
  State<LogMenuButton> createState() => _LogMenuButtonState();
}

class _LogMenuButtonState extends State<LogMenuButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final t = c.t;
    return PopupMenuButton<String>(
      icon: _busy
          ? const SizedBox(
              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.ios_share),
      tooltip: t('分享日志'),
      onSelected: (v) async {
        switch (v) {
          case 'share':
            if (c.logs.isEmpty) {
              showToast(context, t('日志为空，请先产生一些记录'), error: true);
              return;
            }
            setState(() => _busy = true);
            final ok = await c.shareLogs();
            if (!context.mounted) return;
            setState(() => _busy = false);
            if (!ok) {
              showToast(context, t('分享失败：{e}', <String, String>{'e': '-'}),
                  error: true);
            }
            break;
          case 'save':
            final path = await c.exportLogs();
            if (!context.mounted) return;
            showToast(
              context,
              path == null
                  ? t('导出失败，请检查存储权限')
                  : t('日志已保存：{p}', <String, String>{'p': path}),
              error: path == null,
            );
            break;
          case 'clear':
            final ok = await confirmDialog(
              context,
              title: t('清空运行日志？'),
              content: t('清空后不可恢复，已导出的文件不受影响。'),
              confirmText: t('清空'),
              danger: true,
            );
            if (!ok) return;
            c.clearLogs();
            break;
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'share',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.share_outlined, size: 18),
            title: Text(t('分享日志')),
          ),
        ),
        PopupMenuItem<String>(
          value: 'save',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.save_alt, size: 18),
            title: Text(t('保存为 TXT')),
          ),
        ),
        PopupMenuItem<String>(
          value: 'clear',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.delete_outline, size: 18),
            title: Text(t('清空日志')),
          ),
        ),
      ],
    );
  }
}

/// 日志主体（可嵌入任意容器）
class LogPanel extends StatefulWidget {
  final EdgeInsets padding;

  /// 是否显示顶部说明（独立页面显示，页签内不重复）
  final bool showHeader;

  const LogPanel({
    super.key,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 0),
    this.showHeader = true,
  });

  @override
  State<LogPanel> createState() => _LogPanelState();
}

class _LogPanelState extends State<LogPanel> {
  String _source = '';
  String _level = '';
  String _kw = '';
  final TextEditingController _kwCtrl = TextEditingController();

  @override
  void dispose() {
    _kwCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = c.t;
    final all = c.logs;
    final list = c.filteredLogs(source: _source, level: _level, keyword: _kw);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (widget.showHeader)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: PageHead(
              title: t('日志打印'),
              sub: t('应用运行日志，可导出 TXT 或直接分享；终端日志（0x03）单独保存在 mcudebug 文件'),
            ),
          ),
        Padding(
          padding: widget.padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _dropdown(
                      value: _source,
                      hint: t('全部来源'),
                      items: <String>['', ...LogSource.all],
                      labelOf: (v) => v.isEmpty ? t('全部来源') : t(v),
                      onChanged: (v) => setState(() => _source = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 118,
                    child: _dropdown(
                      value: _level,
                      hint: t('全部级别'),
                      items: const <String>['', 'INFO', 'WARN', 'ERROR', 'DEBUG'],
                      labelOf: (v) => v.isEmpty ? t('全部级别') : v,
                      onChanged: (v) => setState(() => _level = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  LogMenuButton(c: c),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _kwCtrl,
                onChanged: (v) => setState(() => _kw = v),
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: t('搜索日志内容'),
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _kw.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _kwCtrl.clear();
                            setState(() => _kw = '');
                          },
                          icon: const Icon(Icons.close, size: 16),
                        ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Text(
                    t('共 {n} 条 / 总计 {t} 条', <String, String>{
                      'n': '${list.length}',
                      't': '${all.length}',
                    }),
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.ink2),
                  ),
                  const Spacer(),
                  Switch(
                    value: c.logEnabled,
                    onChanged: (v) => c.logEnabled = v,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  Text(t('记录'),
                      style: const TextStyle(
                          fontSize: 11.5, color: AppColors.ink2)),
                ],
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: EmptyState(
                    title: t('暂无日志'),
                    desc: t('日志为空，请先产生一些记录'),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                      widget.padding.left, 0, widget.padding.right, 24),
                  itemCount: list.length,
                  itemBuilder: (context, i) => _logTile(c, list[i]),
                ),
        ),
      ],
    );
  }

  Widget _dropdown({
    required String value,
    required String hint,
    required List<String> items,
    required String Function(String) labelOf,
    required ValueChanged<String> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      isDense: true,
      decoration: InputDecoration(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      items: items
          .map((e) => DropdownMenuItem<String>(
                value: e,
                child: Text(labelOf(e),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5)),
              ))
          .toList(),
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  Color _levelColor(LogLevel l) {
    switch (l) {
      case LogLevel.warn:
        return AppColors.warn;
      case LogLevel.error:
        return AppColors.danger;
      case LogLevel.debug:
        return AppColors.ink3;
      case LogLevel.info:
        return AppColors.brand;
    }
  }

  Widget _logTile(AppController c, LogEntry l) {
    final color = _levelColor(l.level);
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Tag(l.level.tag,
                  tone: l.level == LogLevel.error
                      ? TagTone.err
                      : (l.level == LogLevel.warn
                          ? TagTone.warn
                          : (l.level == LogLevel.debug
                              ? TagTone.gray
                              : TagTone.brand))),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '${c.t(l.source)} · ${c.t(l.module)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: color),
                ),
              ),
              const Spacer(),
              Text(l.timeText,
                  style: const TextStyle(
                      fontSize: 10.5, color: AppColors.ink3)),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            l.message,
            style: const TextStyle(
                fontSize: 12, color: AppColors.ink1, height: 1.45),
          ),
        ],
      ),
    );
  }
}
