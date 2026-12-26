import 'package:material_ui/material_ui.dart';

import 'data/models.dart';
import 'data/store.dart';
import 'library/library_screen.dart';
import 'memory/memory_screen.dart';
import 'reader/reader_screen.dart';
import 'voice/demo_voice.dart';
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
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: store.pal.a),
          fontFamily: 'Bricolage',
        ),
        home: Home(store: store),
      ),
    );
  }
}

/// The two tabs: Books and Memory.
class Home extends StatefulWidget {
  const Home({super.key, required this.store});
  final AppStore store;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;
  MemoryKind _kind = MemoryKind.saved;

  void _openBook(Book book) {
    final store = widget.store;
    if (!book.sample) {
      say(context, 'Added. Reading it needs the backend, coming next');
      return;
    }
    store.openBook(book);
    // Made here, once: the route builder can run again. The only place an adapter is chosen.
    final voice = DemoVoice();
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          store: store,
          book: book,
          voice: voice,
          openMissed: () => setState(() {
            _tab = 1;
            _kind = MemoryKind.missed;
          }),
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
        canPop: _tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _tab = 0);
        },
        child: Scaffold(
          backgroundColor: _tab == 0 && store.current == null ? store.pal.a : store.pal.paper,
          body: _tab == 0
              ? LibraryScreen(store: store, openBook: _openBook)
              : MemoryScreen(store: store, kind: _kind, onKind: (kind) => setState(() => _kind = kind)),
          bottomNavigationBar: SafeArea(
            child: HomeTabs(pal: store.pal, index: _tab, onTab: (tab) => setState(() => _tab = tab)),
          ),
        ),
      ),
    );
  }
}
