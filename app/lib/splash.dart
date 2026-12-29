import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'data/models.dart';
import 'mascot.dart';
import 'theme.dart';

/// How long the splash runs before it gives way to the app.
const _length = Duration(milliseconds: 2400);

/// Lies over the app while it starts: the mascot of the chosen voice says hello, then fades.
/// The app is built underneath, so the library is already loading. A tap skips it.
class Splash extends StatefulWidget {
  const Splash({super.key, required this.prefs, required this.pal, required this.child});
  final Prefs prefs;
  final Palette pal;
  final Widget child;

  /// Whether the splash still hides [context]. Whoever asks is told when it has gone.
  static bool covers(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Cover>()?.up ?? false;

  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: _length)..forward().then((_) => _leave());
  var _showing = true, _gone = false;

  void _leave() {
    if (mounted && _showing) setState(() => _showing = false);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final still = MediaQuery.disableAnimationsOf(context);
    final girl = widget.prefs.voicePack == 'female';
    return Stack(
      children: [
        _Cover(up: !_gone, child: widget.child),
        if (!_gone)
          AnimatedOpacity(
            opacity: _showing ? 1 : 0,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOut,
            onEnd: () {
              if (!_showing) setState(() => _gone = true);
            },
            child: BlockSemantics(
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: pal.overPaper,
                child: GestureDetector(
                  onTap: _leave,
                  child: Material(
                    color: pal.paper,
                    child: SizedBox.expand(
                      child: AnimatedBuilder(
                        animation: _clock,
                        builder: (context, _) {
                          // Past the end, so a phone with animations off shows the finished picture.
                          final ms = still ? 10000.0 : _clock.value * _length.inMilliseconds;
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: 8,
                            children: [
                              SizedBox(
                                width: 280,
                                height: 308,
                                child: CustomPaint(
                                  painter: MascotPainter(
                                    pal: pal,
                                    girl: girl,
                                    ms: ms,
                                    intro: true,
                                    still: still,
                                  ),
                                ),
                              ),
                              _Rise(
                                at: ease(ms, 550, 500),
                                child: Text(
                                  'Bhashya',
                                  style: txt(44, weight: 800, height: 1, color: pal.ink),
                                ),
                              ),
                              _Rise(
                                at: ease(ms, 700, 500),
                                child: Text('Your books, read aloud', style: txt(16, color: pal.ink)),
                              ),
                            ],
                          );
                        },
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

class _Cover extends InheritedWidget {
  const _Cover({required this.up, required super.child});
  final bool up;

  @override
  bool updateShouldNotify(_Cover old) => old.up != up;
}

class _Rise extends StatelessWidget {
  const _Rise({required this.at, required this.child});
  final double at;
  final Widget child;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: at,
    child: Transform.translate(offset: Offset(0, 18 * (1 - at)), child: child),
  );
}
