import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show DeviceOrientation, PlatformException;
import 'package:gal/gal.dart';

import 'photo_store.dart';
import 'dog_detection.dart';
import 'settings_screen.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    this.findCameras = availableCameras,
    this.photos,
  });

  final Future<List<CameraDescription>> Function() findCameras;
  final PhotoStore? photos;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  late final PhotoStore _photos = widget.photos ?? PhotoStore();
  CameraController? _controller;
  Future<void> _cameraWork = Future<void>.value();
  Uint8List? _thumbnail;
  String? _cameraError;
  bool _active = true;
  bool _saving = false;
  String? _savedPhotoBreed;
  bool _openingGallery = false;
  bool _testingImage = false;
  AudioPlayer? _shutterPlayer;
  Future<void>? _soundReady;
  double _minZoom = 1;
  double _maxZoom = 1;
  double _zoom = 1;
  double _previousScale = 1;
  int _pinchPointers = 0;
  final ValueNotifier<double> _zoomDisplay = ValueNotifier(1);
  Timer? _zoomTimer;
  final _detector = DogDetector();
  final ValueNotifier<DogDetection?> _detection = ValueNotifier(null);
  bool _detecting = false;
  bool _detectionFailed = false;
  final Stopwatch _frameClock = Stopwatch()..start();
  int _lastFrame = -200;
  int _viewRevision = 0;
  Timer? _boxExpiry;
  final _boxHold = DogBoxHold();
  Timer? _breedExpiry;

  void _clearDetection() {
    _viewRevision++;
    _boxExpiry?.cancel();
    _boxHold.clear();
    _breedExpiry?.cancel();
    _detection.value = null;
  }

  Future<void> _startDetection(CameraController controller) async {
    try {
      await controller.startImageStream(
        (image) => _detectFrame(controller, image),
      );
    } catch (_) {
      if (mounted && identical(controller, _controller)) {
        _showMessage(
          'Live dog detection could not start. Camera is still available.',
        );
      }
    }
  }

  Future<void> _detectFrame(
    CameraController controller,
    CameraImage image,
  ) async {
    if (!mounted ||
        !_active ||
        _saving ||
        _detecting ||
        _detectionFailed ||
        !identical(controller, _controller) ||
        // Allow up to 20 detections/sec, but never queue frames during inference.
        _frameClock.elapsedMilliseconds - _lastFrame < 50) {
      return;
    }
    _detecting = true;
    _lastFrame = _frameClock.elapsedMilliseconds;
    final revision = _viewRevision;
    final orientation = controller.value.deviceOrientation;
    final degrees = switch (orientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final rotation =
        (controller.description.sensorOrientation - degrees + 360) % 360;
    try {
      final result = await _detector.detect(
        image,
        rotation,
        revision: revision,
      );
      if (!mounted ||
          !_active ||
          _saving ||
          revision != _viewRevision ||
          !identical(controller, _controller) ||
          orientation != controller.value.deviceOrientation) {
        return;
      }
      _detection.value = _boxHold.update(result, _frameClock.elapsed, rotation);
      if (result.box != null) {
        // Renew only on a real detection, never on a frame without a dog.
        _boxExpiry?.cancel();
        _boxExpiry = Timer(DogBoxHold.duration, () {
          _boxHold.clear();
          if (mounted) {
            final current = _detection.value;
            if (current != null) {
              _detection.value = DogDetection(
                current.imageSize,
                null,
                current.breeds,
                current.averagedBreeds,
                current.sampleCount,
              );
            }
          }
        });
        _breedExpiry?.cancel();
        _breedExpiry = Timer(const Duration(seconds: 3), () {
          if (mounted) {
            final current = _detection.value;
            if (current != null) {
              _detection.value = DogDetection(current.imageSize, current.box);
            }
          }
        });
      }
    } catch (_) {
      if (mounted && identical(controller, _controller)) {
        _detectionFailed = true;
        _clearDetection();
        _showMessage(
          'Dog detection is unavailable. Restart the camera to try again.',
        );
      }
    } finally {
      _detecting = false;
    }
  }

  void _requestZoom(double value) {
    final controller = _controller;
    if (controller == null || !_active || _saving) return;
    _clearDetection();
    _zoom = value.clamp(_minZoom, _maxZoom).toDouble();
    _zoomDisplay.value = _zoom;
    // Send the most recent target at ~60 Hz without waiting for the camera's
    // capture-result acknowledgement. CameraX supersedes older zoom requests.
    _zoomTimer ??= Timer(const Duration(milliseconds: 16), () {
      _zoomTimer = null;
      if (!mounted || !_active || !identical(controller, _controller)) return;
      unawaited(_sendZoom(controller, _zoom));
    });
  }

  Future<void> _sendZoom(CameraController controller, double target) async {
    try {
      await controller.setZoomLevel(target);
    } on CameraException {
      // A newer request or camera disposal can cancel an in-flight operation.
    } on PlatformException {
      // CameraX may also report cancellation through the platform channel.
    }
  }

  void _updatePinch(ScaleUpdateDetails details) {
    if (details.pointerCount < 2 || details.pointerCount != _pinchPointers) {
      _pinchPointers = details.pointerCount;
      _previousScale = details.scale;
      return;
    }
    if (_previousScale > 0) {
      _requestZoom(_zoom * details.scale / _previousScale);
    }
    _previousScale = details.scale;
  }

  Future<void> _prepareSound() async {
    try {
      final player = _shutterPlayer ??= AudioPlayer();
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setSource(AssetSource('sounds/shutter.wav'));
    } catch (_) {
      // Sound availability must never prevent a photo being captured.
    }
  }

  Future<void> _playShutterSound() async {
    try {
      if (!await _photos.shutterSoundEnabled()) return;
      await (_soundReady ??= _prepareSound());
      if (!mounted) return;
      await _shutterPlayer?.seek(Duration.zero);
      await _shutterPlayer?.resume();
    } catch (_) {
      // Capture still succeeds if the device cannot play audio.
    }
  }

  Future<void> _disposeSound() async {
    await _soundReady;
    await _shutterPlayer?.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreThumbnail());
    _scheduleCameraUpdate();
  }

  Future<void> _restoreThumbnail() async {
    try {
      final thumbnail = await _photos.loadThumbnail();
      if (mounted && _thumbnail == null) setState(() => _thumbnail = thumbnail);
    } catch (_) {
      // A missing or unreadable thumbnail must not prevent taking photos.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed && !_testingImage;
    _scheduleCameraUpdate();
  }

  void _scheduleCameraUpdate() {
    // Serialize initialization/disposal, including permission-dialog transitions.
    _cameraWork = _cameraWork.then((_) => _updateCamera());
  }

  Future<void> _updateCamera() async {
    if (!mounted || !_active) {
      if (mounted) _clearDetection();
      _zoomTimer?.cancel();
      _zoomTimer = null;
      final old = _controller;
      _controller = null;
      if (mounted) setState(() {});
      await _disposeCamera(old);
      return;
    }
    if (_controller != null) return;
    setState(() => _cameraError = null);
    CameraController? candidate;
    try {
      final cameras = await widget.findCameras();
      if (!mounted || !_active) return;
      if (cameras.isEmpty) {
        throw StateError('No camera is available on this device.');
      }
      final camera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      candidate = CameraController(
        camera,
        ResolutionPreset.max,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await candidate.initialize();
      try {
        _minZoom = await candidate.getMinZoomLevel();
        _maxZoom = await candidate.getMaxZoomLevel();
        _zoom = _zoom.clamp(_minZoom, _maxZoom).toDouble();
        await candidate.setZoomLevel(_zoom);
      } on CameraException {
        // Cameras without zoom support should still show a usable preview.
        _minZoom = _maxZoom = _zoom = 1;
      }
      if (!mounted || !_active) {
        await _disposeCamera(candidate);
        return;
      }
      _zoomDisplay.value = _zoom;
      setState(() => _controller = candidate);
      _detectionFailed = false;
      await _startDetection(candidate);
      _soundReady ??= _prepareSound();
    } catch (error) {
      await _disposeCamera(candidate);
      if (mounted && _active) {
        setState(
          () => _cameraError =
              error is CameraException && error.code.startsWith('CameraAccess')
              ? 'Camera access is needed. Allow it in Settings, then try again.'
              : 'Could not start the camera. Please try again.',
        );
        if (error is StateError && camerasUnavailable(error)) {
          setState(
            () => _cameraError = 'No camera is available on this device.',
          );
        }
      }
    }
  }

  bool camerasUnavailable(StateError error) =>
      error.message == 'No camera is available on this device.';

  Future<void> _disposeCamera(CameraController? controller) async {
    try {
      await controller?.dispose();
    } catch (_) {
      // Continue releasing our reference even if the platform has disconnected.
    }
  }

  Future<void> _takePhoto() async {
    final controller = _controller;
    if (_saving || controller == null || !controller.value.isInitialized) {
      return;
    }
    final detection = _detection.value;
    final lines = detection?.classificationLines ?? const <String>[];
    final breeds = detection?.breeds ?? const <BreedResult>[];
    final capturedBreed = breeds.isEmpty ? null : breeds.first.name;
    setState(() => _saving = true);
    _clearDetection();
    XFile? photo;
    bool saved = false;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      unawaited(_playShutterSound());
      photo = await controller.takePicture();
      if (lines.isNotEmpty) await _photos.annotatePhoto(photo.path, lines);
      await _photos.saveToGallery(photo.path);
      saved = true;
      // Keep the exact breed captured with the photo when live results clear.
      _savedPhotoBreed = capturedBreed;
      try {
        final thumbnail = await _photos.rememberThumbnail(photo.path);
        if (mounted) setState(() => _thumbnail = thumbnail);
        _showMessage('Photo saved to gallery');
      } catch (_) {
        _showMessage('Photo saved, but its thumbnail could not be updated.');
      }
    } on GalException catch (error) {
      _showMessage(error.type.message);
    } catch (_) {
      _showMessage('Could not save the photo. Please try again.');
    } finally {
      if (saved && photo != null) {
        try {
          await File(photo.path).delete();
        } catch (_) {
          // The system can clean up a remaining temporary capture later.
        }
      }
      if (mounted) setState(() => _saving = false);
      if (mounted &&
          _active &&
          identical(controller, _controller) &&
          !controller.value.isStreamingImages) {
        await _startDetection(controller);
      }
    }
  }

  Future<void> _openGallery() async {
    if (_openingGallery) return;
    setState(() => _openingGallery = true);
    try {
      await _photos.openGallery();
    } on PlatformException catch (error) {
      _showMessage(error.message ?? 'Could not open the saved photo.');
    } catch (_) {
      _showMessage(
        'Could not open the gallery. Check that a gallery app is installed.',
      );
    } finally {
      if (mounted) setState(() => _openingGallery = false);
    }
  }

  Future<void> _openWikipedia(String breed) async {
    try {
      await _photos.openWikipedia(breed);
    } catch (_) {
      _showMessage(
        'Could not open Wikipedia. Check that a browser is installed.',
      );
    }
  }

  Future<void> _openSettings() async {
    if (_saving || _testingImage) return;
    _testingImage = true;
    _active = false;
    _scheduleCameraUpdate();
    await _cameraWork;
    if (!mounted) return;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsScreen(photos: _photos),
        ),
      );
    } finally {
      _testingImage = false;
      if (mounted) {
        _active =
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
        _scheduleCameraUpdate();
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _zoomTimer?.cancel();
    _zoomDisplay.dispose();
    _boxExpiry?.cancel();
    _breedExpiry?.cancel();
    _detection.dispose();
    _active = false;
    _scheduleCameraUpdate();
    unawaited(_disposeSound());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready =
        controller != null && controller.value.isInitialized && _active;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (ready)
              LayoutBuilder(
                builder: (context, constraints) {
                  final portrait =
                      MediaQuery.orientationOf(context) == Orientation.portrait;
                  final ratio = portrait
                      ? 1 / controller.value.aspectRatio
                      : controller.value.aspectRatio;
                  // Fill the view without stretching; controls sit over the image.
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (details) {
                      _pinchPointers = details.pointerCount;
                      _previousScale = 1;
                    },
                    onScaleUpdate: _updatePinch,
                    child: ClipRect(
                      child: FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: constraints.maxHeight * ratio,
                          height: constraints.maxHeight,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CameraPreview(controller),
                              IgnorePointer(
                                child: ValueListenableBuilder<DogDetection?>(
                                  valueListenable: _detection,
                                  builder: (_, detection, _) =>
                                      AnimatedDogBox(detection: detection),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              )
            else
              Center(
                child: _cameraError != null
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 144),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_cameraError!, textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: _scheduleCameraUpdate,
                              child: const Text('Try again'),
                            ),
                          ],
                        ),
                      )
                    : const CircularProgressIndicator(color: Colors.white),
              ),
            if (ready)
              Positioned(
                top: 12,
                left: 16,
                right: 72,
                child: IgnorePointer(
                  child: ValueListenableBuilder<DogDetection?>(
                    valueListenable: _detection,
                    builder: (_, detection, _) =>
                        BreedOverlay(detection: detection),
                  ),
                ),
              ),
            Positioned(
              right: 12,
              top: 12,
              child: IconButton(
                tooltip: 'Settings',
                onPressed: _saving || _testingImage ? null : _openSettings,
                style: IconButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.black54,
                ),
                icon: const Icon(Icons.settings_outlined),
              ),
            ),
            if (ready && _maxZoom > _minZoom)
              Positioned(
                left: 0,
                right: 0,
                bottom: 112,
                child: Center(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _zoomDisplay,
                    builder: (context, zoom, _) {
                      final presets = [0.6, 1.0, 2.0, 3.0, 5.0, 10.0]
                          .where(
                            (v) =>
                                v >= _minZoom - 0.001 && v <= _maxZoom + 0.001,
                          )
                          .toList();
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${zoom.toStringAsFixed(1)}×',
                            style: const TextStyle(
                              color: Colors.white,
                              shadows: [
                                Shadow(blurRadius: 4, color: Colors.black),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            decoration: BoxDecoration(
                              color: const Color(0x66000000),
                              borderRadius: BorderRadius.circular(28),
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: presets.map((preset) {
                                  final selected = (zoom - preset).abs() < 0.05;
                                  final label = preset < 1
                                      ? '0.6'
                                      : preset.toInt().toString();
                                  return TextButton(
                                    onPressed: _saving
                                        ? null
                                        : () => _requestZoom(preset),
                                    style: TextButton.styleFrom(
                                      foregroundColor: selected
                                          ? Colors.amber
                                          : Colors.white,
                                      backgroundColor: selected
                                          ? Colors.black26
                                          : Colors.transparent,
                                      minimumSize: const Size(48, 48),
                                      padding: EdgeInsets.zero,
                                      shape: const CircleBorder(),
                                    ),
                                    child: Text('$label×'),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.only(top: 40, bottom: 24),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0x33000000)],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Center(
                        child: Semantics(
                          label: 'Open gallery',
                          button: true,
                          child: Tooltip(
                            message: 'Open gallery',
                            child: SizedBox.square(
                              dimension: 48,
                              child: Material(
                                color: const Color(0x55000000),
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: _openingGallery || _saving
                                      ? null
                                      : _openGallery,
                                  child: _thumbnail == null
                                      ? const Icon(
                                          Icons.photo_library_outlined,
                                          color: Colors.white,
                                        )
                                      : Image.memory(
                                          _thumbnail!,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, _, _) => const Icon(
                                            Icons.photo_library_outlined,
                                            color: Colors.white,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox.square(
                      dimension: 64,
                      child: IconButton(
                        tooltip: _saving ? 'Saving photo' : 'Take photo',
                        onPressed: ready && !_saving ? _takePhoto : null,
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xFFFAF9F6),
                          disabledBackgroundColor: Colors.white54,
                          foregroundColor: Colors.black,
                          shape: const CircleBorder(),
                          padding: EdgeInsets.zero,
                        ),
                        icon: _saving
                            ? const SizedBox.square(
                                dimension: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black54,
                                ),
                              )
                            : const SizedBox.expand(),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: ValueListenableBuilder<DogDetection?>(
                          valueListenable: _detection,
                          builder: (_, detection, _) {
                            final breeds =
                                detection?.breeds ?? const <BreedResult>[];
                            final breed = breeds.isEmpty
                                ? _savedPhotoBreed
                                : breeds.first.name;
                            return TextButton(
                              onPressed: _saving || breed == null
                                  ? null
                                  : () => _openWikipedia(breed),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                disabledForegroundColor: Colors.white38,
                                backgroundColor: Colors.black54,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              child: const Text('Wikipedia'),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
