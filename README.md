# Dog Camera

Dog Camera is a Flutter app for Android that detects dogs and suggests their breeds directly in the camera viewfinder. Unlike the original version, you do not need to take a photo to see the breed results.

Recognition runs on the phone. Camera frames and selected photos are not uploaded to a recognition service. Opening Wikipedia requires an internet connection.

## Using the app

1. Point the rear camera at a dog. A yellow frame marks the detected dog.
2. The two highest-scoring breed suggestions appear at the top of the preview.
3. Pinch to zoom or use the preset zoom buttons. Available zoom levels depend on the camera and device.
4. Tap the shutter to save a photo, including the currently displayed breed results, to the gallery.
5. Tap the thumbnail to open the latest saved photo in an external gallery app. Samsung Gallery is preferred when available; other devices use an available image viewer. Browsing other photos depends on that viewer.
6. Tap **Wikipedia** to read about the highest-ranked breed. When there is no current classification, the button can use the breed from the latest photo saved during the current app session.

The settings button at the top right provides:

- **Identify a breed in a photo**: select a saved photo and see two breed suggestions for the detected dog. If no dog is detected, the app asks for a clearer photo.
- **Shutter sound**: enable or disable the capture sound. The choice is saved between app launches.
- **About breed identification**: a brief explanation of the results and their limitations.

The app interface and breed names are in English. Android's photo picker and external apps follow their own language settings.

## How recognition works

Detection and classification are separate tasks. Detecting a dog answers **where is the dog?** Classification answers **which of the supported breeds does it resemble?**

```text
Flutter camera preview and image stream
                 |
                 v
Android CameraX (through Flutter's camera plugin)
                 |
        YUV frame sent to Kotlin
                 |
        RGB conversion and rotation
                 |
                 v
MediaPipe ObjectDetector + EfficientDet Lite0
                 |
           Detected dog box
            /           \
           v             v
Yellow frame       Crop with margin
in Flutter         Resize/pad to 224 x 224
                         |
                         v
              MediaPipe ImageClassifier
                  + dogs_metadata.tflite
                         |
                         v
               Two breed suggestions
                   shown in Flutter
```

### Flutter and CameraX

Flutter implements the preview, controls, result overlay, settings, and navigation. The `camera` package uses its endorsed CameraX implementation on Android. Zoom is applied through the camera controller, rather than by enlarging the displayed preview.

Dart sends selected YUV420 frames to native Kotlin code over a platform channel. Kotlin converts them to RGB, limits the longest side to 640 pixels, and rotates them for inference. The yellow frame is mapped back to the preview's centered, cropped layout.

### TensorFlow Lite and MediaPipe

**TensorFlow Lite** is the format/runtime used for the bundled neural-network models. The app uses existing `.tflite` files for inference; it does not train a model on the phone.

**MediaPipe Tasks Vision** provides the Android `ObjectDetector` and `ImageClassifier` APIs used to load and execute those models and return boxes, category labels, and scores. The app calls these APIs from Kotlin rather than running a TensorFlow Lite interpreter directly in Dart.

The two models are stored in `android/app/src/main/assets`:

| Model | Purpose | Execution in live mode |
| --- | --- | --- |
| `efficientdet_lite0.tflite` | General object detection; the app retains detections labelled `dog` | GPU, with CPU fallback |
| `dogs_metadata.tflite` | Dog-breed classification | CPU on a separate background worker |

The breed model was developed for the original app using transfer learning from MobileNet and images from Stanford Dogs plus additional collected examples. The **bundled model currently contains 116 labels**, including the custom additions. Its embedded `dog_labels.txt` is the authoritative list for this app; it is not identical to the standard Stanford Dogs class list.

For breed classification, `BreedInput` adds a 20% margin on each side of the dog's bounding box where the image permits. It preserves the crop's proportions, resizes it into a 224 x 224 image, and fills unused space with gray. Live recognition and saved-photo recognition share this preprocessing.

The app chooses one dog for classification: the largest bounding box among the five highest-scoring dog detections. It does not display separate breed results for every dog in a group.

