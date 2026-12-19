import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studygrid/data/study_repository.dart';
import 'package:studygrid/state/app_state.dart';
import 'package:studygrid/ui/notepad_screen.dart';
import 'package:studygrid/ui/study_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('tabs, theme changes, and dialog teardown stay mounted safely', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final state = AppState(StudyRepository(), preferences)..isLoading = false;

    await tester.pumpWidget(
      ChangeNotifierProvider.value(value: state, child: const StudyGridApp()),
    );

    for (var index = 1; index < 5; index++) {
      await tester.tap(find.byType(NavigationDestination).at(index));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Course').first);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    state.dispose();
  });

  testWidgets('notes filters follow course-subject hierarchy and search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final state = AppState(StudyRepository(), preferences)
      ..isLoading = false
      ..courses = [
        {'id': 'science', 'name': 'Science Course'},
        {'id': 'math', 'name': 'Math Course'},
      ]
      ..subjects = [
        {'id': 'biology', 'name': 'Biology', 'courseId': 'science'},
        {'id': 'physics', 'name': 'Physics', 'courseId': 'science'},
        {'id': 'algebra', 'name': 'Algebra', 'courseId': 'math'},
      ]
      ..notes = [
        {
          'id': 'bio-note',
          'title': 'Biology lecture',
          'content': 'Cell structure',
          'subjectId': 'biology',
          'updatedAt': '2026-12-15T10:00:00.000',
        },
        {
          'id': 'physics-note',
          'title': 'Physics lecture',
          'content': 'Forces and motion',
          'subjectId': 'physics',
          'courseId': 'science',
          'updatedAt': '2026-12-14T10:00:00.000',
        },
        {
          'id': 'algebra-note',
          'title': 'Algebra lecture',
          'content': 'Equations',
          'subjectId': 'algebra',
          'courseId': 'math',
          'updatedAt': '2026-12-13T10:00:00.000',
        },
        {
          'id': 'general-note',
          'title': 'General note',
          'content': 'Study plan',
          'updatedAt': '2026-12-12T10:00:00.000',
        },
      ];

    await tester.pumpWidget(
      ChangeNotifierProvider.value(value: state, child: const StudyGridApp()),
    );
    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    final filters = find.byType(DropdownButtonFormField<String?>);
    expect(filters, findsNWidgets(2));
    expect(find.text('Showing 4 of 4 notes'), findsOneWidget);

    await tester.tap(filters.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Science Course').last);
    await tester.pumpAndSettle();
    expect(find.text('Showing 2 of 4 notes'), findsOneWidget);

    await tester.tap(filters.last);
    await tester.pumpAndSettle();
    expect(find.text('Biology'), findsNWidgets(2));
    expect(find.text('Algebra'), findsNothing);
    await tester.tap(find.text('Biology').last);
    await tester.pumpAndSettle();
    expect(find.text('Showing 1 of 4 notes'), findsOneWidget);
    expect(find.text('Physics lecture'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'not a match');
    await tester.pump();
    await tester.tap(find.text('Write for Biology'));
    await tester.pumpAndSettle();
    final editorSubject = tester.widget<DropdownButtonFormField<String?>>(
      find.byType(DropdownButtonFormField<String?>),
    );
    expect(editorSubject.initialValue, 'biology');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();

    await tester.tap(filters.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Math Course').last);
    await tester.pumpAndSettle();
    expect(find.text('Showing 1 of 4 notes'), findsOneWidget);
    expect(find.text('Algebra lecture'), findsOneWidget);
    expect(find.text('All Subjects'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'cell');
    await tester.pump();
    expect(find.text('Showing 0 of 4 notes'), findsOneWidget);
    await tester.tap(find.text('Reset / All'));
    await tester.pump();
    expect(find.text('Showing 1 of 4 notes'), findsOneWidget);
    expect(find.text('Biology lecture'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('dashboard sorts open assignment deadlines and labels urgency', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final state = AppState(StudyRepository(), preferences)
      ..isLoading = false
      ..courses = [
        {'id': 'science', 'name': 'Science Course'},
      ]
      ..subjects = [
        {'id': 'biology', 'name': 'Biology', 'courseId': 'science'},
      ];
    String dayKey(DateTime date) =>
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    state.events = [
      {
        'id': 'tomorrow',
        'title': 'Tomorrow assignment',
        'type': 'Assignment',
        'date': dayKey(now.add(const Duration(days: 1))),
        'time': '14:30',
        'subjectId': 'biology',
      },
      {
        'id': 'later',
        'title': 'Later assignment',
        'type': 'Assignment',
        'date': dayKey(now.add(const Duration(days: 4))),
        'subjectId': 'biology',
      },
      {
        'id': 'overdue',
        'title': 'Overdue assignment',
        'type': 'Assignment',
        'date': dayKey(now.subtract(const Duration(days: 1))),
        'time': '23:59',
        'subjectId': 'biology',
      },
      {
        'id': 'today',
        'title': 'Today assignment',
        'type': 'Assignment',
        'date': dayKey(now),
        'time': '23:59',
        'subjectId': 'biology',
      },
      {
        'id': 'completed',
        'title': 'Completed assignment',
        'type': 'Assignment',
        'date': dayKey(now.add(const Duration(days: 1))),
        'completed': true,
        'subjectId': 'biology',
      },
    ];

    await tester.pumpWidget(
      ChangeNotifierProvider.value(value: state, child: const StudyGridApp()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Overdue'), findsOneWidget);
    expect(find.text('Due today'), findsOneWidget);
    expect(find.text('Due tomorrow'), findsOneWidget);
    expect(find.text('Completed assignment'), findsNothing);
    expect(find.text('Later assignment'), findsNothing);
    expect(find.text('Biology · Science Course'), findsNWidgets(3));
    final overdueY = tester.getTopLeft(find.text('Overdue assignment')).dy;
    final todayY = tester.getTopLeft(find.text('Today assignment')).dy;
    final tomorrowY = tester.getTopLeft(find.text('Tomorrow assignment')).dy;
    expect(overdueY, lessThan(todayY));
    expect(todayY, lessThan(tomorrowY));

    await tester.tap(find.text('View all'));
    await tester.pumpAndSettle();
    expect(find.text('Later assignment'), findsOneWidget);
    expect(find.text('Completed assignment'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  test('async preference update does not notify after disposal', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final state = AppState(StudyRepository(), preferences);
    var notifications = 0;
    state.addListener(() => notifications++);

    final update = state.setDarkMode(true);
    state.dispose();
    await update;

    expect(notifications, 0);
  });

  testWidgets('notepad adds, switches and reorders independent writing pages', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final state = AppState(StudyRepository(), preferences);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: const MaterialApp(home: NotepadScreen()),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'Lecture notes');
    await tester.pump();
    await tester.tap(find.text('Heading'));
    await tester.pump();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Add page',
      ),
    );
    await tester.pump();
    expect(find.textContaining('Page 2 of 2'), findsOneWidget);

    await tester.tap(find.text('Page 1').last);
    await tester.pump();
    await tester.tap(find.text('Pen / draw'));
    await tester.pump();

    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(find.text('125%'), findsOneWidget);

    await tester.tap(find.text('Page 2').last);
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(find.text('125%'), findsOneWidget);

    await tester.tap(find.text('Page 1').last);
    await tester.pump();
    expect(find.text('125%'), findsOneWidget);
    await tester.tap(find.byTooltip('Reset zoom'));
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.text('Pan / zoom'));
    await tester.pump();
    final canvasRect = tester.getRect(
      find.byKey(const ValueKey('study-note-canvas')),
    );
    final firstTouch = await tester.startGesture(
      canvasRect.center - const Offset(30, 0),
      pointer: 1,
    );
    final secondTouch = await tester.startGesture(
      canvasRect.center + const Offset(30, 0),
      pointer: 2,
    );
    await firstTouch.moveBy(const Offset(-20, 0));
    await secondTouch.moveBy(const Offset(20, 0));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsNothing);
    await firstTouch.up();
    await secondTouch.up();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pen / draw'));
    await tester.pump();
    String? zoomLabel() => tester
        .widget<Text>(
          find.byWidgetPredicate(
            (widget) => widget is Text && (widget.data ?? '').endsWith('%'),
          ),
        )
        .data;
    final zoomBeforeDrawing = zoomLabel();
    final drawGesture = await tester.startGesture(
      tester.getRect(find.byKey(const ValueKey('study-note-canvas'))).center,
    );
    await drawGesture.moveBy(const Offset(80, 60));
    await drawGesture.up();
    await tester.pump();
    expect(zoomLabel(), zoomBeforeDrawing);
    final undoButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Undo',
    );
    expect(tester.widget<IconButton>(undoButton).onPressed, isNotNull);

    await tester.tap(find.text('Page 2').last);
    await tester.pump();
    expect(tester.widget<IconButton>(undoButton).onPressed, isNull);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == 'Move page earlier',
      ),
    );
    await tester.pump();
    expect(find.textContaining('Page 1 of 2'), findsOneWidget);
    await tester.tap(find.text('Page 2').last);
    await tester.pump();
    expect(tester.widget<IconButton>(undoButton).onPressed, isNotNull);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Delete page',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Delete page'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Page 1 of 1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
}
