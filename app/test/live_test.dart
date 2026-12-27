// Server mode, with the server and the audio faked.
import 'dart:async';
import 'dart:convert';

import 'package:bhashya/data/api.dart';
import 'package:bhashya/data/models.dart';
import 'package:bhashya/data/store.dart';
import 'package:bhashya/memory/recall_screen.dart';
import 'package:bhashya/reader/reader_controller.dart';
import 'package:bhashya/voice/live_voice.dart';
import 'package:bhashya/voice/voice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class FakeLive implements LiveSession {
  final sent = <String>[];
  final controller = StreamController<VoiceEvent>.broadcast(sync: true);
  void say(Map<String, Object> message) => controller.add(parseServerMessage(jsonEncode(message))!);

  @override
  Stream<VoiceEvent> get events => controller.stream;
  @override
  void jumpTo(String blockId, int chapter) => sent.add('jump $chapter $blockId');
  @override
  void skip() => sent.add('skip');
  @override
  void pause() => sent.add('pause');
  @override
  void resume() => sent.add('play');
  @override
  void listen() => sent.add('listen');
  @override
  void applySettings(Prefs prefs) => sent.add('settings');
  @override
  void walkThrough() => sent.add('walk');
  @override
  void askQuiz(String id, String line) => sent.add('quiz $id $line');
  @override
  void read(String sentence, double rate) => sent.add('read');
  @override
  void finishListening() {}
  @override
  void searchWeb() {}
  @override
  void cancel() {}
  @override
  void dispose() => controller.close();
}

