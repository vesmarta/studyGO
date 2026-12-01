import 'package:app1/screens/LoginPage.dart';
import 'package:app1/screens/email_verification.dart';
import 'package:app1/screens/home_screen.dart';
import 'package:app1/screens/Register.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'providers/home_providers.dart';
import 'theme/app_theme.dart';
import 'services/local_cache_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  await Hive.initFlutter();
  await LocalCacheService.init();
  runApp(const ProviderScope(child: MyApp()));
}

// ─────────────────────────────────────────────────────────────────────────────
// Root App
// ─────────────────────────────────────────────────────────────────────────────

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      debugShowCheckedModeBanner: false,

      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,

      home: const SplashScreen(),
      routes: {
        '/login': (context) => const MainScreen(),
        '/home': (context) => const HomeScreen(),
        '/register': (context) => const SignUpScreen(),
        '/verify-email': (context) => const EmailVerificationScreen(),
      },
    );
  }
}
