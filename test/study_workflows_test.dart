import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studygrid/services/cloud_backup_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studygrid/data/study_repository.dart';
import 'package:studygrid/state/app_state.dart';
import 'package:studygrid/ui/study_app.dart';
import 'package:studygrid/ui/screens.dart';

class _Records extends StudyRepository {
  final rows = {
    for (final k in StudyRepository.kinds) k: <Map<String, dynamic>>[],
  };
  int next = 1;

  @override
  Future<List<Map<String, dynamic>>> readAll(String kind) async => [
    ...rows[kind]!,
  ];

  @override
  Future<Map<String, dynamic>> save(
    String kind,
    Map<String, dynamic> values, {
    required bool isNew,
  }) async {
    final record = {...values, if (isNew) 'id': 'r${next++}'};
    rows[kind]!.removeWhere((r) => r['id'] == record['id']);
    rows[kind]!.add(record);
    return record;
  }

  @override
  Future<void> delete(String kind, String id) async {
    rows[kind]!.removeWhere((r) => r['id'] == id);
  }

  @override
  Future<int> pendingChanges() async => 0;
}

Future<AppState> launch(WidgetTester t) async {
  t.view.physicalSize = const Size(900, 1550);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final state = AppState(_Records(), await SharedPreferences.getInstance());
  await state.load();
  await t.pumpWidget(
    ChangeNotifierProvider.value(value: state, child: const StudyGridApp()),
  );
  await t.pumpAndSettle();
  addTearDown(state.dispose);
  return state;
}

extension on WidgetTester {
  Future<void> press(Finder finder) async {
    await ensureVisible(finder);
    await tap(finder);
    await pumpAndSettle();
  }

  Future<void> label(String s) => press(find.text(s).last);
  Future<void> tab(int i) => press(find.byType(NavigationDestination).at(i));
  Future<void> menu(int i, String action) async {
    await press(find.byType(PopupMenuButton<String>).at(i));
    await label(action);
  }

  Future<void> fill(String text, String submit) async {
    await enterText(find.byType(TextFormField).first, text);
    await label(submit);
  }
}

class _TestUser implements User {
  @override
  String get email => 'tester@example.test';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('P03 cancel restore leaves the local study records unchanged', (
    t,
  ) async {
    final state = await launch(t);
    state.currentUser = _TestUser();
    state.backups = [CloudBackupInfo(id: 'backup', createdAt: DateTime.now())];
    await state.saveRecord('courses', {'name': 'Local only'}, isNew: true);
    await t.tab(4);
    await t.label('Restore');
    expect(find.text('Restore this backup?'), findsOneWidget);
    await t.label('Cancel');
    expect(find.byType(AlertDialog), findsNothing);
    expect(state.courses.single['name'], 'Local only');
    expect(state.isRestoring, isFalse);
    expect(find.textContaining('Restore failed'), findsNothing);
  });
  testWidgets('Only visited tabs are mounted and note filters persist', (
    t,
  ) async {
    await launch(t);
    expect(find.byType(CalendarScreen, skipOffstage: false), findsNothing);
    await t.tab(2);
    await t.enterText(find.byType(TextField).first, 'biology');
    await t.tab(0);
    await t.tab(2);
    expect(find.text('biology'), findsOneWidget);
  });
  testWidgets(
    'P04 course and subject edits preserve links and block course removal',
    (t) async {
      final state = await launch(t);
      await t.tab(1);
      await t.label('Course');
      await t.fill('Science', 'Create course');
      await t.label('Subject');
      await t.fill('Bio', 'Create subject');
      final subject = state.subjects.single['id'];
      final course = state.courses.single['id'];
      await state.saveRecord('notes', {
        'title': 'Cells',
        'subjectId': subject,
        'courseId': course,
      }, isNew: true);
      await t.pumpAndSettle();
      await t.menu(0, 'Edit');
      await t.fill('Natural Science', 'Save changes');
      await t.menu(1, 'Edit');
      await t.fill('Biology', 'Save changes');
      expect(state.courses.single['name'], 'Natural Science');
      expect(state.subjects.single['name'], 'Biology');
      expect(state.subjects.single['courseId'], course);
      await t.menu(0, 'Delete');
      expect(find.textContaining('Remove or move'), findsOneWidget);
      expect(state.courses.single['id'], course);
      expect(state.notes.single['subjectId'], subject);
      expect(state.notes.single['courseId'], course);
    },
  );
  testWidgets(
    'P06 create, rename and remove a lecture, filter an exam and check Today',
    (t) async {
      final state = await launch(t);
      final course = await state.saveRecord('courses', {
        'name': 'Science',
      }, isNew: true);
      for (final name in ['Physics', 'Biology']) {
        await state.saveRecord('subjects', {
          'name': name,
          'courseId': course['id'],
        }, isNew: true);
      }
      await t.tab(3);
      await t.label('Event');
      await t.fill('Lab', 'Save event');
      expect(state.events.single['type'], 'Lecture');
      await t.menu(0, 'Edit');
      await t.fill('Lab II', 'Save changes');
      expect(find.text('Lab II'), findsOneWidget);
      await t.menu(0, 'Delete');
      await t.label('Delete');
      expect(state.events, isEmpty);
      await t.label('Event');
      await t.label('Lecture');
      await t.label('Exam');
      await t.fill('Final exam', 'Save event');
      expect(state.events.single['type'], 'Exam');
      expect(find.text('Final exam'), findsOneWidget);
      await t.label('All courses');
      await t.label('Subject · Biology');
      expect(find.text('Final exam'), findsNothing);
      await t.label('Subject · Biology');
      await t.label('Subject · Physics');
      expect(find.text('Final exam'), findsOneWidget);
      await t.tab(0);
      expect(find.text('Final exam'), findsOneWidget);
    },
  );
}