### Keeping the preview responsive

- Live detection runs on a dedicated native worker, with only one request in flight. Frames are skipped while it is busy rather than queued.
- Detection requests are spaced at least 50 ms apart. This is a maximum request rate of 20 per second, not a guaranteed inference rate. Actual speed depends on the device and workload.
- Breed classification uses a separate, lower-priority CPU worker. It accepts no queued jobs and waits one second after each classification before accepting another.
- GPU detector creation, inference, and disposal use the same worker thread.
- The yellow frame remains for one second after the last positive detection to reduce blinking. Small position changes are animated over 60 ms; large movements snap to the new position to avoid lag.
- Breed results remain visible between classifications and are cleared when the view changes or the dog has been absent long enough.

A rolling arithmetic average of the last five completed classifications remains implemented in `BreedHistory`, with resets based on view/subject-change heuristics. It is currently hidden: both the live overlay and saved-photo annotations use the two best results from the latest individual classification.

### Saved-photo analysis and capture

Photo analysis pauses the live camera while the user is in settings and the photo-analysis screen. The native photo worker decodes the chosen image with orientation correction and a maximum side of 2048 pixels, detects a dog, and classifies its crop on the CPU. The UI shows the original photo and the crop's two best results. Whole-image comparison results remain available internally but are not shown to users.

The live detector currently uses a score threshold of **0.25**; saved-photo detection uses **0.40**. These thresholds control whether a dog is detected, not how certain its breed is.

Taking a photo captures a still image and writes the breed text visible at the time the shutter was pressed onto the saved JPEG. The still is not independently reclassified, so the text may lag a moving or changing subject. Photos are saved through Android MediaStore to `Pictures/Dog Camera`; the app retains a small private thumbnail.

## Recognition limitations

- The model can only return labels it was trained to predict. It has no general-purpose unknown-breed result.
- Several popular breeds, including Dalmatian, are missing from the current model. An unsupported dog can therefore receive a confident but incorrect supported label.
- Percentages are model scores, not calibrated probabilities or proof of breed ancestry.
- Mixed breeds, unusual poses, poor lighting, small subjects, and photographs of computer screens can produce misleading results.
- Averaging predictions cannot add missing breeds or reliably correct systematic model errors.

## Source layout

| File | Responsibility |
| --- | --- |
| `lib/main.dart` | App entry point, English locale, and theme |
| `lib/camera_screen.dart` | Camera lifecycle, zoom, capture, overlays, and navigation |
| `lib/dog_detection.dart` | Platform-channel detection client, result history, box retention and animation |
| `lib/photo_store.dart` | Photo and settings calls, persistent thumbnail |
| `lib/settings_screen.dart` | Sound preference, photo-analysis entry point, and app information |
| `lib/image_test_screen.dart` | User-facing saved-photo breed identification |
| `android/app/src/main/kotlin/se/ndssoft/dog_camera/MainActivity.kt` | Android platform channels, MediaStore, image picker, Wikipedia, and saved preferences |
| `android/app/src/main/kotlin/se/ndssoft/dog_camera/DogDetector.kt` | Live frame conversion and dog detection |
| `android/app/src/main/kotlin/se/ndssoft/dog_camera/BreedClassifier.kt` | Background breed inference and result lifetime |
| `android/app/src/main/kotlin/se/ndssoft/dog_camera/BreedInput.kt` | Shared crop preparation |
| `android/app/src/main/kotlin/se/ndssoft/dog_camera/ImageLab.kt` | Saved-photo inference and JPEG text annotation |
| `android/app/proguard-rules.pro` | Release keep rules for TensorFlow Lite, MediaPipe, protobuf, and Flogger |
| `test/` | Flutter unit and widget tests |

The recognition and photo integration described here is Android-specific. Other Flutter platform folders do not imply equivalent functionality on those platforms.

## Development

Open the Flutter project root (the directory containing `pubspec.yaml`) in Android Studio, rather than opening only its `android` subdirectory.

