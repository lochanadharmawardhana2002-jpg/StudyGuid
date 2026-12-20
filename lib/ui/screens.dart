import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:table_calendar/table_calendar.dart';

import '../data/local_file_store.dart';
import '../state/app_state.dart';
import 'cloud_backup_account_card.dart';
import 'notepad_screen.dart';

const _palette = [
  Color(0xFF5266D8),
  Color(0xFF1F9D82),
  Color(0xFFE28B43),
  Color(0xFFD45C79),
  Color(0xFF805BC7),
  Color(0xFF4387B5),
];

const _iconChoices = [
  Icons.menu_book_rounded,
  Icons.calculate_rounded,
  Icons.biotech_rounded,
  Icons.language_rounded,
  Icons.brush_rounded,
  Icons.science_rounded,
];

String _dayKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);
String _dateLabel(String? value) {
  final date = DateTime.tryParse(value ?? '');
  return date == null ? 'Date not set' : DateFormat('EEE, d MMM').format(date);
}

DateTime? _parseEventClock(String value) {
  for (final pattern in ['H:mm', 'HH:mm', 'h:mm a', 'hh:mm a']) {
    try {
      return DateFormat(pattern).parseStrict(value.trim());
    } on FormatException {
      continue;
    }
  }
  return null;
}

DateTime? _assignmentDeadline(Map<String, dynamic> event) {
  final date = DateTime.tryParse(event['date']?.toString() ?? '');
  if (date == null) return null;
  final rawTime = event['time']?.toString().trim() ?? '';
  final clock = rawTime.isEmpty ? null : _parseEventClock(rawTime);
  if (rawTime.isNotEmpty && clock == null) {
    return DateTime(date.year, date.month, date.day, 23, 59, 59);
  }
  return DateTime(
    date.year,
    date.month,
    date.day,
    clock?.hour ?? 23,
    clock?.minute ?? 59,
    clock == null ? 59 : 0,
  );
}

List<Map<String, dynamic>> _activeAssignments(AppState state) {
  final assignments = state.events
      .where(
        (event) =>
            event['type'] == 'Assignment' &&
            event['completed'] != true &&
            _assignmentDeadline(event) != null,
      )
      .toList();
  assignments.sort(
    (a, b) => _assignmentDeadline(a)!.compareTo(_assignmentDeadline(b)!),
  );
  return assignments;
}

String _assignmentUrgency(DateTime deadline, {DateTime? now}) {
  final current = now ?? DateTime.now();
  if (deadline.isBefore(current)) return 'Overdue';
  final currentDay = DateTime(current.year, current.month, current.day);
  final dueDay = DateTime(deadline.year, deadline.month, deadline.day);
  final daysRemaining = dueDay.difference(currentDay).inDays;
  if (daysRemaining == 0) return 'Due today';
  if (daysRemaining == 1) return 'Due tomorrow';
  return '$daysRemaining days left';
}

Color _recordColor(Map<String, dynamic> record) {
  final index = (record['color'] as num?)?.toInt() ?? 0;
  return _palette[index < 0
      ? 0
      : index >= _palette.length
      ? _palette.length - 1
      : index];
}

IconData _recordIcon(Map<String, dynamic> record) {
  final index = (record['icon'] as num?)?.toInt() ?? 0;
  return _iconChoices[index < 0
      ? 0
      : index >= _iconChoices.length
      ? _iconChoices.length - 1
      : index];
}

Map<String, dynamic>? _subjectFor(AppState state, Object? id) {
  for (final subject in state.subjects) {
    if (subject['id']?.toString() == id?.toString()) return subject;
  }
  return null;
}

Map<String, dynamic>? _courseFor(AppState state, Object? id) {
  for (final course in state.courses) {
    if (course['id']?.toString() == id?.toString()) return course;
  }
  return null;
}

class _PagePadding extends StatelessWidget {
  const _PagePadding({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: child,
      ),
    ),
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title, {this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12, top: 22),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      children: [
        Icon(icon, size: 32, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 10),
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (action != null) ...[const SizedBox(height: 14), action!],
      ],
    ),
  );
}

