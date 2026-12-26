import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../data/store.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';

/// Spoken quiz over saved items: a question, then feedback.
class RecallScreen extends StatefulWidget {
  const RecallScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<RecallScreen> createState() => _RecallScreenState();
}

class _RecallScreenState extends State<RecallScreen> {
  late final List<MemoryItem> _items = _pick();
  int _at = 0;
  bool _answered = false;

  /// Up to four saved items, the pipeline figure first because it has sample feedback.
  List<MemoryItem> _pick() {
    final saved = widget.store.itemsOf(MemoryKind.saved);
    return [
      ...saved.where((m) => m.text == pipelineAnchor),
      ...saved.where((m) => m.text != pipelineAnchor),
    ].take(4).toList();
  }

  bool get _sample => _items[_at].text == pipelineAnchor;

  // ponytail: nothing is heard or graded yet; only the sample question changes mastery.
  void _answer() {
    if (_sample) widget.store.grade(_items[_at], Mastery.shaky);
    setState(() => _answered = true);
  }

  void _next() {
    if (_at + 1 >= _items.length) return Navigator.pop(context);
    setState(() {
      _at++;
      _answered = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.store.pal;
    final last = _at + 1 >= _items.length;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.overPaper,
      child: Scaffold(
        backgroundColor: pal.dark ? pal.paper : (_answered ? pal.c : pal.d),
        body: DefaultTextStyle(
          style: txt(16, color: pal.ink),
          child: SafeArea(child: _answered ? _feedback(pal, last) : _question(pal)),
        ),
      ),
    );
  }

  Widget _question(Palette pal) {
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
              Text(
                _sample
                    ? 'You saved the pipeline figure for interviews. Explain its four stages to me.'
                    : 'You saved “${_items[_at].text}”. Tell me what it means.',
                style: txt(34, weight: 600, height: 1.14),
              ),
              Text('In your own words.', style: txt(16)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 56),
          child: Btn.icon(
            Ph.mic,
            label: 'Done answering',
            color: pal.ink,
            fg: pal.paper,
            size: 110,
            iconSize: 52,
            onTap: _answer,
          ),
        ),
      ],
    );
  }

  Widget _feedback(Palette pal, bool last) {
    return Column(
      children: [
        Expanded(
          child: Fill(
            main: MainAxisAlignment.center,
            spacing: 20,
            children: _sample
                ? [
                    Text('Almost there', style: txt(62, weight: 800, height: .92)),
                    Text('You got upload, parse and voice.', style: txt(24)),
                    Text(
                      'Missed: the third stage, the only one allowed to reword the author.',
                      style: txt(24),
                    ),
                    Text("Marked as Shaky. I'll ask again later.", style: txt(16)),
                  ]
                : [
                    Text('Noted', style: txt(62, weight: 800, height: .92)),
                    Text('Grading your answer comes with voice and the backend.', style: txt(24)),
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
