import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';
import 'slate.dart';

/// A stack of slates. Swipe the top one left, right or up and it slides away to
/// the bottom; tap it to read all of it.
class CardDeck extends StatefulWidget {
  const CardDeck({super.key, required this.items, required this.pal, required this.onDelete});
  final List<MemoryItem> items;
  final Palette pal;
  final ValueChanged<MemoryItem> onDelete;

  @override
  State<CardDeck> createState() => _CardDeckState();
}

class _CardDeckState extends State<CardDeck> with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(vsync: this);
  int _top = 0;

  /// How far the finger has pulled the top card.
  Offset _drag = Offset.zero;

  /// The card in flight, and its path.
  MemoryItem? _moving;
  Animation<Offset> _path = const AlwaysStoppedAnimation(Offset.zero);

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Future<void> _fly(MemoryItem item, Offset from, Offset to, int ms, Curve curve) {
    _moving = item;
    _drag = Offset.zero;
    _path = Tween(begin: from, end: to).chain(CurveTween(curve: curve)).animate(_motion);
    _motion.duration = Duration(milliseconds: ms);
    return _motion.forward(from: 0).orCancel;
  }

  /// Slides the top card off towards [direction], then brings it in at the bottom.
  Future<void> _throw(MemoryItem item, Offset direction, Size room) async {
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() {
        _drag = Offset.zero;
        _top = (_top + 1) % widget.items.length;
      });
      return;
    }
    final exit = direction.dx.abs() >= direction.dy.abs()
        ? Offset(direction.dx.sign * (room.width + 80), direction.dy)
        : Offset(direction.dx, -(room.height + 120));
    try {
      final out = _fly(item, _drag, exit, 230, Curves.easeIn);
      setState(() {});
      await out;
      final back = _fly(item, exit, Offset.zero, 340, Curves.easeOutCubic);
      setState(() => _top = (_top + 1) % widget.items.length);
      await back;
      setState(() => _moving = null);
    } on TickerCanceled {
      // Left the screen mid-flight.
    }
  }

  Future<void> _settle(MemoryItem item) async {
    try {
      final back = _fly(item, _drag, Offset.zero, 220, Curves.easeOutCubic);
      setState(() {});
      await back;
      setState(() => _moving = null);
    } on TickerCanceled {
      // Left the screen mid-flight.
    }
  }

  /// Lifts the card out of the stack into a large one holding all its words.
  void _open(MemoryItem item, Color color) {
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 350);
    final pal = widget.pal;
    Navigator.push(
      context,
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierLabel: 'Close card',
        barrierColor: pal.deep.withValues(alpha: .75),
        transitionDuration: time,
        reverseTransitionDuration: time,
        pageBuilder: (context, _, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
            child: Column(
              spacing: 16,
              children: [
                Expanded(
                  child: Hero(
                    tag: item,
                    child: Material(
                      type: MaterialType.transparency,
                      child: GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Slate(item: item, color: color, ink: pal.on(color), full: true),
                      ),
                    ),
                  ),
                ),
                Btn.pill(
                  'Delete card',
                  icon: Ph.trash,
                  color: pal.panel,
                  fg: pal.ink,
                  onTap: () => _delete(context, item),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Asks first, as there is no way to bring a card back.
  Future<void> _delete(BuildContext card, MemoryItem item) async {
    final pal = widget.pal;
    final delete = widget.onDelete;
    final sure = await showDialog<bool>(
      context: card,
      builder: (dialog) => AppDialog(
        pal: pal,
        title: 'Delete this card?',
        body: const Text('It cannot be brought back.'),
        actions: [
          Btn.pill('Cancel', color: pal.soft, fg: pal.ink, onTap: () => Navigator.pop(dialog, false)),
          Btn.pill('Delete', color: pal.a, fg: pal.on(pal.a), onTap: () => Navigator.pop(dialog, true)),
        ],
      ),
    );
    if (sure != true || !card.mounted) return;
    Navigator.pop(card);
    delete(item);
  }

  void _release(MemoryItem item, Color color, Offset velocity, Size room) {
    final pulled = _drag;
    // A tap that slid a little still counts as a tap.
    if (pulled.distance < 16 && velocity.distance < 300) {
      _open(item, color);
      _settle(item);
    } else if (pulled.dx.abs() > 90 || velocity.dx.abs() > 700) {
      final dx = pulled.dx.abs() > 90 ? pulled.dx : velocity.dx;
      _throw(item, Offset(dx.sign * max(dx.abs(), pulled.dy.abs() + 1), pulled.dy), room);
    } else if (pulled.dy < -90 || velocity.dy < -700) {
      _throw(item, const Offset(0, -1), room);
    } else {
      _settle(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final n = items.length;
    final shown = min(n, 4);
    final colors = [widget.pal.c, widget.pal.b, widget.pal.d, widget.pal.e];
    // The card must claim a drag before the Books / Memory page swipe or the page scroll does.
    final gestures = MediaQuery.gestureSettingsOf(context);
    final slop = DeviceGestureSettings(touchSlop: (gestures.touchSlop ?? kTouchSlop) * .4);

    return LayoutBuilder(
      builder: (context, box) {
        final height = (box.maxHeight - 90).clamp(160, 320).toDouble();
        final room = Size(box.maxWidth, box.maxHeight);
        final places = [for (var depth = shown - 1; depth >= 0; depth--) ((_top + depth) % n, depth)];
        // With more cards than are shown, the thrown one still comes back to the bottom.
        final flying = _moving == null ? -1 : items.indexOf(_moving!);
        if (flying >= 0 && places.every((p) => p.$1 != flying)) places.insert(0, (flying, shown - 1));

        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final (index, depth) in places)
              AnimatedPositioned(
                key: ObjectKey(items[index]),
                duration: const Duration(milliseconds: 340),
                curve: Curves.easeOutCubic,
                left: 24 + depth * 8,
                right: 24 + depth * 8,
                top: 8 + depth * 24,
                height: height,
                child: AnimatedBuilder(
                  animation: _motion,
                  builder: (context, child) {
                    final offset = items[index] == _moving ? _path.value : (depth == 0 ? _drag : Offset.zero);
                    final tilt = depth == 0 ? 0.0 : (depth.isOdd ? 3 : -3) * pi / 180;
                    return Transform.translate(
                      offset: offset,
                      child: Transform.rotate(angle: tilt + offset.dx / 1400, child: child),
                    );
                  },
                  child: _card(items[index], depth, colors[index % colors.length], room, slop),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _card(MemoryItem item, int depth, Color color, Size room, DeviceGestureSettings slop) {
    final top = depth == 0;
    final busy = _motion.isAnimating;
    return ExcludeSemantics(
      excluding: !top,
      child: Semantics(
        button: top,
        hint: top ? 'Open card' : null,
        // A swipe is not open to a screen reader.
        customSemanticsActions: top
            ? {const CustomSemanticsAction(label: 'Next card'): () => _throw(item, const Offset(-1, 0), room)}
            : null,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(gestureSettings: slop),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: top && !busy ? () => _open(item, color) : null,
            onPanUpdate: top && !busy ? (d) => setState(() => _drag += d.delta) : null,
            onPanEnd: top && !busy ? (d) => _release(item, color, d.velocity.pixelsPerSecond, room) : null,
            child: Hero(
              tag: item,
              child: Material(
                type: MaterialType.transparency,
                child: Slate(
                  item: item,
                  color: color,
                  ink: widget.pal.on(color),
                  written: top || item == _moving,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
