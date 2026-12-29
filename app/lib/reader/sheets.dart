import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/seed.dart';
import '../data/store.dart';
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
          fg: pal.paper,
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
        // The open chapter is filled. The server's chapters carry no progress of their own.
        for (final (number, name, state) in [
          if (c.text case final text?)
            for (final (number, title) in text.chapters) (number, '$number. $title', '')
          else
            for (final (i, (title, done)) in chapters.indexed) (i + 1, title, done),
        ])
          Btn(
            height: 60,
            radius: 24,
            align: Alignment.centerLeft,
            color: number == (c.text?.index ?? 2) ? pal.a : pal.soft,
            fg: number == (c.text?.index ?? 2) ? pal.on(pal.a) : pal.ink,
            onTap: () {
              if (c.text == null && number != 2) {
                return say(context, 'Only chapter 2 has sample text for now');
              }
              Navigator.pop(sheet);
              if (c.text != null && number != c.text!.index) {
                c.openChapter(number);
              } else {
                c.show(ReaderView.read);
              }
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

Future<void> showSettings(BuildContext context, ReaderController c) => showAppSheet(
  context,
  c.store,
  'Reading settings',
  (_) => SettingsForm(store: c.store, onChanged: c.refresh),
);

/// How books are read and how the app looks. Used by the reader's sheet and by Profile.
class SettingsForm extends StatelessWidget {
  const SettingsForm({super.key, required this.store, this.onChanged});
  final AppStore store;

  /// Lets an open reader restart its sentence.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = store.prefs;
    final pal = store.pal;

    Widget row<T>(Iterable<MapEntry<String, T>> options, T current, void Function(Prefs, T) set) => Row(
      spacing: 6,
      children: [
        for (final entry in options)
          Expanded(
            child: Semantics(
              selected: entry.value == current,
              child: Btn(
                radius: 22,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                color: entry.value == current ? pal.a : pal.soft,
                fg: entry.value == current ? pal.on(pal.a) : pal.ink,
                onTap: () {
                  store.updatePrefs((prefs) => set(prefs, entry.value));
                  onChanged?.call();
                },
                child: Text(entry.key, textAlign: TextAlign.center, style: txt(14, weight: 600, height: 1.1)),
              ),
            ),
          ),
      ],
    );

    /// [perRow] splits long words onto more rows, so none is broken in half.
    Widget choice<T>(
      String title,
      Map<String, T> options,
      T current,
      void Function(Prefs, T) set, {
      int perRow = 4,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(title, style: txt(14, weight: 700)),
        for (var i = 0; i < options.length; i += perRow)
          row(options.entries.skip(i).take(perRow), current, set),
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
          _SpeedSlider(store: store, onChanged: onChanged),
          // Translation is the server's work, so there is nothing to choose without one.
          if (store.api != null)
            choice(
              'Language',
              // Hinglish is asked for aloud; it has a button only while it is the one in use.
              {
                for (final MapEntry(:key, :value) in languages.entries)
                  if (value != 'hi-Latn' || p.language == value) key: value,
              },
              p.language,
              (p, v) => p.language = v,
            ),
          choice(
            'Diagrams',
            {'Overview': Depth.zoom0, 'Step by step': Depth.zoom1},
            p.depth,
            (p, v) => p.depth = v,
          ),
          // Voices are the server's; without one the app makes no sound.
          if (store.api != null) ...[
            choice('Voice', {'Male': 'male', 'Female': 'female'}, p.voicePack, (p, v) {
              if (p.voicePack == v) return;
              p.voicePack = v;
              p.voiceStyle = voiceStyles[v]!.first;
            }),
            choice(
              'Style',
              {for (final s in voiceStyles[p.voicePack]!) '${s[0].toUpperCase()}${s.substring(1)}': s},
              p.voiceStyle,
              (p, v) => p.voiceStyle = v,
              perRow: 2,
            ),
            choice(
              'Pitch',
              {'Deep': 'deep', 'Normal': 'normal', 'Bright': 'bright'},
              p.voicePitch,
              (p, v) => p.voicePitch = v,
            ),
          ],
          Text('Or just say it: “read a bit slower”.', style: txt(13)),
        ],
      ),
    );
  }
}

/// A knob that stops only on the listed speeds.
class _SpeedSlider extends StatelessWidget {
  const _SpeedSlider({required this.store, this.onChanged});
  final AppStore store;
  final VoidCallback? onChanged;

  static String _name(double speed) => '${speed == speed.roundToDouble() ? speed.toInt() : speed}x';

  @override
  Widget build(BuildContext context) {
    final pal = store.pal;
    final speed = store.prefs.speed;
    final at = speeds.indexOf(speed).clamp(0, speeds.length - 1);
    // Half the knob's reach: the ends of the track, and the outer labels, sit this far in.
    const inset = 20.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Speed: ${_name(speed)}', style: txt(14, weight: 700)),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 10,
            activeTrackColor: pal.a,
            inactiveTrackColor: pal.soft,
            activeTickMarkColor: pal.on(pal.a),
            inactiveTickMarkColor: pal.ink,
            thumbColor: pal.a,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 14),
            overlayColor: pal.a.withValues(alpha: .16),
            padding: const EdgeInsets.symmetric(horizontal: inset, vertical: 14),
          ),
          child: Slider(
            value: at.toDouble(),
            max: speeds.length - 1,
            divisions: speeds.length - 1,
            semanticFormatterCallback: (v) => _name(speeds[v.round()]),
            onChanged: (v) => store.updatePrefs((p) => p.speed = speeds[v.round()]),
            // Restart the sentence once, when the knob is let go.
            onChangeEnd: (_) => onChanged?.call(),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            const width = 38.0;
            final step = (box.maxWidth - 2 * inset) / (speeds.length - 1);
            return SizedBox(
              height: MediaQuery.textScalerOf(context).scale(12) * 1.5,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final (i, value) in speeds.indexed)
                    Positioned(
                      left: inset + step * i - width / 2,
                      width: width,
                      child: Text(
                        '${value == value.roundToDouble() ? value.toInt() : value}',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        style: txt(12, weight: i == at ? 800 : 400),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
