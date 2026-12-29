import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'voice.dart';

String _languageName(String tag) => languages.entries.where((e) => e.value == tag).firstOrNull?.key ?? tag;

/// The language a server notice says reading has moved to, or null if it is about something else.
String? _languageIn(String label) {
  for (final MapEntry(key: name, value: tag) in languages.entries) {
    if (label == 'Language: $name' || label == 'Preference updated: explanation_language=$tag') return tag;
  }
  return null;
}

/// The setting a server notice says was changed by voice, or null if it is about something else.
void Function(Prefs)? _settingIn(String label) {
  final speed = double.tryParse(RegExp(r'^Pace: ([\d.]+)x$').firstMatch(label)?[1] ?? '');
  if (speed != null) return (p) => p.speed = speed;
  final change = RegExp(r'^(?:Mode: |Preference updated: mode=)(\w+)$').firstMatch(label);
  if (Mode.values.asNameMap()[change?[1]] case final mode?) return (p) => p.mode = mode;
  final depth = RegExp(r'^Preference updated: diagram_depth=(\w+)$').firstMatch(label);
  if (Depth.values.asNameMap()[depth?[1]] case final value?) return (p) => p.depth = value;
  return null;
}

/// A message from the server's data channel, or null if the app has no use for it.
VoiceEvent? parseServerMessage(String text) {
  try {
    final j = jsonDecode(text);
    if (j is! Map<String, dynamic>) return null;
    switch (j['type']) {
      case 'voice_state':
        final phase = Phase.values.asNameMap()[j['state']];
        return phase == null ? null : PhaseChanged(phase);
      case 'active_block':
        return Moved(
          j['block_id'] as String,
          j['chapter_idx'] as int,
          unreadable: j['status'] == 'unavailable',
        );
      case 'highlight_region':
        return Highlighted(
          j['region_id'] as String? ?? '',
          j['label'] as String? ?? '',
          j['block_id'] as String?,
        );
      case 'quiz_question':
        return QuizAsked(j['id'] as String, j['text'] as String);
      case 'qa_banner':
        final web = j['source'] != 'book';
        return Answered(
          j['question'] as String,
          j['answer'] as String,
          web ? 'From the web, not the author' : 'From the book',
          fromWeb: web,
        );
      case 'quiz_result':
        final mastery = Mastery.values.asNameMap()[j['mastery']];
        return mastery == null ? null : QuizGraded(j['id'] as String, mastery);
      case 'memory':
        final kind = MemoryKind.values.asNameMap()[j['kind']];
        return kind == null ? null : Remembered(kind, j['text'] as String, j['note'] as String? ?? '');
      case 'error_notice':
        return Notice(j['message'] as String);
      case 'action_event':
        final label = j['label'] as String;
        if (_languageIn(label) case final tag?) {
          return LanguageSet(tag, 'Language: ${_languageName(tag)}');
        }
        final change = _settingIn(label);
        return change == null ? Notice(label) : SettingSet(change, label);
    }
  } on Object {
    // A message in an unexpected shape is not worth stopping the book for.
  }
  return null;
}

/// How loud the mic and the server's audio are, from WebRTC's own statistics.
Levels levelsFrom(Iterable<StatsReport> reports) {
  var you = 0.0, model = 0.0;
  for (final report in reports) {
    final level = (report.values['audioLevel'] as num?)?.toDouble();
    if (level == null) continue;
    if (report.type == 'media-source') you = level;
    if (report.type == 'inbound-rtp') model = level;
  }
  return Levels(_loudness(you), _loudness(model));
}

// ponytail: noise floor and ceiling are estimates; tune if a phone's ring barely moves or never rests.
double _loudness(double level) => ((sqrt(level) - .1) / .45).clamp(0.0, 1.0);

/// Live audio with the server over WebRTC: the mic goes up, the book comes back,
/// and a data channel carries the commands and what is being read.
class LiveVoice implements LiveSession {
  LiveVoice(this._api, this._bookId, this._prefs) : _language = _prefs.language {
    _start();
  }

