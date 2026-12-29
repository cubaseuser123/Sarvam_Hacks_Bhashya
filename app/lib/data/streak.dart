/// Days in a row with at least [goal] seconds of reading: listening, memory cards or the quiz.
/// A missed day ends the run; nothing fills it in.
class Streak {
  Streak({this.day = '', this.seconds = 0, Set<String>? days, this.first = ''}) : days = days ?? {};

  static const goal = 5 * 60;

  /// The day [seconds] belongs to.
  String day;
  int seconds;

  /// Every day that reached the goal.
  final Set<String> days;

  /// The day the app was first used, where the calendar starts.
  String first;

  static String key(DateTime t) => '${t.year}-${t.month}-${t.day}';

  /// The day a [key] names.
  static DateTime dateOf(String key) {
    final [year, month, day] = key.split('-').map(int.parse).toList();
    return DateTime(year, month, day);
  }

  // Counted on the calendar, not in hours, so a clock change does not lose a day.
  static DateTime _before(DateTime t) => DateTime(t.year, t.month, t.day - 1);

  /// True when this is what earns today.
  bool add(int more, DateTime now) {
    final today = key(now);
    if (day != today) {
      day = today;
      seconds = 0;
    }
    seconds += more;
    return seconds >= goal && days.add(today);
  }

  bool doneOn(DateTime now) => days.contains(key(now));

  /// The length of the run that is still alive: one ending today or yesterday.
  int on(DateTime now) {
    var at = doneOn(now) ? now : _before(now);
    var run = 0;
    while (days.contains(key(at))) {
      run++;
      at = _before(at);
    }
    return run;
  }

  Map<String, Object> toJson() => {'day': day, 'seconds': seconds, 'days': days.toList(), 'first': first};

  factory Streak.fromJson(Map<String, dynamic> j) {
    final days = {for (final d in j['days'] as List? ?? const []) d as String};
    // Earlier builds kept only how long the run was and its last day.
    if (j['counted_day'] case final String last when j['days'] == null && last.isNotEmpty) {
      var at = dateOf(last);
      for (var i = 0; i < (j['count'] as int); i++, at = _before(at)) {
        days.add(key(at));
      }
    }
    var first = j['first'] as String? ?? '';
    if (first.isEmpty && days.isNotEmpty) {
      first = key(days.map(dateOf).reduce((a, b) => a.isBefore(b) ? a : b));
    }
    return Streak(day: j['day'] as String, seconds: j['seconds'] as int, days: days, first: first);
  }
}
