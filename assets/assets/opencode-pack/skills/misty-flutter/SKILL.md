---
name: misty-flutter
description: Use when working on a Flutter/Dart app - widgets, layout, state, platform channels, tests, goldens, builds and performance. Flutter-specific commands, checks and pitfalls so changes compile, pass analysis and look right on phones.
license: MIT
---

# Flutter and Dart

## Loop
1. Read `pubspec.yaml`, `analysis_options.yaml`, the app's theme/tokens and an existing widget like the one you need. Reuse them.
2. After each change: `dart format <files>` (only the files you touched), `flutter analyze` (fix every new warning), `flutter test <test file>`.
3. Visual changes: a widget test that pumps the screen and takes a screenshot/golden, or the project's screenshot harness. Look at the image (`misty-show`).
4. Before finishing: the full `flutter analyze` and `flutter test`; `flutter build apk --debug` only if native/plugin code changed (it is slow and heavy on a phone).

## Pitfalls that bite
- `setState` after `dispose`: guard async callbacks with `if (!mounted) return;`.
- Unbounded constraints: `ListView`/`Column` inside `Column`/`Row` need `Expanded`, `Flexible` or `shrinkWrap`; a `TextField` in a `Row` needs a width.
- Keyboard: `MediaQuery.viewInsetsOf(context).bottom`; avoid animating the whole window with the inset (flicker); `resizeToAvoidBottomInset` decides who moves.
- Gestures: competing recognisers (scroll vs drag vs tap) need `behavior`, `RawGestureDetector` or custom recognisers; test with `tester.drag/fling` plus `pumpAndSettle`.
- Performance: avoid rebuilding big subtrees (split widgets, `const`, `ValueListenableBuilder`/selectors); `BackdropFilter`, `Opacity`, `ClipPath` and shadows are expensive on low-end GPUs - use `RepaintBoundary` and cheaper fakes; decode images at display size (`cacheWidth`).
- Text: set `maxLines` + `overflow`; test with long strings and large font scales.
- Platform channels: method names and argument types must match both sides exactly; handle `MissingPluginException` in tests.
- `Image.asset`/fonts need the `pubspec.yaml` assets entry; new asset folders must be listed.
- Tests: `pump()` advances one frame, `pumpAndSettle()` waits for animations (hangs on infinite animations - use `pump(duration)`); real async I/O in tests needs `tester.runAsync`.

## Matching iOS/macOS/Windows looks
Use the platform's real metrics (Apple HIG, Fluent 2): system font sizes, 0.5 px separators, inset grouped lists, no borders on cards. Load `misty-reference-match` when a reference is given.