  final Api _api;

  /// The store's own settings, so a new call gets them as they are by then.
  final Prefs _prefs;

  /// The reading language the server was last known to use.
  String _language;

  /// How long to wait before each new try, about half a minute in all.
  static const _retryAfter = [1, 2, 4, 8, 8, 8];

  /// A drop often heals by itself within this.
  static const _grace = Duration(seconds: 4);

  /// Null for a quiz, which needs no book.
  final String? _bookId;
  final _events = StreamController<VoiceEvent>.broadcast();

  RTCPeerConnection? _peer;
  RTCDataChannel? _channel;
  MediaStream? _mic;
  var _muted = false;

  @override
  bool get muted => _muted;

  @override
  set muted(bool value) {
    _muted = value;
    _applyMute();
  }

  void _applyMute() {
    for (final track in _mic?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      track.enabled = !_muted;
    }
  }

  Phase? _phase;
  var _closed = false;
  var _down = false;
  var _retrying = false;
  Timer? _dropped;

  /// Commands given before the channel is open.
  final _waiting = <Map<String, Object>>[];

  @override
  Stream<VoiceEvent> get events => _events.stream;

  void _emit(VoiceEvent event) {
    if (!_closed) _events.add(event);
  }

  Future<void> _start() async {
    if (!await _connect()) await _reconnect();
  }

  /// Starts new calls until one holds or the tries run out.
  Future<void> _reconnect() async {
    if (_closed || _retrying) return;
    _retrying = true;
    _down = true;
    _waiting.clear();
    _emit(const Link(LinkState.down));
    for (final seconds in _retryAfter) {
      _hangUp();
      await Future<void>.delayed(Duration(seconds: seconds));
      if (_closed) return;
      if (await _connect()) {
        _retrying = false;
        _down = false;
        _phase = null;
        return _emit(const Link(LinkState.up));
      }
      if (_closed) return;
    }
    _hangUp();
    _retrying = false;
    _emit(const Link(LinkState.lost));
  }

  /// One try at a call. True once its data channel is open.
  Future<bool> _connect() async {
    try {
      if (_bookId case final book?) {
        await _api.savePrefs(book, _prefs);
        _language = _prefs.language;
      }
      if (_closed) return false;
      // STUN finds the phone's public address, needed once the server is not on the same network.
      final peer = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
      });
      if (_closed) {
        await peer.close();
        return false;
      }
      _peer = peer;
      final open = Completer<void>();
      // Anything a call that has been hung up still reports is ignored.
      peer.onConnectionState = (state) {
        if (peer != _peer || !open.isCompleted) return;
        switch (state) {
          case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
            _reconnect();
          case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
            _dropped ??= Timer(_grace, _reconnect);
          case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
            _dropped?.cancel();
            _dropped = null;
          default:
            break;
        }
      };

      final channel = _channel = await peer.createDataChannel('data', RTCDataChannelInit());
      channel.onDataChannelState = (state) {
        if (peer != _peer) return;
        if (state == RTCDataChannelState.RTCDataChannelOpen && !open.isCompleted) {
          _waiting.forEach(_send);
          _waiting.clear();
          open.complete();
        } else if (state == RTCDataChannelState.RTCDataChannelClosed && open.isCompleted) {
          // The server ended the call, as when it is restarted.
          _reconnect();
        }
      };
      channel.onMessage = (message) {
        final event = parseServerMessage(message.text);
        if (event == null) return;
        if (event case PhaseChanged(:final phase)) _phase = phase;
        if (event case LanguageSet(:final tag)) _language = tag;
        _emit(event);
      };

