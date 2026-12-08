import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

/// Keeps only a small private thumbnail; the original lives in the gallery.
class PhotoStore {
  static const _channel = MethodChannel('se.ndssoft.dog_camera/photos');
  Future<void> annotatePhoto(String path, List<String> lines) => _channel
      .invokeMethod<void>('annotatePhoto', {'path': path, 'lines': lines});

  Future<Map<String, dynamic>?> testImage() =>
      _channel.invokeMapMethod<String, dynamic>('testImage');
  Future<File> _thumbnailFile() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/latest_photo.png');
  }

  Future<Uint8List?> loadThumbnail() async {
    final file = await _thumbnailFile();
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> saveToGallery(String path) async {
    if (!await Gal.hasAccess() && !await Gal.requestAccess()) {
      throw GalException(
        type: GalExceptionType.accessDenied,
        platformException: PlatformException(code: 'ACCESS_DENIED'),
        stackTrace: StackTrace.current,
      );
    }
    await _channel.invokeMethod<String>('savePhoto', {'path': path});
  }

  Future<Uint8List> rememberThumbnail(String path) async {
    final codec = await ui.instantiateImageCodec(
      await File(path).readAsBytes(),
      targetWidth: 256,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data == null) throw StateError('Could not create photo thumbnail.');
        final bytes = data.buffer.asUint8List();
        await (await _thumbnailFile()).writeAsBytes(bytes, flush: true);
        return bytes;
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<bool> shutterSoundEnabled() async =>
      await _channel.invokeMethod<bool>('getShutterSound') ?? true;

  Future<void> setShutterSound(bool enabled) =>
      _channel.invokeMethod<void>('setShutterSound', {'enabled': enabled});

  Future<void> openWebLink(String url) =>
      _channel.invokeMethod<void>('openWebLink', {'url': url});

  Future<void> openWikipedia(String breed) =>
      _channel.invokeMethod<void>('openWikipedia', {'breed': breed});

  Future<void> openGallery() => _channel.invokeMethod<void>('openLatestPhoto');
}
