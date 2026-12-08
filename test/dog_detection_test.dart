import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:dog_camera/dog_detection.dart';

void main() {
  testWidgets(
    'Box appears immediately, moves smoothly and retargets without jumping',
    (tester) async {
      const first = Rect.fromLTWH(0, 0, 100, 100);
      const second = Rect.fromLTWH(20, 20, 100, 100);
      const third = Rect.fromLTWH(40, 0, 100, 100);
      Future<void> show(Rect? box) => tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 400,
            height: 400,
            child: AnimatedDogBox(
              detection: DogDetection(const Size(400, 400), box),
            ),
          ),
        ),
      );
      Rect? visible() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<DogBoxPainter>()
          .single
          .box();
      await show(first);
      expect(visible(), first);
      await show(second);
      expect(visible(), first);
      await tester.pump(AnimatedDogBox.moveDuration ~/ 2);
      final halfway = visible()!;
      expect(halfway.left, closeTo(10, 0.01));
      await show(third);
      expect(visible(), halfway);
      await tester.pump(AnimatedDogBox.moveDuration);
      expect(visible(), third);
      const jumped = Rect.fromLTWH(40, 250, 100, 100);
      await show(jumped);
      expect(visible(), jumped);
      const resized = Rect.fromLTWH(-60, 150, 300, 300);
      await show(resized);
      expect(visible(), resized);
      await show(null);
      expect(visible(), isNull);
      await show(first);
      expect(visible(), first);
      await show(second);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
  test('Dog box survives misses for the configured duration without renewing the deadline', () {
    final hold = DogBoxHold();
    const box = Rect.fromLTWH(10, 20, 100, 200);
    const hit = DogDetection(Size(640, 480), box);
    const miss = DogDetection(
      Size(640, 480),
      null,
      [BreedResult('Labrador', 0.6)],
      [BreedResult('Labrador', 0.5)],
      3,
    );
    expect(hold.update(hit, Duration.zero, 90).box, box);
    expect(hold.update(miss, DogBoxHold.duration ~/ 2, 90).box, box);
    final held = hold.update(
      miss,
      DogBoxHold.duration - const Duration(milliseconds: 1),
      90,
    );
    expect(held.box, box);
    expect(held.breeds, miss.breeds);
    expect(held.averagedBreeds, miss.averagedBreeds);
    expect(held.sampleCount, 3);
    expect(hold.update(miss, DogBoxHold.duration, 90).box, isNull);
  });

  test('New dog box updates immediately and renews the hold; view changes clear it', () {
    final hold = DogBoxHold();
    const first = DogDetection(Size(640, 480), Rect.fromLTWH(10, 20, 100, 200));
    const moved = DogDetection(Size(640, 480), Rect.fromLTWH(30, 40, 100, 200));
    const miss = DogDetection(Size(640, 480), null);
    hold.update(first, Duration.zero, 90);
    expect(
      hold.update(moved, const Duration(milliseconds: 1500), 90).box,
      moved.box,
    );
    expect(
      hold
          .update(
            miss,
            const Duration(milliseconds: 1500) + DogBoxHold.duration ~/ 2,
            90,
          )
          .box,
      moved.box,
    );
    expect(
      hold
          .update(
            miss,
            const Duration(milliseconds: 1500) + DogBoxHold.duration,
            90,
          )
          .box,
      isNull,
    );
    hold.update(first, const Duration(seconds: 4), 90);
    expect(
      hold.update(miss, const Duration(milliseconds: 4100), 270).box,
      isNull,
    );
    hold.update(first, const Duration(seconds: 5), 90);
    expect(
      hold
          .update(
            const DogDetection(Size(480, 640), null),
            const Duration(milliseconds: 5100),
            90,
          )
          .box,
      isNull,
    );
    hold.update(first, const Duration(seconds: 6), 90);
    hold.clear();
    expect(
      hold.update(miss, const Duration(milliseconds: 6100), 90).box,
      isNull,
    );
  });
  test('History uses all classes, ignores repeated detection frames and keeps five samples', () {
    final history = BreedHistory();
    List<BreedResult> sample(int i) => [
      BreedResult('Winner$i', 0.4),
      BreedResult('Runner$i', 0.35),
      const BreedResult('Labrador', 0.25),
    ];
    history.update(1, 1, sample(1));
    history.update(1, 1, sample(1));
    expect(history.count, 1);
    for (var i = 2; i <= 5; i++) {
      history.update(1, i, sample(i));
    }
    final averaged = history.update(1, 5, sample(5));
    expect(history.count, 5);
    expect(averaged.first.name, 'Labrador');
    expect(averaged.first.score, closeTo(0.25, 1e-9));
    for (var i = 6; i <= 10; i++) {
      history.update(1, i, [const BreedResult('New dog', 1)]);
    }
    expect(history.count, 5);
    expect(history.update(1, 10, []).single.name, 'New dog');
    expect(history.update(2, -1, []), isEmpty);
    expect(history.count, 0);
    expect(history.update(2, 11, sample(11)).first.name, 'Winner11');
    expect(history.count, 1);
  });

  testWidgets(
    'Only latest two results appear in overlay and photo text; averages remain available',
    (tester) async {
      const result = DogDetection(
        Size(640, 480),
        null,
        [BreedResult('Saluki', 0.6), BreedResult('Labrador', 0.2)],
        [BreedResult('Labrador', 0.4), BreedResult('Saluki', 0.3)],
        5,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BreedOverlay(detection: result)),
        ),
      );
      for (final line in result.classificationLines) {
        expect(find.text(line), findsOneWidget);
      }
      expect(find.text('Senaste'), findsNothing);
      expect(find.text('Medelvärde (5/5)'), findsNothing);
      expect(result.averagedBreeds.first.score, 0.4);
      expect(result.sampleCount, 5);
      expect(result.classificationLines, [
        'Saluki  60.0 %',
        'Labrador  20.0 %',
      ]);
    },
  );
  testWidgets(
    'Breed overlay survives a missing box until results are explicitly cleared',
    (tester) async {
      const breeds = [
        BreedResult('Golden retriever', 0.812),
        BreedResult('Labrador retriever', 0.103),
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BreedOverlay(
              detection: DogDetection(
                Size(640, 480),
                Rect.fromLTWH(10, 10, 100, 100),
                breeds,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Golden retriever  81.2 %'), findsOneWidget);
      expect(find.text('Labrador retriever  10.3 %'), findsOneWidget);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BreedOverlay(
              detection: DogDetection(Size(640, 480), null, breeds),
            ),
          ),
        ),
      );
      expect(find.text('Golden retriever  81.2 %'), findsOneWidget);
      expect(find.text('Labrador retriever  10.3 %'), findsOneWidget);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BreedOverlay(detection: null))),
      );
      expect(find.textContaining('retriever'), findsNothing);
    },
  );
  test('Portrait overlay includes centered preview crop', () {
    final box = mapDetectionBox(
      const Rect.fromLTRB(100, 100, 300, 400),
      const Size(480, 640),
      const Size(360, 800),
    );
    expect(box, const Rect.fromLTRB(5, 125, 255, 500));
  });
  test('Landscape overlay preserves scale and offsets', () {
    final box = mapDetectionBox(
      const Rect.fromLTRB(100, 100, 300, 400),
      const Size(640, 480),
      const Size(800, 360),
    );
    expect(box, const Rect.fromLTRB(125, 5, 375, 380));
  });
}
