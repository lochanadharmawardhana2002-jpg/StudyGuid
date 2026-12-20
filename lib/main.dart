import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/study_repository.dart';
import 'firebase_options.dart';
import 'services/auth_service.dart';
import 'services/cloud_backup_service.dart';
import 'state/app_state.dart';
import 'ui/study_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const StudyGridStartup());
}

class StudyGridStartup extends StatefulWidget {
  const StudyGridStartup({super.key});

  @override
  State<StudyGridStartup> createState() => _StudyGridStartupState();
}

class _StudyGridStartupState extends State<StudyGridStartup> {
  late Future<Widget> _startup = _initialize();

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
    future: _startup,
    builder: (context, snapshot) {
      if (snapshot.hasData) return snapshot.requireData;
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: snapshot.hasError
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Could not open your study data.'),
                      FilledButton(
                        onPressed: () =>
                            setState(() => _startup = _initialize()),
                        child: const Text('Retry'),
                      ),
                    ],
                  )
                : const CircularProgressIndicator(),
          ),
        ),
      );
    },
  );
}

Future<Widget> _initialize() async {
  await WidgetsBinding.instance.endOfFrame;
  final repository = StudyRepository();
  final (preferences, _, cloud) = await (
    SharedPreferences.getInstance(),
    repository.initialize(),
    _initializeCloud(),
  ).wait;

  return ChangeNotifierProvider(
    create: (_) => AppState(
      repository,
      preferences,
      authService: cloud.auth,
      backupService: cloud.backup,
      firebaseInitializationError: cloud.error,
    )..load(),
    child: const StudyGridApp(),
  );
}

Future<({AuthService? auth, CloudBackupService? backup, String? error})>
_initializeCloud() async {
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

  return (
    auth: authService,
    backup: backupService,
    error: firebaseInitializationError,
  );
}