Future<bool> _confirmDelete(BuildContext context, String label) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete item?'),
        content: Text('“$label” will be removed from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ??
    false;

Future<T?> _showDialogAndWaitForTeardown<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  final navigator = Navigator.of(context);
  final route = DialogRoute<T>(
    context: context,
    builder: builder,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierColor:
        DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        Colors.black54,
    barrierDismissible: true,
    useSafeArea: true,
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  final result = await navigator.push<T>(route);
  await route.completed;
  return result;
}

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final today = DateTime.now();
    final tomorrow = today.add(const Duration(days: 1));
    List<Map<String, dynamic>> forDay(DateTime day) => state.events
        .where(
          (event) =>
              event['date'] == _dayKey(day) && event['type'] == 'Lecture',
        )
        .toList();
    final todayEvents = forDay(today);
    final tomorrowEvents = forDay(tomorrow);
    final exams =
        state.events
            .where(
              (event) =>
                  event['type'] == 'Exam' &&
                  DateTime.tryParse(event['date'] ?? '') != null &&
                  !DateTime.parse(
                    event['date'] as String,
                  ).isBefore(DateTime(today.year, today.month, today.day)),
            )
            .toList()
          ..sort(
            (a, b) => (a['date'] as String).compareTo(b['date'] as String),
          );
    final assignments = _activeAssignments(state);
    final pendingReview = state.materials
        .where((item) => item['status'] != 'Reviewed')
        .length;
    final progress = state.notes.length + state.materials.length;

    return _PagePadding(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF5266D8), Color(0xFF7888EC)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  DateFormat('EEEE, d MMMM').format(today),
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Make today count.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '${state.courses.length} active ${state.courses.length == 1 ? 'course' : 'courses'} · ${state.subjects.length} subjects',
                  style: const TextStyle(color: Colors.white),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _QuickAction(
                      label: 'New note',
                      icon: Icons.edit_note,
                      onTap: () => _openNotepad(context),
                    ),
                    _QuickAction(
                      label: 'Add date',
                      icon: Icons.add_circle_outline,
                      onTap: () =>
                          _openEventDialog(context, initialDate: today),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const _SectionHeading('Your study snapshot'),
          Row(
            children: [
              Expanded(
                child: _MetricCard(
                  icon: Icons.sticky_note_2_outlined,
                  value: '${state.notes.length}',
                  label: 'Study notes',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MetricCard(
                  icon: Icons.menu_book_outlined,
                  value: '$pendingReview',
                  label: 'To review',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MetricCard(
                  icon: Icons.check_circle_outline,
                  value: '$progress',
                  label: 'Study items',
                ),
              ),
            ],
          ),
          _SectionHeading(
            'Today’s lectures',
            trailing: Text(DateFormat('d MMM').format(today)),
          ),
          _EventList(
            events: todayEvents,
            emptyText: 'A clear day. Make it yours.',
          ),
          _SectionHeading(
            'Coming up tomorrow',
            trailing: Text(DateFormat('d MMM').format(tomorrow)),
          ),
          _EventList(
            events: tomorrowEvents,
            emptyText: 'Nothing scheduled yet.',
          ),
          const _SectionHeading('Exam countdowns'),
          if (exams.isEmpty)
            const _EmptyState(
              icon: Icons.flag_outlined,
              title: 'No exams on the calendar',
              message: 'Add an exam date to keep your countdown in view.',
            )
          else
            ...exams.take(3).map((exam) => ExamCountdownCard(event: exam)),
          _SectionHeading(
            'Upcoming assignment deadlines',
            trailing: Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => _showAllAssignments(context),
                  child: const Text('View all'),
                ),
                IconButton(
                  tooltip: 'Open Academic Calendar',
                  onPressed: () => _openAcademicCalendar(context),
                  icon: const Icon(Icons.calendar_month_outlined),
                ),
              ],
            ),
          ),
          if (assignments.isEmpty)
            _EmptyState(
              icon: Icons.assignment_outlined,
              title: 'No open assignment deadlines',
              message:
                  'Add an assignment to the calendar and its due date will appear here.',
              action: FilledButton.icon(
                onPressed: () => _openEventDialog(
                  context,
                  initialDate: today,
                  initialType: 'Assignment',
                ),
                icon: const Icon(Icons.add),
                label: const Text('Add assignment'),
              ),
            )
          else
            ...assignments
                .take(3)
                .map((event) => _AssignmentDeadlineCard(event: event)),
        ],
      ),
    );
  }

  Future<void> _showAllAssignments(BuildContext context) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Assignment deadlines'),
      content: SizedBox(
        width: 560,
        height: MediaQuery.sizeOf(context).height * .62,
        child: Consumer<AppState>(
          builder: (context, state, _) {
            final assignments = _activeAssignments(state);
            if (assignments.isEmpty) {
              return const Center(child: Text('No open deadlines.'));
            }
            return ListView.separated(
              itemCount: assignments.length,
              separatorBuilder: (context, index) => const SizedBox(height: 4),
              itemBuilder: (context, index) =>
                  _AssignmentDeadlineCard(event: assignments[index]),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _openAcademicCalendar(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Academic Calendar')),
          body: const SafeArea(child: CalendarScreen()),
        ),
      ),
    );
  }
}

class _AssignmentDeadlineCard extends StatelessWidget {
  const _AssignmentDeadlineCard({required this.event});

  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final deadline = _assignmentDeadline(event);
    if (deadline == null) return const SizedBox.shrink();
    final subject = _subjectFor(state, event['subjectId']);
    final course = subject == null
        ? null
        : _courseFor(state, subject['courseId']);
    final rawTime = event['time']?.toString().trim() ?? '';
    final parsedTime = rawTime.isEmpty ? null : _parseEventClock(rawTime);
    final dueText = DateFormat('EEE, d MMM yyyy').format(deadline);
    final timeText = rawTime.isEmpty
        ? 'All day'
        : parsedTime == null
        ? rawTime
        : DateFormat('h:mm a').format(deadline);
    final urgency = _assignmentUrgency(deadline);
    return Card(
      child: ListTile(
        leading: Icon(
          Icons.assignment_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(
          event['title']?.toString() ?? 'Assignment',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${subject?['name'] ?? 'General'}'
                '${course == null ? '' : ' · ${course['name'] ?? 'Course'}'}',
              ),
              Text('Due $dueText · $timeText'),
              const SizedBox(height: 5),
              Align(
                alignment: Alignment.centerLeft,
                child: Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(urgency),
                  backgroundColor: urgency == 'Overdue'
                      ? Theme.of(context).colorScheme.errorContainer
                      : Theme.of(context).colorScheme.secondaryContainer,
                ),
              ),
            ],
          ),
        ),
        trailing: Checkbox(
          value: event['completed'] == true,
          semanticLabel: 'Mark assignment submitted',
          onChanged: (completed) {
            if (completed == null) return;
            unawaited(_setAssignmentCompleted(context, event, completed));
          },
        ),
      ),
    );
  }
}

Future<void> _setAssignmentCompleted(
  BuildContext context,
  Map<String, dynamic> event,
  bool completed,
) async {
  try {
    await context.read<AppState>().setAssignmentCompleted(
      event['id']?.toString() ?? '',
      completed,
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update assignment: $error')),
      );
    }
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FilledButton.tonalIcon(
    style: FilledButton.styleFrom(
      backgroundColor: Colors.white.withValues(alpha: .2),
      foregroundColor: Colors.white,
    ),
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    label: Text(label),
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );
}

