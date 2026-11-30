import 'dart:async';

import 'package:flutter/material.dart';

import 'core/auth/auth_session.dart';
import 'core/beast/beast_tracker.dart';
import 'core/beast/eternal/device_capture.dart';
import 'core/beast/eternal/eternal.dart';
import 'core/beast/beast_user_session.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_controller.dart';
import 'screens/auth/account_switch_screen.dart';
import 'screens/beast/beast_consent_gate.dart';
import 'screens/home_screen.dart';
import 'widgets/beast_interaction_listener.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Loads only saved policy before the UI. Tracking storage/learning starts
  // inside boot only when a prior explicit consent permits it.
  await EternalBeast.instance.boot(
    userId: AuthSession.instance.isAuthenticated
      ? AuthSession.instance.currentUser.id
      : null,
  );

  await ThemeController.instance.load();
  await BeastUserSession.instance.attach();

  // Phase 2: minimal device capture (OS / screen / locale / tz / network
  // only, in-memory, consent-gated inside the helper). Fire-and-forget so
  // it can never delay launch.
  unawaited(captureDeviceIfConsented());

  runApp(const WheelApp());
}

class WheelApp extends StatefulWidget {
  const WheelApp({super.key});

  @override
  State<WheelApp> createState() => _WheelAppState();
}

class _WheelAppState extends State<WheelApp> {
  final _themeController = ThemeController.instance;

  @override
  void initState() {
    super.initState();

    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WeLibre',
      debugShowCheckedModeBanner: false,

      theme: AppTheme.light(),

      darkTheme: AppTheme.dark(),

      themeMode: _themeController.themeMode,

      navigatorObservers: [
        BeastTracker.instance.navigatorObserver,
        EternalTracker.instance.navigatorObserver,
      ],

      builder: (context, child) => BeastConsentGate(
        child: BeastInteractionListener(
          child: child ?? const SizedBox.shrink(),
        ),
      ),

      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        AuthSession.instance,
        BeastUserSession.instance,
      ]),
      builder: (context, _) {
        final session = BeastUserSession.instance;
        if (AuthSession.instance.isAuthenticated) {
          final userId = AuthSession.instance.currentUser.id;
          if (session.boundUserId == userId &&
              session.beast.userId == userId) {
            BeastTracker.instance.screenViewed('HomeScreen');
            EternalTracker.instance.screenViewed('HomeScreen');
          }
          return const HomeScreen();
        }

        if (session.boundUserId == null) {
          BeastTracker.instance.screenViewed('AccountSwitchScreen');
          EternalTracker.instance.screenViewed('AccountSwitchScreen');
        }
        return const AccountSwitchScreen();
      },
    );
  }
}
