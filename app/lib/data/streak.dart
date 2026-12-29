/// Days in a row with at least [goal] seconds of reading: listening, memory cards or the quiz.
class Streak {
  Streak({this.day = '', this.seconds = 0, this.count = 0, this.countedDay = ''});

  static const goal = 5 * 60;

  /// The day [seconds] belongs to, and the last day that reached the goal.
  String day, countedDay;
  int seconds, count;

  static String _key(DateTime t) => '${t.year}-${t.month}-${t.day}';
  static String _before(DateTime t) => _key(DateTime(t.year, t.month, t.day - 1));

  /// True when this is what earns today.
  bool add(int more, DateTime now) {
    final today = _key(now);
    if (day != today) {
      day = today;
      seconds = 0;
    }
    seconds += more;
    if (seconds < goal || countedDay == today) return false;
    count = countedDay == _before(now) ? count + 1 : 1;
    countedDay = today;
    return true;
  }

  bool doneOn(DateTime now) => countedDay == _key(now);

  /// The run is still alive if its last day was today or yesterday.
  int on(DateTime now) => doneOn(now) || countedDay == _before(now) ? count : 0;

  Map<String, Object> toJson() => {'day': day, 'seconds': seconds, 'count': count, 'counted_day': countedDay};

  factory Streak.fromJson(Map<String, dynamic> j) => Streak(
    day: j['day'] as String,
    seconds: j['seconds'] as int,
    count: j['count'] as int,
    countedDay: j['counted_day'] as String,
  );
}
