import 'package:flutter/material.dart';

import 'db/app_db.dart';
import 'screens/activation_screen.dart';
import 'screens/drive_missing_screen.dart';
import 'screens/login_screen.dart';
import 'screens/shell.dart';
import 'services/print_service.dart';
import 'widgets/update_panel.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.instance.init();
  runApp(const TechniaApp());
  // Automatic update check a few seconds after start.
  Future<void>.delayed(const Duration(seconds: 6), promptUpdateIfAny);
}

class TechniaApp extends StatelessWidget {
  const TechniaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: PrintService.navKey,
      title: 'TECHNIA - Maintenance Management',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: LicenseGate(child: ValueListenableBuilder<String?>(
        valueListenable: AppDb.instance.driveIssue,
        builder: (_, issue, __) => issue != null
            ? DriveMissingScreen(path: issue)
            : ListenableBuilder(
          listenable: AppNav.instance,
          builder: (_, __) => AppNav.instance.loggedIn
              ? const Shell()
              : const LoginScreen(),
        ),
      )),
    );
  }
}