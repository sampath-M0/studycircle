import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/i18n/language_controller.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/theme_controller.dart';
import 'features/authentication/login_screen.dart';
import 'features/home/home_screen.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ThemeController.load();
  await LanguageController.load();
  await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
  runApp(const StudyCircleApp());
}

class StudyCircleApp extends StatefulWidget {
  const StudyCircleApp({super.key});

  @override
  State<StudyCircleApp> createState() => _StudyCircleAppState();
}

class _StudyCircleAppState extends State<StudyCircleApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ThemeController.mode.addListener(_changed);
    LanguageController.code.addListener(_repaintAll);
    _apply();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ThemeController.mode.removeListener(_changed);
    LanguageController.code.removeListener(_repaintAll);
    super.dispose();
  }

  // The phone switched between light and dark.
  @override
  void didChangePlatformBrightness() => _changed();

  /// Sets the palette; returns true when it actually changed.
  bool _apply() {
    final system = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final dark = ThemeController.isDark(system);
    final changed = AppColors.dark != dark;
    AppColors.dark = dark;
    return changed;
  }

  void _changed() {
    if (_apply()) _repaintAll();
  }

  /// Screens read the palette and the language directly, so after either
  /// changes, ask every one of them to redraw.
  void _repaintAll() {
    setState(() {});
    void mark(Element element) {
      element.markNeedsBuild();
      element.visitChildren(mark);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.dark;
    SystemChrome.setSystemUIOverlayStyle(
      (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(statusBarColor: Colors.transparent),
    );
    final base = dark ? const ColorScheme.dark() : const ColorScheme.light();
    final scheme = base.copyWith(
      primary: AppColors.accent,
      onPrimary: AppColors.onAccent,
      primaryContainer: AppColors.accentTint,
      onPrimaryContainer: AppColors.ink,
      secondary: AppColors.green,
      onSecondary: AppColors.cream,
      secondaryContainer: AppColors.accentTint,
      onSecondaryContainer: AppColors.ink,
      surface: AppColors.card,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.muted,
      surfaceContainerLowest: AppColors.background,
      surfaceContainerLow: AppColors.card,
      surfaceContainer: AppColors.card,
      surfaceContainerHigh: AppColors.card,
      surfaceContainerHighest: AppColors.accentTint,
      outline: AppColors.taupe,
      outlineVariant: AppColors.taupe,
      error: AppColors.error,
    );
    OutlineInputBorder field(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );
    return MaterialApp(
      title: 'StudyCircle',
      debugShowCheckedModeBanner: false,
      locale: Locale(LanguageController.code.value),
      supportedLocales: const [Locale('en'), Locale('hi'), Locale('te')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: AppColors.background,
        appBarTheme: AppBarTheme(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.ink,
          surfaceTintColor: Colors.transparent,
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: field(AppColors.taupe),
          enabledBorder: field(AppColors.taupe),
          focusedBorder: field(AppColors.accent, 2),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
          ),
        ),
        progressIndicatorTheme:
            ProgressIndicatorThemeData(color: AppColors.accent),
      ),
      home: const AuthGate(),
    );
  }
}

/// Shows the login screen when signed out and Home when signed in.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Supabase.instance.client.auth;
    return StreamBuilder<AuthState>(
      stream: auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session = snapshot.data?.session ?? auth.currentSession;
        return session == null ? const LoginScreen() : const HomeScreen();
      },
    );
  }
}
