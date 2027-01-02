import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/tracker_platform.dart';
import 'photo_editor.dart';

const maxPhotoBytes = 10 * 1024 * 1024;

/// Large enough for the finished photo, and small enough for a phone with little memory.
const _longestSide = 2400;

typedef PickPhoto = Future<XFile?> Function(ImageSource source);

/// Replaced in tests.
final pickPhotoProvider = Provider<PickPhoto>((ref) {
  final platform = ImagePickerPlatform.instance;
  // Android's own photo picker hands over the chosen photo only, without access to the gallery.
  if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
  // Taking a photo opens the phone's camera app. iOS asks for permission then, Android need not.
  return (source) => ImagePicker().pickImage(source: source, requestFullMetadata: false);
});

/// What the file is by its content, because a name can say anything.
bool isAcceptedPhoto(Uint8List bytes, {required bool iphone}) {
  bool has(String text, int at) =>
      bytes.length >= at + text.length &&
      String.fromCharCodes(bytes.sublist(at, at + text.length)) == text;
  final jpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
  return jpeg ||
      has('\x89PNG', 0) ||
      (has('RIFF', 0) && has('WEBP', 8)) ||
      // iPhones take photos as HEIC. They are uploaded as JPEG like all others.
      (iphone && has('ftyp', 4) && (has('hei', 8) || has('mif1', 8)));
}

/// Lets the engineer take or choose a photo, edit it, and add it to a trip or the profile.
Future<void> addPhoto(BuildContext context, WidgetRef ref, {String? tripId}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (source, icon, label) in [
            (ImageSource.camera, Icons.photo_camera_outlined, 'Take a photo'),
            (ImageSource.gallery, Icons.photo_library_outlined, 'Choose from gallery'),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(context, source),
            ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final tracker = ref.read(trackerPlatformProvider);
  try {
    final image = await pickImage(ref, source);
    if (image == null) return;
    final photo = await navigator.push(
      MaterialPageRoute<Pixels>(
        fullscreenDialog: true,
        builder: (_) => PhotoEditor(image: image, profile: tripId == null),
      ),
    );
    if (photo != null) await tracker.addPhoto(photo, tripId: tripId);
  } on TrackerException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// The photo that the engineer takes or chooses, or null. Whoever asks for it disposes of it.
Future<ui.Image?> pickImage(WidgetRef ref, ImageSource source) async {
  try {
    final file = await ref.read(pickPhotoProvider)(source);
    return file == null ? null : await _open(file, checkSize: source == ImageSource.gallery);
  } on PlatformException catch (e) {
    throw TrackerException(
      e.code.startsWith('camera_access')
          ? 'Allow the camera for this app in the phone\'s settings, or choose a photo instead.'
          : 'The photo could not be opened. Try again.',
    );
  }
}

Future<ui.Image> _open(XFile file, {required bool checkSize}) async {
  final Uint8List bytes;
  try {
    // A photo from the camera is always made smaller, so its size does not matter.
    if (checkSize && await file.length() > maxPhotoBytes) {
      throw const TrackerException('Choose a photo of at most 10 MB.');
    }
    bytes = await file.readAsBytes();
  } finally {
    // The picker's own copy, which may still say where the photo was taken.
    if (!kIsWeb) File(file.path).delete().ignore();
  }
  if (!isAcceptedPhoto(bytes, iphone: defaultTargetPlatform == TargetPlatform.iOS)) {
    throw const TrackerException('Choose a JPG, PNG or WebP photo.');
  }
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) {
        final scale = min(1.0, _longestSide / max(width, height));
        return ui.TargetImageSize(
          width: max(1, (width * scale).round()),
          height: max(1, (height * scale).round()),
        );
      },
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } on Exception {
    throw const TrackerException('This photo cannot be opened. Choose another one.');
  }
}
