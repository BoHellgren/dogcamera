import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class DogDetection {
  const DogDetection(
    this.imageSize,
    this.box, [
    this.breeds = const [],
    this.averagedBreeds = const [],
    this.sampleCount = 0,
  ]);
  final Size imageSize;
  final Rect? box;
  final List<BreedResult> breeds;
  final List<BreedResult> averagedBreeds;
  final int sampleCount;

  // Keep BreedHistory and averagedBreeds for future evaluation.
  List<String> get classificationLines =>
      breeds.take(2).map(formatBreed).toList();
}

String formatBreed(BreedResult row) =>
    '${row.name}  ${(row.score * 100).toStringAsFixed(1)} %';

/// Retain geometry only; missed frames must not become new classifications.
class DogBoxHold {
  // static const duration = Duration(seconds: 2);
  static const duration = Duration(seconds: 1);
  Rect? _box;
  Size? _size;
  int? _rotation;
  Duration? _lastSeen;

  void clear() {
    _box = null;
    _size = null;
    _rotation = null;
    _lastSeen = null;
  }

  DogDetection update(DogDetection result, Duration now, int rotation) {
    if (_size != result.imageSize || _rotation != rotation) clear();
    _size = result.imageSize;
    _rotation = rotation;
    if (result.box != null) {
      _box = result.box;
      _lastSeen = now;
    } else if (_lastSeen == null || now - _lastSeen! >= duration) {
      _box = null;
    }
    return DogDetection(
      result.imageSize,
      _box,
      result.breeds,
      result.averagedBreeds,
      result.sampleCount,
    );
  }
}

/// Each completed inference contributes once, regardless of detection frame rate.
class BreedHistory {
  int? _generation;
  int? _lastId;
  final List<List<BreedResult>> _samples = [];
  int get count => _samples.length;

  List<BreedResult> update(int generation, int id, List<BreedResult> rows) {
    if (_generation != generation) {
      _samples.clear();
      _lastId = null;
      _generation = generation;
    }
    if (id >= 0 && id != _lastId && rows.isNotEmpty) {
      _lastId = id;
      _samples.add(List.of(rows));
      if (_samples.length > 5) _samples.removeAt(0);
    }
    final sums = <String, double>{};
    for (final sample in _samples) {
      for (final row in sample) {
        sums.update(
          row.name,
          (value) => value + row.score,
          ifAbsent: () => row.score,
        );
      }
    }
    final result =
        sums.entries
            .map((e) => BreedResult(e.key, e.value / _samples.length))
            .toList()
          ..sort((a, b) => b.score.compareTo(a.score));
    return result.take(2).toList();
  }
}

class BreedResult {
  const BreedResult(this.name, this.score);
  final String name;
  final double score;
}

class DogDetector {
  final BreedHistory _history = BreedHistory();
  static const _channel = MethodChannel('se.ndssoft.dog_camera/detector');
  final Stopwatch _logClock = Stopwatch()..start();
  int _frames = 0;
  int _roundTripMs = 0;
  int _preparationMs = 0;
  int _inferenceMs = 0;

  Future<DogDetection> detect(
    CameraImage image,
    int rotation, {
    int revision = 0,
  }) async {
    final timing = Stopwatch()..start();
    final result = await _channel.invokeMapMethod<String, dynamic>('detect', {
      'width': image.width,
      'height': image.height,
      'rotation': rotation,
      'revision': revision,
      'planes': image.planes
          .map(
            (plane) => {
              'bytes': plane.bytes,
              'rowStride': plane.bytesPerRow,
              'pixelStride': plane.bytesPerPixel ?? 1,
            },
          )
          .toList(),
    });
    if (result == null) throw StateError('No detector result');
    if (kDebugMode) {
      _frames++;
      _roundTripMs += timing.elapsedMilliseconds;
      _preparationMs += (result['preparationMs'] as num?)?.toInt() ?? 0;
      _inferenceMs += (result['inferenceMs'] as num?)?.toInt() ?? 0;
      if (_logClock.elapsedMilliseconds >= 5000) {
        debugPrint(
          'DogDetector ${result['delegate']}: '
          '${(_frames * 1000 / _logClock.elapsedMilliseconds).toStringAsFixed(1)} results/s; '
          'average round trip ${_roundTripMs ~/ _frames} ms, '
          'conversion ${_preparationMs ~/ _frames} ms, '
          'inference ${_inferenceMs ~/ _frames} ms; '
          'source ${image.width}x${image.height}',
        );
        _frames = _roundTripMs = _preparationMs = _inferenceMs = 0;
        _logClock.reset();
      }
    }
    final box = result['box'] as List?;
    final breeds = (result['breeds'] as List? ?? [])
        .map(
          (row) => BreedResult(
            row['breed'] as String,
            (row['score'] as num).toDouble(),
          ),
        )
        .toList();
    final averaged = _history.update(
      (result['breedGeneration'] as num?)?.toInt() ?? -1,
      (result['breedId'] as num?)?.toInt() ?? -1,
      breeds,
    );
    return DogDetection(
      Size(
        (result['width'] as num).toDouble(),
        (result['height'] as num).toDouble(),
      ),
      box == null
          ? null
          : Rect.fromLTRB(
              (box[0] as num).toDouble(),
              (box[1] as num).toDouble(),
              (box[2] as num).toDouble(),
              (box[3] as num).toDouble(),
            ),
      breeds.take(2).toList(),
      averaged,
      _history.count,
    );
  }
}