class _EventList extends StatelessWidget {
  const _EventList({required this.events, required this.emptyText});
  final List<Map<String, dynamic>> events;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(17),
          child: Row(
            children: [
              Icon(
                Icons.event_available,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(emptyText)),
            ],
          ),
        ),
      );
    }
    return Column(
      children: events.map((event) {
        final subject = _subjectFor(
          context.read<AppState>(),
          event['subjectId'],
        );
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: _recordColor(
                subject ?? event,
              ).withValues(alpha: .14),
              child: Icon(
                Icons.school_outlined,
                color: _recordColor(subject ?? event),
              ),
            ),
            title: Text(
              event['title'] ?? 'Lecture',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(subject?['name'] ?? event['location'] ?? 'Lecture'),
            trailing: Text(
              event['time'] ?? '',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        );
      }).toList(),
    );
  }
}

class ExamCountdownCard extends StatelessWidget {
  const ExamCountdownCard({super.key, required this.event});
  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final examDate = DateTime.tryParse(event['date'] ?? '') ?? DateTime.now();
    final now = DateTime.now();
    final days = DateTime(
      examDate.year,
      examDate.month,
      examDate.day,
    ).difference(DateTime(now.year, now.month, now.day)).inDays;
    final subject = _subjectFor(context.read<AppState>(), event['subjectId']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Text(
                '$days',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event['title'] ?? 'Exam',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${subject?['name'] ?? 'Exam'} · ${_dateLabel(event['date'])}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Text(
              days == 0
                  ? 'Today'
                  : days == 1
                  ? '1 day'
                  : '$days days',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class CoursesScreen extends StatefulWidget {
  const CoursesScreen({super.key});

  @override
  State<CoursesScreen> createState() => _CoursesScreenState();
}

class _CoursesScreenState extends State<CoursesScreen> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final visibleSubjects = state.subjects.where((subject) {
      return _filter == 'all' || subject['courseId']?.toString() == _filter;
    }).toList();
    return _PagePadding(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Build your own study space',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openCourseDialog(context),
                icon: const Icon(Icons.add, size: 19),
                label: const Text('Course'),
              ),
            ],
          ),
          const _SectionHeading('Courses'),
          if (state.courses.isEmpty)
            _EmptyState(
              icon: Icons.school_outlined,
              title: 'No courses yet',
              message: 'Add a course and start organizing your subjects.',
              action: FilledButton.icon(
                onPressed: () => _openCourseDialog(context),
                icon: const Icon(Icons.add),
                label: const Text('Add a course'),
              ),
            )
          else
            ...state.courses.map((course) => _CourseCard(course: course)),
          _SectionHeading(
            'Subjects',
            trailing: FilledButton.tonalIcon(
              onPressed: state.courses.isEmpty
                  ? null
                  : () => _openSubjectDialog(context),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Subject'),
            ),
          ),
          if (state.courses.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _FilterChip(
                    label: 'All courses',
                    selected: _filter == 'all',
                    onSelected: () => setState(() => _filter = 'all'),
                  ),
                  ...state.courses.map(
                    (course) => _FilterChip(
                      label: course['name'] ?? 'Course',
                      selected: _filter == course['id'],
                      onSelected: () =>
                          setState(() => _filter = course['id'] as String),
                    ),
                  ),
                ],
              ),
            ),
          if (visibleSubjects.isEmpty)
            const _EmptyState(
              icon: Icons.auto_stories_outlined,
              title: 'No subjects in this view',
              message: 'Add a subject and connect it to one of your courses.',
            )
          else
            ...visibleSubjects.map((subject) => _SubjectCard(subject: subject)),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8, bottom: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(),
    ),
  );
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({required this.course});
  final Map<String, dynamic> course;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final subjects = state.subjects
        .where((item) => item['courseId'] == course['id'])
        .length;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: _recordColor(course).withValues(alpha: .14),
          child: Icon(_recordIcon(course), color: _recordColor(course)),
        ),
        title: Text(
          course['name'] ?? 'Course',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${course['term'] ?? 'Study course'} · $subjects subjects',
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (action) async {
            if (action == 'edit') {
              await _openCourseDialog(context, existing: course);
            } else if (subjects > 0) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Remove or move this course’s subjects first.'),
                ),
              );
            } else if (await _confirmDelete(
              context,
              course['name'] ?? 'course',
            )) {
              if (!context.mounted) return;
              await state.deleteRecord('courses', course['id'] as String);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({required this.subject});
  final Map<String, dynamic> subject;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final course = _courseFor(state, subject['courseId']);
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: _recordColor(subject).withValues(alpha: .14),
          child: Icon(_recordIcon(subject), color: _recordColor(subject)),
        ),
        title: Text(
          subject['name'] ?? 'Subject',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(course?['name'] ?? 'Course removed'),
        trailing: PopupMenuButton<String>(
          onSelected: (action) async {
            if (action == 'edit') {
              await _openSubjectDialog(context, existing: subject);
            } else if (await _confirmDelete(
              context,
              subject['name'] ?? 'subject',
            )) {
              if (!context.mounted) return;
              await state.deleteRecord('subjects', subject['id'] as String);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit')),
            PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

Future<void> _openCourseDialog(
  BuildContext context, {
  Map<String, dynamic>? existing,
}) async {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: existing?['name'] ?? '');
  final term = TextEditingController(text: existing?['term'] ?? '');
  var color = (existing?['color'] as num?)?.toInt() ?? 0;
  var icon = (existing?['icon'] as num?)?.toInt() ?? 0;
  final result = await _showDialogAndWaitForTeardown<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(existing == null ? 'Add a course' : 'Edit course'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Course name'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a course name'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: term,
                  decoration: const InputDecoration(
                    labelText: 'Term / academic year',
                  ),
                ),
                const SizedBox(height: 16),
                _ColorPicker(
                  selected: color,
                  icon: icon,
                  onColor: (value) => setDialogState(() => color = value),
                  onIcon: (value) => setDialogState(() => icon = value),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(dialogContext, {
                if (existing != null) 'id': existing['id'],
                'name': name.text.trim(),
                'term': term.text.trim(),
                'color': color,
                'icon': icon,
              });
            },
            child: Text(existing == null ? 'Create course' : 'Save changes'),
          ),
        ],
      ),
    ),
  );
  name.dispose();
  term.dispose();
  if (result != null && context.mounted) {
    await context.read<AppState>().saveRecord(
      'courses',
      result,
      isNew: existing == null,
    );
  }
}

