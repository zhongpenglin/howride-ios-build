/// 通用组件：卡片 / 分组标题 / 标签 / 分段控件 / 开关行 / 提示条 / 空态 / 确认框
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/i18n/i18n.dart';
import 'theme.dart';

class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;
  final double radius;

  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.color,
    this.borderColor,
    this.radius = AppRadius.md,
  });

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? AppColors.line),
        boxShadow: AppTheme.shadow1,
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: content,
      ),
    );
  }
}

class SectionHead extends StatelessWidget {
  final String title;
  final String? trailing;
  final Widget? action;

  /// 紧凑模式：上下留白由 18/8 收到 10/5，用于主界面「一页显示」
  final bool dense;

  const SectionHead(this.title,
      {super.key, this.trailing, this.action, this.dense = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: dense
          ? const EdgeInsets.fromLTRB(2, 10, 2, 5)
          : const EdgeInsets.fromLTRB(2, 18, 2, 8),
      child: Row(
        children: <Widget>[
          Text(title, style: AppText.section),
          const Spacer(),
          if (trailing != null) Text(trailing!, style: AppText.meta),
          if (action != null) action!,
        ],
      ),
    );
  }
}

enum TagTone { brand, ok, warn, err, gray, info }

class Tag extends StatelessWidget {
  final String text;
  final TagTone tone;

  const Tag(this.text, {super.key, this.tone = TagTone.gray});

  Color get _fg {
    switch (tone) {
      case TagTone.brand:
        return AppColors.brand;
      case TagTone.ok:
        return AppColors.ok;
      case TagTone.warn:
        return AppColors.warn;
      case TagTone.err:
        return AppColors.danger;
      case TagTone.info:
        return AppColors.info;
      case TagTone.gray:
        return AppColors.ink3;
    }
  }

  Color get _bg {
    switch (tone) {
      case TagTone.brand:
        return AppColors.brandTint;
      case TagTone.ok:
        return AppColors.okTint;
      case TagTone.warn:
        return AppColors.warnTint;
      case TagTone.err:
        return AppColors.dangerTint;
      case TagTone.info:
        return AppColors.infoTint;
      case TagTone.gray:
        return AppColors.grayTint;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: _fg,
          height: 1.2,
        ),
      ),
    );
  }
}

/// 分段控件（对应原型的 .seg）
class SegBar extends StatelessWidget {
  final List<String> items;
  final int index;
  final ValueChanged<int> onChanged;
  final bool dense;

  const SegBar({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface3,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: List<Widget>.generate(items.length, (i) {
          final on = i == index;
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: EdgeInsets.symmetric(vertical: dense ? 6 : 8),
                decoration: BoxDecoration(
                  color: on ? AppColors.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  boxShadow: on ? AppTheme.shadow1 : null,
                ),
                child: Center(
                  child: Text(
                    items[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: dense ? 11.5 : 12.5,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                      color: on ? AppColors.ink1 : AppColors.ink2,
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class SwitchRow extends StatelessWidget {
  final String title;
  final String? hint;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? trailing;

  const SwitchRow({
    super.key,
    required this.title,
    this.hint,
    required this.value,
    this.onChanged,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: RichText(
              text: TextSpan(
                style: AppText.body,
                children: <TextSpan>[
                  TextSpan(text: title),
                  if (hint != null)
                    TextSpan(text: '  $hint', style: AppText.meta),
                ],
              ),
            ),
          ),
          if (trailing != null)
            trailing!
          else
            Transform.scale(
              scale: 0.86,
              child: Switch(
                value: value,
                onChanged: enabled ? onChanged : null,
              ),
            ),
        ],
      ),
    );
  }
}

enum BannerTone { warn, err, info }

class InfoBanner extends StatelessWidget {
  final String text;
  final BannerTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  const InfoBanner({
    super.key,
    required this.text,
    this.tone = BannerTone.warn,
    this.actionLabel,
    this.onAction,
  });

  Color get _fg {
    switch (tone) {
      case BannerTone.warn:
        return AppColors.warn;
      case BannerTone.err:
        return AppColors.danger;
      case BannerTone.info:
        return AppColors.info;
    }
  }

  Color get _bg {
    switch (tone) {
      case BannerTone.warn:
        return AppColors.warnTint;
      case BannerTone.err:
        return AppColors.dangerTint;
      case BannerTone.info:
        return AppColors.infoTint;
    }
  }

  IconData get _icon {
    switch (tone) {
      case BannerTone.warn:
        return Icons.warning_amber_rounded;
      case BannerTone.err:
        return Icons.error_outline;
      case BannerTone.info:
        return Icons.info_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
      decoration: BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: _fg.withValues(alpha: 0.18)),
      ),
      child: Row(
        children: <Widget>[
          Icon(_icon, size: 16, color: _fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: _fg, height: 1.45),
            ),
          ),
          if (actionLabel != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                foregroundColor: _fg,
              ),
              child: Text(actionLabel!,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final String title;
  final String desc;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.title,
    required this.desc,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: <Widget>[
          Text(title,
              style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink1)),
          const SizedBox(height: 6),
          Text(desc, textAlign: TextAlign.center, style: AppText.meta),
          if (actionLabel != null) ...<Widget>[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(120, 36),
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class KvLine extends StatelessWidget {
  final String label;
  final String value;
  final bool mono;

  const KvLine(this.label, this.value, {super.key, this.mono = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 92,
            child: Text(label, style: AppText.meta),
          ),
          Expanded(
            child: Text(
              value,
              style: mono
                  ? AppText.mono
                  : const TextStyle(fontSize: 12.5, color: AppColors.ink1),
            ),
          ),
        ],
      ),
    );
  }
}

/// 页面标题区（对应原型的 .page-head）
class PageHead extends StatelessWidget {
  final String title;
  final String sub;

  const PageHead({super.key, required this.title, required this.sub});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: AppText.pageTitle),
          const SizedBox(height: 6),
          Text(sub, style: AppText.pageSub),
        ],
      ),
    );
  }
}

/* ------------------------------ 交互辅助 ------------------------------ */

void showToast(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? AppColors.danger : AppColors.ink1,
      duration: const Duration(milliseconds: 1800),
      // 带 margin 时必须显式声明 floating：否则一旦某处 MaterialApp 没套 AppTheme
      // （如组件测试、嵌入式页面），SnackBar 会断言 "Margin can only be used
      // with floating behavior" 直接崩掉。
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
    ));
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String content,
  String confirmText = '确定',
  bool danger = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(title, style: const TextStyle(fontSize: 16)),
      content: Text(content, style: AppText.body),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(T('取消')),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: danger ? AppColors.danger : AppColors.brand,
          ),
          child: Text(T(confirmText)),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// 单按钮信息弹窗（导入结果、批量操作回执等需要逐条阅读的内容）
Future<void> showInfoDialog(
  BuildContext context, {
  required String title,
  required String content,
  String okText = '知道了',
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(title, style: const TextStyle(fontSize: 16)),
      content: SingleChildScrollView(
        child: Text(content, style: AppText.body),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(T(okText)),
        ),
      ],
    ),
  );
}

/// 底部弹层（详情 / 选择器）
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required Widget child,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: child,
      ),
    ),
  );
}
