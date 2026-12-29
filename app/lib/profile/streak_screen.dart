import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../data/streak.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';

const flame = Color(0xFFF2762E);

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// A calendar from the first day of use: an orange band over each run of streak days,
/// and a cross on each day that was missed.
class StreakScreen extends StatelessWidget {
  const StreakScreen({super.key, required this.store, this.today});
  final AppStore store;

  /// Fixed in tests.
  final DateTime? today;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final pal = store.pal;
        final streak = store.streak;
        final now = today ?? DateTime.now();
        final first = streak.first.isEmpty ? now : Streak.dateOf(streak.first);
        final run = streak.on(now);
        final read = streak.day == Streak.key(now) ? streak.seconds : 0;
        // This month first, back to the month of first use.
        final months = [
          for (
            var m = DateTime(now.year, now.month);
            !m.isBefore(DateTime(first.year, first.month));
            m = DateTime(m.year, m.month - 1)
          )
            m,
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
                        Expanded(child: Text('Streak', style: txt(32, weight: 800))),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      spacing: 10,
                      children: [
                        const Icon(Ph.fire, size: 52, color: flame),
                        Text('$run', style: txt(62, weight: 800, height: 1)),
                        Expanded(child: Text(run == 1 ? 'day' : 'days', style: txt(20, weight: 700))),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      streak.doneOn(now)
                          ? 'Today is done.'
                          : '${read ~/ 60} of ${Streak.goal ~/ 60} minutes today. '
                                '${run > 0 ? 'Finish them to keep your streak.' : 'Finish them to start one.'}',
                    ),
                    for (final month in months) ...[
                      const SizedBox(height: 24),
                      _Month(pal: pal, streak: streak, month: month, first: first, today: now),
                    ],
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

class _Month extends StatelessWidget {
  const _Month({
    required this.pal,
    required this.streak,
    required this.month,
    required this.first,
    required this.today,
  });
  final Palette pal;
  final Streak streak;
  final DateTime month, first, today;

  @override
  Widget build(BuildContext context) {
    final name = '${_months[month.month - 1]} ${month.year}';
    // Monday is the first column.
    final lead = month.weekday - 1;
    final length = DateTime(month.year, month.month + 1, 0).day;
    final cells = [for (var i = 0; i < lead; i++) null, for (var d = 1; d <= length; d++) d];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(name, style: txt(18, weight: 800)),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                Expanded(
                  child: Text(d, textAlign: TextAlign.center, style: txt(12, weight: 700)),
                ),
            ],
          ),
        ),
        for (var row = 0; row < cells.length; row += 7)
          Row(
            children: [
              for (var i = row; i < row + 7; i++)
                Expanded(
                  child: i < cells.length && cells[i] != null ? _day(cells[i]!, name) : const SizedBox(),
                ),
            ],
          ),
      ],
    );
  }

  Widget _day(int number, String name) {
    final date = DateTime(month.year, month.month, number);
    bool earned(int off) => streak.days.contains(Streak.key(DateTime(month.year, month.month, number + off)));
    final done = earned(0);
    final now = Streak.key(date) == Streak.key(today);
    final counted = !date.isBefore(DateTime(first.year, first.month, first.day)) && !date.isAfter(today);
    final missed = counted && !done && !now;

    return Semantics(
      container: true,
      label: '$number $name${done ? ', streak day' : (missed ? ', missed' : '')}${now ? ', today' : ''}',
      child: ExcludeSemantics(
        child: CustomPaint(
          painter: done ? _Band(start: !earned(-1), end: !earned(1)) : null,
          child: Container(
            height: 46,
            alignment: Alignment.center,
            decoration: now && !done
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: flame, width: 2),
                  )
                : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$number',
                  textScaler: TextScaler.noScaling,
                  style: txt(
                    15,
                    weight: done || now ? 800 : 500,
                    color: pal.ink.withValues(alpha: counted ? 1 : .35),
                  ),
                ),
                if (missed) Icon(Ph.close, size: 12, color: pal.ink.withValues(alpha: .7)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One day's piece of the orange line round a run. It is closed only where the run
/// starts or ends, so neighbouring days, and weeks, read as one.
class _Band extends CustomPainter {
  const _Band({required this.start, required this.end});
  final bool start, end;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Rect.fromLTRB(start ? 3 : 0, 5, size.width - (end ? 3 : 0), size.height - 5);
    final round = Radius.circular(box.height / 2);
    final shape = RRect.fromRectAndCorners(
      box,
      topLeft: start ? round : Radius.zero,
      bottomLeft: start ? round : Radius.zero,
      topRight: end ? round : Radius.zero,
      bottomRight: end ? round : Radius.zero,
    );
    canvas.drawRRect(shape, Paint()..color = flame.withValues(alpha: .22));

    // The open sides are left unstroked by drawing past the cell and cutting at its edge.
    final line = RRect.fromRectAndCorners(
      Rect.fromLTRB(start ? box.left : -8, box.top, end ? box.right : size.width + 8, box.bottom),
      topLeft: shape.tlRadius,
      bottomLeft: shape.blRadius,
      topRight: shape.trRadius,
      bottomRight: shape.brRadius,
    );
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawRRect(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = flame,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_Band old) => old.start != start || old.end != end;
}
