import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart' hide Path;

/// The form of a recorded route without a map, scaled so that its longer side is 1.
class RouteShape {
  RouteShape._(this.lines, this.size);

  /// Null if the route is not longer than a point.
  static RouteShape? of(List<List<LatLng>> route) {
    // As on a map, so that the form is the same there.
    final lines = [
      for (final line in route)
        if (line.isNotEmpty)
          [
            for (final at in line)
              Offset(at.longitudeInRad, -log(tan(pi / 4 + at.latitudeInRad / 2))),
          ],
    ];
    final all = lines.expand((line) => line);
    if (all.isEmpty) return null;
    var (left, right) = (all.first.dx, all.first.dx);
    var (top, bottom) = (all.first.dy, all.first.dy);
    for (final at in all) {
      left = min(left, at.dx);
      right = max(right, at.dx);
      top = min(top, at.dy);
      bottom = max(bottom, at.dy);
    }
    final longest = max(right - left, bottom - top);
    if (longest == 0) return null;
    Offset scaled(Offset at) => (at - Offset(left, top)) / longest;
    return RouteShape._([
      for (final line in lines) _thinned(line.map(scaled).toList()),
    ], Size((right - left) / longest, (bottom - top) / longest));
  }

  /// Without points too close together to be seen apart in the largest picture.
  static List<Offset> _thinned(List<Offset> line) {
    final kept = [line.first];
    for (final at in line.skip(1)) {
      if ((at - kept.last).distance > 0.0015) kept.add(at);
    }
    if (kept.last != line.last) kept.add(line.last);
    return kept;
  }

  /// Stretches in time order. Between two of them the route is not known, so nothing is drawn.
  final List<List<Offset>> lines;
  final Size size;
}

class RoutePicture extends StatelessWidget {
  const RoutePicture(
    this.shape, {
    required this.color,
    this.ends = const Color(0xFFFFFFFF),
    this.width = 4,
    this.glow = false,
    super.key,
  });

  final RouteShape shape;
  final Color color;

  /// The colour of the start, and the edge of the finish.
  final Color ends;
  final double width;
  final bool glow;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.infinite, painter: _RoutePainter(this));
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter(this.route);

  final RoutePicture route;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = route.shape;
    final space = (Offset.zero & size).deflate(route.width * 2);
    if (space.width <= 0 || space.height <= 0) return;
    final scale = min(
      shape.size.width == 0 ? double.infinity : space.width / shape.size.width,
      shape.size.height == 0 ? double.infinity : space.height / shape.size.height,
    );
    final origin = space.center - Offset(shape.size.width, shape.size.height) * scale / 2;
    Offset at(Offset point) => origin + point * scale;
    final path = Path();
    for (final line in shape.lines) {
      path.addPolygon([for (final point in line) at(point)], false);
    }
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (route.glow) {
      canvas.drawPath(
        path,
        stroke(route.color.withValues(alpha: 0.6), route.width * 2.4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, route.width * 2),
      );
    }
    canvas.drawPath(path, stroke(route.color, route.width));
    final (start, finish) = (at(shape.lines.first.first), at(shape.lines.last.last));
    canvas
      ..drawCircle(finish, route.width * 1.7, Paint()..color = route.ends)
      ..drawCircle(finish, route.width * 1.05, Paint()..color = route.color)
      ..drawCircle(start, route.width * 1.25, Paint()..color = route.ends);
  }

  @override
  bool shouldRepaint(_RoutePainter old) =>
      old.route.shape != route.shape ||
      old.route.color != route.color ||
      old.route.ends != route.ends ||
      old.route.width != route.width ||
      old.route.glow != route.glow;
}
