import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'data/store.dart';
import 'icons.dart';
import 'theme.dart';
import 'voice/voice.dart';

/// The one button shape used everywhere: a rounded, coloured tap target.
class Btn extends StatelessWidget {
  const Btn({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.color,
    this.fg,
    this.radius = 32,
    this.height = 44,
    this.width,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.label,
    this.side = BorderSide.none,
    this.align = Alignment.center,
  }) : washed = false;

  /// Full-width primary button.
  Btn.cta(
    String text, {
    super.key,
    required this.onTap,
    required Color this.color,
    this.fg = Colors.white,
    IconData? icon,
    double size = 20,
  }) : child = Row(
         mainAxisSize: MainAxisSize.min,
         spacing: 10,
         children: [
           if (icon != null) Icon(icon),
           Flexible(child: Text(text, style: txt(size, weight: 800))),
         ],
       ),
       onLongPress = null,
       radius = 32,
       height = 64,
       width = double.infinity,
       padding = const EdgeInsets.symmetric(horizontal: 16),
       label = null,
       side = BorderSide.none,
       align = Alignment.center,
       washed = false;

  /// Small text button.
  Btn.pill(String text, {super.key, required this.onTap, this.color, this.fg, IconData? icon})
    : child = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (icon != null) Icon(icon, size: 18),
          Flexible(
            child: Text(text, textAlign: TextAlign.center, style: txt(14, weight: 600)),
          ),
        ],
      ),
      onLongPress = null,
      radius = 22,
      height = 44,
      width = null,
      padding = const EdgeInsets.symmetric(horizontal: 16),
      label = null,
      side = BorderSide.none,
      align = Alignment.center,
      washed = true;

  /// Round icon button.
  Btn.icon(
    IconData icon, {
    super.key,
    required String this.label,
    required this.onTap,
    this.color = Colors.transparent,
    this.fg,
    double size = 48,
    double iconSize = 22,
  }) : child = Icon(icon, size: iconSize),
       onLongPress = null,
       radius = size / 2,
       height = size,
       width = size,
       padding = EdgeInsets.zero,
       side = BorderSide.none,
       align = Alignment.center,
       washed = false;

  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final Color? color, fg;
  final double radius, height;
  final double? width;
  final EdgeInsets padding;
  final String? label;
  final BorderSide side;
  final Alignment align;

  /// Falls back to the theme's faint fill when no colour is given.
  final bool washed;

  @override
  Widget build(BuildContext context) {
    final foreground = fg ?? DefaultTextStyle.of(context).style.color;
    return Semantics(
      button: onTap != null,
      label: label,
      child: Material(
        color: color ?? (washed ? Theme.of(context).colorScheme.secondaryContainer : Colors.transparent),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: side),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height, minWidth: width ?? 0),
            child: Padding(
              padding: padding,
              child: Align(
                alignment: align,
                widthFactor: width == double.infinity ? null : 1,
                heightFactor: 1,
                child: IconTheme.merge(
                  data: IconThemeData(color: foreground),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: foreground),
                    child: child,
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

/// The mic in a live call: a tap mutes it, and a red line strikes it through.
class MicButton extends StatelessWidget {
  const MicButton({
    super.key,
    required this.muted,
    required this.onTap,
    required this.color,
    required this.fg,
    this.size = 72,
  });
  final bool muted;
  final VoidCallback onTap;
  final Color color, fg;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Btn(
      color: color,
      fg: fg,
      radius: size / 2,
      height: size,
      width: size,
      padding: EdgeInsets.zero,
      label: muted ? 'Unmute mic' : 'Mute mic',
      onTap: onTap,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: muted ? 1 : 0),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        builder: (context, struck, icon) =>
            CustomPaint(foregroundPainter: _Strike(struck, color), child: icon),
        child: Icon(Ph.mic, size: size * .47),
      ),
    );
  }
}

class _Strike extends CustomPainter {
  const _Strike(this.drawn, this.gap);

  /// How much of the line is there, 0 to 1.
  final double drawn;

  /// The button's own colour, so the line stands clear of the icon.
  final Color gap;

  @override
  void paint(Canvas canvas, Size size) {
    if (drawn == 0) return;
    final from = Offset(size.width * .06, size.height * .06);
    final to = Offset.lerp(from, Offset(size.width * .94, size.height * .94), drawn)!;
    final line = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width * .22
      ..color = gap;
    canvas.drawLine(from, to, line);
    canvas.drawLine(
      from,
      to,
      line
        ..strokeWidth = size.width * .11
        ..color = const Color(0xFFE5484D),
    );
  }

  @override
  bool shouldRepaint(_Strike old) => old.drawn != drawn || old.gap != gap;
}

/// Counts reading time towards the streak while [active] and in front.
class ReadingClock extends StatefulWidget {
  const ReadingClock({
    super.key,
    required this.store,
    required this.child,
    this.active = true,
    this.background = false,
  });
  final AppStore store;
  final Widget child;
  final bool active;

  /// Also counts with the app out of sight, for a book that is being read aloud.
  final bool background;

  static const tick = Duration(seconds: 10);

  @override
  State<ReadingClock> createState() => _ReadingClockState();
}

