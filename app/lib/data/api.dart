import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Turns what was typed into a base address: "192.168.1.5:8000" becomes "http://192.168.1.5:8000".
String serverAddress(String typed) {
  var text = typed.trim();
  if (text.isEmpty) return '';
  if (!text.contains('://')) text = 'http://$text';
  return text.replaceFirst(RegExp(r'/+$'), '');
}

/// The server was reached and said no, and [reason] is what it gave for it.
class Refused implements Exception {
  const Refused(this.reason);
  final String reason;

  @override
  String toString() => 'Refused: $reason';
}

/// The server's REST calls. Each throws when the server cannot be reached or says no.
class Api {
  const Api(this.base);
  final String base;

  static const _wait = Duration(seconds: 15);

  Uri _uri(String path) => Uri.parse('$base/api$path');

  Map<String, dynamic> _read(http.Response response) {
    if (response.statusCode >= 300) throw Refused(_reason(response));
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  static String _reason(http.Response response) {
    try {
      final detail = (jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>)['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
    } on Object {
      // Not the server's own reply, such as an error page from in front of it.
    }
    return 'The server answered with error ${response.statusCode}';
  }

  Future<Map<String, dynamic>> _get(String path) async => _read(await http.get(_uri(path)).timeout(_wait));

  Future<Map<String, dynamic>> _send(String method, String path, Object body) async {
    final request = http.Request(method, _uri(path))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    return _read(await http.Response.fromStream(await request.send().timeout(_wait)));
  }

  Future<List<Book>> books() async => [
    for (final card in (await _get('/books'))['items'] as List) Book.fromServer(card as Map<String, dynamic>),
  ];

  Future<ChapterText> chapter(String bookId, int index) async {
    final id = Uri.encodeComponent(bookId);
    final (detail, chapter) = await (_get('/books/$id'), _get('/books/$id/chapters/$index/blocks')).wait;
    return ChapterText(
      index: index,
      title: (chapter['chapter'] as Map<String, dynamic>)['title'] as String,
      blocks: [for (final b in chapter['blocks'] as List) Block.fromJson(b as Map<String, dynamic>)],
      chapters: [
        for (final c in (detail['chapters'] as List).cast<Map<String, dynamic>>())
          (c['chapter_idx'] as int, c['title'] as String),
      ],
      lastBlockId: chapter['last_block_id'] as String?,
    );
  }

  /// Written by the model the first time, which takes a while.
  Future<Summary> summary(
    String bookId,
    int chapter, {
    required int start,
    int? end,
    required String language,
  }) async {
    final path = '/books/${Uri.encodeComponent(bookId)}/chapters/$chapter/summary';
    final query = 'start=$start${end == null ? '' : '&end=$end'}&language=$language';
    final j = _read(await http.get(_uri('$path?$query')).timeout(const Duration(seconds: 90)));
    return (short: j['short'] as String, long: j['summary'] as String);
  }

  /// A summary of about two minutes, read aloud, as a WAV file. Making it takes a while.
  Future<Uint8List> spokenSummary(
    String bookId,
    int chapter, {
    required int start,
    int? end,
    required Prefs prefs,
  }) async {
    final path = '/books/${Uri.encodeComponent(bookId)}/chapters/$chapter/summary/audio';
    final query = Uri(
      queryParameters: {
        'start': '$start',
        if (end != null) 'end': '$end',
        'language': prefs.language,
        'pack': prefs.voicePack,
        'style': prefs.voiceStyle,
        'pitch': prefs.voicePitch,
        'pace': '${prefs.speed}',
      },
    ).query;
    final response = await http.get(_uri('$path?$query')).timeout(const Duration(minutes: 3));
    if (response.statusCode >= 300) throw Refused(_reason(response));
    return response.bodyBytes;
  }

  /// The server reads these when it opens a book, so they are sent before connecting.
  Future<void> savePrefs(String bookId, Prefs p) async {
    // One at a time: the server's database takes one writer.
    for (final (key, value) in [
      ('mode', p.mode.name),
      ('pace', '${p.speed}'),
      ('diagram_depth', p.depth.name),
      ('explanation_language', p.language),
      ('voice_pack', p.voicePack),
      ('voice_style', p.voiceStyle),
      ('voice_pitch', p.voicePitch),
    ]) {
      await _send('PUT', '/books/${Uri.encodeComponent(bookId)}/preferences', {
        'key': key,
        'value': value,
        // Written on the book being opened, so the app's settings hold for every book: the
        // server lets a book's own setting beat an 'always' one.
        'scope': 'book',
      });
    }
  }

  /// WebRTC signalling: our offer goes up, the server's answer comes back.
  Future<Map<String, dynamic>> offer(String sdp, String type) =>
      _send('POST', '/offer', {'sdp': sdp, 'type': type});

  Future<void> upload(String path, String name) async {
    final request = http.MultipartRequest('POST', _uri('/books/upload'))
      ..files.add(await http.MultipartFile.fromPath('file', path, filename: name));
    _read(await http.Response.fromStream(await request.send().timeout(const Duration(minutes: 2))));
  }

  Future<void> addLink(String url) => _send('POST', '/books/from-url', {'url': url});

  Future<void> remove(String bookId) async =>
      _read(await http.delete(_uri('/books/${Uri.encodeComponent(bookId)}')).timeout(_wait));
}
