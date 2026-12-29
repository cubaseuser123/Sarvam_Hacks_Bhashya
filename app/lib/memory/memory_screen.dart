import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../mascot.dart';
import '../profile/profile_screen.dart';
import '../theme.dart';
import '../widgets.dart';
import 'card_deck.dart';
import 'quiz_button.dart';
import 'recall_screen.dart';

const _tabNames = {MemoryKind.saved: 'Saved', MemoryKind.question: 'Questions', MemoryKind.missed: 'Missed'};

class MemoryScreen extends StatelessWidget {
  const MemoryScreen({
    super.key,
    required this.store,
    required this.kind,
    required this.onKind,
    required this.active,
  });
  final AppStore store;
  final MemoryKind kind;
  final ValueChanged<MemoryKind> onKind;

  /// Whether this is the tab on screen.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final pal = store.pal;
    final items = store.itemsOf(kind);
    final saved = store.itemsOf(MemoryKind.saved);

    return ReadingClock(
      store: store,
      active: active,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: pal.overPaper,
        child: ColoredBox(
          color: pal.paper,
          child: DefaultTextStyle(
            style: txt(16, color: pal.ink),
            child: SafeArea(
              bottom: false,
              child: LayoutBuilder(
                builder: (context, box) {
                  // Too short for header, cards and button together: scroll instead of squashing.
                  final short = box.maxHeight < 640 * MediaQuery.textScalerOf(context).scale(1);
                  final deck = items.isEmpty
                      ? Center(child: Text('Nothing here yet.', style: txt(20)))
                      : CardDeck(key: ValueKey(kind), items: items, pal: pal, onDelete: store.forget);
                  final page = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 12, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            // The profile button sits where it does on Home.
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'Memory',
                                      style: txt(62, weight: 800, height: .92, spacing: -1.86),
                                    ),
                                  ),
                                ),
                                ProfileButton(store: store, streak: false),
                              ],
                            ),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                for (final MapEntry(key: tab, value: name) in _tabNames.entries)
                                  Semantics(
                                    selected: tab == kind,
                                    child: Btn.pill(
                                      name,
                                      color: tab == kind ? pal.ink : pal.wash,
                                      fg: tab == kind ? pal.paper : pal.ink,
                                      onTap: () => onKind(tab),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      short ? SizedBox(height: 360, child: deck) : Expanded(child: deck),
                      Padding(
                        // Stops short of the mascot's corner.
                        padding: const EdgeInsets.fromLTRB(16, 8, 98, 8),
                        child: QuizButton(
                          active: active,
                          color: pal.a,
                          foreground: pal.on(pal.a),
                          onTap: saved.isEmpty
                              ? () => say(context, 'Save something first, then quiz yourself')
                              : () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(builder: (_) => RecallScreen(store: store)),
                                ),
                        ),
                      ),
                    ],
                  );
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      short ? SingleChildScrollView(child: page) : page,
                      Buddy(
                        store,
                        badge: StreakBadge(store: store, color: pal.soft),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
