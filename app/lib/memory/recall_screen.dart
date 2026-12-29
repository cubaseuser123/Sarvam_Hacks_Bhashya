import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../mascot.dart';
import '../theme.dart';
import '../voice/live_voice.dart';
import '../voice/voice.dart';
import '../voice/voice_ring.dart';
import '../widgets.dart';

/// Ring colours that stand out on the quiz's backgrounds.
const _mint = Color(0xFFBFD8CC);
const _terracotta = Color(0xFF9E4630);

/// Spoken quiz over saved lines: a question, then feedback. With a server the question is
/// asked aloud and the answer is heard and graded; without one the screens are only shown.
class RecallScreen extends StatefulWidget {
  const RecallScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<RecallScreen> createState() => _RecallScreenState();
}

class _RecallScreenState extends State<RecallScreen> {
  /// Up to four saved lines, the least known first.
  late final List<MemoryItem> _items = (widget.store.itemsOf(
    MemoryKind.saved,
  )..sort((a, b) => _rank(a).compareTo(_rank(b)))).take(4).toList();
  static int _rank(MemoryItem item) => switch (item.mastery) {
    Mastery.shaky => 0,
    Mastery.untested => 1,
    Mastery.revisit => 2,
    Mastery.solid => 3,
  };

  LiveSession? _voice;
  StreamSubscription<VoiceEvent>? _sub;
  int _at = 0;
  bool _answered = false;
  Mastery? _grade;

  /// What the server has asked about this line, once it has.
  String? _asked;

  /// Set while the call to the server is down.
  LinkState? _link;
  final _levels = ValueNotifier<Levels?>(null);

  /// Whether the server's voice is being heard, held over the gaps between words.
  bool _talking = false;
  DateTime _heard = DateTime(0);

  @override
  void initState() {
    super.initState();
    final server = widget.store.api;
    final voice = _voice = server == null ? null : LiveVoice(server, null, widget.store.prefs);
    if (voice == null) return;
    _sub = voice.events.listen(_onVoice);
    voice.applySettings(widget.store.prefs);
    _ask();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _voice?.dispose();
    _levels.dispose();
    super.dispose();
  }

  void _ask() => _voice?.askQuiz('$_at', _items[_at].text);

  void _missed(String note) => widget.store.remember(
    MemoryItem(kind: MemoryKind.missed, text: _items[_at].text, note: note, tag: 'Quiz'),
  );

  void _onVoice(VoiceEvent event) {
    switch (event) {
      // A grade for a question already left behind is dropped.
      case QuizGraded(:final id, :final mastery) when id == '$_at':
        widget.store.grade(_items[_at], mastery);
        if (mastery != Mastery.solid) {
          _missed(mastery == Mastery.shaky ? 'You only got part of this.' : 'You did not get this one.');
        }
        setState(() {
          _grade = mastery;
          _answered = true;
        });
      case QuizAsked(:final id, :final question) when id == '$_at':
        setState(() => _asked = question);
      case Levels(:final model):
        _levels.value = event;
        final now = DateTime.now();
        if (model > 0) _heard = now;
        final talking = now.difference(_heard) < const Duration(milliseconds: 900);
        if (talking != _talking) setState(() => _talking = talking);
      case Link(:final state):
        setState(() => _link = state == LinkState.up ? null : state);
        // A new call knows nothing, so an open question is asked again.
        if (state != LinkState.up) return;
        _voice?.applySettings(widget.store.prefs);
        if (!_answered) _ask();
      case Notice(:final message):
        say(context, message);
      default:
        break;
    }
  }

