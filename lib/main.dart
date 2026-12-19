// Web MiniDisc Pro (Native) — app entry.

import 'package:material_ui/material_ui.dart';

import 'app/home_screen.dart';

class WmdApp extends StatelessWidget {
  const WmdApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Web MiniDisc Pro (Native)',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF37474F),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

void main() {
  runApp(const WmdApp());
}