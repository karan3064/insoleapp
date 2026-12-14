import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_palette.dart';

/// Freezing-of-Gait status card + live freeze-index sparkline, shared by
/// both devices that run `FreezeIndexDetector` (insole: pressure signal,
/// pod: accelerometer magnitude -- spec's fog_detection capability, marked
/// "pressure" / "acceleration" per device). Pulled out of GatherScreen's
/// `_LiveAiMonitorBar` so the pod doesn't duplicate this UI; the insole's
/// screen composes this with its own ensemble-screening badge underneath,
/// since that model is insole-only.
class FreezeMonitorCard extends StatelessWidget {
  final bool isFreezing;
  final bool isCueingActive;
  final List<double> freezeHistory;
  final String activeMessage;
  final String cueingMessage;
  final String monitoringMessage;

  /// Rendered inside the same bordered/tinted box, below the sparkline --
  /// e.g. the insole's live ensemble-screening badge, which isn't a
  /// separate card of its own.
  final Widget? footer;

  const FreezeMonitorCard({
    super.key,
    required this.isFreezing,
    required this.freezeHistory,
    this.isCueingActive = false,
    this.activeMessage = 'Possible freezing-of-gait signal detected',
    this.cueingMessage = 'Possible freeze detected -- rhythmic pulse cueing active to help you keep walking',
    this.monitoringMessage = 'AI monitoring active -- analyzing freeze-of-gait signal in real time',
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = isFreezing ? AppColors.warning : AppColors.primary;
    final text = isFreezing ? (isCueingActive ? cueingMessage : activeMessage) : monitoringMessage;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: isFreezing ? 1.0 : 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isFreezing ? Icons.warning_amber_rounded : Icons.auto_awesome,
                color: color,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
              ),
              if (isCueingActive) Icon(Icons.vibration, color: color),
            ],
          ),
          if (freezeHistory.length >= 2) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  'Freeze-index signal',
                  style: TextStyle(color: p.textSecondary, fontSize: 11, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  freezeHistory.last.toStringAsFixed(2),
                  style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 36,
              width: double.infinity,
              child: CustomPaint(
                painter: FreezeSparklinePainter(values: freezeHistory, lineColor: color),
              ),
            ),
          ],
          if (footer != null) ...[
            const SizedBox(height: 10),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// Minimal hand-rolled line sparkline -- no charting package needed for a
/// handful of points redrawn every ~400ms. Draws the most recent
/// [values] left-to-right, auto-scaled to the window's own min/max rather
/// than a fixed axis, since the freeze index's useful range shifts a lot
/// between standing still and mid-freeze.
class FreezeSparklinePainter extends CustomPainter {
  final List<double> values;
  final Color lineColor;
  const FreezeSparklinePainter({required this.values, required this.lineColor});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;

    final maxV = values.reduce(math.max);
    final minV = values.reduce(math.min);
    final span = (maxV - minV).abs() < 1e-6 ? 1.0 : (maxV - minV);

    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = values.length == 1 ? 0.0 : size.width * i / (values.length - 1);
      final normalized = (values[i] - minV) / span;
      final y = size.height - (normalized * size.height);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final linePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);

    final dotPaint = Paint()..color = lineColor;
    final lastX = size.width;
    final lastNormalized = (values.last - minV) / span;
    final lastY = size.height - (lastNormalized * size.height);
    canvas.drawCircle(Offset(lastX, lastY), 3, dotPaint);
  }

  @override
  bool shouldRepaint(covariant FreezeSparklinePainter oldDelegate) =>
      !identical(oldDelegate.values, values) || oldDelegate.lineColor != lineColor;
}
