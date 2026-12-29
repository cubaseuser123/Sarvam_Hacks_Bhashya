import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';
import 'api.dart';
import 'models.dart';
import 'seed.dart';
import 'streak.dart';

/// All app data. The only place that touches local storage.
class AppStore extends ChangeNotifier {
  AppStore._(this._disk);

  static const _key = 'bhashya_v1';

  /// As many as the library shelf takes.
  static const maxBooks = 30;
  final SharedPreferencesAsync _disk;

  List<Book> books = sampleBooks();
  List<MemoryItem> memory = [];
  Prefs prefs = Prefs();
  Streak streak = Streak();
  String? _lastBookId;

  static Future<AppStore> load() async {
    final store = await _read();
    // The calendar of streak days starts here.
    if (store.streak.first.isEmpty) {
      store.streak.first = Streak.key(DateTime.now());
      store._save();
    }
    return store;
  }

  static Future<AppStore> _read() async {
    final store = AppStore._(SharedPreferencesAsync());
    String? raw;
    try {
      raw = await store._disk.getString(_key);
      if (raw == null) return store;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final books = [for (final b in j['books'] as List) Book.fromJson(b as Map<String, dynamic>)];
      final memory = [for (final m in j['memory'] as List) MemoryItem.fromJson(m as Map<String, dynamic>)];
      final prefs = Prefs.fromJson(j['prefs'] as Map<String, dynamic>);
      store
        ..books = books
        ..memory = memory
        ..prefs = prefs
        .._lastBookId = j['last_book_id'] as String?;
      if (j['streak'] case final Map<String, dynamic> saved) store.streak = Streak.fromJson(saved);
      // Drop the sample cards of earlier builds; the listener's own stay.
      if (memory.any((m) => retiredSamples.contains(m.text))) {
        memory.removeWhere((m) => retiredSamples.contains(m.text));
        store._changed();
      }
    } catch (error) {
      // Start fresh rather than fail to open, and keep the unreadable data.
      debugPrint('Saved data could not be read: $error');
      if (raw != null) await store._disk.setString('${_key}_unreadable', raw);
    }
    return store;
  }

  Palette get pal => switch (prefs.colours) {
    Colours.light => Palette.lightMode,
    Colours.dark => Palette.darkMode,
  };

  /// The book to resume: the last one opened, else the first that can be read.
  Book? get current =>
      books.where((b) => b.id == _lastBookId).firstOrNull ??
      books.where((b) => b.readable).firstOrNull ??
      books.firstOrNull;

  /// The server, or null when the app is on its own.
  Api? get api => prefs.server.isEmpty ? null : Api(prefs.server);

  /// Replaces the library with the server's. Throws if the server cannot be reached.
  Future<void> sync() async {
    final server = api;
    if (server == null) return;
    final theirs = await server.books();
    // The address may have changed while waiting.
    if (server.base != prefs.server) return;
    books = theirs;
    _changed();
    _watch();
  }

  Timer? _poll;

  /// A book the server is still preparing is looked at again until it is ready or has failed.
  void _watch() {
    _poll?.cancel();
    if (!books.any((b) => b.remote && !b.ready && !b.failed)) return;
    // ponytail: asks every few seconds; a push from the server, if there are ever many users.
    _poll = Timer(const Duration(seconds: 4), () async {
      try {
        await sync();
      } on Object {
        _watch();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Where to find the server; empty goes back to the sample books.
  void setServer(String typed) {
    final address = serverAddress(typed);
    if (address == prefs.server) return;
    prefs.server = address;
    books = address.isEmpty ? sampleBooks() : [];
    _changed();
  }

  List<MemoryItem> itemsOf(MemoryKind kind) => [
    for (final m in memory)
      if (m.kind == kind) m,
  ];

  void _changed() {
    notifyListeners();
    _save();
  }

  void _save() {
    _disk.setString(
      _key,
      jsonEncode({
        'books': [for (final b in books) b.toJson()],
        'memory': [for (final m in memory) m.toJson()],
        'prefs': prefs.toJson(),
        'last_book_id': _lastBookId,
        'streak': streak.toJson(),
      }),
    );
  }

  /// Time spent reading. Only the screens that earn a day are told, not every tick.
  void addReading(int seconds) => streak.add(seconds, DateTime.now()) ? _changed() : _save();

  void updatePrefs(void Function(Prefs) change) {
    change(prefs);
    _changed();
  }

  void openBook(Book book) {
    _lastBookId = book.id;
    _changed();
  }

  void addBook(String title, String detail) {
    books.insert(0, Book(id: '${DateTime.now().microsecondsSinceEpoch}', title: title, detail: detail));
    _changed();
  }

  void removeBook(Book book) {
    books.remove(book);
    _changed();
  }

  /// Brings back any sample book that was removed and returns the first one.
  Book addSamples() {
    final have = {for (final b in books) b.id};
    books.addAll(sampleBooks().where((b) => !have.contains(b.id)).take(math.max(0, maxBooks - books.length)));
    _changed();
    return books.firstWhere((b) => b.sample);
  }

  void moveCursor(Book book, int cursor) {
    // The server keeps a server book's progress.
    if (cursor > book.cursor && !book.remote) book.progress = (book.progress + .01).clamp(0, 1).toDouble();
    book.cursor = cursor;
    _changed();
  }

  /// Newest first. The same text is not stored twice in a list.
  void remember(MemoryItem item) {
    if (memory.any((m) => m.kind == item.kind && m.text == item.text)) return;
    memory.insert(0, item);
    _changed();
  }

  /// Deletes a card from Memory.
  void forget(MemoryItem item) {
    memory.remove(item);
    _changed();
  }

  void grade(MemoryItem item, Mastery mastery) {
    item.mastery = mastery;
    _changed();
  }
}
