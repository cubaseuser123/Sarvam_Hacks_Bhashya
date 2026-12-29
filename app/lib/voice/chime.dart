import 'package:flutter/services.dart';

const _sounds = MethodChannel('bhashya/sound');

/// A short two-note sound as the voice is about to start.
Future<void> chime() async {
  try {
    await _sounds.invokeMethod<void>('chime');
  } on Object {
    // Only a courtesy: reading goes on without it.
  }
}
