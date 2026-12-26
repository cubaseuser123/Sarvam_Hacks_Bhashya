import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';
import 'recall_screen.dart';

const _tabNames = {MemoryKind.saved: 'Saved', MemoryKind.question: 'Questions', MemoryKind.missed: 'Missed'};

class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, required this.store, required this.kind, required this.onKind});
  final AppStore store;
  final MemoryKind kind;
  final ValueChanged<MemoryKind> onKind;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  int _card = 0;

  @override
  void didUpdateWidget(MemoryScreen old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind) _card = 0;
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final pal = store.pal;
    final items = store.itemsOf(widget.kind);
    final saved = store.itemsOf(MemoryKind.saved);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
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
                final page = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Memory', style: txt(62, weight: 800, height: .92, spacing: -1.86)),
                          ),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              for (final MapEntry(key: kind, value: name) in _tabNames.entries)
                                Semantics(
                                  selected: kind == widget.kind,
                                  child: Btn.pill(
                                    name,
                                    color: kind == widget.kind ? pal.ink : const Color(0x240A0E32),
                                    fg: kind == widget.kind ? Colors.white : pal.ink,
                                    onTap: () => widget.onKind(kind),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    _room(
                      short,
                      items.isEmpty
                          ? Center(child: Text('Nothing here yet.', style: txt(20)))
                          : _stack(items, pal),
                    ),
                    if (items.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Tap the card for the next one',
                          textAlign: TextAlign.center,
                          style: txt(14),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Btn.cta(
                        'Quiz me, 2 minutes',
                        icon: Ph.mic,
                        color: pal.a,
                        fg: Palette.onA,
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
                return short ? SingleChildScrollView(child: page) : page;
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _room(bool short, Widget child) =>
      short ? SizedBox(height: 360, child: child) : Expanded(child: child);

  /// The top card plus up to three behind it, drawn back to front.
  Widget _stack(List<MemoryItem> items, Palette pal) {
    final colors = [pal.c, pal.b, pal.d, pal.e];
    final n = items.length;
    final shown = n < 4 ? n : 4;
    return LayoutBuilder(
      builder: (context, box) {
        final height = (box.maxHeight - 90).clamp(160, 320).toDouble();
        return ClipRect(
          child: Stack(
            children: [
              for (var depth = shown - 1; depth >= 0; depth--)
                _cardAt(items, (_card + depth) % n, depth, height, colors, pal),
            ],
          ),
        );
      },
    );
  }

  Widget _cardAt(
    List<MemoryItem> items,
    int index,
    int depth,
    double height,
    List<Color> colors,
    Palette pal,
  ) {
    final item = items[index];
    return AnimatedPositioned(
      key: ObjectKey(item),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutBack,
      left: 24 + depth * 8,
      right: 24 + depth * 8,
      top: 8 + depth * 24,
      height: height,
      child: AnimatedRotation(
        duration: const Duration(milliseconds: 500),
        turns: depth == 0 ? 0 : (depth.isOdd ? 3 : -3) / 360,
        child: ExcludeSemantics(
          excluding: depth != 0,
          // Two thin lines make the frame.
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: colors[index % colors.length],
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: pal.ink, width: 2),
            ),
            child: Btn(
              height: height - 8,
              radius: 10,
              side: BorderSide(color: pal.ink, width: 2),
              padding: const EdgeInsets.all(28),
              align: Alignment.topLeft,
              color: colors[index % colors.length],
              fg: pal.ink,
              onTap: () => setState(() => _card = (_card + 1) % items.length),
              child: Opacity(
                opacity: depth == 0 ? 1 : 0,
                child: SizedBox(
                  height: height - 64,
                  width: double.infinity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(item.label, style: txt(16, weight: 700)),
                      Flexible(
                        child: LayoutBuilder(
                          builder: (context, room) {
                            final size = item.text.length > 80 ? 24.0 : 30.0;
                            final line = MediaQuery.textScalerOf(context).scale(size) * 1.1;
                            return Text(
                              item.text,
                              maxLines: (room.maxHeight / line).floor().clamp(1, 6),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: 'Rozha', fontSize: size, height: 1.1),
                            );
                          },
                        ),
                      ),
                      Text(item.note, maxLines: 2, overflow: TextOverflow.ellipsis, style: txt(16)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
