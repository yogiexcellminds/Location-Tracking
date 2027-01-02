import 'dart:math';
import 'dart:ui' as ui;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/trip_facts.dart';
import '../theme.dart';
import '../tracking/trip.dart';
import 'route_shape.dart';
import 'share_map.dart';

const shareLogo = AssetImage('assets/images/logo.png');

/// The pictures are laid out at a third of their size in pixels.
const sharePixelRatio = 3.0;

enum ShareFormat {
  square('Square', Size(360, 360)),
  portrait('Portrait', Size(360, 450)),
  story('Story', Size(360, 640));

  const ShareFormat(this.label, this.size);

  final String label;
  final Size size;
}

enum ShareTemplate {
  minimal('Minimal'),
  map('Route map'),
  performance('Performance'),
  social('Social'),
  photo('Photo');

  const ShareTemplate(this.label);

  final String label;
}

/// Such as "Morning run".
String activityTitle(Trip trip) {
  final part = switch (trip.startedAt.hour) {
    < 5 => 'Night',
    < 12 => 'Morning',
    < 17 => 'Afternoon',
    < 21 => 'Evening',
    _ => 'Night',
  };
  return '$part ${trip.travelMode == TravelMode.running ? 'run' : 'walk'}';
}

/// One walk or run as a picture. What is shown on the screen is what is shared.
class ShareCard extends StatelessWidget {
  const ShareCard({
    required this.template,
    required this.format,
    required this.trip,
    this.shape,
    this.route,
    this.tiles,
    this.photo,
    this.photoAt = Alignment.center,
    super.key,
  });

  final ShareTemplate template;
  final ShareFormat format;
  final Trip trip;

  /// Null if the route is not known.
  final RouteShape? shape;
  final TripRoute? route;

  /// Loads the background of the map. Without it, the route is drawn on a plain one.
  final MapTiles? tiles;
  final ui.Image? photo;

  /// Which part of a photo with another shape is shown.
  final Alignment photoAt;

  bool get _story => format == ShareFormat.story;
  bool get _square => format == ShareFormat.square;

  /// Other apps put their own buttons on the top and bottom of a story.
  EdgeInsets get _edges =>
      _story ? const EdgeInsets.fromLTRB(26, 72, 26, 64) : EdgeInsets.all(_square ? 20 : 24);

  String get _km => kmText(trip.distanceM!);
  String get _date => DateFormat.yMMMEd().format(trip.startedAt);
  String get _times {
    final time = DateFormat.jm();
    return '${time.format(trip.startedAt)} – ${time.format(trip.endedAt!)}';
  }

