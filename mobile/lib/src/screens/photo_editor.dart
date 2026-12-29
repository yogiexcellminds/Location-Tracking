import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../tracking/tracker_platform.dart';

/// How a photo is turned and cropped. [crop] is in pixels of the turned photo.
typedef Edit = ({int turns, Rect crop});

const _minCrop = 64.0;
const _margin = 44.0;

Size turnedSize(Size size, int turns) => turns.isOdd ? size.flipped : size;

/// [edit] turned clockwise by a quarter, with the same part of the photo in the crop.
Edit turned(Edit edit, Size size) {
  final height = turnedSize(size, edit.turns).height;
  final crop = edit.crop;
  return (
    turns: (edit.turns + 1) % 4,
    crop: Rect.fromLTWH(height - crop.bottom, crop.left, crop.height, crop.width),
  );
}

/// Moves [crop] the shortest way to lie inside a photo of [size].
Rect _inside(Rect crop, Size size) =>
    Offset(
      crop.left.clamp(0, max(0, size.width - crop.width)),
      crop.top.clamp(0, max(0, size.height - crop.height)),
    ) &
    crop.size;

/// Shows less or more of the photo. The shape of the crop stays the same.
Rect zoomed(Rect crop, double factor, Size size) {
  final most = min(crop.shortestSide / min(_minCrop, size.shortestSide), double.infinity);
  final least = max(crop.width / size.width, crop.height / size.height);
  final by = factor.clamp(least, max(least, most));
  return _inside(
    Rect.fromCenter(center: crop.center, width: crop.width / by, height: crop.height / by),
    size,
  );
}

