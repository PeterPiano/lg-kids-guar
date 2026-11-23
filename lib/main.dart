import 'package:flutter/material.dart';
import 'screens/home_screen.dart';
import 'services/background_guard_service.dart';
import 'services/kids_guard_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeGuardBackgroundService();
  runApp(const LgKidsGuardApp());
}

class LgKidsGuardApp extends StatefulWidget {
  const LgKidsGuardApp({super.key});

  @override
  State<LgKidsGuardApp> createState() => _LgKidsGuardAppState();
}

class _LgKidsGuardAppState extends State<LgKidsGuardApp> {
  final KidsGuardController _controller = KidsGuardController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LG Kids Guard',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFA50034),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      home: HomeScreen(controller: _controller),
    );
  }
}
