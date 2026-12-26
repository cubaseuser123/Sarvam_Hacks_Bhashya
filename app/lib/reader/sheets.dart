import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../theme.dart';
import '../widgets.dart';
import 'reader_controller.dart';

Future<void> showCitation(BuildContext context, ReaderController c) {
  final pal = c.store.pal;
  return showAppSheet(
    context,
    c.store,
    'Citation 12',
    (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text('Sample reference: K. Menon, Designing for Failure, chapter 4.', style: txt(18)),
        Text('Citations are skipped while reading unless you ask to hear them.', style: txt(14)),
        Btn.cta(
          'Read it to me',
          color: pal.ink,
          onTap: () {
            Navigator.pop(sheet);
            say(context, 'No audio yet. Voice comes next');
          },
        ),
      ],
    ),
  );
}

Future<void> showChapters(BuildContext context, ReaderController c, VoidCallback openMissed) {
  final pal = c.store.pal;
  return showAppSheet(
    context,
    c.store,
    'Chapters',
    (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final (i, (name, state)) in chapters.indexed)
          Btn(
            height: 60,
            radius: 24,
            align: Alignment.centerLeft,
            color: i == 1 ? pal.a : pal.soft,
            fg: i == 1 ? Colors.white : pal.ink,
            onTap: () {
              if (i != 1) return say(context, 'Only chapter 2 has sample text for now');
              Navigator.pop(sheet);
              c.show(ReaderView.read);
            },
            child: Row(
              spacing: 14,
              children: [
                Expanded(child: Text(name, style: txt(16, weight: 600))),
                Text(state, style: txt(13)),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: Btn.pill(
            'Skipped and unreadable parts',
            onTap: () {
              Navigator.pop(sheet);
              openMissed();
            },
          ),
        ),
      ],
    ),
  );
}

Future<void> showSettings(BuildContext context, ReaderController c) {
  return showAppSheet(context, c.store, 'Reading settings', (sheet) {
    final store = c.store;
    final p = store.prefs;
    final pal = store.pal;

    Widget choice<T>(String title, Map<String, T> options, T current, void Function(Prefs, T) set) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(title, style: txt(14, weight: 700)),
        Row(
          spacing: 6,
          children: [
            for (final entry in options.entries)
              Expanded(
                child: Semantics(
                  selected: entry.value == current,
                  child: Btn(
                    radius: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    color: entry.value == current ? pal.a : pal.soft,
                    fg: entry.value == current ? Colors.white : pal.ink,
                    onTap: () {
                      store.updatePrefs((prefs) => set(prefs, entry.value));
                      c.refresh();
                    },
                    child: Text(
                      entry.key,
                      textAlign: TextAlign.center,
                      style: txt(14, weight: 600, height: 1.1),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );

    return DefaultTextStyle(
      style: txt(16, color: pal.ink),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          // ponytail: stored only; per-book overrides arrive with the backend's preferences.
          choice('Save for', {'This book': false, 'Always': true}, p.saveAlways, (p, v) => p.saveAlways = v),
          choice('Mode', {'Normal': Mode.normal, 'Busy': Mode.busy}, p.mode, (p, v) => p.mode = v),
          choice(
            'Speed',
            {'0.8x': Pace.slow, '1x': Pace.normal, '1.25x': Pace.fast},
            p.pace,
            (p, v) => p.pace = v,
          ),
          choice(
            'Diagrams',
            {'Overview': Depth.zoom0, 'Step by step': Depth.zoom1},
            p.depth,
            (p, v) => p.depth = v,
          ),
          choice(
            'Explain in',
            {'English': 'en-IN', 'Hindi': 'hi-IN', 'Hinglish': 'hi-Latn'},
            p.language,
            (p, v) => p.language = v,
          ),
          choice('Colours', {'Cool': false, 'Warm': true}, p.warm, (p, v) => p.warm = v),
          Text('Or just say it: “thoda dheere padho”.', style: txt(13)),
        ],
      ),
    );
  });
}
