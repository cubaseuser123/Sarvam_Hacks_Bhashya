import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets.dart';

/// Sends something to the server and shows it in the library once it is listed.
Future<void> _toServer(BuildContext context, AppStore store, Future<void> Function() send) async {
  say(context, 'Sending to the server');
  try {
    await send();
    // Preparing takes a moment.
    await Future<void>.delayed(const Duration(seconds: 2));
    await store.sync();
  } on Refused catch (error) {
    if (context.mounted) say(context, error.reason);
  } on Object catch (error) {
    debugPrint('Adding to the server failed: $error');
    if (context.mounted) say(context, 'Cannot reach the server. Check your connection');
  }
}

/// Returns the link as a book title, or null if it is not a web link.
String? linkTitle(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) return null;
  String? last;
  try {
    last = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
  } on FormatException {
    // Escapes that are not UTF-8: the host is enough for a title.
  }
  return last == null ? uri.host : '${uri.host}: $last';
}

Future<void> showAddSheet(BuildContext context, AppStore store, ValueChanged<Book> openBook) {
  if (store.books.length >= AppStore.maxBooks) {
    say(context, 'The shelf holds ${AppStore.maxBooks} books. Hold one to remove it.');
    return Future.value();
  }
  final pal = store.pal;
  return showAppSheet(context, store, 'Add a book', (sheet) {
    Widget line(IconData icon, String text, VoidCallback onTap) => Btn(
      height: 60,
      radius: 24,
      align: Alignment.centerLeft,
      color: pal.soft,
      fg: pal.ink,
      onTap: onTap,
      child: Row(
        spacing: 14,
        children: [
          Icon(icon, size: 26),
          Expanded(child: Text(text, style: txt(16, weight: 600))),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        line(Ph.fileUp, 'Upload a PDF or EPUB', () async {
          Navigator.pop(sheet);
          try {
            // Copies the pick to the cache in chunks, so a large book does not run out of memory.
            final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'epub']);
            if (file == null) return;
            final kind = file.name.toLowerCase().endsWith('.epub') ? 'EPUB' : 'PDF';
            final server = store.api;
            if (server == null) {
              // Only the name is kept without a server to read the file.
              store.addBook(file.name, '$kind, waiting to be processed');
            } else if (context.mounted) {
              await _toServer(context, store, () => server.upload(file.path!, file.name));
            }
            await FilePicker.clearTemporaryFiles();
          } catch (error) {
            debugPrint('File picker failed: $error');
            if (context.mounted) say(context, 'Could not open that file');
          }
        }),
        line(Ph.link, 'Paste a web link', () async {
          Navigator.pop(sheet);
          final link = await showDialog<String>(
            context: context,
            barrierColor: pal.deep.withValues(alpha: .7),
            builder: (_) => _LinkDialog(pal),
          );
          if (link == null) return;
          final server = store.api;
          if (server == null) {
            store.addBook(linkTitle(link)!, 'Web link, waiting to be processed');
          } else if (context.mounted) {
            await _toServer(context, store, () => server.addLink(link));
          }
        }),
        if (store.api == null)
          line(Ph.books, 'Try a sample book', () {
            Navigator.pop(sheet);
            openBook(store.addSamples());
          }),
        Text('Sharing a PDF or link from other apps comes later.', style: txt(13)),
      ],
    );
  });
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog(this.pal);
  final Palette pal;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _text = TextEditingController();
  String? _error;

  void _submit() {
    if (linkTitle(_text.text) == null) {
      setState(() => _error = 'Enter a link starting with http:// or https://');
    } else {
      Navigator.pop(context, _text.text.trim());
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    OutlineInputBorder edge(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(20),
      borderSide: BorderSide(color: color, width: 2),
    );
    return AppDialog(
      pal: pal,
      title: 'Paste a web link',
      body: TextField(
        controller: _text,
        autofocus: true,
        keyboardType: TextInputType.url,
        style: txt(16, color: pal.ink),
        decoration: InputDecoration(
          hintText: 'https://',
          errorText: _error,
          errorMaxLines: 2,
          filled: true,
          fillColor: pal.soft,
          enabledBorder: edge(pal.soft),
          focusedBorder: edge(pal.edge),
          errorBorder: edge(Theme.of(context).colorScheme.error),
          focusedErrorBorder: edge(Theme.of(context).colorScheme.error),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        Btn.pill('Cancel', color: pal.soft, fg: pal.ink, onTap: () => Navigator.pop(context)),
        Btn.pill('Add', color: pal.a, fg: pal.on(pal.a), onTap: _submit),
      ],
    );
  }
}
