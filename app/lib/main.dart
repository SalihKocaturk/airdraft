import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'services/airdraft_bridge.dart';
import 'theme/airdraft_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );
  runApp(const AirdraftApp());
}

class AirdraftApp extends StatefulWidget {
  const AirdraftApp({super.key});

  @override
  State<AirdraftApp> createState() => _AirdraftAppState();
}

class _AirdraftAppState extends State<AirdraftApp> {
  final AirdraftBridgeController _controller = AirdraftBridgeController();
  bool _forceOnboarding = false;

  @override
  void initState() {
    super.initState();
    _controller.init();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Airdraft',
      debugShowCheckedModeBanner: false,
      theme: AirdraftTheme.build(Brightness.light),
      darkTheme: AirdraftTheme.build(Brightness.dark),
      themeMode: ThemeMode.system,
      home: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final showOnboarding =
              _forceOnboarding || (_controller.initialized && !_controller.onboardingDone);
          if (showOnboarding) {
            return OnboardingScreen(
              controller: _controller,
              onFinished: () => setState(() => _forceOnboarding = false),
            );
          }
          return HomeScreen(
            controller: _controller,
            onOpenSetupGuide: () => setState(() => _forceOnboarding = true),
          );
        },
      ),
    );
  }
}