const chapter = ChapterText(
  index: 2,
  title: 'Actions',
  blocks: [
    Block('b1', 'heading', 'Chapter 2'),
    Block('b2', 'prose_sentence', 'We form a mental model.'),
    Block('b3', 'diagram', 'A diagram', explanation: 'Seven stages.', steps: {'r1': 'First, a goal.'}),
    Block('b4', 'prose_sentence', 'That is the gulf.'),
  ],
  chapters: [(1, 'Doors'), (2, 'Actions')],
  lastBlockId: 'b2',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  test('a typed address becomes a base address', () {
    expect(serverAddress(' 192.168.1.5:8000/ '), 'http://192.168.1.5:8000');
    expect(serverAddress('https://a.example'), 'https://a.example');
    expect(serverAddress(''), '');
  });

  test('messages the app has no use for are dropped, not fatal', () {
    expect(parseServerMessage('not json'), isNull);
    expect(parseServerMessage('{"type":"voice_state","state":"dancing"}'), isNull);
    expect(parseServerMessage('{"type":"active_block"}'), isNull);
  });

  test('the server drives the reader', () async {
    final store = await AppStore.load();
    final book = Book(id: 'demo_doet', title: 'Design', detail: '', remote: true, chapter: 2);
    final voice = FakeLive();
    final c = ReaderController(store, book, voice, text: chapter);

    // Opens where the server says the book was left.
    expect(c.sentence, 'We form a mental model.');
    expect(voice.sent, ['jump 2 b2']);

    // The server's own demo book, reported before it heard the request.
    voice.say({'type': 'active_block', 'block_id': 'other', 'chapter_idx': 1, 'status': 'read'});
    expect(book.chapter, 2);
    expect(book.cursor, 1);
    voice.say({'type': 'active_block', 'block_id': 'b2', 'chapter_idx': 2, 'status': 'read'});

    voice.say({'type': 'active_block', 'block_id': 'b3', 'chapter_idx': 2, 'status': 'explained'});
    voice.say({'type': 'voice_state', 'state': 'explaining'});
    expect(c.view, ReaderView.explain);
    expect(c.block!.explanation, 'Seven stages.');
    voice.say({'type': 'highlight_region', 'region_id': 'r1', 'label': 'Goal'});
    expect(c.block!.steps[c.highlight!.regionId], 'First, a goal.');

    // Reading on goes past the figure, not back into it.
    voice.sent.clear();
    c.keepReading();
    expect(voice.sent, ['jump 2 b4']);
    expect(c.view, ReaderView.read);

    // The mic does not pause first, and going back from a figure reads on.
    voice.sent.clear();
    c.listen();
    expect(voice.sent, ['listen']);
    voice.say({'type': 'active_block', 'block_id': 'b3', 'chapter_idx': 2, 'status': 'explained'});
    voice.say({'type': 'voice_state', 'state': 'explaining'});
    c.show(ReaderView.read);
    expect(voice.sent.last, 'jump 2 b4');
    voice.sent
      ..clear()
      ..add('jump');

    c.togglePlay();
    voice.say({'type': 'voice_state', 'state': 'paused'});
    expect(c.playing, isFalse);
    c.togglePlay();
    expect(voice.sent.sublist(1), ['pause', 'play']);

    voice.say({'type': 'voice_state', 'state': 'listening'});
    expect(c.view, ReaderView.listen);
    voice.say({'type': 'qa_banner', 'question': 'What?', 'answer': 'This.', 'source': 'book'});
    voice.say({'type': 'voice_state', 'state': 'reading'});
    // The answer stays readable after the book goes on.
    expect(c.view, ReaderView.answer);
    expect(store.itemsOf(MemoryKind.question).first.note, 'This.');

    // The server records a skip and says where it went.
    voice.sent.clear();
    c.skip();
    expect(voice.sent, ['skip']);
    voice.say({'type': 'active_block', 'block_id': 'b1', 'chapter_idx': 2, 'status': 'read'});
    expect(book.cursor, 0);
    c.dispose();
  });

  testWidgets('the quiz asks each saved line and keeps the grade', (tester) async {
    final store = await AppStore.load();
    final voice = FakeLive();
    final lines = store.itemsOf(MemoryKind.saved).map((m) => m.text).toList();
    await tester.pumpWidget(
      MaterialApp(
        home: RecallScreen(store: store, session: voice),
      ),
    );
    expect(voice.sent, ['settings', 'quiz 0 ${lines[0]}']);

    // The ring says who is being heard.
    expect(find.text('Connecting…'), findsOneWidget);
    Future<void> hear(double you, double model, String label) async {
      voice.controller.add(Levels(you, model));
      await tester.pump();
      expect(find.text(label), findsOneWidget);
    }

    await hear(0, .6, 'Speaking…');
    await hear(.6, 0, "You're speaking");
    // A gap between words does not flicker; a real silence does end it.
    await hear(0, 0, "You're speaking");
    for (var i = 0; i < 6; i++) {
      voice.controller.add(const Levels(0, 0));
      voice.controller.add(Levels(0, 0));
    }
    await hear(0, 0, 'Listening');

    voice.say({'type': 'quiz_result', 'id': '0', 'mastery': 'solid'});
    await tester.pump();
    expect(find.text('Got it'), findsOneWidget);
    expect(store.itemsOf(MemoryKind.saved).first.mastery, Mastery.solid);

    await tester.tap(find.text('Next question'));
    await tester.pump();
    expect(voice.sent.last, 'quiz 1 ${lines[1]}');
    // A late grade for the first question changes nothing.
    voice.say({'type': 'quiz_result', 'id': '0', 'mastery': 'revisit'});
    await tester.pump();
    expect(find.text('Question 2 of 4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('the sample cards of an earlier build are swapped out, but your own stay', () async {
    final first = await AppStore.load();
    first.memory
      ..clear()
      ..add(MemoryItem(kind: MemoryKind.saved, text: 'Figure 2.1, the ingestion pipeline', note: '', tag: ''))
      ..add(MemoryItem(kind: MemoryKind.saved, text: 'my own line', note: '', tag: ''));
    first.updatePrefs((p) {});
    await Future<void>.delayed(Duration.zero);

    final texts = (await AppStore.load()).memory.map((m) => m.text);
    expect(texts, contains('my own line'));
    expect(texts, contains('Water boils at 100 degrees Celsius at sea level.'));
    expect(texts, isNot(contains('Figure 2.1, the ingestion pipeline')));
  });

  test('the library comes from the server, and clearing the address brings the samples back', () async {
    final store = await AppStore.load();
    final card = {
      'book_id': 'demo_doet',
      'title': 'Design',
      'author': 'Don Norman',
      'status': 'ready',
      'completeness': 'complete',
      'prep_message': 'Ready to read',
      'progress_pct': 57.9,
      'current_chapter_idx': 2,
    };
    await http.runWithClient(
      () async {
        store.setServer('10.0.0.2:8000');
        await store.sync();
      },
      () => MockClient((request) async {
        expect(request.url.toString(), 'http://10.0.0.2:8000/api/books');
        return http.Response(
          jsonEncode({
            'items': [card],
          }),
          200,
        );
      }),
    );
    expect(store.books.single.title, 'Design');
    expect(store.current!.readable, isTrue);
    expect(store.current!.chapter, 2);

    store.setServer('');
    expect(store.books.every((b) => b.sample), isTrue);
  });
}
