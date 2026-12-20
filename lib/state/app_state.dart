import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/study_repository.dart';
import '../services/auth_service.dart';
import '../services/cloud_backup_service.dart';
import '../services/notifications_service.dart';

class AppState extends ChangeNotifier {
  AppState(
    this.repository,
    this.preferences, {
    this.authService,
    this.backupService,
    this.firebaseInitializationError,
  }) {
    currentUser = authService?.currentUser;
    if (currentUser != null) unawaited(_loadCloudMetadata(currentUser!.uid));
    _authSubscription = authService?.authStateChanges.listen((user) {
      if (_disposed) return;
      currentUser = user;
      lastBackupAt = null;
      backups = [];
      cloudMessage = user == null ? 'Sign in to back up your study data.' : '';
      notifyListeners();
      if (user != null) unawaited(_loadCloudMetadata(user.uid));
    });
  }

  final StudyRepository repository;
  final SharedPreferences preferences;
  final AuthService? authService;
  final CloudBackupService? backupService;
  final String? firebaseInitializationError;
  StreamSubscription<User?>? _authSubscription;
  bool _disposed = false;

  List<Map<String, dynamic>> courses = [];
  List<Map<String, dynamic>> subjects = [];
  List<Map<String, dynamic>> notes = [];
  List<Map<String, dynamic>> materials = [];
  List<Map<String, dynamic>> events = [];
  ThemeMode themeMode = ThemeMode.light;
  bool notifyToday = false;
  bool notifyTomorrow = false;
  String apiUrl = '';
  String syncMessage = 'Offline mode';
  bool isLoading = true;
  bool isSyncing = false;
  String? loadError;
  User? currentUser;
  DateTime? lastBackupAt;
  List<CloudBackupInfo> backups = [];
  bool isBackingUp = false;
  bool isRestoring = false;
  double cloudProgress = 0;
  String cloudMessage = 'Sign in to back up your study data.';