The project has been developed with Flutter 3.50.1. The current Dart SDK constraint is `^3.13.0`. Dependency versions are recorded in `pubspec.yaml` and `pubspec.lock`; native MediaPipe Tasks Vision is pinned to `0.10.35` in `android/app/build.gradle.kts`.

```sh
flutter pub get
flutter devices
flutter run
```

Run checks with:

```sh
flutter test
flutter analyze
```

Use a physical Android device to check recognition speed, zoom range, gallery integration, sound, and camera recovery after returning from another screen. Widget tests do not verify native model inference.

## Release builds

```sh
flutter build apk --release
flutter install --release
```

If several devices are connected, add `-d DEVICE_ID` to the install command.

Test a release build as well as a debug build. Android's R8 optimizer can remove or rename fields accessed through JNI or reflection. The keep rules in `android/app/proguard-rules.pro` protect MediaPipe and protobuf fields; without them, initialization can fail with errors such as `Field platform_ ... not found`, even when `flutter run` works. The current Flutter Gradle plugin includes this rules file in release builds. Model assets are configured not to be compressed.

For Google Play, preserve the application ID **`se.ndssoft.dog_camera`** and use the registered signing/upload configuration. The checked-in release build configuration currently uses the debug signing key and must be configured for publishing. The version and version code come from `pubspec.yaml`; use a version code greater than the one already uploaded to Play.


### Release troubleshooting (December 2026)

Debug mode worked while the optimized release APK failed. Three separate issues were identified and addressed in `android/app/proguard-rules.pro`:

| Symptom | Cause and correction |
| --- | --- |
| `Dog detection is unavailable` with `Field platform_ ... not found` in Logcat | R8 removed or renamed fields required by protobuf runtime lookup. Preserve MediaPipe classes and the fields of classes extending `com.google.protobuf.GeneratedMessageLite`. Both GPU and CPU initialization failed, so switching delegates did not solve it. |
| R8 build errors for `CalculatorProfileProto$CalculatorProfile` and `GraphTemplateProto$CalculatorGraphTemplate` | Preserving MediaPipe exposed references to optional profiling and graph-template types not included in the dependency. Add only the two exact `-dontwarn` exceptions generated in `build/app/outputs/mapping/release/missing_rules.txt`; this app does not use those APIs. |
| Startup crash: `ExceptionInInitializerError`, caused by `no caller found on the stack` in `Graph` initialization | MediaPipe's Flogger logging library uses stack-based caller lookup. Preserve `com.google.common.flogger.**` and the `SourceFile`, `LineNumberTable`, `EnclosingMethod`, and `InnerClasses` attributes. |

Keep these protections together. Package-update notices and icon tree-shaking messages were unrelated to these failures. Do not broadly suppress new R8 warnings without investigating them.

**Building does not install the new APK.** After changing the rules, rebuild and install before testing. One apparent recurrence was traced to an older APK still installed on the phone: the new build already contained the Flogger fix. After installing the corrected APK, the user reported that it appeared to work; this was not a full release acceptance test.

Useful diagnostic commands (replace `DEVICE_ID` with the identifier from `flutter devices`):

```sh
flutter build apk --release
flutter install --release -d DEVICE_ID
adb -s DEVICE_ID logcat -d -b crash
adb -s DEVICE_ID logcat -d -s DogDetector:V DogBreeds:V AndroidRuntime:E
adb -s DEVICE_ID shell dumpsys package se.ndssoft.dog_camera
```

In the package information, inspect `lastUpdateTime`. For obfuscated crash logs, compare the `r8-map-id` with `pg_map_id` in `build/app/outputs/mapping/release/mapping.txt`. The effective R8 rules are recorded in the adjacent `configuration.txt`. A different mapping ID indicates that the crash and the local mapping file come from different builds; also check log timestamps because Logcat retains earlier crashes.

Before publishing, test live detection and breed classification, saved-photo analysis, photo saving, Wikipedia, and camera recovery in the newly installed release APK.

The source code is available for noncommercial use under the PolyForm Noncommercial License 1.0.0. For commercial licensing inquiries, please contact the author.