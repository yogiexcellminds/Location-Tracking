import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Two places with a dashed way between them.
class RouteIcon extends StatelessWidget {
  const RouteIcon({this.size = 24, this.color, super.key});

  final double size;

  /// That of the icons around it without one.
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _RoutePainter(color ?? IconTheme.of(context).color ?? Brand.cyan),
  );
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    void pin(double x, double y) {
      final shape = Path()
        ..fillType = PathFillType.evenOdd
        ..moveTo(x, y)
        ..cubicTo(x - 2.6, y - 3.2, x - 3.8, y - 4.8, x - 3.8, y - 6.8)
        ..arcToPoint(Offset(x + 3.8, y - 6.8), radius: const Radius.circular(3.8))
        ..cubicTo(x + 3.8, y - 4.8, x + 2.6, y - 3.2, x, y)
        ..addOval(Rect.fromCircle(center: Offset(x, y - 6.8), radius: 1.4));
      canvas.drawPath(shape, Paint()..color = color);
    }

    pin(5.5, 19);
    pin(18, 12);
    final way = Path()
      ..moveTo(15.5, 13.6)
      ..lineTo(13.4, 13.6)
      ..arcToPoint(const Offset(13.4, 17.6), radius: const Radius.circular(2), clockwise: false)
      ..lineTo(17.6, 17.6)
      ..arcToPoint(const Offset(17.6, 21.6), radius: const Radius.circular(2))
      ..lineTo(5.5, 21.6);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final part in way.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 3.2) {
        canvas.drawPath(part.extractPath(at, at + 2.1), line);
      }
    }
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.color != color;
}

/// A place that is crossed out: no location is recorded.
class PinOff extends StatelessWidget {
  const PinOff({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: const _Slash(),
    child: Icon(Icons.location_on_outlined, size: 56, color: Tones.of(context).off.strong),
  );
}

class _Slash extends CustomPainter {
  const _Slash();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    Offset(size.width * 0.12, size.height * 0.14),
    Offset(size.width * 0.88, size.height * 0.86),
    Paint()
      ..color = const Color(0xFFF87171)
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round,
  );

  @override
  bool shouldRepaint(_Slash old) => false;
}

/// The glowing sign of the app: a place with rings around its foot.
class GlowingPin extends StatelessWidget {
  const GlowingPin({super.key});

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(size: Size(96, 116), painter: _GlowingPainter());
}

class _GlowingPainter extends CustomPainter {
  const _GlowingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const x = 48.0;
    final pin = Path()
      ..moveTo(x, 94)
      ..cubicTo(26, 70, 13, 54, 13, 37)
      ..arcToPoint(const Offset(83, 37), radius: const Radius.circular(35))
      ..cubicTo(83, 54, 70, 70, x, 94)
      ..close();
    Paint stroke(double width, double alpha) => Paint()
      ..color = Brand.cyan.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round;
    final foot = Rect.fromCenter(center: const Offset(x, 94), width: 54, height: 22);
    canvas
      ..drawPath(pin, stroke(12, 0.55)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14))
      ..drawOval(
        Rect.fromCenter(center: const Offset(x, 95), width: 90, height: 40),
        stroke(3, 0.35),
      )
      // Open behind the tip.
      ..drawArc(foot, -0.75, 4.64, false, stroke(3.5, 1))
      ..drawPath(pin, stroke(5.5, 1))
      ..drawCircle(const Offset(x, 37), 15, stroke(5.5, 1));
  }

  @override
  bool shouldRepaint(_GlowingPainter old) => false;
}
