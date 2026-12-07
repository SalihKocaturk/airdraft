import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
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
      home: HomeScreen(controller: _controller),
    );
  }
}