  Future<void> load() async {
    try {
      themeMode = preferences.getBool('darkMode') == true
          ? ThemeMode.dark
          : ThemeMode.light;
      notifyToday = preferences.getBool('notifyToday') ?? false;
      notifyTomorrow = preferences.getBool('notifyTomorrow') ?? false;
      apiUrl = preferences.getString('apiUrl') ?? '';
      await refreshRecords();
    } catch (error) {
      if (!_disposed) {
        loadError = 'Unable to load saved study data: $error';
      }
    } finally {
      if (!_disposed) {
        isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refreshRecords() async {
    final loadedCourses = await repository.readAll('courses');
    final loadedSubjects = await repository.readAll('subjects');
    final loadedNotes = await repository.readAll('notes');
    final loadedMaterials = await repository.readAll('materials');
    final loadedEvents = await repository.readAll('events');
    if (_disposed) return;
    courses = loadedCourses;
    subjects = loadedSubjects;
    notes = loadedNotes;
    materials = loadedMaterials;
    events = loadedEvents;
    notifyListeners();
  }

  Future<Map<String, dynamic>> saveRecord(
    String kind,
    Map<String, dynamic> data, {
    required bool isNew,
  }) async {
    final saved = await repository.save(kind, data, isNew: isNew);
    if (_disposed) return saved;
    await refreshRecords();
    if (_disposed) return saved;
    final pending = await repository.pendingChanges();
    if (_disposed) return saved;
    syncMessage = pending == 0
        ? 'All changes synced'
        : '$pending changes saved offline';
    notifyListeners();
    return saved;
  }

  Future<void> deleteRecord(String kind, String id) async {
    await repository.delete(kind, id);
    if (_disposed) return;
    await refreshRecords();
    if (_disposed) return;
    final pending = await repository.pendingChanges();
    if (_disposed) return;
    syncMessage = '$pending changes saved offline';
    notifyListeners();
  }

  Future<void> setAssignmentCompleted(String id, bool completed) async {
    Map<String, dynamic>? assignment;
    for (final event in events) {
      if (event['id']?.toString() == id) {
        assignment = event;
        break;
      }
    }
    if (assignment == null) {
      throw StateError('Assignment $id is no longer available.');
    }
    if (assignment['type'] != 'Assignment') {
      throw ArgumentError.value(id, 'id', 'The event is not an assignment.');
    }
    await saveRecord('events', {
      ...assignment,
      'completed': completed,
    }, isNew: false);
  }

  Future<void> setDarkMode(bool value) async {
    themeMode = value ? ThemeMode.dark : ThemeMode.light;
    await preferences.setBool('darkMode', value);
    _notifyIfAlive();
  }

  Future<void> setNotification(String key, bool value) async {
    await NotificationsService.instance.setReminder(
      id: key == 'notifyToday' ? 100 : 101,
      enabled: value,
      title: key == 'notifyToday' ? 'Lecture today' : 'Lecture tomorrow',
      body: key == 'notifyToday'
          ? 'Open StudyGrid to check today’s lecture schedule.'
          : 'Open StudyGrid to check tomorrow’s lecture schedule.',
    );
    if (key == 'notifyToday') notifyToday = value;
    if (key == 'notifyTomorrow') notifyTomorrow = value;
    await preferences.setBool(key, value);
    _notifyIfAlive();
  }

  Future<void> setApiUrl(String value) async {
    apiUrl = value.trim();
    await preferences.setString('apiUrl', apiUrl);
    _notifyIfAlive();
  }

  Future<void> synchronize() async {
    if (isSyncing) return;
    if (apiUrl.trim().isEmpty) {
      syncMessage = 'Add your API URL to connect a backend.';
      _notifyIfAlive();
      return;
    }
    isSyncing = true;
    syncMessage = 'Synchronizing...';
    _notifyIfAlive();
    try {
      await repository.synchronize(apiUrl);
      if (_disposed) return;
      await refreshRecords();
      if (_disposed) return;
      syncMessage = 'Synced successfully';
    } catch (error) {
      if (!_disposed) {
        syncMessage = 'Sync failed: $error';
      }
    } finally {
      if (!_disposed) {
        isSyncing = false;
        notifyListeners();
      }
    }
  }

  Future<void> signIn(String email, String password) async {
    final service = authService;
    if (service == null) {
      throw StateError(
        firebaseInitializationError ?? 'Firebase is not available.',
      );
    }
    await service.signIn(email, password);
  }

  Future<void> signUp(String email, String password) async {
    final service = authService;
    if (service == null) {
      throw StateError(
        firebaseInitializationError ?? 'Firebase is not available.',
      );
    }
    await service.signUp(email, password);
  }

  Future<void> signOut() async {
    final service = authService;
    if (service == null) {
      throw StateError(
        firebaseInitializationError ?? 'Firebase is not available.',
      );
    }
    await service.signOut();
  }

  Future<void> refreshBackups() async {
    final user = currentUser;
    final service = backupService;
    if (user == null || service == null) {
      backups = [];
      _notifyIfAlive();
      return;
    }
    try {
      backups = await service.listBackups(user.uid);
      if (!_disposed) {
        cloudMessage = backups.isEmpty
            ? 'No cloud backups yet.'
            : '${backups.length} cloud backup${backups.length == 1 ? '' : 's'} available.';
        notifyListeners();
      }
    } catch (error) {
      if (!_disposed) {
        cloudMessage = 'Could not load cloud backups: $error';
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> backupNow() async {
    final user = currentUser;
    final service = backupService;
    if (user == null || service == null) {
      throw StateError('Sign in before creating a cloud backup.');
    }
    isBackingUp = true;
    cloudProgress = 0;
    cloudMessage = 'Preparing backup…';
    _notifyIfAlive();
    try {
      final snapshot = await repository.exportSnapshot();
      final completedAt = await service.createBackup(
        uid: user.uid,
        snapshot: snapshot,
        onProgress: (progress, message) {
          if (_disposed) return;
          cloudProgress = progress;
          cloudMessage = message;
          notifyListeners();
        },
      );
      if (_disposed) return;
      lastBackupAt = completedAt;
      cloudProgress = 1;
      cloudMessage = 'Backup complete.';
      try {
        backups = await service.listBackups(user.uid);
      } catch (error) {
        cloudMessage = 'Backup complete, but the backup list could not refresh: $error';
      }
    } catch (error) {
      if (!_disposed) cloudMessage = 'Backup failed: $error';
      rethrow;
    } finally {
      if (!_disposed) {
        isBackingUp = false;
        notifyListeners();
      }
    }
  }

  Future<void> restoreBackup(String backupId) async {
    final user = currentUser;
    final service = backupService;
    if (user == null || service == null) {
      throw StateError('Sign in before restoring a cloud backup.');
    }
    isRestoring = true;
    cloudProgress = 0;
    cloudMessage = 'Preparing restore…';
    _notifyIfAlive();
    try {
      final snapshot = await service.restoreBackup(
        uid: user.uid,
        backupId: backupId,
        onProgress: (progress, message) {
          if (_disposed) return;
          cloudProgress = progress;
          cloudMessage = message;
          notifyListeners();
        },
      );
      if (_disposed) return;
      await repository.replaceWithSnapshot(snapshot);
      if (_disposed) return;
      await refreshRecords();
      if (_disposed) return;
      cloudProgress = 1;
      cloudMessage = 'Restore complete. Local study data has been replaced.';
    } catch (error) {
      if (!_disposed) cloudMessage = 'Restore failed: $error';
      rethrow;
    } finally {
      if (!_disposed) {
        isRestoring = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadCloudMetadata(String uid) async {
    final service = backupService;
    if (service == null) return;
    try {
      final timestamp = await service.getLastBackupAt(uid);
      if (_disposed || currentUser?.uid != uid) return;
      lastBackupAt = timestamp;
      await refreshBackups();
    } catch (error) {
      if (!_disposed && currentUser?.uid == uid) {
        cloudMessage = 'Could not load account backup details: $error';
        notifyListeners();
      }
    }
  }

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_authSubscription?.cancel());
    super.dispose();
  }
}
