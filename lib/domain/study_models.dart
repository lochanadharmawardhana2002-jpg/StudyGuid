abstract class StudyEntity {
  const StudyEntity({required this.id, required this.updatedAt});

  final String id;
  final String updatedAt;
  String get kind;
  Map<String, dynamic> toJson();

  static StudyEntity fromJson(String kind, Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final updatedAt = json['updatedAt']?.toString() ?? '';
    return switch (kind) {
      'courses' => Course(
        id: id,
        name: json['name']?.toString() ?? '',
        term: json['term']?.toString() ?? '',
        color: (json['color'] as num?)?.toInt() ?? 0,
        icon: (json['icon'] as num?)?.toInt() ?? 0,
        updatedAt: updatedAt,
      ),
      'subjects' => Subject(
        id: id,
        name: json['name']?.toString() ?? '',
        courseId: json['courseId']?.toString() ?? '',
        color: (json['color'] as num?)?.toInt() ?? 0,
        icon: (json['icon'] as num?)?.toInt() ?? 0,
        updatedAt: updatedAt,
      ),
      'notes' => StudyNote(
        id: id,
        title: json['title']?.toString() ?? '',
        content: json['content']?.toString() ?? '',
        subjectId: json['subjectId']?.toString(),
        courseId: json['courseId']?.toString(),
        createdAt: json['createdAt']?.toString() ?? updatedAt,
        pages: _notePagesFromJson(json, updatedAt),
        images: (json['images'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (image) => NoteImage.fromJson(Map<String, dynamic>.from(image)),
            )
            .toList(),
        updatedAt: updatedAt,
      ),
      'materials' => LectureMaterial(
        id: id,
        title: json['title']?.toString() ?? '',
        subjectId: json['subjectId']?.toString(),
        fileName: json['fileName']?.toString() ?? '',
        filePath: json['filePath']?.toString() ?? '',
        status: json['status']?.toString() ?? 'To review',
        updatedAt: updatedAt,
      ),
      'events' => AcademicEvent(
        id: id,
        title: json['title']?.toString() ?? '',
        type: json['type']?.toString() ?? 'Lecture',
        date: json['date']?.toString() ?? '',
        subjectId: json['subjectId']?.toString(),
        time: json['time']?.toString() ?? '',
        completed: json['completed'] == true,
        updatedAt: updatedAt,
      ),
      _ => throw ArgumentError.value(kind, 'kind', 'Unknown study record type'),
    };
  }
}

class Course extends StudyEntity {
  const Course({
    required super.id,
    required this.name,
    required this.term,
    required this.color,
    required this.icon,
    required super.updatedAt,
  });

  final String name;
  final String term;
  final int color;
  final int icon;

  @override
  String get kind => 'courses';

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'term': term,
    'color': color,
    'icon': icon,
    'updatedAt': updatedAt,
  };
}

class Subject extends StudyEntity {
  const Subject({
    required super.id,
    required this.name,
    required this.courseId,
    required this.color,
    required this.icon,
    required super.updatedAt,
  });

  final String name;
  final String courseId;
  final int color;
  final int icon;

  @override
  String get kind => 'subjects';

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'courseId': courseId,
    'color': color,
    'icon': icon,
    'updatedAt': updatedAt,
  };
}

class StudyNote extends StudyEntity {
  const StudyNote({
    required super.id,
    required this.title,
    required this.content,
    required this.subjectId,
    required this.courseId,
    required this.createdAt,
    required this.pages,
    this.images = const [],
    required super.updatedAt,
  });

  final String title;
  final String content;
  final String? subjectId;
  final String? courseId;
  final String createdAt;
  final List<NotePage> pages;
  final List<NoteImage> images;
  List<NoteStroke> get strokes =>
      pages.isEmpty ? const [] : pages.first.strokes;

  @override
  String get kind => 'notes';

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'subjectId': subjectId,
    'courseId': courseId,
    'createdAt': createdAt,
    'pages': pages.map((page) => page.toJson()).toList(),
    'strokes': strokes.map((stroke) => stroke.toJson()).toList(),
    'images': images.map((image) => image.toJson()).toList(),
    'updatedAt': updatedAt,
  };
}

List<NotePage> _notePagesFromJson(
  Map<String, dynamic> json,
  String noteUpdatedAt,
) {
  final rawPages = json['pages'];
  if (rawPages is List) {
    final pages =
        rawPages
            .whereType<Map>()
            .map((page) => NotePage.fromJson(Map<String, dynamic>.from(page)))
            .toList()
          ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
    if (pages.isNotEmpty) {
      final usedIds = <String>{};
      return [
        for (var index = 0; index < pages.length; index++)
          _normalizePage(pages[index], index, usedIds),
      ];
    }
  }
  return [
    NotePage(
      id: 'legacy-page-1',
      pageIndex: 0,
      title: 'Page 1',
      strokes: _noteStrokesFromJson(json['strokes']),
      updatedAt: noteUpdatedAt,
    ),
  ];
}

