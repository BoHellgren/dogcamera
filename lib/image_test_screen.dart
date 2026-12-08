import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'photo_store.dart';

class ImageTestScreen extends StatefulWidget {
  const ImageTestScreen({super.key, required this.photos});
  final PhotoStore photos;
  @override
  State<ImageTestScreen> createState() => _ImageTestScreenState();
}

class _ImageTestScreenState extends State<ImageTestScreen> {
  late Future<Map<String, dynamic>?> _test;
  @override
  void initState() {
    super.initState();
    _test = widget.photos.testImage();
  }

  Widget _results(List<dynamic> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: rows
        .take(2)
        .map(
          (row) => Text(
            '${row['breed']}  ${((row['score'] as num) * 100).toStringAsFixed(1)} %',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
        )
        .toList(),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Identify breed')),
    body: SafeArea(
      child: FutureBuilder<Map<String, dynamic>?>(
        future: _test,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Choose a photo and wait for the results…'),
                ],
              ),
            );
          }
          final data = snapshot.data;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (snapshot.hasError)
                const Text('Could not analyse this photo. Try another one.'),
              if (!snapshot.hasError && data == null)
                const Text('No photo selected.'),
              if (data != null) ...[
                Image.memory(
                  data['original'] as Uint8List,
                  height: 300,
                  fit: BoxFit.contain,
                ),
                const SizedBox(height: 20),
                if (data['crop'] != null) ...[
                  const Text('Possible breeds', style: TextStyle(fontSize: 22)),
                  const SizedBox(height: 12),
                  _results(data['cropResults'] as List),
                  const SizedBox(height: 16),
                  const Text(
                    'These suggestions may be incorrect. Not all dog breeds are supported.',
                  ),
                ] else
                  const Text(
                    'No dog was found. Try a clearer photo with the dog closer to the camera.',
                  ),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => setState(() {
                  _test = widget.photos.testImage();
                }),
                child: const Text('Choose another photo'),
              ),
            ],
          );
        },
      ),
    ),
  );
}
