import 'package:flutter/material.dart';

import 'image_test_screen.dart';
import 'photo_store.dart';

const recognitionInfo =
    'Dog Camera suggests two possible dog breeds. '
    'Not all breeds are supported, and even clear photos can give incorrect results. '
    'Percentages are model scores, not a guarantee of the correct breed. '
    'Images are analysed on your phone. Wikipedia requires an internet connection.';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.photos});
  final PhotoStore photos;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _sound;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final sound = await widget.photos.shutterSoundEnabled();
      if (mounted) {
        setState(() {
          _sound = sound;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load the setting.');
    }
  }

  Future<void> _openLink(String url) async {
    try {
      await widget.photos.openWebLink(url);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open the link. Check that a browser is installed.',
          ),
        ),
      );
    }
  }

  Future<void> _setSound(bool sound) async {
    setState(() => _saving = true);
    try {
      await widget.photos.setShutterSound(sound);
      if (mounted) {
        setState(() {
          _sound = sound;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not save the setting. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Identify a breed in a photo'),
            subtitle: const Text('Choose a saved photo of a dog.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ImageTestScreen(photos: widget.photos),
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('Shutter sound'),
            subtitle: const Text('Play a sound when taking a photo.'),
            value: _sound ?? true,
            onChanged: _sound == null || _saving ? null : _setSound,
          ),
          if (_error != null) ...[
            Text(_error!),
            if (_sound == null)
              TextButton(onPressed: _load, child: const Text('Try again')),
          ],
          const Divider(height: 32),
          const Text(
            'About breed identification',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          const Text(recognitionInfo),
          const Divider(height: 32),
          const Text(
            'Sound credit',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          const Text(
            'Shutter sound: "camera click_NIKON.wav" by Snapper4298, '
            'from Freesound. Licensed under Creative Commons Attribution '
            '4.0 International (CC BY 4.0). '
            'Renamed to shutter.wav; audio unchanged.',
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => _openLink(
                  'https://freesound.org/people/Snapper4298/sounds/178186/',
                ),
                child: const Text('Freesound'),
              ),
              TextButton(
                onPressed: () =>
                    _openLink('https://creativecommons.org/licenses/by/4.0/'),
                child: const Text('CC BY 4.0'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
