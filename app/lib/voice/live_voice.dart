import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'voice.dart';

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
        return Highlighted(j['region_id'] as String? ?? '', j['label'] as String? ?? '');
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
      case 'error_notice':
        return Notice(j['message'] as String);
      case 'action_event':
        return Notice(j['label'] as String);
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
  LiveVoice(this._api, this._bookId, Prefs prefs) {
    _connect(prefs);
  }

  final Api _api;

  /// Null for a quiz, which needs no book.
  final String? _bookId;
  final _events = StreamController<VoiceEvent>.broadcast();

  RTCPeerConnection? _peer;
  RTCDataChannel? _channel;
  MediaStream? _mic;
  Phase? _phase;
  var _closed = false;

  /// Commands given before the channel is open.
  final _waiting = <Map<String, Object>>[];

  @override
  Stream<VoiceEvent> get events => _events.stream;

  void _emit(VoiceEvent event) {
    if (!_closed) _events.add(event);
  }

  Future<void> _connect(Prefs prefs) async {
    try {
      if (_bookId case final book?) await _api.savePrefs(book, prefs);
      if (_closed) return;
      // STUN finds the phone's public address, needed once the server is not on the same network.
      final peer = _peer = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
      });
      if (_closed) return dispose();
      peer.onConnectionState = (state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          _lost('Lost the connection to the server');
        }
      };

      final channel = _channel = await peer.createDataChannel('data', RTCDataChannelInit());
      channel.onDataChannelState = (state) {
        if (state != RTCDataChannelState.RTCDataChannelOpen) return;
        _waiting.forEach(_send);
        _waiting.clear();
      };
      channel.onMessage = (message) {
        final event = parseServerMessage(message.text);
        if (event == null) return;
        if (event case PhaseChanged(:final phase)) _phase = phase;
        _emit(event);
      };

      try {
        final mic = _mic = await navigator.mediaDevices.getUserMedia({'audio': true});
        for (final track in mic.getAudioTracks()) {
          await peer.addTrack(track, mic);
        }
      } on Object {
        // Refused or missing: the book can still be heard.
        _emit(const Notice('No microphone, so you cannot ask questions'));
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
      if (_closed) return;
      await peer.setRemoteDescription(
        RTCSessionDescription(answer['sdp'] as String, answer['type'] as String),
      );
      await Helper.setSpeakerphoneOn(true);
      unawaited(_meter(peer));
    } on Object catch (error) {
      _lost('Could not reach the server: $error');
    }
  }

  /// Reports the levels ten times a second, for as long as the call is open.
  Future<void> _meter(RTCPeerConnection peer) async {
    try {
      while (!_closed) {
        _emit(levelsFrom(await peer.getStats()));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } on Object {
      // Only the ring around the mic depends on this.
    }
  }

  void _lost(String message) {
    _emit(Notice(message));
    _emit(const PhaseChanged(Phase.paused));
  }

  void _send(Map<String, Object> message) {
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
  }

  @override
  void dispose() {
    _closed = true;
    _mic?.getTracks().forEach((track) => track.stop());
    _mic?.dispose();
    _channel?.close();
    _peer?.close();
    _mic = null;
    _channel = null;
    _peer = null;
    if (!_events.isClosed) _events.close();
  }
}
