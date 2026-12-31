const sky = r'''import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

enum Sky {
  sunrise([0xff6552da, 0xffb498ff, 0xffffc79a, 0xffffe6c1]),
  afternoon([0xff2267ce, 0xff7bcaff, 0xffd2f4ff, 0xfffff5cb]),
  midnight([0xff17143d, 0xff473b94, 0xffd18ec6, 0xfff7eaff]);

  const Sky(this.palette);
  final List<int> palette;
}

class Flight extends StatelessWidget {
  const Flight({super.key, required this.sky, this.altitude = .55, this.child});
  final Sky sky;
  final double altitude;
  final Widget? child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 630;
      final inset = wide ? 44.0 : 24.0;
      final stacked = !wide && child != null;
      return ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: CustomPaint(
          painter: _Landscape(
            sky,
            altitude,
            stacked: stacked,
            centered: child == null,
          ),
          child: Container(
            alignment: Alignment.centerLeft,
            constraints: BoxConstraints(minHeight: wide ? 310 : 280),
            padding: EdgeInsets.fromLTRB(
              inset,
              inset,
              inset,
              stacked ? 182 : inset,
            ),
            child: child == null
                ? null
                : FractionallySizedBox(
                    widthFactor: wide ? .56 : 1,
                    child: child,
                  ),
          ),
        ),
      );
    },
  );
}

class _Landscape extends CustomPainter {
  _Landscape(
    this.sky,
    this.altitude, {
    required this.stacked,
    required this.centered,
  });

  final Sky sky;
  final double altitude;
  final bool stacked;
  final bool centered;

  @override
  void paint(Canvas canvas, Size size) {
    final palette = sky.palette.map(Color.new).toList();
    final bounds = Offset.zero & size;
    final w = size.width, h = size.height;
    final paint = Paint();
    canvas.drawRect(
      bounds,
      paint
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: palette.take(3).toList(),
          stops: const [0, .54, .9],
        ).createShader(bounds),
    );
    paint.shader = null;

    final scale = math.min(
      w / (stacked || centered ? 400 : 720),
      stacked ? .82 : math.min(1.08, h / 295),
    );
    canvas.save();
    canvas.translate(w, h);
    canvas.scale(scale);
    final sun = Offset(-82, stacked ? -86 : -122);
    canvas.drawCircle(sun, 66, paint..color = const Color(0x20ffffff));
    canvas.drawCircle(sun, 52, paint..color = palette.last);
    canvas.restore();

    // The ridges span the full width, even in a narrow window.
    canvas.save();
    canvas.translate(0, h);
    canvas.scale(w / 800, scale);
    void ridge(int color, List<Offset> points) {
      canvas.drawPath(
        Path()..addPolygon([
          const Offset(0, 0),
          ...points,
          const Offset(800, 0),
        ], true),
        paint..color = Color(color),
      );
    }

    ridge(0xffab8cdf, const [
      Offset(0, -66),
      Offset(86, -52),
      Offset(172, -68),
      Offset(277, -38),
      Offset(370, -80),
      Offset(479, -57),
      Offset(595, -106),
      Offset(710, -69),
      Offset(800, -126),
    ]);
    ridge(0xff8665c8, const [
      Offset(0, -24),
      Offset(106, -52),
      Offset(251, -24),
      Offset(378, -46),
      Offset(501, -29),
      Offset(609, -73),
      Offset(676, -58),
      Offset(800, -105),
    ]);
    ridge(0xff5c44ad, const [
      Offset(0, -60),
      Offset(116, -31),
      Offset(284, -16),
      Offset(440, -37),
      Offset(534, -28),
      Offset(686, -48),
      Offset(800, -86),
    ]);
    ridge(0xff44318d, const [
      Offset(0, -36),
      Offset(95, -21),
      Offset(175, -12),
      Offset(392, -4),
      Offset(633, -23),
      Offset(800, -57),
    ]);
    canvas.restore();

    if (!centered) {
      canvas.drawRect(
        bounds,
        paint
          ..shader = LinearGradient(
            begin: stacked ? Alignment.topCenter : Alignment.centerLeft,
            end: stacked ? Alignment.bottomCenter : Alignment.centerRight,
            colors: [
              palette.first,
              palette.first.withAlpha(220),
              palette.first.withAlpha(0),
            ],
            stops: const [0, .36, .79],
          ).createShader(bounds),
      );
      paint.shader = null;
    }

    canvas.translate(
      centered ? w / 2 : w - 170 * scale,
      centered
          ? (h - 84 * scale) * (1 - altitude) + 86 * scale * altitude
          : h - (stacked ? 138 : 187) * scale,
    );
    canvas.scale(stacked ? scale * .8 : scale);
    final trail = Path()
      ..moveTo(-345, 126)
      ..cubicTo(-256, 61, -126, 146, -138, 79)
      ..cubicTo(-148, 31, -228, 94, -156, 94)
      ..quadraticBezierTo(-110, 94, -47, 42);
    final line = trail.computeMetrics().first;
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xcaffffff);
    for (double i = 0; i < line.length; i += 11) {
      canvas.drawPath(line.extractPath(i, i + 4), paint);
    }
    paint.style = PaintingStyle.fill;
    void sparkle(double x, double y, double r) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x, y, x + r * .72, y)
          ..quadraticBezierTo(x, y, x, y + r)
          ..quadraticBezierTo(x, y, x - r * .72, y)
          ..quadraticBezierTo(x, y, x, y - r),
        paint,
      );
    }

    sparkle(-133, -27, 12);
    sparkle(-110, -54, 5);
    sparkle(114, -18, 8);
    sparkle(76, 48, 10);
    sparkle(-54, 69, 5);

    const nose = Offset(91, -66);
    const fold = Offset(-34, 20);
    const tail = Offset(-28, 65);
    void wing(int color, Offset a, Offset b) {
      canvas.drawPath(
        Path()..addPolygon([nose, a, b], true),
        paint..color = Color(color),
      );
    }

    wing(0xff7255d0, fold, tail);
    wing(0xff433187, tail, const Offset(4, 27));
    wing(0xffffffff, const Offset(-102, -12), fold);
    wing(0xffebe6ff, const Offset(-15, 29), const Offset(34, 59));
  }

  @override
  bool shouldRepaint(_Landscape old) =>
      old.sky != sky ||
      old.altitude != altitude ||
      old.stacked != stacked ||
      old.centered != centered;
}
''';
