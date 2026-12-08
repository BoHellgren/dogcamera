import 'package:dog_camera/photo_store.dart';
import 'package:dog_camera/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class SettingsPhotos extends PhotoStore {
  bool sound = true;
  final openedLinks = <String>[];
  @override
  Future<void> openWebLink(String url) async {
    openedLinks.add(url);
  }

  @override
  Future<bool> shutterSoundEnabled() async => sound;
  @override
  Future<void> setShutterSound(bool enabled) async {
    sound = enabled;
  }
}

void main() {
  testWidgets('Sound credit opens source and license links', (tester) async {
    final photos = SettingsPhotos();
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(photos: photos)));
    await tester.pumpAndSettle();
    for (final label in ['Freesound', 'CC BY 4.0']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(photos.openedLinks, [
      'https://freesound.org/people/Snapper4298/sounds/178186/',
      'https://creativecommons.org/licenses/by/4.0/',
    ]);
  });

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
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(photos.sound, isFalse);
    await tester.pumpWidget(const SizedBox());
    await open();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });
}
