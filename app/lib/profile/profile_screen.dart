import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../reader/sheets.dart';
import '../theme.dart';
import '../widgets.dart';

/// What is on this phone, and how books are read. There are no accounts yet.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final pal = store.pal;
        final counts = {
          'Books': store.books.length,
          'Saved lines': store.itemsOf(MemoryKind.saved).length,
          'Questions asked': store.itemsOf(MemoryKind.question).length,
          'Missed parts': store.itemsOf(MemoryKind.missed).length,
        };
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
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                      decoration: BoxDecoration(color: pal.hero, borderRadius: BorderRadius.circular(28)),
                      child: DefaultTextStyle(
                        style: txt(18, color: pal.on(pal.hero)),
                        child: Column(
                          children: [
                            for (final MapEntry(key: name, value: count) in counts.entries)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                child: Row(
                                  children: [
                                    Expanded(child: Text(name)),
                                    Text('$count', style: txt(20, weight: 800)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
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