class _ReadingClockState extends State<ReadingClock> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(ReadingClock.tick, (_) {
      final life = WidgetsBinding.instance.lifecycleState;
      final away = life != null && life != AppLifecycleState.resumed;
      // A screen pushed on top counts for itself.
      if (!widget.active || away && !widget.background || ModalRoute.of(context)?.isCurrent == false) return;
      widget.store.addReading(ReadingClock.tick.inSeconds);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Content that is centred or bottom-aligned when there is room and scrolls when there is not.
class Fill extends StatelessWidget {
  const Fill({
    super.key,
    required this.children,
    this.main = MainAxisAlignment.start,
    this.cross = CrossAxisAlignment.start,
    this.spacing = 12,
  });

  final List<Widget> children;
  final MainAxisAlignment main;
  final CrossAxisAlignment cross;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: (box.maxHeight - 16).clamp(0, double.infinity)),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              mainAxisAlignment: main,
              crossAxisAlignment: cross,
              spacing: spacing,
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}

/// [child] with a strip over its top while the server cannot be heard.
class LinkBanner extends StatelessWidget {
  const LinkBanner({super.key, required this.state, required this.onRetry, required this.child});

  /// Null while connected.
  final LinkState? state;
  final VoidCallback onRetry;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (state != null)
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 64, 16, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Material(
                    color: const Color(0xFF16262B),
                    borderRadius: BorderRadius.circular(32),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 12,
                        children: [
                          Flexible(
                            child: Text(
                              state == LinkState.lost ? "Can't reach the server" : 'Reconnecting…',
                              style: txt(15, weight: 700, color: Palette.onA),
                            ),
                          ),
                          if (state == LinkState.lost)
                            Btn.pill('Retry', color: Palette.onA, fg: const Color(0xFF16262B), onTap: onRetry)
                          else
                            const SizedBox(height: 44, width: 4),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Bottom "Home / Library / Memory" switch.
class HomeTabs extends StatelessWidget {
  const HomeTabs({super.key, required this.pal, required this.index, required this.onTab, this.keys});
  final Palette pal;
  final int index;
  final ValueChanged<int> onTab;

  /// Marks each tab for the tour.
  final List<Key>? keys;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: pal.bar, borderRadius: BorderRadius.circular(32)),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              alignment: Alignment(index - 1.0, 0),
              child: FractionallySizedBox(
                widthFactor: 1 / 3,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: pal.picked, borderRadius: BorderRadius.circular(32)),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final (i, name) in const ['Home', 'Library', 'Memory'].indexed)
                Expanded(
                  child: Semantics(
                    selected: i == index,
                    child: Btn(
                      key: keys?[i],
                      onTap: () => onTab(i),
                      height: 52,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      fg: pal.on(i == index ? pal.picked : pal.bar),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(name, style: txt(18, weight: 800)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A dialog in the app's style: rounded, with an outlined edge.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.pal,
    required this.title,
    required this.body,
    required this.actions,
  });
  final Palette pal;
  final String title;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: pal.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(32),
        side: BorderSide(color: pal.edge, width: 3),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
        child: DefaultTextStyle(
          style: txt(16, color: pal.ink),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Text(title, style: txt(26, weight: 800, height: 1.1)),
              body,
              Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet in the app's rounded style.
Future<void> showAppSheet(BuildContext context, AppStore store, String title, WidgetBuilder body) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: store.pal.deep.withValues(alpha: .7),
    // Rebuilt with the store so a palette change shows at once.
    builder: (context) => ListenableBuilder(
      listenable: store,
      builder: (context, _) => Material(
        color: store.pal.panel,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
          side: BorderSide(color: store.pal.edge, width: 3),
        ),
        child: DefaultTextStyle(
          style: txt(16, color: store.pal.ink),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The header stays put; a tall sheet on a small phone leaves no outside area to tap.
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 14, 6),
                child: Row(
                  children: [
                    Expanded(child: Text(title, style: txt(30, weight: 800, height: 1.1))),
                    Btn.icon(
                      Ph.close,
                      label: 'Close',
                      color: store.pal.soft,
                      fg: store.pal.ink,
                      onTap: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(22, 6, 22, 22 + MediaQuery.viewPaddingOf(context).bottom),
                  child: body(context),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

OverlayEntry? _toast;
Timer? _toastTimer;

void _dismissToast() {
  _toastTimer?.cancel();
  _toast?.remove();
  _toast = null;
}

/// A short message that never blocks a tap, so it cannot cover the mic.
/// A timer removes it, so it lasts as long with system animations turned off.
void say(BuildContext context, String message) {
  _dismissToast();
  final entry = OverlayEntry(
    builder: (context) => Positioned(
      left: 16,
      right: 16,
      bottom: 200,
      child: IgnorePointer(
        child: Center(
          child: Semantics(
            liveRegion: true,
            child: Material(
              color: Theme.of(context).colorScheme.inverseSurface,
              elevation: 6,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: const BorderSide(color: Color(0xFFFFD25A), width: 1.5),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 10,
                  children: [
                    Transform.rotate(
                      angle: .785398,
                      child: const ColoredBox(color: Color(0xFFFFD25A), child: SizedBox.square(dimension: 7)),
                    ),
                    Flexible(
                      child: Text(
                        message,
                        style: txt(14, weight: 600, color: Theme.of(context).colorScheme.onInverseSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  _toast = entry;
  Overlay.of(context, rootOverlay: true).insert(entry);
  _toastTimer = Timer(const Duration(seconds: 2), _dismissToast);
}
