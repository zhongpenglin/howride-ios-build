/// 扫描动效组件：雷达 + 进度条
///
/// 移植自参考实现（仪表APP调试工具 V3.0.2）的 [ScanRadar] / [ScanProgress]，
/// 只把颜色换成当前工程的主题令牌，动画行为保持一致：
/// * 扫描中：两道速度不同的旋转弧 + 三个相位错开的扩散脉冲环；
/// * 停止后：动画立即停止并归位成静态圆环，不空转耗电。
library;

import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'theme.dart';

class ScanRadar extends StatefulWidget {
  final bool active;
  final double size;
  final Widget? center;

  const ScanRadar({
    super.key,
    required this.active,
    this.size = 132,
    this.center,
  });

  @override
  State<ScanRadar> createState() => _ScanRadarState();
}

class _ScanRadarState extends State<ScanRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant ScanRadar old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          return CustomPaint(
            painter: _RadarPainter(progress: _c.value, active: widget.active),
            child: Center(
              child: widget.center ??
                  Icon(
                    widget.active ? Icons.bluetooth_searching : Icons.bluetooth,
                    size: widget.size * 0.28,
                    color: widget.active ? AppColors.brand : AppColors.ink3,
                  ),
            ),
          );
        },
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double progress;
  final bool active;

  _RadarPainter({required this.progress, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final maxR = size.width / 2;
    final coreR = maxR * 0.62;

    // 静态底环
    canvas.drawCircle(
      c,
      coreR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AppColors.line,
    );

    if (!active) {
      canvas.drawCircle(
        c,
        coreR,
        Paint()..color = AppColors.brand.withValues(alpha: 0.06),
      );
      return;
    }

    // 中心淡底
    canvas.drawCircle(
      c,
      coreR,
      Paint()..color = AppColors.brand.withValues(alpha: 0.08),
    );

    // 扩散脉冲环：三个相位错开的圆
    for (var i = 0; i < 3; i++) {
      final p = (progress + i / 3) % 1.0;
      final r = coreR + (maxR - coreR) * p;
      final alpha = (1 - p) * 0.45;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = AppColors.brand.withValues(alpha: alpha.clamp(0.0, 1.0)),
      );
    }

    // 旋转弧线（两道，速度相反方向错开）
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(progress * 2 * math.pi);
    final arcRect = Rect.fromCircle(center: Offset.zero, radius: coreR + 4);
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = AppColors.brand;
    canvas.drawArc(arcRect, 0, math.pi * 0.42, false, arcPaint);
    canvas.drawArc(
      arcRect,
      math.pi,
      math.pi * 0.22,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = AppColors.brand.withValues(alpha: 0.4),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RadarPainter old) =>
      old.progress != progress || old.active != active;
}

/// 扫描进度条 + 状态文案
class ScanProgress extends StatelessWidget {
  final double progress;
  final String label;
  final String? sub;

  const ScanProgress({
    super.key,
    required this.progress,
    required this.label,
    this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.ink1,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '${(progress * 100).round()}%',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.brand,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: AppColors.line,
            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.brand),
          ),
        ),
        if (sub != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(sub!,
              style: const TextStyle(fontSize: 11.5, color: AppColors.ink2)),
        ],
      ],
    );
  }
}
