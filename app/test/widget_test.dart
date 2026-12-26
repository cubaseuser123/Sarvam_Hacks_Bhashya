import 'package:bhashya/theme.dart';
import 'package:bhashya/data/models.dart';
import 'package:bhashya/data/store.dart';
import 'package:bhashya/icons.dart';
import 'package:bhashya/library/add_sheet.dart';
import 'package:bhashya/main.dart';
import 'package:bhashya/memory/slate.dart';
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
      'Kalam': 'kalam',
    };
    for (final MapEntry(key: family, value: file) in fonts.entries) {
      await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
    }
  });

  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  test('saved data survives a restart', () async {
    final first = await AppStore.load();
    first.addBook('notes.pdf', 'PDF, waiting to be processed');
    first.updatePrefs((p) => p.colours = Colours.saffron);
    first.updatePrefs((p) => p.dark = true);
    first.remember(MemoryItem(kind: MemoryKind.saved, text: 'a line', note: 'n', tag: ''));
    first.remember(MemoryItem(kind: MemoryKind.saved, text: 'a line', note: 'n', tag: ''));
    await Future<void>.delayed(Duration.zero);

    final second = await AppStore.load();
    expect(second.books.first.title, 'notes.pdf');
    expect(second.prefs.colours, Colours.saffron);
    expect(second.prefs.dark, isTrue);
    expect(second.memory.where((m) => m.text == 'a line'), hasLength(1));
  });

  test('preferences saved by an earlier build still load', () {
    final old = Prefs().toJson()
      ..remove('theme')
      ..remove('name')
      ..['colours'] = 'royal'; // the old colour key and the missing name are ignored
    expect(Prefs.fromJson(old).colours, Colours.wood);
    expect(Prefs.fromJson(old).name, 'User');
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

  test('speed saved by an earlier build still loads', () {
    final old = Prefs().toJson()..remove('speed');
    expect(Prefs.fromJson({...old, 'pace': 'slow'}).speed, .75);
    expect(Prefs.fromJson({...old, 'pace': 'fast'}).speed, 1.25);
    expect(Prefs.fromJson(old).speed, 1);
  });

  testWidgets('swiping moves between tabs and sends a card to the bottom', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester);
    for (var i = 0; i < 2; i++) {
      // Above the shelf, which keeps sideways swipes to itself.
      await tester.flingFrom(const Offset(350, 90), const Offset(-300, 0), 1000);
      await settle(tester);
      await settle(tester);
    }
    expect(find.text('Quiz me'), findsOneWidget);

    final saved = store.itemsOf(MemoryKind.saved);
    Finder slate(int i) => find.byWidgetPredicate((w) => w is Slate && w.item == saved[i] && w.written);
    for (final (i, swipe) in const [Offset(-200, 0), Offset(200, 0), Offset(0, -200)].indexed) {
      expect(slate(i), findsOneWidget);
      await tester.drag(slate(i), swipe);
      await settle(tester);
      await settle(tester);
    }
    expect(slate(3), findsOneWidget);
    // A downward pull springs back; a tap throws.
    await tester.drag(slate(3), const Offset(0, 200));
    await settle(tester);
    await settle(tester);
    expect(slate(3), findsOneWidget);
    await tester.tap(slate(3));
    await settle(tester);
    await settle(tester);
    expect(slate(0), findsOneWidget);
    // The card swipes did not change tab.
    expect(find.text('Quiz me'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home slides the play button in, then loads the shelf from skeletons', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await tester.pump();
    // Starts on the left: 0% and no cards below yet.
    expect(find.text('0% read'), findsOneWidget);
    expect(find.byKey(const PageStorageKey('previous-shelf')), findsNothing);
    expect(find.byKey(const ValueKey('skeleton-shelf')), findsNothing);

    // Still waiting on the left while the app opens.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('0% read'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(); // the slide's first frame
    await tester.pump(const Duration(milliseconds: 450));
    // Part way along: more than nothing, less than the book's 40%.
    final shown = tester.widget<Text>(find.textContaining('% read')).data!;
    expect(int.parse(shown.split('%').first), inInclusiveRange(10, 30));
    expect(find.byKey(const ValueKey('skeleton-shelf')), findsNothing);

    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('40% read'), findsOneWidget);
    expect(find.byKey(const ValueKey('skeleton-shelf')), findsOneWidget);
    expect(find.byKey(const PageStorageKey('previous-shelf')), findsNothing);

    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const PageStorageKey('previous-shelf')), findsOneWidget);
    expect(find.byKey(const ValueKey('skeleton-shelf')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a sideways shelf scroll does not move the page on return', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    // The opening wait, the slide and the skeletons, each needing its own frame.
    for (var i = 0; i < 3; i++) {
      await settle(tester);
    }
    double page() => tester
        .state<ScrollableState>(
          find
              .descendant(of: find.byKey(const PageStorageKey('home')), matching: find.byType(Scrollable))
              .first,
        )
        .position
        .pixels;
    await tester.drag(find.text('Pick up where you left off?'), const Offset(0, -400));
    await settle(tester);
    final before = page();
    await tester.drag(find.byKey(const PageStorageKey('previous-shelf')), const Offset(-90, 0));
    await settle(tester);
    await tap(tester, find.text('Memory'));
    await settle(tester);
    await tap(tester, find.text('Home'));
    await settle(tester);
    expect(page(), before);
  });

  testWidgets('greeting opens Profile; name and settings live there', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester);

    // Hello User opens Profile.
    await tap(tester, find.textContaining('Hello'));
    await settle(tester);
    expect(find.text('Saved lines'), findsOneWidget);

    // The Profile row shows the name; tapping it asks for a new one.
    await tap(tester, find.text('User'));
    await tester.enterText(find.byType(TextField), 'Aarav');
    await tester.pump();
    await tap(tester, find.text('Save'));
    expect(store.prefs.name, 'Aarav');
    expect(find.text('Aarav'), findsOneWidget);

    // Settings opens on its own page with the current settings.
    await tap(tester, find.text('Settings'));
    expect(find.text('Save for'), findsOneWidget);
    expect(find.text('Diagrams'), findsOneWidget);
    await tap(tester, find.text('Dark'));
    expect(store.pal, Palette.woodDark);
    await tap(tester, find.text('Peacock'));
    expect(store.prefs.colours, Colours.peacock);
    // Only Wood has a night version.
    expect(find.text('Appearance'), findsNothing);

    await tap(tester, find.byIcon(Ph.arrowLeft));
    await tap(tester, find.byIcon(Ph.arrowLeft));
    expect(find.textContaining('Hello Aarav'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the shelf stops at 30 books', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = await AppStore.load();
    store.books.removeWhere((b) => b.sample);
    while (store.books.length < AppStore.maxBooks - 1) {
      store.addBook('Book ${store.books.length}', 'PDF, waiting to be processed');
    }
    // Only as many samples come back as there is room for.
    store.addSamples();
    expect(store.books, hasLength(AppStore.maxBooks));

    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester, 3000);
    await tap(tester, find.text('Library'));
    await tap(tester, find.byIcon(Ph.plus));
    expect(find.text('Upload a PDF or EPUB'), findsNothing);
    expect(find.textContaining('The shelf holds 30 books'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.scrollUntilVisible(
      find.text('Hold a book to remove it.'),
      500,
      scrollable: find
          .descendant(of: find.byKey(const PageStorageKey('library')), matching: find.byType(Scrollable))
          .first,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the speed knob stops on the listed speeds', (tester) async {
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester);
    await tap(tester, find.byIcon(Ph.play));
    await tap(tester, find.byIcon(Ph.sliders));
    await tester.ensureVisible(find.byType(Slider));
    await tester.pump();
    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await settle(tester);
    expect(store.prefs.speed, 2);
    await tester.drag(find.byType(Slider), const Offset(-900, 0));
    await settle(tester);
    expect(store.prefs.speed, .5);
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 9000);
  });

  testWidgets('reading moves on by itself, but not while paused', (tester) async {
    final store = await AppStore.load();
    await tester.pumpWidget(BhashyaApp(store: store));
    await settle(tester);
    await tap(tester, find.byIcon(Ph.play));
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
    await tap(tester, find.byIcon(Ph.play));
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
      await tap(tester, find.byIcon(Ph.play));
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
      expect(store.prefs.colours, Colours.saffron);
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
      await tap(tester, find.text('Quiz me'));
      expect(find.text('Question 1 of 4'), findsOneWidget);
      await tap(tester, button('Done answering'));
      expect(find.text('Almost there'), findsOneWidget);
      await tap(tester, find.text('Next question'));
      await tap(tester, button('Done answering'));
      await tap(tester, find.text('Finish'));
      await tap(tester, find.text('Questions'));

      // Library, adding a link, and the empty state.
      await tap(tester, find.text('Library'));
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