void _drawTurned(Canvas canvas, ui.Image image, int turns) {
  final (width, height) = (image.width.toDouble(), image.height.toDouble());
  final (dx, dy) = switch (turns) {
    1 => (height, 0.0),
    2 => (width, height),
    3 => (0.0, width),
    _ => (0.0, 0.0),
  };
  canvas
    ..translate(dx, dy)
    ..rotate(turns * pi / 2)
    ..drawImage(image, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
}

/// Draws the finished picture. Only pixels are kept, so nothing hidden in the file can be.
Future<Pixels> finish(ui.Image image, Edit edit, {required int longestSide}) async {
  final crop = edit.crop;
  final scale = min(1.0, longestSide / crop.longestSide);
  final width = max(1, (crop.width * scale).round());
  final height = max(1, (crop.height * scale).round());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(Colors.white, BlendMode.src)
    ..scale(scale)
    ..translate(-crop.left, -crop.top);
  _drawTurned(canvas, image, edit.turns);
  final picture = recorder.endRecording();
  final result = await picture.toImage(width, height);
  picture.dispose();
  try {
    final bytes = await result.toByteData();
    return (rgba: bytes!.buffer.asUint8List(), width: width, height: height);
  } finally {
    result.dispose();
  }
}

/// Crop, turn and zoom before a photo is stored. Returns the finished [Pixels], or null.
class PhotoEditor extends StatefulWidget {
  const PhotoEditor({required this.image, required this.profile, super.key});

  /// Belongs to this screen from now on, which disposes of it.
  final ui.Image image;

  /// A profile picture is square and shown as a circle; other photos are cropped freely.
  final bool profile;

  @override
  State<PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<PhotoEditor> {
  late final Size _size = Size(widget.image.width.toDouble(), widget.image.height.toDouble());
  late Edit _edit = (turns: 0, crop: _firstCrop());
  final _before = <Edit>[];
  bool _saving = false;

  // While fingers are down.
  late Edit _start;
  late _View _startView;
  late Offset _startFocal;
  (int, int)? _corner;

  /// Keeps the photo still while a corner is dragged.
  _View? _held;

  @override
  void dispose() {
    widget.image.dispose();
    super.dispose();
  }

  Rect _firstCrop() {
    final all = Offset.zero & _size;
    if (!widget.profile) return all;
    return Rect.fromCenter(
      center: all.center,
      width: _size.shortestSide,
      height: _size.shortestSide,
    );
  }

  Size get _full => turnedSize(_size, _edit.turns);

  void _change(Edit edit) {
    if (edit == _edit) return;
    setState(() {
      _before.add(_edit);
      _edit = edit;
    });
  }

  void _zoom(double factor) =>
      _change((turns: _edit.turns, crop: zoomed(_edit.crop, factor, _full)));

  void _onStart(ScaleStartDetails details, Size space) {
    _start = _edit;
    _startView = _View.of(_edit.crop, space);
    _startFocal = details.localFocalPoint;
    _corner = null;
    if (widget.profile || details.pointerCount > 1) return;
    final frame = _startView.frame(_edit.crop);
    for (final (x, y, at) in [
      (-1, -1, frame.topLeft),
      (1, -1, frame.topRight),
      (-1, 1, frame.bottomLeft),
      (1, 1, frame.bottomRight),
    ]) {
      if ((at - _startFocal).distance < 36) _corner = (x, y);
    }
    if (_corner != null) _held = _startView;
  }

  void _onUpdate(ScaleUpdateDetails details) {
    final Rect crop;
    if (_corner case (final x, final y)) {
      final at = _startView.toPhoto(details.localFocalPoint - _startFocal + _startView.offset);
      final old = _start.crop;
      final smallest = min(_minCrop, _full.shortestSide);
      crop = Rect.fromLTRB(
        x < 0 ? (old.left + at.dx).clamp(0, max(0, old.right - smallest)) : old.left,
        y < 0 ? (old.top + at.dy).clamp(0, max(0, old.bottom - smallest)) : old.top,
        x > 0
            ? (old.right + at.dx).clamp(min(_full.width, old.left + smallest), _full.width)
            : old.right,
        y > 0
            ? (old.bottom + at.dy).clamp(min(_full.height, old.top + smallest), _full.height)
            : old.bottom,
      );
    } else {
      final size = zoomed(_start.crop, details.scale, _full).size;
      final scale = _startView.scale * _start.crop.width / size.width;
      final frame = _startView.frame(_start.crop);
      // What was under the fingers stays under them.
      final held = _startView.toPhoto(_startFocal);
      crop = _inside((held - (details.localFocalPoint - frame.topLeft) / scale) & size, _full);
    }
    setState(() => _edit = (turns: _edit.turns, crop: crop));
  }

  void _onEnd() => setState(() {
    if (_edit != _start) _before.add(_start);
    _held = null;
  });

  Future<void> _save() async {
    setState(() => _saving = true);
    final photo = await finish(widget.image, _edit, longestSide: widget.profile ? 512 : 1600);
    if (mounted) Navigator.pop(context, photo);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData(brightness: Brightness.dark, fontFamily: 'Inter'),
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        leading: IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Edit photo'),
        actions: [
          TextButton(onPressed: _saving ? null : _save, child: const Text('Save')),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final space = constraints.biggest;
                  return GestureDetector(
                    onScaleStart: _saving ? null : (details) => _onStart(details, space),
                    onScaleUpdate: _saving ? null : _onUpdate,
                    onScaleEnd: _saving ? null : (_) => _onEnd(),
                    child: ClipRect(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _EditorPainter(
                          widget.image,
                          _edit,
                          _held ?? _View.of(_edit.crop, space),
                          round: widget.profile,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                widget.profile
                    ? 'Drag and zoom the photo. The circle is what others see.'
                    : 'Drag a corner to crop. Drag the photo to move it, or pinch to zoom.',
                textAlign: TextAlign.center,
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _button('Rotate', Icons.rotate_right, () => _change(turned(_edit, _size))),
                _button('Zoom out', Icons.zoom_out, () => _zoom(1 / 1.25)),
                _button('Zoom in', Icons.zoom_in, () => _zoom(1.25)),
                _button(
                  'Undo',
                  Icons.undo,
                  _before.isEmpty ? null : () => setState(() => _edit = _before.removeLast()),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    ),
  );

  Widget _button(String label, IconData icon, VoidCallback? onPressed) =>
      IconButton(tooltip: label, icon: Icon(icon), onPressed: _saving ? null : onPressed);
}

/// Where the photo is on screen: a point of it is at `offset + point * scale`.
class _View {
  const _View(this.scale, this.offset);

  /// The crop in the middle, as large as it fits.
  factory _View.of(Rect crop, Size space) {
    final scale = min(
      // Phones take a swipe from the very edge as "back".
      max(1, space.width - 2 * _margin) / crop.width,
      max(1, space.height - 48) / crop.height,
    );
    return _View(scale, space.center(Offset.zero) - crop.center * scale);
  }

  final double scale;
  final Offset offset;

  Offset toPhoto(Offset at) => (at - offset) / scale;
  Rect frame(Rect crop) => (offset + crop.topLeft * scale) & (crop.size * scale);
}

class _EditorPainter extends CustomPainter {
  const _EditorPainter(this.image, this.edit, this.view, {required this.round});

  final ui.Image image;
  final Edit edit;
  final _View view;
  final bool round;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..translate(view.offset.dx, view.offset.dy)
      ..scale(view.scale);
    _drawTurned(canvas, image, edit.turns);
    canvas.restore();

    final frame = view.frame(edit.crop);
    final shown = Path();
    if (round) {
      shown.addOval(frame);
    } else {
      shown.addRect(frame);
    }
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), shown),
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );
    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke;
    canvas.drawRect(frame, line);
    if (round) {
      canvas.drawOval(frame, line);
      return;
    }
    line.strokeWidth = 5;
    for (final (corner, x, y) in [
      (frame.topLeft, 1.0, 1.0),
      (frame.topRight, -1.0, 1.0),
      (frame.bottomLeft, 1.0, -1.0),
      (frame.bottomRight, -1.0, -1.0),
    ]) {
      canvas
        ..drawLine(corner, corner + Offset(22 * x, 0), line)
        ..drawLine(corner, corner + Offset(0, 22 * y), line);
    }
  }

  @override
  bool shouldRepaint(_EditorPainter old) =>
      old.edit != edit || old.view.scale != view.scale || old.view.offset != view.offset;
}
