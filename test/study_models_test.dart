import 'package:flutter_test/flutter_test.dart';
import 'package:studygrid/domain/study_models.dart';

void main() {
  group('StudyEntity serialization', () {
    test('round-trips course tags and term', () {
      const course = Course(
        id: 'course-1',
        name: 'Computer Science',
        term: 'Year 2',
        color: 2,
        icon: 4,
        updatedAt: '2026-12-15T10:00:00.000',
      );

      final restored = StudyEntity.fromJson('courses', course.toJson());

      expect(restored, isA<Course>());
      expect(restored.toJson(), course.toJson());
    });

    test('keeps an offline document path and review status', () {
      const material = LectureMaterial(
        id: 'material-1',
        title: 'Week one slides',
        subjectId: 'subject-1',
        fileName: 'week-one.pdf',
        filePath: r'C:\study\week-one.pdf',
        status: 'To review',
        updatedAt: '2026-12-15T10:00:00.000',
      );

      final restored =
          StudyEntity.fromJson('materials', material.toJson())
              as LectureMaterial;

      expect(restored.filePath, material.filePath);
      expect(restored.status, 'To review');
    });

    test(
      'round-trips assignment submission status and defaults old events',
      () {
        final assignment =
            StudyEntity.fromJson('events', {
                  'id': 'assignment-1',
                  'title': 'Lab report',
                  'type': 'Assignment',
                  'date': '2026-12-20',
                  'time': '23:59',
                  'completed': true,
                  'updatedAt': '2026-12-15T10:00:00.000',
                })
                as AcademicEvent;
        final legacyEvent =
            StudyEntity.fromJson('events', {
                  'id': 'legacy-event',
                  'title': 'Old assignment',
                  'type': 'Assignment',
                  'date': '2026-12-21',
                  'updatedAt': '2026-12-15T10:00:00.000',
                })
                as AcademicEvent;

        expect(assignment.completed, isTrue);
        expect(assignment.toJson()['completed'], isTrue);
        expect(legacyEvent.completed, isFalse);
        expect(legacyEvent.toJson()['completed'], isFalse);
      },
    );

    test('round-trips resumable text, normalized strokes and local images', () {
      final note = StudyEntity.fromJson('notes', {
        'id': 'note-1',
        'title': 'Cell structure',
        'content': '## Nucleus\n- Stores DNA',
        'subjectId': 'subject-1',
        'courseId': 'course-1',
        'createdAt': '2026-12-10T09:00:00.000',
        'updatedAt': '2026-12-15T10:00:00.000',
        'strokes': [
          {
            'color': 0xFF5266D8,
            'width': 0.012,
            'points': [
              {'x': 0.1, 'y': 0.2},
              {'x': 0.8, 'y': 0.7},
            ],
          },
        ],
        'images': [
          {
            'id': 'image-1',
            'localPath': r'C:\study\note_images\diagram.png',
            'fileName': 'diagram.png',
          },
        ],
      });

      final restored =
          StudyEntity.fromJson('notes', note.toJson()) as StudyNote;

      expect(restored.createdAt, '2026-12-10T09:00:00.000');
      expect(restored.courseId, 'course-1');
      expect(restored.content, contains('Nucleus'));
      expect(restored.strokes.single.points.last.x, 0.8);
      expect(restored.pages, hasLength(1));
      expect(
        restored.images.single.localPath,
        r'C:\study\note_images\diagram.png',
      );
    });

    test('preserves ordered writing pages and their separate strokes', () {
      final note = StudyEntity.fromJson('notes', {
        'id': 'multi-page-note',
        'title': 'Lecture',
        'content': '',
        'updatedAt': '2026-12-15T10:00:00.000',
        'pages': [
          {
            'id': 'page-2',
            'pageIndex': 1,
            'title': 'Page 2',
            'updatedAt': '2026-12-15T09:00:00.000',
            'strokes': [
              {
                'color': 0xFFD84343,
                'width': 0.01,
                'points': [
                  {'x': 0.2, 'y': 0.4},
                ],
              },
            ],
          },
          {
            'id': 'page-1',
            'pageIndex': 0,
            'title': 'Page 1',
            'updatedAt': '2026-12-15T08:00:00.000',
            'strokes': [
              {
                'color': 0xFF202124,
                'width': 0.01,
                'points': [
                  {'x': 0.1, 'y': 0.3},
                ],
              },
            ],
          },
        ],
      });

      final restored =
          StudyEntity.fromJson('notes', note.toJson()) as StudyNote;

      expect(restored.pages.map((page) => page.id), ['page-1', 'page-2']);
      expect(restored.pages.map((page) => page.pageIndex), [0, 1]);
      expect(restored.pages.first.strokes.single.color, 0xFF202124);
      expect(restored.pages.last.strokes.single.color, 0xFFD84343);
    });

    test('legacy notes default to empty drawing and image layers', () {
      final note =
          StudyEntity.fromJson('notes', {
                'id': 'legacy-note',
                'title': 'Old note',
                'content': 'Existing text',
                'updatedAt': '2026-12-15T10:00:00.000',
              })
              as StudyNote;

      expect(note.createdAt, note.updatedAt);
      expect(note.strokes, isEmpty);
      expect(note.pages, hasLength(1));
      expect(note.images, isEmpty);
    });

    test('rejects unknown record kinds', () {
      expect(
        () => StudyEntity.fromJson('unknown', const {}),
        throwsArgumentError,
      );
    });
  });
}
