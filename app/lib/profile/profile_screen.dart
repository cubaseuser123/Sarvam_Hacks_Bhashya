import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../reader/sheets.dart';
import '../theme.dart';
import '../widgets.dart';
import 'streak_screen.dart';

/// The round button at the top right that opens [ProfileScreen].
class ProfileButton extends StatelessWidget {
  const ProfileButton({super.key, required this.store, this.streak = true, this.streakKey});
  final AppStore store;

  /// Off where the screen shows the streak somewhere else.
  final bool streak;
  final Key? streakKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (streak) StreakBadge(key: streakKey, store: store),
        Btn.icon(
          Ph.user,
          label: 'Profile',
          color: store.pal.soft,
          fg: store.pal.ink,
          onTap: () =>
              Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ProfileScreen(store: store))),
        ),
      ],
    );
  }
}

/// The flame and the number of days; opens the calendar.
class StreakBadge extends StatelessWidget {
  const StreakBadge({super.key, required this.store, this.color});
  final AppStore store;

  /// Behind it, where it sits on top of something.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = store.streak.on(now);
    return Btn(
      radius: 22,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      fg: store.pal.ink,
      label: 'Reading streak: $days ${days == 1 ? 'day' : 'days'}',
      onTap: () =>
          Navigator.push(context, MaterialPageRoute<void>(builder: (_) => StreakScreen(store: store))),
      // Faded until today's five minutes are in.
      child: Opacity(
        opacity: store.streak.doneOn(now) ? 1 : .45,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            const Icon(Ph.fire, size: 24, color: flame),
            Text('$days', style: txt(17, weight: 800, color: store.pal.ink)),
          ],
        ),
      ),
    );
  }
}

