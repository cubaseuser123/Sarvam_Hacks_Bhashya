# Bhashya app

Flutter Android app.

```sh
flutter pub get
flutter run
```

The screens work and data is saved on the device. Voice, answers and book parsing are stand-ins until the backend is connected.

- `lib/data/` saved data and sample content
- `lib/voice/` the interface live audio will implement, plus the current stand-in
- `lib/library/`, `lib/reader/`, `lib/memory/` screens

```sh
flutter test
flutter build apk --debug
```

`theme/` holds the clickable design history, from the first directions to the current look (`theme/5-current.html`).
