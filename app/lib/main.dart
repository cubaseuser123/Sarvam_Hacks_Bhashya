import 'package:material_ui/material_ui.dart';

import 'data/api.dart';
import 'data/models.dart';
import 'data/store.dart';
import 'home/home_screen.dart';
import 'home/tour.dart';
import 'library/library_screen.dart';
import 'memory/memory_screen.dart';
import 'reader/chapters_screen.dart';
import 'reader/reader_screen.dart';
import 'splash.dart';
import 'theme.dart';
import 'voice/demo_voice.dart';
import 'voice/live_voice.dart';
import 'voice/voice.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(BhashyaApp(store: await AppStore.load()));
}

class BhashyaApp extends StatelessWidget {
  const BhashyaApp({super.key, required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => MaterialApp(
        title: 'Bhashya',
        debugShowCheckedModeBanner: false,
        // ponytail: large system fonts are capped; lift once every screen is checked above this.
        builder: (context, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!),
        theme: appTheme(store.pal),
        home: Splash(
          prefs: store.prefs,
          pal: store.pal,
          child: Home(store: store),
        ),
      ),
    );
  }
}

/// The three tabs: Home, Library and Memory.
class Home extends StatefulWidget {
  const Home({super.key, required this.store});
  final AppStore store;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;
  MemoryKind _kind = MemoryKind.saved;
  final _pages = PageController();
  var _introDone = false;
  var _unfolded = false;
  var _opening = false;
  final _tabKeys = [GlobalKey(), GlobalKey(), GlobalKey()];
  final _streakKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  Future<void> _sync() async {
    try {
      await widget.store.sync();
    } on Object {
      if (mounted) say(context, 'Cannot reach the server. Check the address in Profile');
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// A tab press slides the same way a swipe does.
  void _slideTo(int tab) =>
      _pages.animateToPage(tab, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);

  /// The streak comes second, while Home is still the page behind.
  List<TourStop> get _tour => [
    (
      target: _tabKeys[0],
      tab: 0,
      title: 'Home',
      line: "Hi, I'm Bhashya! Your book waits here, right where you left it.",
    ),
    (target: _streakKey, tab: 0, title: 'Your streak', line: 'Read five minutes a day to keep it going.'),
    (target: _tabKeys[1], tab: 1, title: 'Library', line: 'All your books. Add a PDF, EPUB or web link.'),
    (target: _tabKeys[2], tab: 2, title: 'Memory', line: 'What you save, ask and miss. Quiz yourself here.'),
  ];

  void _endTour() {
    widget.store.updatePrefs((p) => p.toured = true);
    _slideTo(0);
  }

  Future<void> _openBook(Book book) async {
    final store = widget.store;
    // It may have finished, or failed, since the library was last fetched.
    if (book.remote && !book.readable && !book.failed) {
      await _sync();
      if (!mounted) return;
      book = store.books.where((b) => b.id == book.id).firstOrNull ?? book;
    }
    if (!book.readable) {
      say(
        context,
        book.failed
            ? '${book.detail}. Hold the book to remove it'
            : book.remote
            ? 'The server is still preparing this book'
            : 'Added. Reading it needs the server',
      );
      return;
    }
    if (_opening) return;
    _opening = true;
    ChapterText? text;
    final server = store.api;
    try {
      if (book.remote) {
        if (server == null) return;
        text = await server.chapter(book.id, book.chapter);
      }
    } on Refused catch (error) {
      if (mounted) say(context, error.reason);
      return;
    } on Object {
      if (mounted) say(context, 'Could not open the book. Is the server running?');
      return;
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    store.openBook(book);
    // A server book shows what is in it first; a sample has nothing to choose from.
    if (text == null) return _read(book, null);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChaptersScreen(store: store, book: book, text: text!, play: _read),
      ),
    );
    // Picks up the server's record of how far the book got.
    if (mounted) await _sync();
  }

  /// Opens the reader, and returns when it is closed.
  Future<void> _read(Book book, ChapterText? text) async {
    final store = widget.store;
    // Made here, once: the route builder can run again. The only place an adapter is chosen.
    final VoiceSession voice = text == null ? DemoVoice() : LiveVoice(store.api!, book.id, store.prefs);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          store: store,
          book: book,
          text: text,
          voice: voice,
          openMissed: () {
            Navigator.popUntil(context, (route) => route.isFirst);
            setState(() => _kind = MemoryKind.missed);
            _pages.jumpToPage(2);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => PopScope(
        canPop: _tab == 0 && store.prefs.toured,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          store.prefs.toured ? _slideTo(0) : _endTour();
        },
        child: Stack(
          children: [
            Scaffold(
              backgroundColor: _tab == 1 && store.current == null && !store.pal.dark
                  ? store.pal.a
                  : store.pal.paper,
              body: PageView(
                controller: _pages,
                onPageChanged: (tab) => setState(() => _tab = tab),
                children: [
                  HomeScreen(
                    store: store,
                    openBook: _openBook,
                    onLibrary: () => _slideTo(1),
                    intro: !_introDone,
                    onIntroDone: () => _introDone = true,
                    streakKey: _streakKey,
                    unfold: !_unfolded,
                    onUnfolded: () => _unfolded = true,
                  ),
                  LibraryScreen(store: store, openBook: _openBook),
                  MemoryScreen(
                    store: store,
                    kind: _kind,
                    onKind: (kind) => setState(() => _kind = kind),
                    active: _tab == 2,
                  ),
                ],
              ),
              bottomNavigationBar: SafeArea(
                child: HomeTabs(pal: store.pal, index: _tab, onTab: _slideTo, keys: _tabKeys),
              ),
            ),
            if (!store.prefs.toured) Tour(store: store, stops: _tour, onTab: _slideTo, onDone: _endTour),
          ],
        ),
      ),
    );
  }
}