/// What is on this phone, the name shown on Home, and a way into reading settings.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.store});
  final AppStore store;

  Future<void> _editName(BuildContext context) async {
    final pal = store.pal;
    final name = await showDialog<String>(
      context: context,
      barrierColor: pal.deep.withValues(alpha: .7),
      builder: (_) => _NameDialog(pal: pal, initial: store.prefs.name),
    );
    if (name != null) store.updatePrefs((p) => p.name = name.isEmpty ? 'User' : name);
  }

  Future<void> _editServer(BuildContext context) async {
    final pal = store.pal;
    final address = await showDialog<String>(
      context: context,
      barrierColor: pal.deep.withValues(alpha: .7),
      builder: (_) => _NameDialog(
        pal: pal,
        initial: store.prefs.server,
        title: 'Server address',
        hint: '192.168.1.5:8000',
        maxLength: 200,
        keyboard: TextInputType.url,
      ),
    );
    if (address == null) return;
    store.setServer(address);
    if (store.api == null) return;
    try {
      await store.sync();
      if (context.mounted) say(context, 'Connected');
    } on Object {
      if (context.mounted) say(context, 'Cannot reach that address');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final pal = store.pal;
        final counts = [
          ('Books', store.books.length),
          ('Saved lines', store.itemsOf(MemoryKind.saved).length),
          ('Questions asked', store.itemsOf(MemoryKind.question).length),
          ('Missed parts', store.itemsOf(MemoryKind.missed).length),
        ];
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: pal.overPaper,
          child: Scaffold(
            backgroundColor: pal.paper,
            body: DefaultTextStyle(
              style: txt(16, color: pal.ink),
              child: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Btn.icon(
                          Ph.arrowLeft,
                          label: 'Back',
                          fg: pal.ink,
                          onTap: () => Navigator.pop(context),
                        ),
                        Expanded(child: Text('Profile', style: txt(32, weight: 800))),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Column(
                      spacing: 12,
                      children: [
                        for (var i = 0; i < counts.length; i += 2)
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 12,
                              children: [
                                Expanded(
                                  child: _StatTile(pal: pal, label: counts[i].$1, count: counts[i].$2),
                                ),
                                Expanded(
                                  child: _StatTile(
                                    pal: pal,
                                    label: counts[i + 1].$1,
                                    count: counts[i + 1].$2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _ProfileRow(
                      pal: pal,
                      icon: Ph.user,
                      label: 'Profile',
                      value: store.prefs.name,
                      onTap: () => _editName(context),
                    ),
                    const SizedBox(height: 12),
                    _ProfileRow(
                      pal: pal,
                      icon: Ph.palette,
                      label: 'Theme',
                      value: store.prefs.colours == Colours.dark ? 'Dark mode' : 'Light mode',
                      trailing: Ph.repeat,
                      onTap: () => store.updatePrefs(
                        (p) => p.colours = p.colours == Colours.dark ? Colours.light : Colours.dark,
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Only for development: a shared build already knows its server.
                    if (builtServer.isEmpty) ...[
                      _ProfileRow(
                        pal: pal,
                        icon: Ph.link,
                        label: 'Server',
                        value: store.prefs.server.isEmpty
                            ? 'Not set'
                            : store.prefs.server.replaceFirst(RegExp('^https?://'), ''),
                        onTap: () => _editServer(context),
                      ),
                      const SizedBox(height: 12),
                    ],
                    _ProfileRow(
                      pal: pal,
                      icon: Ph.sliders,
                      label: 'Settings',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(builder: (_) => SettingsScreen(store: store)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One count in the 2 x 2 status grid.
class _StatTile extends StatelessWidget {
  const _StatTile({required this.pal, required this.label, required this.count});
  final Palette pal;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$label: $count',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: pal.soft, borderRadius: BorderRadius.circular(24)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 2,
            children: [
              Text('$count', style: txt(32, weight: 800, height: 1.05, color: pal.a)),
              Text(label, style: txt(14, weight: 600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tappable row: icon, label, and either a value or a chevron.
class _ProfileRow extends StatelessWidget {
  const _ProfileRow({
    required this.pal,
    required this.icon,
    required this.label,
    required this.onTap,
    this.value,
    this.trailing,
  });
  final Palette pal;
  final IconData icon;
  final String label;
  final String? value;

  /// In place of the chevron, for a row that acts without opening anything.
  final IconData? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Btn(
      height: 60,
      radius: 24,
      color: pal.soft,
      fg: pal.ink,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      onTap: onTap,
      child: Row(
        spacing: 12,
        children: [
          Icon(icon, size: 22),
          Text(label, style: txt(16, weight: 700)),
          Expanded(
            child: Text(
              value ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: txt(16, weight: 700, color: pal.a),
            ),
          ),
          Icon(trailing ?? Ph.caretRight, size: 16),
        ],
      ),
    );
  }
}

/// The reading settings on a page of their own, opened from Profile.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final pal = store.pal;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: pal.overPaper,
          child: Scaffold(
            backgroundColor: pal.paper,
            body: DefaultTextStyle(
              style: txt(16, color: pal.ink),
              child: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Btn.icon(
                          Ph.arrowLeft,
                          label: 'Back',
                          fg: pal.ink,
                          onTap: () => Navigator.pop(context),
                        ),
                        Expanded(child: Text('Settings', style: txt(32, weight: 800))),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: SettingsForm(store: store),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.pal,
    required this.initial,
    this.title = 'Your name',
    this.hint = 'Name',
    this.maxLength = 24,
    this.keyboard,
  });
  final Palette pal;
  final String initial, title, hint;
  final int maxLength;
  final TextInputType? keyboard;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.initial);

  void _submit() {
    Navigator.pop(context, _text.text.trim());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    OutlineInputBorder edge(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(20),
      borderSide: BorderSide(color: color, width: 2),
    );
    return AppDialog(
      pal: pal,
      title: widget.title,
      body: TextField(
        controller: _text,
        autofocus: true,
        maxLength: widget.maxLength,
        keyboardType: widget.keyboard,
        textCapitalization: widget.keyboard == null ? TextCapitalization.words : TextCapitalization.none,
        textInputAction: TextInputAction.done,
        style: txt(16, color: pal.ink),
        decoration: InputDecoration(
          hintText: widget.hint,
          counterText: '',
          filled: true,
          fillColor: pal.soft,
          enabledBorder: edge(pal.soft),
          focusedBorder: edge(pal.edge),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        Btn.pill('Cancel', color: pal.soft, fg: pal.ink, onTap: () => Navigator.pop(context)),
        Btn.pill('Save', color: pal.a, fg: pal.on(pal.a), onTap: _submit),
      ],
    );
  }
}