  List<_Figure> get _figures => [
    (Icons.timer_outlined, 'Time', clockText(trip.duration!), ''),
    if (trip.pace case final pace?) (Icons.speed, 'Avg pace', clockText(pace), '/km'),
    if (trip.averageKmh case final speed?) (Icons.bolt, 'Avg speed', speedText(speed), 'km/h'),
  ];

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: format.size,
    // The picture does not depend on the settings of the phone it is made on.
    child: MediaQuery(
      data: MediaQueryData(size: format.size),
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            color: Colors.white,
            height: 1.2,
          ),
          child: switch (template) {
            ShareTemplate.minimal => _minimal(),
            ShareTemplate.map => _map(),
            ShareTemplate.performance => _performance(),
            ShareTemplate.social => _social(),
            ShareTemplate.photo => _photo(),
          },
        ),
      ),
    ),
  );

  Widget _minimal() => ColoredBox(
    color: Brand.cream,
    child: Padding(
      padding: _edges,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Brand.charcoal),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Title(activityTitle(trip), _date, soft: _greyOnCream),
            Expanded(
              child: shape == null
                  ? const SizedBox.expand()
                  : Padding(
                      padding: EdgeInsets.symmetric(vertical: _square ? 8 : 20),
                      child: RoutePicture(
                        shape!,
                        color: Brand.charcoal,
                        ends: Brand.amber,
                        width: _square ? 3 : 4,
                      ),
                    ),
            ),
            _Distance(_km, size: _square ? 76 : 96, unit: _greyOnCream),
            SizedBox(height: _square ? 8 : 14),
            Container(width: 44, height: 5, color: Brand.amber),
            SizedBox(height: _square ? 12 : 20),
            _FigureRow(_figures, soft: _greyOnCream),
            SizedBox(height: _square ? 14 : 24),
            const _Footer(),
          ],
        ),
      ),
    ),
  );

  Widget _map() => ColoredBox(
    color: Brand.charcoalDeep,
    child: Column(
      children: [
        Expanded(
          child: route == null || shape == null
              ? const SizedBox.expand()
              : tiles == null
              ? _PlainMap(child: RoutePicture(shape!, color: Brand.amber, width: 5, glow: true))
              : ShareMap(key: ValueKey(format), route: route!, tiles: tiles!, top: _story ? 64 : 0),
        ),
        Container(
          decoration: const BoxDecoration(
            color: Brand.charcoal,
            border: Border(top: BorderSide(color: Brand.amber, width: 3)),
          ),
          padding: EdgeInsets.fromLTRB(
            22,
            _square ? 12 : 18,
            22,
            _story ? 60 : (_square ? 14 : 20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _Distance(_km, size: _square ? 46 : 60, unit: Brand.amber),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(activityTitle(trip), style: _bold(15)),
                      const SizedBox(height: 3),
                      Text(_date, style: const TextStyle(color: _greyOnDark, fontSize: 12)),
                    ],
                  ),
                ],
              ),
              SizedBox(height: _square ? 8 : 16),
              _FigureRow(_figures),
              SizedBox(height: _square ? 10 : 18),
              const _Footer(),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _performance() {
    final speed = trip.averageKmh;
    return ColoredBox(
      color: Brand.charcoalDeep,
      child: Padding(
        padding: _edges,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Title(activityTitle(trip), '$_date  •  $_times'),
            SizedBox(height: _square ? 10 : 18),
            Expanded(
              flex: 5,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 18, vertical: _square ? 8 : 14),
                decoration: BoxDecoration(
                  color: Brand.amber,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(color: Brand.charcoal),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text('DISTANCE', style: _caps),
                            _Distance(_km, size: _square ? 58 : 76, unit: Brand.charcoal),
                          ],
                        ),
                      ),
                      if (shape case final shape?) ...[
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 78,
                          child: RoutePicture(
                            shape,
                            color: Brand.charcoal,
                            ends: Colors.white,
                            width: 2.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              flex: 5,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (speed != null) ...[
                    Expanded(
                      child: _Panel(
                        child: _SpeedDial(
                          speed,
                          most: trip.travelMode == TravelMode.running ? 20 : 10,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, figure) in _figures.take(2).indexed) ...[
                          if (index > 0) const SizedBox(height: 10),
                          Expanded(child: _Panel(child: _PanelFigure(figure))),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: _square ? 12 : 20),
            const _Footer(),
          ],
        ),
      ),
    );
  }

  Widget _social() => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF1C1C1E), Color(0xFF7C2D12), Color(0xFFC2410C)],
        stops: [0, 0.55, 1],
      ),
    ),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.5, -0.35),
          radius: 0.8,
          colors: [Color(0x59FBBF24), Color(0x00FBBF24)],
        ),
      ),
      child: Padding(
        padding: _edges,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text(
                  activityTitle(trip).toUpperCase(),
                  style: TextStyle(
                    fontSize: _square ? 28 : 34,
                    fontWeight: FontWeight.w700,
                    fontStyle: FontStyle.italic,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(_date, style: const TextStyle(fontSize: 14, color: Color(0xFFFDE68A))),
            Expanded(
              child: shape == null
                  ? const SizedBox.expand()
                  : Padding(
                      padding: EdgeInsets.symmetric(vertical: _square ? 6 : 18),
                      child: RoutePicture(shape!, color: Brand.amber, width: 5, glow: true),
                    ),
            ),
            _Distance(_km, size: _square ? 84 : 112, unit: Brand.amber, italic: true),
            SizedBox(height: _square ? 8 : 18),
            _FigureRow(_figures, soft: const Color(0xFFFED7AA)),
            SizedBox(height: _square ? 12 : 24),
            const _Footer(),
          ],
        ),
      ),
    ),
  );

  Widget _photo() => Stack(
    fit: StackFit.expand,
    children: [
      if (photo case final photo?)
        RawImage(
          image: photo,
          fit: BoxFit.cover,
          alignment: photoAt,
          filterQuality: FilterQuality.medium,
        )
      else
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF71717A), Color(0xFF3F3F46)],
            ),
          ),
          child: Align(
            alignment: Alignment(0, -0.35),
            child: Icon(Icons.add_photo_alternate_outlined, size: 72, color: Colors.white70),
          ),
        ),
      // Dark enough behind the words for a white photo too.
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xA6000000), Color(0x1A000000), Color(0x40000000), Color(0xD9000000)],
            stops: [0, 0.3, 0.45, 0.8],
          ),
        ),
      ),
      Padding(
        padding: _edges,
        child: DefaultTextStyle.merge(
          style: const TextStyle(shadows: [Shadow(blurRadius: 6, color: Color(0x80000000))]),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _Title(activityTitle(trip), _date, soft: Colors.white)),
                  if (shape case final shape?)
                    SizedBox(
                      width: _square ? 64 : 84,
                      height: _square ? 64 : 84,
                      child: RoutePicture(shape, color: Brand.amber, width: 3),
                    ),
                ],
              ),
              const Spacer(),
              _Distance(_km, size: _square ? 72 : 92, unit: Brand.amber),
              SizedBox(height: _square ? 8 : 14),
              _FigureRow(_figures, soft: const Color(0xFFE4E4E7)),
              SizedBox(height: _square ? 12 : 22),
              const _Footer(),
            ],
          ),
        ),
      ),
    ],
  );
}

