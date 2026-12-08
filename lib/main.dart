import 'package:flutter/material.dart';

import 'camera_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DogCameraApp());
}

class DogCameraApp extends StatelessWidget {
  const DogCameraApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Dog Camera',
    locale: const Locale('en'),
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: Colors.black,
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.white,
        brightness: Brightness.dark,
      ),
    ),
    home: const CameraScreen(),
  );
}
