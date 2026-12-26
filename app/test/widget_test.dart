import 'package:bhashya/data/models.dart';
import 'package:bhashya/data/store.dart';
import 'package:bhashya/icons.dart';
import 'package:bhashya/library/add_sheet.dart';
import 'package:bhashya/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Animations loop forever, so pumpAndSettle would never return.
Future<void> settle(WidgetTester tester, [int ms = 900]) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: ms));
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

Finder button(String label) => find.bySemanticsLabel(label);

void main() {
  // Real fonts, so text widths and overflows match the phone.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const fonts = {
      'Bricolage': 'bricolage',
      'Devanagari': 'devanagari',
      'JetBrainsMono': 'jetbrains',
      'Phosphor': 'phosphor',
      'PhosphorFill': 'phosphor-fill',
      'Rozha': 'rozha',
    };
    for (final MapEntry(key: family, value: file) in fonts.entries) {
      await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
    }
  });

  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  test('saved data survives a restart', () async {
    final first = await AppStore.load();
    first.addBook('notes.pdf', 'PDF, waiting to be processed');
    first.updatePrefs((p) => p.saffron = true);
    first.remember(MemoryItem(kind: MemoryKind.saved, text: 'a line', note: 'n', tag: ''));
    first.remember(MemoryItem(kind: MemoryKind.saved, text: 'a line', note: 'n', tag: ''));
    await Future<void>.delayed(Duration.zero);

    final second = await AppStore.load();
    expect(second.books.first.title, 'notes.pdf');
    expect(second.prefs.saffron, isTrue);
    expect(second.memory.where((m) => m.text == 'a line'), hasLength(1));
  });

  test('preferences saved by an earlier build still load', () {
    final old = Prefs().toJson()
      ..remove('saffron')
      ..['peacock'] = false; // the old colour key is ignored
    expect(Prefs.fromJson(old).saffron, isFalse);
  });

  test('only web links are accepted', () {
    expect(linkTitle('https://example.com/a/b'), 'example.com: b');
    expect(linkTitle('javascript:alert(1)'), isNull);
    expect(linkTitle('hello'), isNull);
  });

  test('an added file does not replace the book to resume', () async {
    final store = await AppStore.load();
    store.addBook('notes.pdf', 'PDF, waiting to be processed');
    expect(store.current!.sample, isTrue);
  });

  testWidgets('reading moves on by itself, but not while paused', (tester) async {
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester);
    await tap(tester, find.text('Resume'));
    await settle(tester, 8000);
    final reached = store.current!.cursor;
    expect(reached, greaterThan(0));
    await tap(tester, find.byIcon(Ph.pause));
    await settle(tester, 8000);
    expect(store.current!.cursor, reached);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('busy figure returns by itself, but not while paused', (tester) async {
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester);
    await tap(tester, find.text('Resume'));
    await tap(tester, find.text('Figure next'));
    await tap(tester, find.text('Normal'));
    await settle(tester, 6000);
    await settle(tester);
    expect(find.text('The author, word for word'), findsOneWidget);

    await tap(tester, find.text('Figure next'));
    await tap(tester, find.byIcon(Ph.pause));
    await settle(tester, 6000);
    expect(find.text('The author, word for word'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 9000);
  });

  for (final (size, scale) in const [(Size(390, 844), 1.0), (Size(320, 568), 1.0), (Size(320, 568), 2.0)]) {
    testWidgets('every screen can be clicked through at ${size.width}x${size.height}, text x$scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final handle = tester.ensureSemantics();

      final store = await AppStore.load();
      await tester.pumpWidget(BhashyaApp(store: store));
      await settle(tester);

      // Reader and its states.
      await tap(tester, find.text('Resume'));
      expect(find.text('The author, word for word'), findsOneWidget);
      await tap(tester, find.text('[12]'));
      await tap(tester, find.text('Read it to me'));
      await tap(tester, find.text('Figure next'));
      await tap(tester, find.text('Walk me through'));
      await tap(tester, find.text('Next step'));
      await tap(tester, find.text('Keep reading'));
      await tap(tester, find.text('Read the code'));
      await tap(tester, find.text('Back to the book'));
      await tap(tester, button('Pause'));
      await tap(tester, button('Play'));
      await tap(tester, button('Repeat'));
      await tap(tester, button('Skip'));
      expect(store.itemsOf(MemoryKind.missed).first.tag, 'Skipped');

      // Ask, save, web check.
      await tap(tester, button('Speak'));
      await tap(tester, button('Finish speaking'));
      await tap(tester, find.text('Save'));
      expect(store.itemsOf(MemoryKind.saved).first.note, 'Saved from your question');
      await tap(tester, find.text("“What's the latest figure?”"));
      expect(find.text('Checking outside the book'), findsOneWidget);
      await settle(tester, 3000);
      expect(find.text('From the web, not the author'), findsOneWidget);
      await settle(tester, 9000); // the book continues by itself
      await settle(tester);
      expect(find.text('The author, word for word'), findsOneWidget);

      // Settings and chapters.
      await tap(tester, button('Reading settings'));
      await tap(tester, find.text('Saffron'));
      await tap(tester, find.text('Step by step'));
      expect(store.prefs.saffron, isTrue);
      await tester.tap(find.bySemanticsLabel('Close'));
      await settle(tester);
      await tap(tester, find.text('Figure next'));
      expect(find.text('Step 1 of 4'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('The author, word for word'), findsOneWidget);
      await tap(tester, find.text('Chapter 2'));
      await tap(tester, find.text('Skipped and unreadable parts'));
      expect(find.text('Memory'), findsWidgets);

      // Memory and quiz.
      await tap(tester, find.text('Saved'));
      await tap(tester, find.text('Quiz me, 2 minutes'));
      expect(find.text('Question 1 of 4'), findsOneWidget);
      await tap(tester, button('Done answering'));
      expect(find.text('Almost there'), findsOneWidget);
      await tap(tester, find.text('Next question'));
      await tap(tester, button('Done answering'));
      await tap(tester, find.text('Finish'));
      await tap(tester, find.text('Questions'));

      // Library, adding a link, and the empty state.
      await tap(tester, find.text('Books'));
      await tap(tester, button('Add a book'));
      await tap(tester, find.text('Paste a web link'));
      await tester.enterText(find.byType(TextField), 'https://example.com/post');
      await tap(tester, find.text('Add'));
      expect(store.books.first.title, 'example.com: post');
      for (final book in [...store.books]) {
        store.removeBook(book);
      }
      await settle(tester);
      expect(find.text('Nothing to read yet'), findsOneWidget);
      await tap(tester, find.text('Add a book'));
      await tap(tester, find.text('Try a sample book'));
      expect(find.text('The author, word for word'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await settle(tester, 9000);
      handle.dispose();
    });
  }
}
