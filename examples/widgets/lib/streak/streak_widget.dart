import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

typedef Streak = ({int days, int goal});

final streakWidget = FuseWidget<Streak>(
  name: 'Streak',
  url: 'streaks://streak',
  semanticLabel: (streak) => '${streak.days} of ${streak.goal} days',
  builder: (context, streak, size) {
    final ring = Expanded(
      child: CustomPaint(
        painter: _RingPainter(streak.days / streak.goal),
        child: Center(
          child: Text(
            '${streak.days}',
            style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
    if (size == FuseWidgetSize.small) return Row(children: [ring]);
    return Row(
      spacing: 16,
      children: [
        ring,
        const Expanded(
          child: Text('days in a row', style: TextStyle(fontSize: 18)),
        ),
      ],
    );
  },
);

class _RingPainter extends CustomPainter {
  const _RingPainter(this.fraction);

  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    const color = Color(0xFFF26B21);
    final paint =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 12
          ..color = color.withValues(alpha: 0.2);
    final radius = size.shortestSide / 2 - 6;
    final ring = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );
    canvas.drawArc(ring, 0, 2 * pi, false, paint);
    canvas.drawArc(ring, -pi / 2, 2 * pi * fraction, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction;
}
