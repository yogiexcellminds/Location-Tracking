import 'dart:io';
import 'dart:ui' as ui;

import 'package:fieldtracker/src/screens/add_photo.dart';
import 'package:fieldtracker/src/screens/avatar.dart';
import 'package:fieldtracker/src/screens/photo_editor.dart';
import 'package:fieldtracker/src/tracking/extra.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/tracker_status.dart';
import 'package:fieldtracker/src/tracking/trip.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tracker.dart';

/// Left half red, right half blue.
Future<ui.Image> twoColours(int width, int height) {
  final recorder = ui.PictureRecorder();
  final (w, h) = (width.toDouble(), height.toDouble());
  Canvas(recorder)
    ..drawRect(Rect.fromLTWH(0, 0, w / 2, h), Paint()..color = const Color(0xFFFF0000))
    ..drawRect(Rect.fromLTWH(w / 2, 0, w / 2, h), Paint()..color = const Color(0xFF0000FF));
  return recorder.endRecording().toImage(width, height);
}

String colourAt(Pixels photo, int x, int y) {
  final at = (y * photo.width + x) * 4;
  return photo.rgba[at] > 128 ? 'red' : 'blue';
}

Trip serverTrip({List<String> photos = const [], String name = 'Trip, 25 Dec 2026, 7:10 AM'}) =>
    Trip.fromJson({
      'trip_id': 'A',
      'name': name,
      'started_at': '2026-12-25T01:40:00Z',
      'ended_at': '2026-12-25T03:10:00Z',
      'distance_m': 12340,
      'interval_seconds': 60,
      'device': 'Samsung SM-A546E',
      'photos': [
        for (final id in photos) {'photo_id': id},
      ],
    });

