import 'dart:async';

import 'package:flutter/material.dart';

import 'core/i18n.dart';
import 'core/player.dart';
import 'core/store.dart';
import 'core/theme.dart';
import 'ui/home.dart';

late final Store store;
late final PlayerController player;

/// Startup must never brick on the splash screen: runApp first, then
/// load the store and initialise audio in the background. Any init
/// failure surfaces as an honest in-app error (see PlayerController
/// .initError) instead of a hung launch screen. (v0.2.0 Android bug:
/// AudioService.init threw before runApp, app never opened.)
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  store = Store();
  player = PlayerController(store);
  runApp(const EarstashApp());
  unawaited(_bootstrap());
}

Future<void> _bootstrap() async {
  try {
    await store.load().timeout(const Duration(seconds: 10));
    L.lang = store.language;
  } catch (_) {
    // Store.load already falls back to a clean state on corrupt data;
    // a timeout/IO error here must not block the UI either.
  }
  await player.init();
}

class EarstashApp extends StatelessWidget {
  const EarstashApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        L.lang = store.language;
        return MaterialApp(
          title: 'Earstash',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: switch (store.themeMode) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          home: const HomeShell(),
        );
      },
    );
  }
}
