# Bhashya app

Flutter Android app.

```sh
flutter pub get
flutter run
```

Without a server the app runs on sample books with no sound. With one, books, voice and answers come from it.

## Connecting to the server

Start it from the repo root (keys go in `.env`, see `.env.example`):

```sh
python -m uvicorn backend.main:app --host 0.0.0.0 --port 8000
```

Then in the app: Profile, Server, and enter the computer's address, for example `192.168.1.5:8000`. The phone must be on the same Wi-Fi.

A build for others carries the address, which also hides the Server line in Profile: `flutter build apk --release --dart-define=SERVER=https://your-server`.

- `lib/data/` saved data, sample content and the server's REST calls
- `lib/voice/` the voice interface: live audio with the server, and the silent stand-in
- `lib/library/`, `lib/reader/`, `lib/memory/` screens

```sh
flutter analyze
flutter build apk --debug
```

`theme/` holds the clickable design history, from the first directions to the current look (`theme/5-3itemNav.html`).
