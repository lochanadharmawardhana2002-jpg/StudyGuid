import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/study_repository.dart';
import 'firebase_options.dart';
import 'services/auth_service.dart';
import 'services/cloud_backup_service.dart';
import 'services/notifications_service.dart';
import 'state/app_state.dart';
import 'ui/study_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  final repository = StudyRepository();
  await repository.initialize();
  await NotificationsService.instance.initialize();

  AuthService? authService;
  CloudBackupService? backupService;
  String? firebaseInitializationError;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    authService = AuthService();
    backupService = CloudBackupService();
  } catch (error, stackTrace) {
    firebaseInitializationError = error.toString();
    debugPrint('Firebase initialization failed: $error\n$stackTrace');
  }

  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(
        repository,
        preferences,
        authService: authService,
        backupService: backupService,
        firebaseInitializationError: firebaseInitializationError,
      )..load(),
      child: const StudyGridApp(),
    ),
  );
}
