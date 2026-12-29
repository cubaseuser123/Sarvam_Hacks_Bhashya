import 'dart:io';

import 'package:flutter/services.dart';

const _sounds = MethodChannel('bhashya/sound');

/// Where the player is. [done] once it has reached the end.
typedef PlayerState = ({Duration at, Duration length, bool playing, bool done});

/// The phone's own player, for one recording at a time.
abstract final class Player {
  /// Starts [wav] from the beginning.
  static Future<void> play(Uint8List wav) async {
    final file = File('${Directory.systemTemp.path}/summary.wav');
    await file.writeAsBytes(wav);
    await _sounds.invokeMethod<void>('load', file.path);
  }

  static Future<void> resume() => _sounds.invokeMethod<void>('resume');
  static Future<void> pause() => _sounds.invokeMethod<void>('pause');
  static Future<void> seek(Duration to) => _sounds.invokeMethod<void>('seek', to.inMilliseconds);
  static Future<void> stop() => _sounds.invokeMethod<void>('stop');

  static Future<PlayerState?> state() async {
    final j = await _sounds.invokeMapMethod<String, Object?>('state');
    if (j == null) return null;
    return (
      at: Duration(milliseconds: j['at']! as int),
      length: Duration(milliseconds: j['length']! as int),
      playing: j['playing']! as bool,
      done: j['done']! as bool,
    );
  }
}