const _greyOnCream = Color(0xFF6A6A73);
const _greyOnDark = Color(0xFFA1A1AA);
const _caps = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2);

TextStyle _bold(double size) => TextStyle(fontSize: size, fontWeight: FontWeight.w700);

typedef _Figure = (IconData icon, String label, String value, String unit);

class _Title extends StatelessWidget {
  const _Title(this.title, this.about, {this.soft = _greyOnDark});

  final String title;
  final String about;
  final Color soft;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: _bold(22).copyWith(letterSpacing: -0.4)),
      const SizedBox(height: 4),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(about, style: TextStyle(color: soft)),
      ),
    ],
  );
}

/// As large as fits.
class _Distance extends StatelessWidget {
  const _Distance(this.km, {required this.size, required this.unit, this.italic = false});

  final String km;
  final double size;

  /// The colour of the unit.
  final Color unit;
  final bool italic;

  @override
  Widget build(BuildContext context) => FittedBox(
    alignment: Alignment.centerLeft,
    fit: BoxFit.scaleDown,
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: km,
            style: TextStyle(fontSize: size, letterSpacing: -size * 0.045),
          ),
          TextSpan(
            text: ' km',
            style: TextStyle(fontSize: size * 0.36, color: unit),
          ),
        ],
      ),
      style: TextStyle(
        fontWeight: FontWeight.w700,
        height: 1,
        fontStyle: italic ? FontStyle.italic : null,
      ),
    ),
  );
}

class _FigureRow extends StatelessWidget {
  const _FigureRow(this.figures, {this.soft = _greyOnDark});

  final List<_Figure> figures;
  final Color soft;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (index, (_, label, value, unit)) in figures.indexed) ...[
        if (index > 0) const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: soft, fontSize: 12)),
              const SizedBox(height: 3),
              _Value(value, unit, size: 20),
            ],
          ),
        ),
      ],
    ],
  );
}

class _Value extends StatelessWidget {
  const _Value(this.value, this.unit, {required this.size});

  final String value;
  final String unit;
  final double size;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text.rich(
      TextSpan(
        text: value,
        children: [
          if (unit.isNotEmpty)
            TextSpan(
              text: ' $unit',
              style: TextStyle(fontSize: size * 0.62),
            ),
        ],
      ),
      style: _bold(size),
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: Brand.charcoalSoft,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFF3F3F46)),
    ),
    child: child,
  );
}

class _PanelFigure extends StatelessWidget {
  const _PanelFigure(this.figure);

  final _Figure figure;

  @override
  Widget build(BuildContext context) {
    final (icon, label, value, unit) = figure;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: Brand.amber),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(color: _greyOnDark, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 2),
          _Value(value, unit, size: 24),
        ],
      ),
    );
  }
}

/// The average speed on a scale from nothing to [most].
class _SpeedDial extends StatelessWidget {
  const _SpeedDial(this.kmh, {required this.most});

  final double kmh;
  final int most;

  @override
  Widget build(BuildContext context) => FittedBox(
    child: SizedBox(
      width: 120,
      height: 104,
      child: CustomPaint(
        painter: _DialPainter((kmh / most).clamp(0, 1)),
        child: Column(
          children: [
            const SizedBox(height: 32),
            Text(speedText(kmh), style: _bold(28)),
            const Text('km/h', style: TextStyle(color: _greyOnDark, fontSize: 11)),
            const Spacer(),
            const Text('Avg speed', style: TextStyle(color: _greyOnDark, fontSize: 12)),
          ],
        ),
      ),
    ),
  );
}

class _DialPainter extends CustomPainter {
  const _DialPainter(this.part);

  final double part;

  @override
  void paint(Canvas canvas, Size size) {
    final dial = Rect.fromCircle(center: Offset(size.width / 2, 54), radius: 48);
    Paint stroke(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;
    final (from, all) = (pi * 0.85, pi * 1.3);
    canvas
      ..drawArc(dial, from, all, false, stroke(const Color(0xFF3F3F46)))
      ..drawArc(dial, from, all * part, false, stroke(Brand.amber));
  }

  @override
  bool shouldRepaint(_DialPainter old) => old.part != part;
}

/// Instead of a map, for example without a connection.
class _PlainMap extends StatelessWidget {
  const _PlainMap({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: RadialGradient(radius: 0.9, colors: [Color(0xFF3A3A3F), Brand.charcoalDeep]),
    ),
    child: Padding(padding: const EdgeInsets.all(36), child: child),
  );
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: const Image(image: shareLogo, width: 22, height: 22),
      ),
      const SizedBox(width: 8),
      Text(appName, style: _bold(13)),
    ],
  );
}
