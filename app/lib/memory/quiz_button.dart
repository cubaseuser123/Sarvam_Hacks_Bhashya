import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';

/// Starts as a round mic button on the left. Each time Memory comes into view it
/// stretches across, the mic hops to the middle and "Quiz me" appears beside it.
class QuizButton extends StatefulWidget {
  const QuizButton({
    super.key,
    required this.active,
    required this.color,
    required this.foreground,
    required this.onTap,
  });
  final bool active;
  final Color color, foreground;
  final VoidCallback onTap;

  @override
  State<QuizButton> createState() => _QuizButtonState();
}

class _QuizButtonState extends State<QuizButton> with SingleTickerProviderStateMixin {
  late final AnimationController _open = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  static const _stretch = Interval(.15, .6, curve: Curves.easeInOutCubic);
  static const _hop = Interval(.3, .7);
  static const _words = Interval(.62, 1, curve: Curves.easeOutCubic);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _play();
  }

  @override
  void didUpdateWidget(QuizButton old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _play();
  }

  void _play() {
    if (!widget.active) {
      _open.value = 0;
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _open.value = 1;
    } else if (!_open.isAnimating && !_open.isCompleted) {
      _open.forward();
    }
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: _open,
        builder: (context, _) {
          final words = _words.transform(_open.value);
          final width = 64 + (box.maxWidth - 64) * _stretch.transform(_open.value);
          return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: width,
              height: 64,
              child: Btn(
                label: 'Quiz me',
                height: 64,
                width: width,
                padding: EdgeInsets.zero,
                color: widget.color,
                fg: widget.foreground,
                onTap: widget.onTap,
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.translate(
                        offset: Offset(0, -16 * sin(pi * _hop.transform(_open.value))),
                        child: const Icon(Ph.mic, size: 26),
                      ),
                      Flexible(
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: words,
                            child: Opacity(
                              opacity: words,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 10),
                                child: Text(
                                  'Quiz me',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: txt(20, weight: 800),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