class _ColorPicker extends StatelessWidget {
  const _ColorPicker({
    required this.selected,
    required this.icon,
    required this.onColor,
    required this.onIcon,
  });
  final int selected;
  final int icon;
  final ValueChanged<int> onColor;
  final ValueChanged<int> onIcon;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Color tag'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 10,
        children: List.generate(_palette.length, (index) {
          return InkWell(
            onTap: () => onColor(index),
            borderRadius: BorderRadius.circular(30),
            child: CircleAvatar(
              radius: selected == index ? 17 : 14,
              backgroundColor: _palette[index],
              child: selected == index
                  ? const Icon(Icons.check, color: Colors.white, size: 17)
                  : null,
            ),
          );
        }),
      ),
      const SizedBox(height: 12),
      const Text('Icon'),
      const SizedBox(height: 4),
      Wrap(
        spacing: 4,
        children: List.generate(
          _iconChoices.length,
          (index) => IconButton(
            onPressed: () => onIcon(index),
            color: icon == index
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.onSurfaceVariant,
            icon: Icon(_iconChoices[index]),
          ),
        ),
      ),
    ],
  );
}

Future<void> _openSubjectDialog(
  BuildContext context, {
  Map<String, dynamic>? existing,
}) async {
  final state = context.read<AppState>();
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: existing?['name'] ?? '');
  var courseId =
      existing?['courseId']?.toString() ??
      (state.courses.isEmpty ? null : state.courses.first['id'] as String);
  var color = (existing?['color'] as num?)?.toInt() ?? 0;
  var icon = (existing?['icon'] as num?)?.toInt() ?? 0;
  final result = await _showDialogAndWaitForTeardown<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(existing == null ? 'Add a subject' : 'Edit subject'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Subject name'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a subject name'
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: courseId,
                  decoration: const InputDecoration(labelText: 'Course'),
                  items: state.courses
                      .map(
                        (course) => DropdownMenuItem(
                          value: course['id'] as String,
                          child: Text(course['name'] ?? 'Course'),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setDialogState(() => courseId = value),
                  validator: (value) =>
                      value == null ? 'Choose a course' : null,
                ),
                const SizedBox(height: 14),
                _ColorPicker(
                  selected: color,
                  icon: icon,
                  onColor: (value) => setDialogState(() => color = value),
                  onIcon: (value) => setDialogState(() => icon = value),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(dialogContext, {
                if (existing != null) 'id': existing['id'],
                'name': name.text.trim(),
                'courseId': courseId,
                'color': color,
                'icon': icon,
              });
            },
            child: Text(existing == null ? 'Create subject' : 'Save changes'),
          ),
        ],
      ),
    ),
  );
  name.dispose();
  if (result != null && context.mounted) {
    await context.read<AppState>().saveRecord(
      'subjects',
      result,
      isNew: existing == null,
    );
  }
}

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _search = TextEditingController();
  int _section = 0;
  String? _courseFilterId;
  String? _subjectFilterId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final query = _search.text.trim().toLowerCase();
    final selectedCourseId =
        state.courses.any(
          (course) => course['id']?.toString() == _courseFilterId,
        )
        ? _courseFilterId
        : null;
    final filterSubjects = state.subjects.where((subject) {
      return selectedCourseId == null ||
          subject['courseId']?.toString() == selectedCourseId;
    }).toList();
    final selectedSubjectId =
        filterSubjects.any(
          (subject) => subject['id']?.toString() == _subjectFilterId,
        )
        ? _subjectFilterId
        : null;
    final notes = state.notes.where((note) {
      final subject = _subjectFor(state, note['subjectId']);
      // Older notes may only store subjectId, so derive their course here.
      final noteCourseId = note['courseId']?.toString().isNotEmpty == true
          ? note['courseId']!.toString()
          : subject?['courseId']?.toString();
      if (selectedCourseId != null && noteCourseId != selectedCourseId) {
        return false;
      }
      if (selectedSubjectId != null &&
          note['subjectId']?.toString() != selectedSubjectId) {
        return false;
      }
      final searchable = '${note['title'] ?? ''} ${note['content'] ?? ''}'
          .toLowerCase();
      return searchable.contains(query);
    }).toList();
    return _PagePadding(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search notes and ideas',
            ),
          ),
          const SizedBox(height: 14),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Notes')),
              ButtonSegment(value: 1, label: Text('Materials')),
            ],
            selected: {_section},
            onSelectionChanged: (value) =>
                setState(() => _section = value.first),
          ),
          if (_section == 0) ...[
            const SizedBox(height: 12),
            _noteFilterControls(
              context,
              state,
              selectedCourseId,
              selectedSubjectId,
              filterSubjects,
              notes.length,
            ),
          ],
          _SectionHeading(
            _section == 0 ? 'Your notes' : 'Lecture materials',
            trailing: FilledButton.tonalIcon(
              onPressed: _section == 0
                  ? () => _openNotepad(
                      context,
                      initialCourseId: selectedCourseId,
                      initialSubjectId: selectedSubjectId,
                    )
                  : () => _openMaterialDialog(context),
              icon: const Icon(Icons.add, size: 18),
              label: Text(_section == 0 ? 'Note' : 'Attach file'),
            ),
          ),
          if (_section == 0)
            if (notes.isEmpty)
              _EmptyState(
                icon: Icons.edit_note_rounded,
                title: state.notes.isEmpty
                    ? 'Your notebook is ready'
                    : 'No notes match this view',
                message: query.isNotEmpty
                    ? 'Try another search term or adjust your course and subject filters.'
                    : 'Change the filters, or start a note for the selected course or subject.',
                action: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _openNotepad(
                        context,
                        initialCourseId: selectedCourseId,
                        initialSubjectId: selectedSubjectId,
                      ),
                      icon: const Icon(Icons.add),
                      label: Text(
                        selectedSubjectId == null
                            ? 'Create a note'
                            : 'Write for ${_subjectFor(state, selectedSubjectId)?['name'] ?? 'subject'}',
                      ),
                    ),
                    if (_courseFilterId != null || _subjectFilterId != null)
                      TextButton(
                        onPressed: _resetNoteFilters,
                        child: const Text('Clear filters'),
                      ),
                  ],
                ),
              )
            else
              ...notes.map((note) => _NoteCard(note: note))
          else if (state.materials.isEmpty)
            _EmptyState(
              icon: Icons.attach_file_rounded,
              title: 'No materials attached',
              message: 'Keep PDFs and class documents linked to a subject.',
              action: FilledButton.icon(
                onPressed: () => _openMaterialDialog(context),
                icon: const Icon(Icons.attach_file),
                label: const Text('Attach a file'),
              ),
            )
          else
            ...state.materials
                .where(
                  (material) => (material['title'] ?? '')
                      .toString()
                      .toLowerCase()
                      .contains(query),
                )
                .map((material) => _MaterialCard(material: material)),
        ],
      ),
    );
  }

  Widget _noteFilterControls(
    BuildContext context,
    AppState state,
    String? selectedCourseId,
    String? selectedSubjectId,
    List<Map<String, dynamic>> filterSubjects,
    int matchCount,
  ) {
    final courseFilter = DropdownButtonFormField<String?>(
      initialValue: selectedCourseId,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Course',
        prefixIcon: Icon(Icons.school_outlined),
      ),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Courses'),
        ),
        ...state.courses.map(
          (course) => DropdownMenuItem<String?>(
            value: course['id']?.toString(),
            child: Text(
              course['name']?.toString() ?? 'Course',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      onChanged: (value) {
        final nextSubjects = state.subjects.where(
          (subject) =>
              value == null || subject['courseId']?.toString() == value,
        );
        setState(() {
          _courseFilterId = value;
          if (_subjectFilterId != null &&
              !nextSubjects.any(
                (subject) => subject['id']?.toString() == _subjectFilterId,
              )) {
            _subjectFilterId = null;
          }
        });
      },
    );
    final subjectFilter = DropdownButtonFormField<String?>(
      initialValue: selectedSubjectId,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Subject',
        prefixIcon: Icon(Icons.auto_stories_outlined),
      ),
      items: [
        const DropdownMenuItem<String?>(
          value: null,
          child: Text('All Subjects'),
        ),
        ...filterSubjects.map(
          (subject) => DropdownMenuItem<String?>(
            value: subject['id']?.toString(),
            child: Text(
              subject['name']?.toString() ?? 'Subject',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      onChanged: (value) => setState(() => _subjectFilterId = value),
    );
    final hasFilters = _courseFilterId != null || _subjectFilterId != null;
    final selectedCourse = state.courses
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (course) => course?['id']?.toString() == selectedCourseId,
          orElse: () => null,
        );
    final selectedSubject = state.subjects
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (subject) => subject?['id']?.toString() == selectedSubjectId,
          orElse: () => null,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 560) {
              return Column(
                children: [
                  courseFilter,
                  const SizedBox(height: 8),
                  subjectFilter,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: courseFilter),
                const SizedBox(width: 12),
                Expanded(child: subjectFilter),
              ],
            );
          },
        ),
        if (hasFilters)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (selectedCourse != null)
                  InputChip(
                    label: Text(
                      'Course: ${selectedCourse['name'] ?? 'Course'}',
                    ),
                    onDeleted: () => setState(() => _courseFilterId = null),
                  ),
                if (selectedSubject != null)
                  InputChip(
                    label: Text(
                      'Subject: ${selectedSubject['name'] ?? 'Subject'}',
                    ),
                    onDeleted: () => setState(() => _subjectFilterId = null),
                  ),
                TextButton(
                  onPressed: _resetNoteFilters,
                  child: const Text('Reset / All'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Showing $matchCount of ${state.notes.length} notes',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  void _resetNoteFilters() {
    setState(() {
      _courseFilterId = null;
      _subjectFilterId = null;
    });
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note});
  final Map<String, dynamic> note;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final subject = _subjectFor(state, note['subjectId']);
    final writingPages = note['pages'] is List
        ? (note['pages'] as List).length
        : 1;
    final imageCount = note['images'] is List
        ? (note['images'] as List).length
        : 0;
    final textPreview = note['content']?.toString().trim() ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(17, 15, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    note['title'] ?? 'Untitled note',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (action) async {
                    if (action == 'edit') {
                      await _openNotepad(context, existing: note);
                    } else if (await _confirmDelete(
                      context,
                      note['title'] ?? 'note',
                    )) {
                      await state.deleteRecord('notes', note['id'] as String);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
            Text(
              textPreview.isEmpty
                  ? '$writingPages writing pages · $imageCount images'
                  : textPreview,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.auto_stories_outlined,
                  size: 15,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  subject?['name'] ?? 'General',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const Spacer(),
                Text(
                  _dateLabel(note['updatedAt']),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MaterialCard extends StatelessWidget {
  const _MaterialCard({required this.material});
  final Map<String, dynamic> material;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final subject = _subjectFor(state, material['subjectId']);
    final reviewed = material['status'] == 'Reviewed';
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
          child: const Icon(Icons.picture_as_pdf_outlined),
        ),
        title: Text(
          material['title'] ?? 'Study material',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${subject?['name'] ?? 'General'} · ${material['fileName'] ?? ''}',
        ),
        isThreeLine: true,
        trailing: PopupMenuButton<String>(
          onSelected: (action) async {
            if (action == 'toggle') {
              final updated = Map<String, dynamic>.from(material)
                ..['status'] = reviewed ? 'To review' : 'Reviewed';
              await context.read<AppState>().saveRecord(
                'materials',
                updated,
                isNew: false,
              );
            } else if (await _confirmDelete(
              context,
              material['title'] ?? 'material',
            )) {
              if (!context.mounted) return;
              await state.deleteRecord('materials', material['id'] as String);
              try {
                await const LocalFileStore().removeMaterialCopy(
                  material['filePath']?.toString() ?? '',
                  state.materials.map((m) => m['filePath']?.toString() ?? ''),
                );
              } catch (error) {
                debugPrint('Material file cleanup failed: $error');
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Removed the entry, but could not remove its local copy.')),
                  );
                }
              }
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'toggle',
              child: Text(reviewed ? 'Mark to review' : 'Mark reviewed'),
            ),
            const PopupMenuItem(value: 'delete', child: Text('Remove')),
          ],
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                reviewed ? Icons.check_circle : Icons.pending_outlined,
                color: reviewed
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.tertiary,
              ),
              Text(
                reviewed ? 'Reviewed' : 'To review',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _openNotepad(
  BuildContext context, {
  Map<String, dynamic>? existing,
  String? initialSubjectId,
  String? initialCourseId,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => NotepadScreen(
        initialNote: existing,
        initialSubjectId: initialSubjectId,
        initialCourseId: initialCourseId,
      ),
    ),
  );
}

class _SubjectDropdown extends StatelessWidget {
  const _SubjectDropdown({
    required this.subjects,
    required this.value,
    required this.allowGeneral,
    required this.onChanged,
  });
  final List<Map<String, dynamic>> subjects;
  final String? value;
  final bool allowGeneral;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String?>(
    initialValue: subjects.any((subject) => subject['id'] == value)
        ? value
        : null,
    decoration: const InputDecoration(labelText: 'Link to subject'),
    items: [
      if (allowGeneral)
        const DropdownMenuItem<String?>(value: null, child: Text('General')),
      ...subjects.map(
        (subject) => DropdownMenuItem<String?>(
          value: subject['id'] as String,
          child: Text(subject['name'] ?? 'Subject'),
        ),
      ),
    ],
    onChanged: onChanged,
  );
}

Future<void> _openMaterialDialog(BuildContext context) async {
  final state = context.read<AppState>();
  final formKey = GlobalKey<FormState>();
  final title = TextEditingController();
  var subjectId = state.subjects.isEmpty
      ? null
      : state.subjects.first['id'] as String;
  PlatformFile? pickedFile;
  String? localFilePath;
  final result = await _showDialogAndWaitForTeardown<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('Attach lecture material'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: title,
                  decoration: const InputDecoration(
                    labelText: 'Material title',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a title'
                      : null,
                ),
                const SizedBox(height: 12),
                _SubjectDropdown(
                  subjects: state.subjects,
                  value: subjectId,
                  allowGeneral: true,
                  onChanged: (value) => setDialogState(() => subjectId = value),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    final selected = await FilePicker.pickFile(
                      type: FileType.custom,
                      allowedExtensions: ['pdf', 'doc', 'docx', 'ppt', 'pptx'],
                    );
                    if (selected == null) return;
                    if (!context.mounted) return;
                    if (selected.path == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Could not access that file path.'),
                        ),
                      );
                      return;
                    }
                    try {
                      final localCopy = await const LocalFileStore()
                          .copyIntoLibrary(selected.path!, selected.name);
                      if (!context.mounted) return;
                      setDialogState(() {
                        pickedFile = selected;
                        localFilePath = localCopy.path;
                      });
                    } catch (error) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Could not save this file: $error'),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.attach_file),
                  label: Text(
                    pickedFile?.name ?? 'Choose PDF or study document',
                  ),
                ),
                if (pickedFile == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      'Choose a PDF, DOC, DOCX, PPT or PPTX file.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              if (pickedFile == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Choose a file to attach.')),
                );
                return;
              }
              Navigator.pop(dialogContext, {
                'title': title.text.trim(),
                'subjectId': subjectId,
                'fileName': pickedFile!.name,
                'filePath': localFilePath,
                'status': 'To review',
              });
            },
            child: const Text('Attach material'),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  if (result != null && context.mounted) {
    await context.read<AppState>().saveRecord('materials', result, isNew: true);
  }
}

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedDay = DateTime.now();
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    List<Map<String, dynamic>> filteredEvents(DateTime day) {
      return state.events.where((event) {
        if (event['date'] != _dayKey(day)) return false;
        if (_filter == 'all') return true;
        if (_filter.startsWith('c:')) {
          final courseId = _filter.substring(2);
          final subject = _subjectFor(state, event['subjectId']);
          return subject?['courseId']?.toString() == courseId;
        }
        return event['subjectId']?.toString() == _filter.substring(2);
      }).toList();
    }

    final selectedEvents = filteredEvents(_selectedDay ?? _focusedDay);
    return _PagePadding(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: TableCalendar<Map<String, dynamic>>(
              firstDay: DateTime.utc(2020, 1, 1),
              lastDay: DateTime.utc(2040, 12, 31),
              focusedDay: _focusedDay,
              selectedDayPredicate: (day) =>
                  _selectedDay != null && isSameDay(_selectedDay, day),
              eventLoader: (day) => filteredEvents(day),
              calendarFormat: CalendarFormat.month,
              headerStyle: const HeaderStyle(
                formatButtonVisible: false,
                titleCentered: true,
              ),
              calendarStyle: CalendarStyle(
                markerDecoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
                selectedDecoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
                todayDecoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .22),
                  shape: BoxShape.circle,
                ),
              ),
              onDaySelected: (selected, focused) => setState(() {
                _selectedDay = selected;
                _focusedDay = focused;
              }),
              onPageChanged: (focused) => _focusedDay = focused,
            ),
          ),
          _SectionHeading(
            'Filter calendar',
            trailing: FilledButton.tonalIcon(
              onPressed: () => _openEventDialog(
                context,
                initialDate: _selectedDay ?? _focusedDay,
              ),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Event'),
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: _filter,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.filter_list),
              labelText: 'Show dates for',
            ),
            items: [
              const DropdownMenuItem(value: 'all', child: Text('All courses')),
              ...state.courses.map(
                (course) => DropdownMenuItem(
                  value: 'c:${course['id']}',
                  child: Text(course['name'] ?? 'Course'),
                ),
              ),
              ...state.subjects.map(
                (subject) => DropdownMenuItem(
                  value: 's:${subject['id']}',
                  child: Text('Subject · ${subject['name'] ?? ''}'),
                ),
              ),
            ],
            onChanged: (value) => setState(() => _filter = value ?? 'all'),
          ),
          _SectionHeading(
            DateFormat('EEEE, d MMMM').format(_selectedDay ?? _focusedDay),
          ),
          if (selectedEvents.isEmpty)
            _EmptyState(
              icon: Icons.event_note_outlined,
              title: 'No events on this day',
              message: 'Add a lecture, exam, deadline or holiday.',
              action: FilledButton.icon(
                onPressed: () => _openEventDialog(
                  context,
                  initialDate: _selectedDay ?? _focusedDay,
                ),
                icon: const Icon(Icons.add),
                label: const Text('Add an event'),
              ),
            )
          else
            ...selectedEvents.map((event) => _CalendarEventCard(event: event)),
        ],
      ),
    );
  }
}

