import 'package:dog_camera/image_test_screen.dart';
import 'package:dog_camera/photo_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class CancelledImageTest extends PhotoStore {
  int selections = 0;
  @override
  Future<Map<String, dynamic>?> testImage() async {
    selections++;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Cancelled picker allows selecting another image', (
    tester,
  ) async {
    final photos = CancelledImageTest();
    await tester.pumpWidget(MaterialApp(home: ImageTestScreen(photos: photos)));
    await tester.pumpAndSettle();
    expect(find.text('No photo selected.'), findsOneWidget);
    await tester.tap(find.text('Choose another photo'));
    await tester.pumpAndSettle();
    expect(photos.selections, 2);
  });
  test('Photo annotation sends the supplied snapshot text', () async {
    const channel = MethodChannel('se.ndssoft.dog_camera/photos');
    MethodCall? recorded;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          recorded = call;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await PhotoStore().annotatePhoto('/capture.jpg', [
      'Labrador retriever  81.2 %',
      'Saluki  9.0 %',
    ]);
    expect(recorded!.method, 'annotatePhoto');
    expect(recorded!.arguments, {
      'path': '/capture.jpg',
      'lines': ['Labrador retriever  81.2 %', 'Saluki  9.0 %'],
    });
  });
}
