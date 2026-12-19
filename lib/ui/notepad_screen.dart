import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/local_file_store.dart';
import '../domain/study_models.dart';
import '../state/app_state.dart';

class NotepadScreen extends StatefulWidget {
  const NotepadScreen({
    super.key,
    this.initialNote,
    this.initialSubjectId,
    this.initialCourseId,
  });

  final Map<String, dynamic>? initialNote;
  final String? initialSubjectId;
  final String? initialCourseId;

  @override
  State<NotepadScreen> createState() => _NotepadScreenState();
}

class _NotepadScreenState extends State<NotepadScreen>
    with WidgetsBindingObserver {
  static const _colors = [
    0xFF202124,
    0xFF5266D8,
    0xFFD84343,
    0xFF16826B,
    0xFFE28B43,
    0xFF805BC7,
  ];

  late final TextEditingController _titleController;
  late final TextEditingController _textController;
  late final String _noteId;
  late final String _createdAt;
  late List<NotePage> _pages;
  late List<NoteImage> _images;
  final Map<String, List<List<NoteStroke>>> _undoByPage = {};
  final Map<String, List<List<NoteStroke>>> _redoByPage = {};
  final Map<String, TransformationController> _viewByPage = {};
  final GlobalKey _canvasViewportKey = GlobalKey();
  final List<NotePoint> _activePoints = [];

  int _currentPageIndex = 0;
  String? _subjectId;
  String? _courseId;
  String? _saveMessage;
  Timer? _saveTimer;
  Future<bool>? _saveInFlight;
  int _revision = 0;
  int _savedRevision = 0;
  int _penColor = _colors.first;
  double _penWidth = 4;
  _InputMode _inputMode = _InputMode.text;
  bool _isEraser = false;
  bool _isNew = false;
  bool _isSaving = false;
  bool _allowPop = false;
  bool _closing = false;

  bool get _isDirty => _revision != _savedRevision;
  NotePage get _activePage => _pages[_currentPageIndex];
  List<NoteStroke> get _strokes => _activePage.strokes;
  TransformationController get _activeView =>
      _viewByPage.putIfAbsent(_activePage.id, TransformationController.new);
  List<List<NoteStroke>> get _undoStack =>
      _undoByPage.putIfAbsent(_activePage.id, () => []);
  List<List<NoteStroke>> get _redoStack =>
      _redoByPage.putIfAbsent(_activePage.id, () => []);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final now = DateTime.now().toIso8601String();
    final input = widget.initialNote;
    final note =
        StudyEntity.fromJson('notes', {
              ...?input,
              'id':
                  input?['id']?.toString() ??
                  DateTime.now().microsecondsSinceEpoch.toString(),
              'updatedAt': input?['updatedAt']?.toString() ?? now,
              'createdAt':
                  input?['createdAt']?.toString() ??
                  input?['updatedAt']?.toString() ??
                  now,
            })
            as StudyNote;
    _noteId = note.id;
    _createdAt = note.createdAt;
    _titleController = TextEditingController(text: note.title);
    _textController = TextEditingController(text: note.content);
    _subjectId = note.subjectId ?? widget.initialSubjectId;
    _courseId = note.courseId ?? widget.initialCourseId;
    _pages = List.of(note.pages);
    _images = List.of(note.images);
    _isNew = input == null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_courseId != null || _subjectId == null) return;
    for (final subject in context.read<AppState>().subjects) {
      if (subject['id']?.toString() == _subjectId) {
        _courseId = subject['courseId']?.toString();
        break;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _titleController.dispose();
    _textController.dispose();
    for (final view in _viewByPage.values) {
      view.dispose();
    }
    _viewByPage.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_saveNote());
    }
  }

  void _onTextChanged() {
    if (!mounted) return;
    setState(() => _saveMessage = 'Unsaved changes');
    _markChanged();
  }

  void _markChanged() {
    _revision++;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), () {
      unawaited(_saveNote());
    });
  }

  Future<bool> _saveNote() async {
    if (!mounted) return false;
    final activeSave = _saveInFlight;
    if (activeSave != null) {
      final saved = await activeSave;
      if (!mounted) return false;
      if (!saved) return false;
      return _isDirty ? _saveNote() : true;
    }
    if (!_isNew && !_isDirty) return true;

    final title = _titleController.text.trim();
    if (title.isEmpty) {
      if (mounted) setState(() => _saveMessage = 'Enter a title to save');
      return false;
    }
    if (_textController.text.trim().isEmpty &&
        _strokes.isEmpty &&
        _images.isEmpty) {
      if (mounted) {
        setState(() => _saveMessage = 'Add text, handwriting, or an image');
      }
      return false;
    }

    final now = DateTime.now().toIso8601String();
    final payload = <String, dynamic>{
      'id': _noteId,
      'title': title,
      'content': _textController.text,
      'subjectId': _subjectId,
      'courseId': _courseId,
      'createdAt': _createdAt,
      'updatedAt': now,
      'pages': _pages.map((page) => page.toJson()).toList(),
      'strokes': _pages.first.strokes.map((stroke) => stroke.toJson()).toList(),
      'images': _images.map((image) => image.toJson()).toList(),
    };
    setState(() {
      _isSaving = true;
      _saveMessage = 'Saving…';
    });

    final future = _persist(payload);
    _saveInFlight = future;
    var saved = false;
    try {
      saved = await future;
      return saved;
    } finally {
      if (identical(_saveInFlight, future)) _saveInFlight = null;
      if (mounted) {
        setState(() => _isSaving = false);
        if (saved && _savedRevision != _revision) {
          _saveTimer?.cancel();
          _saveTimer = Timer(const Duration(milliseconds: 100), () {
            unawaited(_saveNote());
          });
        }
      }
    }
  }

  Future<bool> _persist(Map<String, dynamic> payload) async {
    final saveRevision = _revision;
    try {
      await context.read<AppState>().saveRecord(
        'notes',
        payload,
        isNew: _isNew,
      );
      if (!mounted) return false;
      _isNew = false;
      _savedRevision = saveRevision;
      setState(() {
        _saveMessage = _isDirty
            ? 'Saving latest changes…'
            : 'Saved on this device';
      });
      return true;
    } catch (error) {
      if (mounted) setState(() => _saveMessage = 'Save failed: $error');
      return false;
    }
  }

  Future<void> _handleClose() async {
    if (_closing) return;
    _closing = true;
    _saveTimer?.cancel();

    final hasNoEdits = !_isDirty && !_isNew;
    final untouchedNewNote = _isNew && _revision == 0;
    final saved = hasNoEdits || untouchedNewNote || await _saveNote();
    if (!mounted) return;
    if (saved) {
      await _popEditor();
      return;
    }

    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: const Text(
          'This note could not be saved. Your latest changes will be lost if '
          'you leave now.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Stay'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Discard changes'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (discard == true) await _popEditor();
    _closing = false;
  }

  Future<void> _popEditor() async {
    if (!mounted) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _chooseImage() async {
    try {
      final selected = await FilePicker.pickFile(type: FileType.image);
      if (!mounted || selected == null) return;
      final sourcePath = selected.path;
      if (sourcePath == null) {
        _showMessage('Could not access the selected image.');
        return;
      }
      final localImage = await const LocalFileStore().copyImageIntoLibrary(
        sourcePath,
        selected.name,
      );
      if (!mounted) return;
      setState(() {
        _images = [
          ..._images,
          NoteImage(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            localPath: localImage.path,
            fileName: selected.name,
          ),
        ];
        _saveMessage = 'Unsaved changes';
      });
      _markChanged();
    } catch (error) {
      if (mounted) _showMessage('Could not add image: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _clearCanvas() async {
    if (_strokes.isEmpty) return;
    final clear = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear handwriting?'),
        content: Text('This clears ${_activePage.title} only.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear canvas'),
          ),
        ],
      ),
    );
    if (!mounted || clear != true) return;
    _pushUndo();
    setState(() {
      _replaceActiveStrokes([]);
      _saveMessage = 'Unsaved changes';
    });
    _markChanged();
  }

  void _replaceActiveStrokes(List<NoteStroke> strokes) {
    final page = _activePage.copyWith(
      strokes: List.unmodifiable(strokes),
      updatedAt: DateTime.now().toIso8601String(),
    );
    _pages = [
      ..._pages.take(_currentPageIndex),
      page,
      ..._pages.skip(_currentPageIndex + 1),
    ];
  }

  List<NotePage> _reindexPages(List<NotePage> pages) => [
    for (var index = 0; index < pages.length; index++)
      pages[index].copyWith(pageIndex: index, title: 'Page ${index + 1}'),
  ];

  void _addPage() {
    final now = DateTime.now().toIso8601String();
    final page = NotePage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      pageIndex: _pages.length,
      title: 'Page ${_pages.length + 1}',
      strokes: const [],
      updatedAt: now,
    );
    setState(() {
      _pages = [..._pages, page];
      _currentPageIndex = _pages.length - 1;
      _activePoints.clear();
      _saveMessage = 'Unsaved changes';
    });
    _markChanged();
  }

  void _selectPage(int index) {
    if (index < 0 || index >= _pages.length || index == _currentPageIndex) {
      return;
    }
    setState(() {
      _currentPageIndex = index;
      _activePoints.clear();
    });
  }

  void _movePage(int offset) {
    final destination = _currentPageIndex + offset;
    if (destination < 0 || destination >= _pages.length) return;
    setState(() {
      final reordered = List<NotePage>.of(_pages);
      final page = reordered.removeAt(_currentPageIndex);
      reordered.insert(destination, page);
      _pages = _reindexPages(reordered);
      _currentPageIndex = destination;
      _saveMessage = 'Unsaved changes';
    });
    _markChanged();
  }

  Future<void> _deletePage() async {
    if (_pages.length <= 1) {
      _showMessage('A note must keep at least one writing page.');
      return;
    }
    final page = _activePage;
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete writing page?'),
        content: Text('${page.title} and its handwriting will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep page'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete page'),
          ),
        ],
      ),
    );
    if (!mounted || remove != true) return;
    final removedView = _viewByPage.remove(page.id);
    setState(() {
      _undoByPage.remove(page.id);
      _redoByPage.remove(page.id);
      final remaining = List<NotePage>.of(_pages)..removeAt(_currentPageIndex);
      _pages = _reindexPages(remaining);
      _currentPageIndex = _currentPageIndex < _pages.length
          ? _currentPageIndex
          : _pages.length - 1;
      _activePoints.clear();
      _saveMessage = 'Unsaved changes';
    });
    _markChanged();
    await WidgetsBinding.instance.endOfFrame;
    removedView?.dispose();
  }

  void _zoomActivePage(double factor) {
    final renderObject = _canvasViewportKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;

    final controller = _activeView;
    final currentScale = controller.value.getMaxScaleOnAxis();
    final targetScale = (currentScale * factor).clamp(0.5, 4.0).toDouble();
    if (targetScale == currentScale) return;

    final viewportCenter = renderObject.size.center(Offset.zero);
    final sceneCenter = controller.toScene(viewportCenter);
    controller.value = Matrix4.identity()
      ..translateByDouble(viewportCenter.dx, viewportCenter.dy, 0, 1)
      ..scaleByDouble(targetScale, targetScale, 1, 1)
      ..translateByDouble(-sceneCenter.dx, -sceneCenter.dy, 0, 1);
  }

  void _resetActivePageView() {
    _activeView.value = Matrix4.identity();
  }

  void _pushUndo() {
    _undoStack.add(List.of(_strokes));
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(List.of(_strokes));
    setState(() => _replaceActiveStrokes(_undoStack.removeLast()));
    _markChanged();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(List.of(_strokes));
    setState(() => _replaceActiveStrokes(_redoStack.removeLast()));
    _markChanged();
  }

  void _startStroke(NotePoint point) {
    if (_isEraser) {
      _eraseAt(point);
    } else {
      _activePoints
        ..clear()
        ..add(point);
      setState(() {});
    }
  }

  void _extendStroke(NotePoint point) {
    if (_isEraser) {
      _eraseAt(point);
      return;
    }
    _activePoints.add(point);
    setState(() {});
  }

  void _finishStroke() {
    if (_isEraser) return;
    if (_activePoints.isNotEmpty) {
      _pushUndo();
      setState(() {
        _replaceActiveStrokes([
          ..._strokes,
          NoteStroke(
            color: _penColor,
            width: _penWidth / 360,
            points: List.unmodifiable(_activePoints),
          ),
        ]);
        _activePoints.clear();
        _saveMessage = 'Unsaved changes';
      });
      _markChanged();
    }
  }

  void _eraseAt(NotePoint point) {
    final before = _strokes;
    final remaining = _strokes.where((stroke) {
      return !stroke.points.any((strokePoint) {
        final dx = strokePoint.x - point.x;
        final dy = strokePoint.y - point.y;
        return math.sqrt(dx * dx + dy * dy) < 0.035 + stroke.width;
      });
    }).toList();
    if (remaining.length == before.length) return;
    _undoStack.add(List.of(before));
    _redoStack.clear();
    setState(() {
      _replaceActiveStrokes(remaining);
      _saveMessage = 'Unsaved changes';
    });
    _markChanged();
  }

  void _insertFormat(String prefix, [String suffix = '']) {
    final value = _textController.value;
    final selection = value.selection;
    final validSelection = selection.isValid;
    final start = validSelection ? selection.start : value.text.length;
    final end = validSelection ? selection.end : value.text.length;
    final selected = value.text.substring(start, end);
    final replacement = '$prefix$selected$suffix';
    final updatedText = value.text.replaceRange(start, end, replacement);
    final cursor = selected.isEmpty
        ? start + prefix.length
        : start + replacement.length;
    _textController.value = TextEditingValue(
      text: updatedText,
      selection: TextSelection.collapsed(offset: cursor),
    );
    _onTextChanged();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final subjects = state.subjects;
    final safeSubjectId = subjects.any((subject) => subject['id'] == _subjectId)
        ? _subjectId
        : null;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleClose());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            onPressed: _handleClose,
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(
            _titleController.text.trim().isEmpty
                ? (_isNew ? 'New study note' : 'Continue note')
                : _titleController.text.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                onPressed: _isSaving ? null : () => unawaited(_saveNote()),
                icon: _isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(_isSaving ? 'Saving' : 'Save'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: _inputMode == _InputMode.text
              ? _textWorkspace(context, subjects, safeSubjectId)
              : _drawingWorkspace(context),
        ),
      ),
    );
  }

  Widget _textWorkspace(
    BuildContext context,
    List<Map<String, dynamic>> subjects,
    String? safeSubjectId,
  ) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _titleController,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => _onTextChanged(),
              decoration: const InputDecoration(
                labelText: 'Note title',
                hintText: 'e.g. Week 4 — Cell Biology',
                prefixIcon: Icon(Icons.title),
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: safeSubjectId,
              decoration: const InputDecoration(
                labelText: 'Subject',
                prefixIcon: Icon(Icons.auto_stories_outlined),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('General note'),
                ),
                ...subjects.map(
                  (subject) => DropdownMenuItem<String?>(
                    value: subject['id']?.toString(),
                    child: Text(subject['name']?.toString() ?? 'Subject'),
                  ),
                ),
              ],
              onChanged: (value) {
                final subject = subjects
                    .cast<Map<String, dynamic>?>()
                    .firstWhere(
                      (item) => item?['id']?.toString() == value,
                      orElse: () => null,
                    );
                setState(() {
                  _subjectId = value;
                  _courseId = subject?['courseId']?.toString();
                  _saveMessage = 'Unsaved changes';
                });
                _markChanged();
              },
            ),
            const SizedBox(height: 20),
            _sectionTitle(context, 'Typed study text'),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _insertFormat('**', '**'),
                  child: const Text('Bold'),
                ),
                OutlinedButton(
                  onPressed: () => _insertFormat('_', '_'),
                  child: const Text('Italic'),
                ),
                OutlinedButton(
                  onPressed: () => _insertFormat('\n## '),
                  child: const Text('Heading'),
                ),
                OutlinedButton(
                  onPressed: () => _insertFormat('\n- '),
                  child: const Text('Bullet'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _textController,
              minLines: 5,
              maxLines: 14,
              maxLength: 30000,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => _onTextChanged(),
              decoration: const InputDecoration(
                hintText:
                    'Type lecture notes, key ideas, questions, or revision points…',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            _sectionTitle(context, 'Writing pages'),
            _pageControls(context),
            const SizedBox(height: 10),
            _inputModeSelector(),
            const SizedBox(height: 10),
            _canvas(height: 320),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: _sectionTitle(context, 'Images')),
                OutlinedButton.icon(
                  onPressed: _chooseImage,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('Insert image'),
                ),
              ],
            ),
            if (_images.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Add whiteboard photos, diagrams, or screenshots. '
                  'Images are stored on this device for offline access.',
                ),
              )
            else
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: _images
                    .map((image) => _imageTile(context, image))
                    .toList(),
              ),
            const SizedBox(height: 20),
            _saveStatus(context),
          ],
        ),
      ),
    ),
  );

  Widget _drawingWorkspace(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: Column(
      children: [
        _pageControls(context),
        _inputModeSelector(),
        const SizedBox(height: 6),
        _zoomToolbar(),
        _penToolbar(),
        const SizedBox(height: 8),
        Expanded(child: _canvas()),
        const SizedBox(height: 6),
        _saveStatus(context),
      ],
    ),
  );

  Widget _inputModeSelector() => SegmentedButton<_InputMode>(
    segments: const [
      ButtonSegment(
        value: _InputMode.text,
        icon: Icon(Icons.keyboard_alt_outlined),
        label: Text('Text'),
      ),
      ButtonSegment(
        value: _InputMode.pan,
        icon: Icon(Icons.pan_tool_alt_outlined),
        label: Text('Pan / zoom'),
      ),
      ButtonSegment(
        value: _InputMode.draw,
        icon: Icon(Icons.draw_outlined),
        label: Text('Pen / draw'),
      ),
    ],
    selected: {_inputMode},
    onSelectionChanged: (selection) => setState(() {
      _inputMode = selection.first;
    }),
  );

  Widget _zoomToolbar() => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      IconButton(
        tooltip: 'Zoom out',
        onPressed: () => _zoomActivePage(0.8),
        icon: const Icon(Icons.zoom_out),
      ),
      AnimatedBuilder(
        animation: _activeView,
        builder: (context, _) => SizedBox(
          width: 58,
          child: Text(
            '${(_activeView.value.getMaxScaleOnAxis() * 100).round()}%',
            textAlign: TextAlign.center,
          ),
        ),
      ),
      IconButton(
        tooltip: 'Zoom in',
        onPressed: () => _zoomActivePage(1.25),
        icon: const Icon(Icons.zoom_in),
      ),
      IconButton(
        tooltip: 'Reset zoom',
        onPressed: _resetActivePageView,
        icon: const Icon(Icons.fit_screen),
      ),
    ],
  );

  Widget _pageControls(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        runSpacing: 2,
        children: [
          Text(
            '${_activePage.title} · Page ${_currentPageIndex + 1} of ${_pages.length}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          IconButton(
            tooltip: 'Text mode',
            onPressed: () => setState(() => _inputMode = _InputMode.text),
            icon: const Icon(Icons.keyboard_alt_outlined),
          ),
          IconButton(
            tooltip: 'Previous page',
            onPressed: _currentPageIndex == 0
                ? null
                : () => _selectPage(_currentPageIndex - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: 'Next page',
            onPressed: _currentPageIndex == _pages.length - 1
                ? null
                : () => _selectPage(_currentPageIndex + 1),
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            tooltip: 'Add page',
            onPressed: _addPage,
            icon: const Icon(Icons.note_add_outlined),
          ),
          IconButton(
            tooltip: 'Move page earlier',
            onPressed: _currentPageIndex == 0 ? null : () => _movePage(-1),
            icon: const Icon(Icons.arrow_upward),
          ),
          IconButton(
            tooltip: 'Move page later',
            onPressed: _currentPageIndex == _pages.length - 1
                ? null
                : () => _movePage(1),
            icon: const Icon(Icons.arrow_downward),
          ),
          IconButton(
            tooltip: 'Delete page',
            onPressed: _pages.length <= 1 ? null : _deletePage,
            icon: const Icon(Icons.delete_outline),
          ),
          IconButton(
            tooltip: 'Undo',
            onPressed: _undoStack.isEmpty ? null : _undo,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Redo',
            onPressed: _redoStack.isEmpty ? null : _redo,
            icon: const Icon(Icons.redo),
          ),
          IconButton(
            tooltip: 'Clear current page',
            onPressed: _strokes.isEmpty ? null : _clearCanvas,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      if (_pages.length > 1)
        SizedBox(
          height: 42,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _pages.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) => ChoiceChip(
              label: Text(_pages[index].title),
              selected: index == _currentPageIndex,
              onSelected: (_) => _selectPage(index),
            ),
          ),
        ),
    ],
  );

  Widget _canvas({double? height}) => _NoteCanvas(
    height: height,
    strokes: _strokes,
    activePoints: _activePoints,
    activeColor: _penColor,
    activeWidth: _penWidth / 360,
    drawEnabled: _inputMode == _InputMode.draw,
    panEnabled: _inputMode == _InputMode.pan,
    transformationController: _activeView,
    viewportKey: _canvasViewportKey,
    onStart: _startStroke,
    onUpdate: _extendStroke,
    onEnd: _finishStroke,
  );

  Widget _saveStatus(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          _saveMessage ?? 'Changes save on this device',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      Text(
        'Created ${_formatDate(_createdAt)}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );

  Widget _sectionTitle(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      title,
      style: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
  );

  Widget _penToolbar() => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 4,
    children: [
      ..._colors.map(
        (color) => IconButton(
          tooltip: 'Pen colour',
          onPressed: () => setState(() {
            _penColor = color;
            _isEraser = false;
          }),
          icon: CircleAvatar(
            radius: 11,
            backgroundColor: Color(color),
            child: _penColor == color && !_isEraser
                ? const Icon(Icons.check, color: Colors.white, size: 14)
                : null,
          ),
        ),
      ),
      IconButton(
        tooltip: 'Eraser',
        color: _isEraser ? Theme.of(context).colorScheme.primary : null,
        onPressed: () => setState(() => _isEraser = !_isEraser),
        icon: const Icon(Icons.auto_fix_high_outlined),
      ),
      const SizedBox(width: 8),
      const Text('Width'),
      SizedBox(
        width: 125,
        child: Slider(
          min: 2,
          max: 12,
          divisions: 5,
          value: _penWidth,
          label: '${_penWidth.round()}',
          onChanged: (value) => setState(() {
            _penWidth = value;
            _isEraser = false;
          }),
        ),
      ),
    ],
  );

  Widget _imageTile(BuildContext context, NoteImage image) => SizedBox(
    width: 150,
    child: Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => _viewImage(context, image),
            child: SizedBox(
              height: 112,
              child: Image.file(
                File(image.localPath),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(Icons.broken_image_outlined, size: 32),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    image.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove image',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _images = _images
                          .where((item) => item.id != image.id)
                          .toList();
                      _saveMessage = 'Unsaved changes';
                    });
                    _markChanged();
                  },
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _viewImage(BuildContext context, NoteImage image) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                onPressed: () => Navigator.pop(dialogContext),
                icon: const Icon(Icons.close),
              ),
            ),
            SizedBox(
              height: MediaQuery.sizeOf(context).height * .65,
              child: InteractiveViewer(
                child: Image.file(
                  File(image.localPath),
                  errorBuilder: (_, _, _) => const Padding(
                    padding: EdgeInsets.all(32),
                    child: Icon(Icons.broken_image_outlined, size: 48),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(image.fileName),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(String value) {
    final date = DateTime.tryParse(value);
    if (date == null) return 'unknown';
    return '${date.day}/${date.month}/${date.year}';
  }
}

enum _InputMode { text, pan, draw }

class _NoteCanvas extends StatefulWidget {
  const _NoteCanvas({
    this.height,
    required this.strokes,
    required this.activePoints,
    required this.activeColor,
    required this.activeWidth,
    required this.drawEnabled,
    required this.panEnabled,
    required this.transformationController,
    required this.viewportKey,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  });

  final double? height;
  final List<NoteStroke> strokes;
  final List<NotePoint> activePoints;
  final int activeColor;
  final double activeWidth;
  final bool drawEnabled;
  final bool panEnabled;
  final TransformationController transformationController;
  final GlobalKey viewportKey;
  final ValueChanged<NotePoint> onStart;
  final ValueChanged<NotePoint> onUpdate;
  final VoidCallback onEnd;

  @override
  State<_NoteCanvas> createState() => _NoteCanvasState();
}

class _NoteCanvasState extends State<_NoteCanvas> {
  int? _activePointer;

  Offset _pagePosition(
    Offset viewportPosition,
    Size viewportSize,
    Size pageSize,
  ) {
    final scenePosition = widget.transformationController.toScene(
      viewportPosition,
    );
    final pageOrigin = Offset(
      (viewportSize.width - pageSize.width) / 2,
      (viewportSize.height - pageSize.height) / 2,
    );
    return scenePosition - pageOrigin;
  }

  NotePoint _normalized(Offset pagePosition, Size pageSize) => NotePoint(
    (pagePosition.dx / pageSize.width).clamp(0, 1).toDouble(),
    (pagePosition.dy / pageSize.height).clamp(0, 1).toDouble(),
  );

  void _pointerDown(PointerDownEvent event, Size viewportSize, Size pageSize) {
    if (!widget.drawEnabled || _activePointer != null) return;
    final pagePosition = _pagePosition(
      event.localPosition,
      viewportSize,
      pageSize,
    );
    if (pagePosition.dx < 0 ||
        pagePosition.dy < 0 ||
        pagePosition.dx > pageSize.width ||
        pagePosition.dy > pageSize.height) {
      return;
    }
    _activePointer = event.pointer;
    widget.onStart(_normalized(pagePosition, pageSize));
  }

  void _pointerMove(PointerMoveEvent event, Size viewportSize, Size pageSize) {
    if (_activePointer != event.pointer) return;
    final pagePosition = _pagePosition(
      event.localPosition,
      viewportSize,
      pageSize,
    );
    widget.onUpdate(_normalized(pagePosition, pageSize));
  }

  void _pointerEnd(PointerEvent event) {
    if (_activePointer != event.pointer) return;
    _activePointer = null;
    widget.onEnd();
  }

  @override
  Widget build(BuildContext context) => Container(
    height: widget.height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(16),
    ),
    clipBehavior: Clip.antiAlias,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        final pageInset =
            math.min(viewportSize.width, viewportSize.height) * 0.04;
        final pageSize = Size(
          math.max(1, viewportSize.width - pageInset * 2),
          math.max(1, viewportSize.height - pageInset * 2),
        );
        final colorScheme = Theme.of(context).colorScheme;
        return Listener(
          key: widget.viewportKey,
          behavior: HitTestBehavior.opaque,
          onPointerDown: widget.drawEnabled
              ? (event) => _pointerDown(event, viewportSize, pageSize)
              : null,
          onPointerMove: (event) => _pointerMove(event, viewportSize, pageSize),
          onPointerUp: _pointerEnd,
          onPointerCancel: _pointerEnd,
          child: IgnorePointer(
            ignoring: !widget.panEnabled,
            child: InteractiveViewer(
              transformationController: widget.transformationController,
              panEnabled: widget.panEnabled,
              scaleEnabled: widget.panEnabled,
              minScale: 0.5,
              maxScale: 4,
              boundaryMargin: EdgeInsets.symmetric(
                horizontal: viewportSize.width * 2,
                vertical: viewportSize.height * 2,
              ),
              clipBehavior: Clip.hardEdge,
              constrained: false,
              child: SizedBox(
                width: viewportSize.width,
                height: viewportSize.height,
                child: Center(
                  child: CustomPaint(
                    key: const ValueKey('study-note-canvas'),
                    size: pageSize,
                    painter: _NoteCanvasPainter(
                      strokes: widget.strokes,
                      activePoints: List.unmodifiable(widget.activePoints),
                      activeColor: widget.activeColor,
                      activeWidth: widget.activeWidth,
                      background: colorScheme.surface,
                      borderColor: colorScheme.outline,
                      borderWidth: 2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _NoteCanvasPainter extends CustomPainter {
  const _NoteCanvasPainter({
    required this.strokes,
    required this.activePoints,
    required this.activeColor,
    required this.activeWidth,
    required this.background,
    required this.borderColor,
    required this.borderWidth,
  });

  final List<NoteStroke> strokes;
  final List<NotePoint> activePoints;
  final int activeColor;
  final double activeWidth;
  final Color background;
  final Color borderColor;
  final double borderWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    for (final stroke in strokes) {
      _drawStroke(canvas, size, stroke.points, stroke.color, stroke.width);
    }
    if (activePoints.isNotEmpty) {
      _drawStroke(canvas, size, activePoints, activeColor, activeWidth);
    }
    canvas.drawRect(
      (Offset.zero & size).deflate(borderWidth / 2),
      Paint()
        ..color = borderColor
        ..strokeWidth = borderWidth
        ..style = PaintingStyle.stroke,
    );
  }

  void _drawStroke(
    Canvas canvas,
    Size size,
    List<NotePoint> points,
    int color,
    double normalizedWidth,
  ) {
    if (points.isEmpty) return;
    final path = Path()
      ..moveTo(points.first.x * size.width, points.first.y * size.height);
    for (final point in points.skip(1)) {
      path.lineTo(point.x * size.width, point.y * size.height);
    }
    final paint = Paint()
      ..color = Color(color)
      ..strokeWidth = normalizedWidth * math.min(size.width, size.height)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (points.length == 1) {
      canvas.drawCircle(
        Offset(points.first.x * size.width, points.first.y * size.height),
        paint.strokeWidth / 2,
        Paint()..color = Color(color),
      );
    } else {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _NoteCanvasPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.activePoints != activePoints ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.activeWidth != activeWidth ||
      oldDelegate.background != background ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.borderWidth != borderWidth;
}