      try {
        final mic = _mic ?? await navigator.mediaDevices.getUserMedia({'audio': true});
        if (_closed) {
          // Left while the mic was opening: nothing else would turn it off.
          mic.getTracks().forEach((track) => track.stop());
          mic.dispose();
          return false;
        }
        _mic = mic;
        _applyMute();
        for (final track in mic.getAudioTracks()) {
          await peer.addTrack(track, mic);
        }
      } on Object {
        // Refused or missing: the book can still be heard.
        if (!_retrying) _emit(const Notice('No microphone, so you cannot ask questions'));
        await peer.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
          init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
        );
      }

      // The server takes one complete offer, so wait for the network addresses first.
      final gathered = Completer<void>();
      peer.onIceGatheringState = (state) {
        if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !gathered.isCompleted) {
          gathered.complete();
        }
      };
      await peer.setLocalDescription(await peer.createOffer());
      await gathered.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      final offer = (await peer.getLocalDescription())!;
      final answer = await _api.offer(offer.sdp!, offer.type!);
      if (_closed) return false;
      await peer.setRemoteDescription(
        RTCSessionDescription(answer['sdp'] as String, answer['type'] as String),
      );
      // Despite the name, this uses any headset, wired too, and the loudspeaker only without one.
      await Helper.setSpeakerphoneOnButPreferBluetooth();
      unawaited(_meter(peer));
      await open.future.timeout(const Duration(seconds: 8));
      return !_closed;
    } on Object catch (error) {
      debugPrint('Could not reach the server: $error');
      return false;
    }
  }

  /// Reports the levels ten times a second, for as long as the call is open.
  Future<void> _meter(RTCPeerConnection peer) async {
    try {
      while (!_closed && peer == _peer) {
        _emit(levelsFrom(await peer.getStats()));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } on Object {
      // Only the ring around the mic depends on this.
    }
  }

  /// Ends the current call. The mic is kept for the next one.
  void _hangUp() {
    _dropped?.cancel();
    _dropped = null;
    final channel = _channel, peer = _peer;
    _channel = null;
    _peer = null;
    channel?.close();
    peer?.close();
    _emit(const Levels(0, 0));
  }

  @override
  void retry() => _reconnect();

  void _send(Map<String, Object> message) {
    // Dropped while the call is down: the screen says where it was once it is back.
    if (_down) return;
    final channel = _channel;
    if (channel?.state != RTCDataChannelState.RTCDataChannelOpen) return _waiting.add(message);
    channel!.send(RTCDataChannelMessage(jsonEncode(message)));
  }

  void _control(String action) => _send({'type': 'control', 'action': action});

  @override
  void jumpTo(String blockId, int chapter) {
    final book = _bookId;
    if (book == null) return;
    _phase = Phase.reading;
    _send({'type': 'jump_to_block', 'book_id': book, 'chapter_idx': chapter, 'block_id': blockId});
  }

  @override
  void askQuiz(String id, String line) => _send({'type': 'quiz', 'id': id, 'text': line});

  @override
  void read(String sentence, double rate) {}

  @override
  void pause() {
    _phase = Phase.paused;
    _control('pause');
  }

  @override
  void resume() {
    // Already reading: asking again would restart the sentence.
    if (_phase == Phase.reading) return;
    _phase = Phase.reading;
    _control('play');
  }

  @override
  void listen() => _control('interrupt');

  /// The server hears the end of a question by itself.
  @override
  void finishListening() {}

  /// Asked aloud: the server searches when the question needs it.
  @override
  void searchWeb() {}

  @override
  void cancel() {}

  @override
  void skip() => _control('skip');

  @override
  void walkThrough() => _send({'type': 'diagram_action', 'action': 'walkthrough'});

  @override
  void applySettings(Prefs p) {
    _send({'type': 'set_mode', 'mode': p.mode.name});
    _send({'type': 'set_pace', 'pace': p.speed});
    _send({'type': 'set_voice', 'pack': p.voicePack, 'style': p.voiceStyle, 'pitch': p.voicePitch});
    // Only on a change: the server restarts the sentence to take it up.
    if (p.language != _language) {
      _language = p.language;
      _send({'type': 'set_language', 'language': p.language});
    }
  }

  @override
  void dispose() {
    _closed = true;
    _hangUp();
    _mic?.getTracks().forEach((track) => track.stop());
    _mic?.dispose();
    _mic = null;
    if (!_events.isClosed) _events.close();
  }
}
