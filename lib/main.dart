import 'package:flutter/material.dart';

import 'core/storage/vault_service.dart';
import 'features/decoy/decoy_monitor_screen.dart';
import 'features/decoy/onboarding_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DeviceMonitorApp());
}

class DeviceMonitorApp extends StatefulWidget {
  const DeviceMonitorApp({super.key});

  @override
  State<DeviceMonitorApp> createState() => _DeviceMonitorAppState();
}

class _DeviceMonitorAppState extends State<DeviceMonitorApp> {
  final VaultService _vaultService = VaultService();
  late final Future<bool> _initializedFuture;

  @override
  void initState() {
    super.initState();
    _initializedFuture = _vaultService.isInitialized();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Device Monitor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blueGrey,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blueGrey,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: FutureBuilder<bool>(
        future: _initializedFuture,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.data == true) {
            return DecoyMonitorScreen(vaultService: _vaultService);
          }
          return OnboardingScreen(vaultService: _vaultService);
        },
      ),
    );
  }
}
