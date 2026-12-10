import 'package:dog_camera/photo_store.dart';
import 'package:dog_camera/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class SettingsPhotos extends PhotoStore {
  bool sound = true;
  @override
  Future<bool> shutterSoundEnabled() async => sound;
  @override
  Future<void> setShutterSound(bool enabled) async {
    sound = enabled;
  }
}

void main() {
  testWidgets('Sound choice is saved and restored when settings reopen', (
    tester,
  ) async {
    final photos = SettingsPhotos();
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(home: SettingsScreen(photos: photos)),
      );
      await tester.pumpAndSettle();
    }

    await open();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(photos.sound, isFalse);
    await tester.pumpWidget(const SizedBox());
    await open();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });
}