/// Files are read and pictures drawn outside the clock of the test.
Future<void> pumpReal(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  Future<void> open(WidgetTester tester, FakeTracker tracker, {PickPhoto? pick}) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(tracker, pick: pick));
    await tester.pumpAndSettle();
  }

  Future<void> openTrip(WidgetTester tester, FakeTracker tracker, {PickPhoto? pick}) async {
    await open(tester, tracker, pick: pick);
    await tester.tap(find.text('My trips'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tracker.current.nameOf(tracker.history.first)));
    await tester.pumpAndSettle();
  }

  group('editing', () {
    test('a turned photo keeps the same part in the crop', () async {
      final image = await twoColours(400, 200);
      Edit edit = (turns: 0, crop: const Rect.fromLTWH(0, 0, 100, 200));
      const size = Size(400, 200);
      for (var i = 0; i < 4; i++) {
        final photo = await finish(image, edit, longestSide: 1600);
        expect((photo.width, photo.height), i.isEven ? (100, 200) : (200, 100));
        expect(colourAt(photo, 50, 50), 'red', reason: 'turn $i');
        edit = turned(edit, size);
      }
      expect(edit, (turns: 0, crop: const Rect.fromLTWH(0, 0, 100, 200)));
      // Clockwise: what was left is on top.
      final whole = turned((turns: 0, crop: Offset.zero & size), size);
      final photo = await finish(image, whole, longestSide: 1600);
      expect((photo.width, photo.height), (200, 400));
      expect(colourAt(photo, 100, 10), 'red');
      expect(colourAt(photo, 100, 390), 'blue');
    });

    test('a large photo is made smaller', () async {
      final photo = await finish(await twoColours(2000, 1000), (
        turns: 0,
        crop: const Rect.fromLTWH(0, 0, 2000, 1000),
      ), longestSide: 512);
      expect((photo.width, photo.height), (512, 256));
      expect(photo.rgba.length, 512 * 256 * 4);
    });

    test('zoom never leaves the photo or its own limits', () {
      const size = Size(400, 200);
      final all = Offset.zero & size;
      expect(zoomed(all, 0.5, size), all);
      final near = zoomed(all, 100, size);
      expect(near.shortestSide, 64);
      expect(near.width / near.height, 2);
      const corner = Rect.fromLTWH(300, 100, 100, 100);
      final wider = zoomed(corner, 0.5, size);
      expect(wider, const Rect.fromLTWH(200, 0, 200, 200));
    });

    testWidgets('crop by a corner, rotate, undo and save', (tester) async {
      final image = (await tester.runAsync(() => twoColours(400, 400)))!;
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Object? result = 'nothing';
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.push(
                context,
                MaterialPageRoute<Pixels>(
                  builder: (_) => PhotoEditor(image: image, profile: false),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      bool canUndo() =>
          tester
              .widget<IconButton>(
                find.ancestor(of: find.byIcon(Icons.undo), matching: find.byType(IconButton)),
              )
              .onPressed !=
          null;
      expect(canUndo(), isFalse);

      final space = tester.getRect(find.byType(GestureDetector).first);
      final canvas = tester.getRect(
        find.descendant(of: find.byType(PhotoEditor), matching: find.byType(ClipRect)).first,
      );
      expect(space, isNotNull);
      // The photo is square and fills the width less 44 on each side.
      final side = canvas.width - 88;
      final corner = canvas.center + Offset(side / 2, side / 2);
      await tester.dragFrom(corner, Offset(-side / 2, 0));
      await tester.pumpAndSettle();
      expect(canUndo(), isTrue);
      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await pumpReal(tester);
      await tester.pumpAndSettle();
      final photo = result! as Pixels;
      expect(photo.height, 400);
      // A drag starts counting a little late.
      expect(photo.width, closeTo(200, 25));
      expect(colourAt(photo, 50, 200), 'red');
    });
  });

  group('choosing', () {
    test('files are judged by their content', () {
      Uint8List file(String text) => Uint8List.fromList(text.codeUnits);
      expect(isAcceptedPhoto(onePixel, iphone: false), isTrue);
      expect(isAcceptedPhoto(file('\xFF\xD8\xFF\xE0'), iphone: false), isTrue);
      expect(isAcceptedPhoto(file('RIFF0000WEBPVP8 '), iphone: false), isTrue);
      expect(isAcceptedPhoto(file('GIF89a'), iphone: false), isFalse);
      expect(isAcceptedPhoto(file('%PDF-1.7'), iphone: true), isFalse);
      expect(isAcceptedPhoto(Uint8List(0), iphone: true), isFalse);
      final heic = file('\x00\x00\x00\x18ftypheic');
      expect(isAcceptedPhoto(heic, iphone: true), isTrue);
      expect(isAcceptedPhoto(heic, iphone: false), isFalse);
    });

    Future<FakeTracker> choose(WidgetTester tester, PickPhoto pick) async {
      final tracker = FakeTracker(status())..history = [serverTrip()];
      await openTrip(tester, tracker, pick: pick);
      await tester.tap(find.text('Add photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from gallery'));
      await pumpReal(tester);
      return tracker;
    }

    XFile stored(List<int> bytes) {
      final file = File('${Directory.systemTemp.createTempSync('photo').path}/a.jpg')
        ..writeAsBytesSync(bytes);
      return XFile(file.path);
    }

    testWidgets('a chosen photo is edited and then added to the trip', (tester) async {
      final file = stored(onePixel);
      ImageSource? asked;
      final tracker = await choose(tester, (source) async {
        asked = source;
        return file;
      });
      expect(asked, ImageSource.gallery);
      expect(find.text('Edit photo'), findsOneWidget);
      expect(File(file.path).existsSync(), isFalse);
      await tester.tap(find.text('Save'));
      await pumpReal(tester);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(tracker.calls.last, 'photo A');
      expect(tracker.added!.rgba.length, 4);
    });

    testWidgets('cancel adds nothing', (tester) async {
      final file = stored(onePixel);
      final tracker = await choose(tester, (_) async => file);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(tracker.added, isNull);
      expect(find.text('Trip details'), findsOneWidget);
    });

    testWidgets('other files and large photos are refused', (tester) async {
      final text = stored('GIF89a'.codeUnits);
      await choose(tester, (_) async => text);
      expect(find.text('Choose a JPG, PNG or WebP photo.'), findsOneWidget);
    });

    testWidgets('a photo over 10 MB is refused', (tester) async {
      final large = stored(Uint8List(maxPhotoBytes + 1));
      await choose(tester, (_) async => large);
      expect(find.text('Choose a photo of at most 10 MB.'), findsOneWidget);
    });

    testWidgets('a refused camera is explained', (tester) async {
      await choose(tester, (_) => throw PlatformException(code: 'camera_access_denied'));
      expect(find.textContaining('Allow the camera'), findsOneWidget);
    });
  });

  group('trips', () {
    testWidgets('a trip gets a new name, and a blank one is refused', (tester) async {
      final tracker = FakeTracker(status())..history = [serverTrip()];
      await openTrip(tester, tracker);
      await tester.tap(find.byTooltip('Change name'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a name.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' Mehta  and Sons ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(tracker.calls.last, 'rename A Mehta and Sons');
      // Shown before the server knows it.
      tracker.report(
        status(extras: const [Extra(ExtraKind.tripName, 'A', name: 'Mehta and Sons')]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mehta and Sons'), findsOneWidget);
      expect(find.text('12.34 km'), findsOneWidget);
    });

    testWidgets('photos wait, are sent, and stay visible afterwards', (tester) async {
      const waiting = Extra(ExtraKind.tripPhoto, 'P2', tripId: 'A');
      final tracker = FakeTracker(status(extras: const [waiting]))
        ..history = [
          serverTrip(photos: ['P1']),
        ];
      await openTrip(tester, tracker);
      expect(find.text('2 of 10'), findsOneWidget);
      expect(find.textContaining('uploads when you are online'), findsOneWidget);
      tracker.report(
        status(extras: const [Extra(ExtraKind.tripPhoto, 'P2', tripId: 'A', progress: 0.4)]),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Uploading…'), findsOneWidget);
      tracker.report(status());
      await tester.pumpAndSettle();
      expect(find.text('2 of 10'), findsOneWidget);
      expect(tracker.calls.where((call) => call == 'trip A').length, 2);
    });

    testWidgets('a refused photo says why and can be tried again', (tester) async {
      const refused = Extra(ExtraKind.tripPhoto, 'P', tripId: 'A', error: 'Too many.');
      final tracker = FakeTracker(status(extras: const [refused]))..history = [serverTrip()];
      await openTrip(tester, tracker);
      expect(find.text('Not uploaded: Too many.'), findsOneWidget);
      await tester.tap(find.text('Try again now'));
      expect(tracker.calls.last, 'retry');
    });

    testWidgets('ten photos are the limit', (tester) async {
      final tracker = FakeTracker(status())
        ..history = [
          serverTrip(photos: [for (var i = 0; i < 10; i++) 'P$i']),
        ];
      await openTrip(tester, tracker);
      await tester.tap(find.text('Add photo'));
      await tester.pumpAndSettle();
      expect(find.text('Take a photo'), findsNothing);
    });

    testWidgets('a photo opens on the whole screen and can be deleted', (tester) async {
      final tracker = FakeTracker(status())
        ..history = [
          serverTrip(photos: ['P1', 'P2']),
        ];
      await openTrip(tester, tracker);
      await tester.tap(find.bySemanticsLabel('Photo 2'));
      await tester.pumpAndSettle();
      expect(find.text('Photo 2 of 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(tracker.calls.last, 'delete P2');
      tracker.report(status(extras: const [Extra(ExtraKind.photoDelete, 'P2')]));
      await tester.pumpAndSettle();
      expect(find.text('1 of 10'), findsOneWidget);
    });

    testWidgets('a trip recorded offline is listed at once', (tester) async {
      final start = DateTime(2026, 12, 29, 10, 30).millisecondsSinceEpoch;
      final mine = Trip.fromPhone({
        'id': 'B',
        'startedAt': start,
        'endedAt': start + 600000,
        'intervalSeconds': 5,
        'travelMode': 'WALKING',
      });
      final tracker = FakeTracker(status(recentTrips: [mine]))
        ..offline = true
        ..history = [serverTrip()];
      await open(tester, tracker);
      await tester.tap(find.text('My trips'));
      await tester.pumpAndSettle();
      expect(find.text('Trip, 29 Dec 2026, 10:30 AM'), findsOneWidget);
      expect(find.text('Distance follows after upload'), findsOneWidget);
      expect(find.text('10 min'), findsOneWidget);
      expect(find.textContaining('You are offline'), findsOneWidget);
    });

    testWidgets('the running trip opens from the first screen', (tester) async {
      final now = DateTime.now();
      final tracker = FakeTracker(status(sessionStartedAt: now, sessionId: 'A'))
        ..history = [serverTrip(name: 'Morning round')];
      await open(tester, tracker);
      await tester.tap(find.text('Trip name and photos'));
      await tester.pumpAndSettle();
      expect(find.text('Morning round'), findsOneWidget);
    });

    test('names are checked as the server does', () {
      expect(tripNameProblem('\u200b \n'), isNotNull);
      expect(tripNameProblem('x' * 61), isNotNull);
      expect(tripNameProblem('x' * 60), isNull);
      // One character on screen, but seven for the server.
      expect(tripNameProblem('👨‍👩‍👧‍👦' * 10), isNotNull);
      expect(tripNameProblem('मेहता'), isNull);
    });
  });

  group('profile', () {
    testWidgets('the initial is shown until there is a picture', (tester) async {
      final tracker = FakeTracker(status());
      await open(tester, tracker);
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(Avatar), matching: find.text('A')), findsOneWidget);
      expect(find.text('Asha Patil'), findsOneWidget);
      expect(find.text('Remove picture'), findsNothing);

      tracker.report(status(photoId: 'P'));
      await tester.pumpAndSettle();
      expect(tester.widget<CircleAvatar>(find.byType(CircleAvatar)).foregroundImage, isNotNull);
      await tester.tap(find.text('Remove picture'));
      await tester.pumpAndSettle();
      expect(tracker.calls.last, 'remove picture');
      tracker.report(
        status(photoId: 'P', extras: const [Extra(ExtraKind.profileRemove, 'profile')]),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<CircleAvatar>(find.byType(CircleAvatar)).foregroundImage, isNull);
    });

    test('the native status is read', () {
      final extra = Extra.fromMap(const {
        'kind': 'PROFILE_PHOTO',
        'id': 'new',
        'tripId': null,
        'name': null,
        'error': null,
        'createdAt': 1,
        'progress': 0.5,
      });
      final TrackerStatus now = status(photoId: 'old', extras: [extra]);
      expect(now.currentPhotoId, 'new');
      expect(initialOf('  मीरा'), isNotEmpty);
      expect(initialOf(''), '?');
      expect(avatarColour('SE-104'), avatarColour('SE-104'));
    });
  });
}