class BreedOverlay extends StatelessWidget {
  const BreedOverlay({super.key, required this.detection});
  final DogDetection? detection;
  @override
  Widget build(BuildContext context) {
    final rows = detection?.classificationLines ?? const <String>[];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows
            .map(
              (row) => Text(
                row,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}

/// Match the centered BoxFit.cover used by the camera preview.
Rect mapDetectionBox(Rect box, Size image, Size view) {
  final scale = math.max(view.width / image.width, view.height / image.height);
  final offset = Offset(
    (view.width - image.width * scale) / 2,
    (view.height - image.height * scale) / 2,
  );
  return Rect.fromLTRB(
    box.left * scale + offset.dx,
    box.top * scale + offset.dy,
    box.right * scale + offset.dx,
    box.bottom * scale + offset.dy,
  );
}

class AnimatedDogBox extends StatefulWidget {
  const AnimatedDogBox({super.key, required this.detection});
  static const moveDuration = Duration(milliseconds: 60);
  // Catch up immediately if the target has moved over half a box width/height.
  static const snapDistanceFraction = 0.5;
  final DogDetection? detection;

  @override
  State<AnimatedDogBox> createState() => _AnimatedDogBoxState();
}

class _AnimatedDogBoxState extends State<AnimatedDogBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _movement = AnimationController(
    vsync: this,
    duration: AnimatedDogBox.moveDuration,
    value: 1,
  );
  Rect? _from;
  Rect? _to;

  Rect? get _visibleBox =>
      _to == null ? null : Rect.lerp(_from, _to, _movement.value);

  @override
  void initState() {
    super.initState();
    _from = _to = widget.detection?.box;
  }

  @override
  void didUpdateWidget(AnimatedDogBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.detection?.box;
    if (target == null ||
        _to == null ||
        widget.detection?.imageSize != oldWidget.detection?.imageSize) {
      _movement.stop();
      _from = _to = target;
      _movement.value = 1;
    } else if (target != _to) {
      // Retarget from the currently painted position, even mid-animation.
      final visible = _visibleBox!;
      final distance = (target.center - visible.center).distance;
      final shortSide = math.min(visible.width, visible.height);
      final resized =
          target.width > visible.width * 2 ||
          target.width * 2 < visible.width ||
          target.height > visible.height * 2 ||
          target.height * 2 < visible.height;
      _from = visible;
      _to = target;
      if (distance > shortSide * AnimatedDogBox.snapDistanceFraction ||
          resized) {
        // Do not animate across a stale location after scrolling or lost detection.
        _movement.stop();
        _from = target;
        _movement.value = 1;
      } else {
        _movement.forward(from: 0);
      }
    }
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: DogBoxPainter(
        box: () => _visibleBox,
        imageSize: widget.detection?.imageSize ?? Size.zero,
        movement: _movement,
      ),
    ),
  );

  @override
  void dispose() {
    _movement.dispose();
    super.dispose();
  }
}

class DogBoxPainter extends CustomPainter {
  DogBoxPainter({
    required this.box,
    required this.imageSize,
    required Listenable movement,
  }) : super(repaint: movement);
  final Rect? Function() box;
  final Size imageSize;
  @override
  void paint(Canvas canvas, Size size) {
    final rectangle = box();
    if (rectangle == null || imageSize.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
      mapDetectionBox(rectangle, imageSize, size),
      Paint()
        ..color = Colors.yellow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(DogBoxPainter oldDelegate) =>
      oldDelegate.imageSize != imageSize || oldDelegate.box != box;
}
