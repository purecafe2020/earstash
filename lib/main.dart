import 'package:flutter/material.dart';

import 'core/i18n.dart';
import 'core/player.dart';
import 'core/store.dart';
import 'core/theme.dart';
import 'ui/home.dart';

late final Store store;
late final PlayerController player;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  store = Store();
  await store.load();
  L.lang = store.language;
  player = PlayerController(store);
  await player.init();
  runApp(const EarstashApp());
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