  void _next() {
    if (_at + 1 >= _items.length) return Navigator.pop(context);
    setState(() {
      _at++;
      _answered = false;
      _grade = null;
      _asked = null;
    });
    _ask();
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.store.pal;
    final last = _at + 1 >= _items.length;
    return ReadingClock(
      store: widget.store,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: pal.overPaper,
        child: Scaffold(
          backgroundColor: pal.dark ? pal.paper : (_answered ? pal.c : pal.d),
          body: DefaultTextStyle(
            style: txt(16, color: pal.ink),
            child: SafeArea(
              child: LinkBanner(
                state: _link,
                onRetry: () => _voice?.retry(),
                child: _answered ? _feedback(pal, last) : _question(pal, last),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _question(Palette pal, bool last) {
    final voice = _voice;
    final live = voice != null;
    final mic = live
        ? MicButton(
            muted: voice.muted,
            color: pal.ink,
            fg: pal.paper,
            onTap: () => setState(() => voice.muted = !voice.muted),
          )
        : Btn.icon(
            Ph.mic,
            label: 'Done answering',
            color: pal.ink,
            fg: pal.paper,
            size: 110,
            iconSize: 52,
            onTap: () => setState(() => _answered = true),
          );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            spacing: 10,
            children: [
              Btn.icon(Ph.close, label: 'Stop quiz', fg: pal.ink, onTap: () => Navigator.pop(context)),
              Text('Question ${_at + 1} of ${_items.length}', style: txt(16, weight: 700)),
            ],
          ),
        ),
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            spacing: 20,
            children: [
              Center(
                child: Mascot(
                  widget.store,
                  !live
                      ? MascotPose.idle
                      : _asked == null && !_talking
                      ? MascotPose.loading
                      : _talking
                      ? MascotPose.speaking
                      : MascotPose.listening,
                  width: 130,
                  back: pal.dark ? null : pal.paper,
                ),
              ),
              Text('You saved “${_items[_at].text}”', style: txt(20)),
              Text(
                _asked ?? (live ? 'Listen for the question.' : 'What does it mean to you?'),
                style: txt(30, weight: 600, height: 1.14),
              ),
              Text(live ? 'Answer out loud.' : 'In your own words.', style: txt(16)),
              if (live && !last)
                Btn.pill(
                  'Skip this one',
                  onTap: () {
                    _missed('You skipped the question about this.');
                    _next();
                  },
                ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: live ? 28 : 56),
          child: live
              ? VoiceRing(
                  levels: _levels,
                  size: 72,
                  you: pal.dark ? _mint : pal.a,
                  model: pal.dark ? pal.a : _terracotta,
                  child: mic,
                )
              : mic,
        ),
      ],
    );
  }

  Widget _feedback(Palette pal, bool last) {
    final (headline, note) = switch (_grade) {
      Mastery.solid => ('Got it', "Marked as Solid. I'll ask less often."),
      Mastery.shaky => ('Almost there', "Marked as Shaky. I'll ask again later."),
      Mastery.revisit => ('Not yet', "Marked as Revisit. Have another listen."),
      _ => ('Noted', 'Set a server in Profile to have your answer heard and graded.'),
    };
    return Column(
      children: [
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            spacing: 20,
            children: [
              Center(
                child: Mascot(
                  widget.store,
                  _grade == Mastery.solid
                      ? MascotPose.happy
                      : _talking
                      ? MascotPose.speaking
                      : MascotPose.idle,
                  width: 150,
                  back: pal.dark ? null : pal.paper,
                ),
              ),
              Text(headline, style: txt(48, weight: 800, height: .95)),
              Text(_items[_at].text, style: txt(24)),
              Text(note, style: txt(16)),
              // The feedback is spoken while this screen is up.
              if (_voice != null)
                Center(
                  child: VoiceRing(
                    levels: _levels,
                    size: 44,
                    you: pal.ink,
                    model: pal.dark ? pal.a : pal.ink,
                    idle: '',
                    child: CircleAvatar(radius: 22, backgroundColor: pal.dark ? pal.a : pal.ink),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            spacing: 12,
            children: [
              Btn.cta(last ? 'Done' : 'Next question', color: pal.ink, fg: pal.paper, onTap: _next),
              if (!last) Btn.pill('Finish', onTap: () => Navigator.pop(context)),
            ],
          ),
        ),
      ],
    );
  }
}
