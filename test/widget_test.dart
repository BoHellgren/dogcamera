import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:dog_camera/camera_screen.dart';
import 'package:dog_camera/photo_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePhotos extends PhotoStore {
  int galleryOpened = 0;
  @override
  Future<Uint8List?> loadThumbnail() async => null;
  @override
  Future<void> openGallery() async => galleryOpened++;
}

void main() {
  testWidgets('No camera offers retry and keeps gallery available', (
    tester,
  ) async {
    final photos = FakePhotos();
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CameraScreen(
          photos: photos,
          findCameras: () async {
            attempts++;
            return [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No camera is available on this device.'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Take photo',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    await tester.tap(find.byTooltip('Open gallery'));
    await tester.pumpAndSettle();
    expect(photos.galleryOpened, 1);
  });

  testWidgets('Shutter is centered, gallery is left, startup can be disposed', (
    tester,
  ) async {
    final cameras = Completer<List<CameraDescription>>();
    await tester.pumpWidget(
      MaterialApp(
        home: CameraScreen(
          photos: FakePhotos(),
          findCameras: () => cameras.future,
        ),
      ),
    );
    await tester.pump();
    final shutter = tester.getCenter(find.byTooltip('Take photo'));
    final screen = tester.getCenter(find.byType(Scaffold));
    expect(shutter.dx, screen.dx);
    expect(
      tester.getCenter(find.byTooltip('Open gallery')).dx,
      lessThan(shutter.dx),
    );
    await tester.pumpWidget(const SizedBox());
    cameras.complete([]);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