NotePage _normalizePage(NotePage page, int index, Set<String> usedIds) {
  var id = page.id;
  if (id.isEmpty || usedIds.contains(id)) {
    id = 'page-${index + 1}';
    var suffix = 1;
    while (usedIds.contains(id)) {
      id = 'page-${index + 1}-$suffix';
      suffix++;
    }
  }
  usedIds.add(id);
  return page.copyWith(
    id: id,
    pageIndex: index,
    title: page.title.trim().isEmpty || page.title == 'Page'
        ? 'Page ${index + 1}'
        : page.title,
  );
}

List<NoteStroke> _noteStrokesFromJson(Object? value) =>
    (value as List? ?? const [])
        .whereType<Map>()
        .map((stroke) => NoteStroke.fromJson(Map<String, dynamic>.from(stroke)))
        .toList();

class NotePage {
  const NotePage({
    required this.id,
    required this.pageIndex,
    required this.title,
    required this.strokes,
    required this.updatedAt,
  });

  final String id;
  final int pageIndex;
  final String title;
  final List<NoteStroke> strokes;
  final String updatedAt;

  NotePage copyWith({
    String? id,
    int? pageIndex,
    String? title,
    List<NoteStroke>? strokes,
    String? updatedAt,
  }) => NotePage(
    id: id ?? this.id,
    pageIndex: pageIndex ?? this.pageIndex,
    title: title ?? this.title,
    strokes: strokes ?? this.strokes,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory NotePage.fromJson(Map<String, dynamic> json) => NotePage(
    id: json['id']?.toString() ?? '',
    pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
    title: json['title']?.toString() ?? 'Page',
    strokes: _noteStrokesFromJson(json['strokes']),
    updatedAt: json['updatedAt']?.toString() ?? '',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'pageIndex': pageIndex,
    'title': title,
    'strokes': strokes.map((stroke) => stroke.toJson()).toList(),
    'updatedAt': updatedAt,
  };
}

class NotePoint {
  const NotePoint(this.x, this.y);

  // Normalized coordinates keep handwriting aligned when a page is resized.
  final double x;
  final double y;

  factory NotePoint.fromJson(Map<String, dynamic> json) => NotePoint(
    _normalizedCoordinate(json['x'] as num?),
    _normalizedCoordinate(json['y'] as num?),
  );

  Map<String, dynamic> toJson() => {'x': x, 'y': y};
}

class NoteStroke {
  const NoteStroke({
    required this.color,
    required this.width,
    required this.points,
  });

  final int color;
  final double width;
  final List<NotePoint> points;

  factory NoteStroke.fromJson(Map<String, dynamic> json) => NoteStroke(
    color: (json['color'] as num?)?.toInt() ?? 0xFF202124,
    width: ((json['width'] as num?)?.toDouble() ?? 0.01)
        .clamp(0.001, 0.1)
        .toDouble(),
    points: (json['points'] as List? ?? const [])
        .whereType<Map>()
        .map((point) => NotePoint.fromJson(Map<String, dynamic>.from(point)))
        .toList(),
  );

  Map<String, dynamic> toJson() => {
    'color': color,
    'width': width,
    'points': points.map((point) => point.toJson()).toList(),
  };
}

double _normalizedCoordinate(num? value) {
  final coordinate = value?.toDouble() ?? 0;
  if (!coordinate.isFinite) return 0;
  return coordinate.clamp(0, 1).toDouble();
}

class NoteImage {
  const NoteImage({
    required this.id,
    required this.localPath,
    required this.fileName,
  });

  final String id;
  final String localPath;
  final String fileName;

  factory NoteImage.fromJson(Map<String, dynamic> json) => NoteImage(
    id: json['id']?.toString() ?? '',
    localPath:
        json['localPath']?.toString() ?? json['filePath']?.toString() ?? '',
    fileName: json['fileName']?.toString() ?? 'Study image',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'localPath': localPath,
    'fileName': fileName,
  };
}

class LectureMaterial extends StudyEntity {
  const LectureMaterial({
    required super.id,
    required this.title,
    required this.subjectId,
    required this.fileName,
    required this.filePath,
    required this.status,
    required super.updatedAt,
  });

  final String title;
  final String? subjectId;
  final String fileName;
  final String filePath;
  final String status;

  @override
  String get kind => 'materials';

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'subjectId': subjectId,
    'fileName': fileName,
    'filePath': filePath,
    'status': status,
    'updatedAt': updatedAt,
  };
}

class AcademicEvent extends StudyEntity {
  const AcademicEvent({
    required super.id,
    required this.title,
    required this.type,
    required this.date,
    required this.subjectId,
    required this.time,
    this.completed = false,
    required super.updatedAt,
  });

  final String title;
  final String type;
  final String date;
  final String? subjectId;
  final String time;
  final bool completed;

  @override
  String get kind => 'events';

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'type': type,
    'date': date,
    'subjectId': subjectId,
    'time': time,
    'completed': completed,
    'updatedAt': updatedAt,
  };
}