class _CalendarEventCard extends StatelessWidget {
  const _CalendarEventCard({required this.event});
  final Map<String, dynamic> event;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final subject = _subjectFor(state, event['subjectId']);
    final isAssignment = event['type'] == 'Assignment';
    final completed = event['completed'] == true;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: _recordColor(
            subject ?? event,
          ).withValues(alpha: .14),
          child: Icon(
            _eventIcon(event['type'] as String?),
            color: _recordColor(subject ?? event),
          ),
        ),
        title: Text(
          event['title'] ?? 'Calendar event',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            decoration: completed ? TextDecoration.lineThrough : null,
            color: completed
                ? Theme.of(context).colorScheme.onSurfaceVariant
                : null,
          ),
        ),
        subtitle: Text(
          '${event['type'] ?? 'Event'} · ${subject?['name'] ?? 'General'}'
          '${event['time'] == null || event['time'] == '' ? '' : ' · ${event['time']}'}'
          '${completed ? ' · Submitted' : ''}',
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (action) async {
            if (action == 'toggleCompletion') {
              await _setAssignmentCompleted(context, event, !completed);
            } else if (action == 'edit') {
              await _openEventDialog(
                context,
                initialDate:
                    DateTime.tryParse(event['date'] ?? '') ?? DateTime.now(),
                existing: event,
              );
            } else if (await _confirmDelete(
              context,
              event['title'] ?? 'event',
            )) {
              if (!context.mounted) return;
              await state.deleteRecord('events', event['id'] as String);
            }
          },
          itemBuilder: (_) => [
            if (isAssignment)
              PopupMenuItem(
                value: 'toggleCompletion',
                child: Text(
                  completed ? 'Mark not submitted' : 'Mark submitted',
                ),
              ),
            const PopupMenuItem(value: 'edit', child: Text('Edit')),
            const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

IconData _eventIcon(String? type) => switch (type) {
  'Exam' => Icons.flag_outlined,
  'Assignment' => Icons.assignment_outlined,
  'Holiday' => Icons.beach_access_outlined,
  _ => Icons.school_outlined,
};

Future<void> _openEventDialog(
  BuildContext context, {
  required DateTime initialDate,
  String initialType = 'Lecture',
  Map<String, dynamic>? existing,
}) async {
  final state = context.read<AppState>();
  final formKey = GlobalKey<FormState>();
  final title = TextEditingController(text: existing?['title'] ?? '');
  final location = TextEditingController(text: existing?['time'] ?? '');
  var type = existing?['type'] as String? ?? initialType;
  var completed = existing?['completed'] == true;
  var date = DateTime(initialDate.year, initialDate.month, initialDate.day);
  var subjectId =
      existing?['subjectId']?.toString() ??
      (state.subjects.isEmpty ? null : state.subjects.first['id'] as String);
  final result = await _showDialogAndWaitForTeardown<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(existing == null ? 'Add a calendar event' : 'Edit event'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: title,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Event title'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter an event title'
                      : null,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Event type'),
                  items: const ['Lecture', 'Exam', 'Assignment', 'Holiday']
                      .map(
                        (value) =>
                            DropdownMenuItem(value: value, child: Text(value)),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => type = value ?? type),
                ),
                const SizedBox(height: 10),
                _SubjectDropdown(
                  subjects: state.subjects,
                  value: subjectId,
                  allowGeneral: true,
                  onChanged: (value) => setDialogState(() => subjectId = value),
                ),
                const SizedBox(height: 10),
                if (type == 'Lecture' || type == 'Assignment')
                  TextFormField(
                    controller: location,
                    decoration: InputDecoration(
                      labelText: type == 'Assignment'
                          ? 'Due time (optional)'
                          : 'Time or location (optional)',
                      hintText: type == 'Assignment'
                          ? '11:59 PM or 23:59'
                          : '10:00 AM · Room 204',
                    ),
                    validator: (value) =>
                        type == 'Assignment' &&
                            value != null &&
                            value.trim().isNotEmpty &&
                            _parseEventClock(value) == null
                        ? 'Use a time such as 23:59 or 2:30 PM'
                        : null,
                  ),
                if (type == 'Assignment')
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: completed,
                    title: const Text('Completed / submitted'),
                    onChanged: (value) =>
                        setDialogState(() => completed = value ?? false),
                  ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.calendar_today_outlined),
                  title: Text(DateFormat('EEE, d MMM yyyy').format(date)),
                  trailing: TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2040),
                      );
                      if (!context.mounted) return;
                      if (picked != null) setDialogState(() => date = picked);
                    },
                    child: const Text('Change'),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(dialogContext, {
                if (existing != null) 'id': existing['id'],
                'title': title.text.trim(),
                'type': type,
                'date': _dayKey(date),
                'subjectId': subjectId,
                'completed': type == 'Assignment' && completed,
                if (type == 'Lecture' || type == 'Assignment')
                  'time': location.text.trim(),
              });
            },
            child: Text(existing == null ? 'Save event' : 'Save changes'),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  location.dispose();
  if (result != null && context.mounted) {
    await context.read<AppState>().saveRecord(
      'events',
      result,
      isNew: existing == null,
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return _PagePadding(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeading('Your preferences'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.dark_mode_outlined),
                  title: const Text('Dark mode'),
                  subtitle: const Text(
                    'A comfortable look for late study sessions',
                  ),
                  value: state.themeMode == ThemeMode.dark,
                  onChanged: (value) =>
                      context.read<AppState>().setDarkMode(value),
                ),
                const Divider(height: 1, indent: 64),
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_active_outlined),
                  title: const Text('Lecture today'),
                  subtitle: const Text(
                    'A daily reminder to check today’s schedule',
                  ),
                  value: state.notifyToday,
                  onChanged: (value) =>
                      _toggleNotification(context, 'notifyToday', value),
                ),
                const Divider(height: 1, indent: 64),
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_none_outlined),
                  title: const Text('Lecture tomorrow'),
                  subtitle: const Text(
                    'A daily reminder to check tomorrow’s schedule',
                  ),
                  value: state.notifyTomorrow,
                  onChanged: (value) =>
                      _toggleNotification(context, 'notifyTomorrow', value),
                ),
              ],
            ),
          ),
          const _SectionHeading('Firebase Cloud Backup & Account'),
          const CloudBackupAccountCard(),
          const _SectionHeading('REST API synchronization'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Use your own REST API. StudyGrid keeps edits on this device first, then sends queued changes when you sync.',
                  ),
                  const SizedBox(height: 14),
                  _ApiUrlEditor(
                    key: ValueKey(state.apiUrl),
                    initialValue: state.apiUrl,
                    onSave: context.read<AppState>().setApiUrl,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Expected endpoints: GET/POST /courses, /subjects, /notes, /materials, /events; PUT/DELETE /{resource}/{id}.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.syncMessage,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: state.isSyncing
                            ? null
                            : context.read<AppState>().synchronize,
                        icon: state.isSyncing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync),
                        label: Text(state.isSyncing ? 'Syncing' : 'Sync now'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const _SectionHeading('Privacy & offline access'),
          const Card(
            child: ListTile(
              leading: Icon(Icons.offline_bolt_outlined),
              title: Text('Your study space works offline'),
              subtitle: Text(
                'Courses, notes, calendar dates and file references are stored locally. An account is not required.',
              ),
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              'StudyGrid · Your learning, organized',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _toggleNotification(
  BuildContext context,
  String key,
  bool value,
) async {
  try {
    await context.read<AppState>().setNotification(key, value);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update notification: $error')),
      );
    }
  }
}

class _ApiUrlEditor extends StatefulWidget {
  const _ApiUrlEditor({
    super.key,
    required this.initialValue,
    required this.onSave,
  });
  final String initialValue;
  final Future<void> Function(String) onSave;

  @override
  State<_ApiUrlEditor> createState() => _ApiUrlEditorState();
}

class _ApiUrlEditorState extends State<_ApiUrlEditor> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    keyboardType: TextInputType.url,
    decoration: InputDecoration(
      labelText: 'Backend base URL',
      hintText: 'https://api.example.com',
      prefixIcon: const Icon(Icons.link),
      suffixIcon: IconButton(
        tooltip: 'Save API URL',
        onPressed: () async {
          final value = _controller.text.trim();
          if (value.isNotEmpty) {
            final uri = Uri.tryParse(value);
            if (uri == null ||
                !uri.hasAuthority ||
                (uri.scheme != 'http' && uri.scheme != 'https')) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Enter a valid http:// or https:// URL.'),
                ),
              );
              return;
            }
          }
          await widget.onSave(value);
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Backend URL saved.')));
        },
        icon: const Icon(Icons.save_outlined),
      ),
    ),
  );
}
