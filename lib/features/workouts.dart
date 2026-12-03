part of '../main.dart';

const workoutDayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday'
];
String workoutDayName(int day) =>
    workoutDayNames[(day - 1).clamp(0, 6).toInt()];

Widget workoutBanner(String? path, {double radius = 16}) {
  final file = path == null || path.isEmpty || path.startsWith('assets/')
      ? null
      : File(path);
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: AspectRatio(
      // Infographics are wide. Contain keeps every label, exercise, and edge visible.
      aspectRatio: 1.5,
      child: ColoredBox(
        color: const Color(0xff10263b),
        child: file != null
            ? Image.file(file,
                cacheWidth: 1200,
                fit: BoxFit.contain,
                alignment: Alignment.center,
                errorBuilder: (_, __, ___) => const _BannerPlaceholder(),
                frameBuilder: (context, child, frame, synchronous) =>
                    frame == null ? const _BannerPlaceholder() : child)
            : const _BannerPlaceholder(),
      ),
    ),
  );
}

Widget workoutImageThumbnail(String? path, {double size = 48}) {
  if (path == null || path.isEmpty || path.startsWith('assets/')) {
    return CircleAvatar(
      radius: size / 2,
      child: const Icon(Icons.fitness_center, size: 18),
    );
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: SizedBox(
      width: size,
      height: size,
      child: Image.file(
        File(path),
        cacheWidth: 256,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const ColoredBox(
          color: Color(0xff10263b),
          child: Icon(Icons.broken_image_outlined, color: Colors.white70),
        ),
      ),
    ),
  );
}

Future<void> openWorkoutImage(BuildContext c, String? path) async {
  if (path == null || path.isEmpty || path.startsWith('assets/')) {
    message(c, 'This routine has no uploaded image.');
    return;
  }
  await open<void>(c, WorkoutImageViewer(path));
}

class WorkoutImageViewer extends StatelessWidget {
  const WorkoutImageViewer(this.path,
      {this.title = 'Routine image', super.key});
  final String path;
  final String title;
  @override
  Widget build(BuildContext c) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(title),
        ),
        body: SafeArea(
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 6,
            child: Center(
              child: Image.file(
                File(path),
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Text(
                  'This image is unavailable.',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
          ),
        ),
      );
}

class _BannerPlaceholder extends StatelessWidget {
  const _BannerPlaceholder();
  @override
  Widget build(BuildContext c) => const Center(
          child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.add_photo_alternate_outlined,
              color: Colors.white70, size: 38),
          SizedBox(height: 8),
          Text('Upload your workout image',
              style: TextStyle(color: Colors.white70))
        ],
      ));
}

Future<String?> pickWorkoutBanner(BuildContext c) async {
  return _selectAndPreviewImage(c, camera: false);
}

Future<String?> takeWorkoutBanner(BuildContext c) async {
  return _selectAndPreviewImage(c, camera: true);
}

Future<String?> _selectAndPreviewImage(BuildContext c,
    {required bool camera}) async {
  while (c.mounted) {
    String? path;
    try {
      path = await Vault.device.invokeMethod<String>(
          camera ? 'takeWorkoutImage' : 'pickWorkoutImage');
    } on PlatformException catch (error, stackTrace) {
      debugPrint('XTrack ${camera ? 'camera' : 'gallery'} selection failed: '
          '$error\n$stackTrace');
      if (camera &&
          (error.code == 'camera_permission_denied' ||
              error.code == 'camera_permission_permanently_denied')) {
        if (!c.mounted) return null;
        final permanent = error.code == 'camera_permission_permanently_denied';
        final action = await showDialog<String>(
          context: c,
          builder: (context) => AlertDialog(
            title: const Text('Camera permission required'),
            content: Text(permanent
                ? 'Allow camera access for XTrack in Android settings, then retry.'
                : 'Allow camera access to take a workout photo.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, permanent ? 'settings' : 'retry'),
                child: Text(permanent ? 'Open Settings' : 'Retry'),
              ),
            ],
          ),
        );
        if (action == 'retry') continue;
        if (action == 'settings' && c.mounted) {
          try {
            final granted =
                await Vault.device.invokeMethod<bool>('openAppSettings');
            if (granted == true) continue;
            if (c.mounted) {
              message(c,
                  'Camera permission is still disabled. Enable it in Settings and retry.');
            }
          } on PlatformException catch (settingsError, settingsStack) {
            debugPrint(
                'XTrack could not open app settings: $settingsError\n$settingsStack');
            if (c.mounted) {
              message(c,
                  'Could not open app settings. Enable camera access in Android Settings.');
            }
          }
        }
        return null;
      }

      if (c.mounted) {
        message(
          c,
          error.code == 'image_recovery_pending'
              ? 'Attach or discard the image saved from your previous selection first.'
              : camera
                  ? error.code == 'camera_unavailable'
                      ? 'No camera app is available on this device.'
                      : 'Could not take a photo. Please try again.'
                  : 'Could not open the photo library. Please try again.',
        );
      }
      return null;
    } catch (error, stackTrace) {
      debugPrint('XTrack image selection failed: $error\n$stackTrace');
      if (c.mounted) {
        message(
            c,
            camera
                ? 'Could not take a photo. Please try again.'
                : 'Could not open the photo library. Please try again.');
      }
      return null;
    }

    if (path == null) return null;
    try {
      if (!c.mounted) {
        await _deleteManagedImage(path);
        return null;
      }
      if (await _previewSelectedImage(c, path)) return path;
      await _deleteManagedImage(path);
      return null;
    } catch (error, stackTrace) {
      debugPrint(
          'XTrack selected image validation failed: $error\n$stackTrace');
      await _deleteManagedImage(path);
      if (c.mounted) {
        message(
            c, 'This image could not be opened. Please choose another image.');
      }
      return null;
    }
  }
  return null;
}

Future<bool> _previewSelectedImage(BuildContext c, String path) async =>
    await showDialog<bool>(
      context: c,
      builder: (_) => _ImagePreviewDialog(path),
    ) ??
    false;

Future<bool> _deleteManagedImage(String path) async {
  try {
    final deleted = await Vault.device
            .invokeMethod<bool>('deleteWorkoutImage', {'path': path}) ??
        false;
    if (deleted) await _acknowledgeRecoveredImage(path);
    return deleted;
  } on PlatformException catch (error, stackTrace) {
    debugPrint('XTrack managed image cleanup failed: $error\n$stackTrace');
    return false;
  } on MissingPluginException catch (error, stackTrace) {
    debugPrint(
        'XTrack image cleanup bridge is unavailable: $error\n$stackTrace');
    return false;
  }
}

Future<bool> _acknowledgeRecoveredImage(String path) async {
  try {
    return await Vault.device.invokeMethod<bool>(
            'acknowledgeRecoveredWorkoutImage', {'path': path}) ??
        false;
  } on PlatformException catch (error, stackTrace) {
    debugPrint('XTrack recovered image acknowledgement failed: '
        '$error\n$stackTrace');
    return false;
  } on MissingPluginException catch (error, stackTrace) {
    debugPrint('XTrack image recovery bridge is unavailable: '
        '$error\n$stackTrace');
    return false;
  }
}

Future<void> _acknowledgeImageAttachment(BuildContext c, String path) async {
  if (!await _acknowledgeRecoveredImage(path) && c.mounted) {
    message(
      c,
      'Image saved, but recovery could not be cleared. Restart XTrack before choosing another image.',
    );
  }
}

bool _imageIsReferenced(Store store, String path) {
  return store
          .rows('workout_templates')
          .any((row) => row['banner_asset'] == path) ||
      store
          .rows('workout_sessions')
          .any((row) => row['banner_asset'] == path) ||
      store.rows('exercise_catalog').any((row) => row['image_asset'] == path) ||
      store.rows('workout_session_exercises').any(
          (row) => workoutMetadata(row['snapshot'])['image_asset'] == path);
}

Future<void> _deleteImageWhenUnused(Store store, String? path) async {
  if (path == null || path.isEmpty || _imageIsReferenced(store, path)) return;
  final deleted = await _deleteManagedImage(path);
  if (!deleted) {
    debugPrint('XTrack image is not managed or could not be removed: $path');
  }
}

Future<void> _saveImageForRecord(
  BuildContext c,
  Store store, {
  required String table,
  required int id,
  required String column,
  required bool camera,
}) async {
  final record = store.rows(table).where((row) => row['id'] == id).firstOrNull;
  if (record == null) return;
  final oldPath = record[column] as String?;
  final newPath =
      camera ? await takeWorkoutBanner(c) : await pickWorkoutBanner(c);
  if (newPath == null) return;
  try {
    await store.change(table, id, {column: newPath});
    final saved = store
        .rows(table)
        .any((row) => row['id'] == id && row[column] == newPath);
    if (!saved) {
      throw StateError('The selected image could not be attached.');
    }
  } catch (_) {
    await _deleteManagedImage(newPath);
    rethrow;
  }
  await _acknowledgeImageAttachment(c, newPath);
  await _deleteImageWhenUnused(store, oldPath);
}

Future<void> _removeImageFromRecord(
  Store store, {
  required String table,
  required int id,
  required String column,
}) async {
  final oldPath = store
      .rows(table)
      .where((row) => row['id'] == id)
      .firstOrNull?[column] as String?;
  await store.change(table, id, {column: ''});
  await _deleteImageWhenUnused(store, oldPath);
}

Future<String?> _optionalNewImage(BuildContext c, String subject) async {
  final action = await choose(c, '$subject image (optional)', [
    'Skip',
    'Choose from Gallery',
    'Take Photo',
  ]);
  if (!c.mounted || action == null || action == 'Skip') return null;
  return action == 'Take Photo' ? takeWorkoutBanner(c) : pickWorkoutBanner(c);
}

class _ImagePreviewDialog extends StatefulWidget {
  const _ImagePreviewDialog(this.path);
  final String path;

  @override
  State<_ImagePreviewDialog> createState() => _ImagePreviewDialogState();
}

class _ImagePreviewDialogState extends State<_ImagePreviewDialog> {
  bool _decoded = false;
  bool _failed = false;
  Timer? _loadTimeout;

  @override
  void initState() {
    super.initState();
    _loadTimeout = Timer(const Duration(seconds: 10), () {
      if (mounted && !_decoded && !_failed) {
        setState(() => _failed = true);
      }
    });
  }

  @override
  void dispose() {
    _loadTimeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Preview image'),
        content: SizedBox(
          width: 320,
          height: 360,
          child: ColoredBox(
            color: const Color(0xff10263b),
            child: Image.file(
              File(widget.path),
              cacheWidth: 1200,
              fit: BoxFit.contain,
              frameBuilder: (context, child, frame, synchronous) {
                if (_failed) {
                  return const Center(
                    child: Text(
                      'Preview could not be loaded. Cancel and choose another image.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70),
                    ),
                  );
                }
                if (frame == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!_decoded) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_decoded) {
                      _loadTimeout?.cancel();
                      setState(() => _decoded = true);
                    }
                  });
                }
                return child;
              },
              errorBuilder: (_, error, stackTrace) {
                debugPrint(
                    'XTrack image preview decode failed: $error\n$stackTrace');
                if (!_failed && !_decoded) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_failed) {
                      _loadTimeout?.cancel();
                      setState(() => _failed = true);
                    }
                  });
                }
                return const Center(
                  child: Text(
                    'This image could not be decoded.',
                    style: TextStyle(color: Colors.white70),
                  ),
                );
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _decoded && !_failed
                ? () => Navigator.pop(context, true)
                : null,
            child: const Text('Use image'),
          ),
        ],
      );
}

Future<RowData?> createWorkoutRoutine(BuildContext c, Store s,
    {int? assignedWeekday}) async {
  final name = await prompt(c, 'Routine name');
  if (name == null || name.trim().isEmpty || !c.mounted) return null;
  final imagePath = await _optionalNewImage(c, 'Routine');
  if (!c.mounted) {
    if (imagePath != null) await _deleteManagedImage(imagePath);
    return null;
  }
  late int id;
  try {
    await s.write((t) async {
      id = await t.insert('workout_templates', {
        'name': name.trim(),
        'banner_asset': imagePath ?? '',
        'created': DateTime.now().millisecondsSinceEpoch,
      });
      if (assignedWeekday != null) {
        await _setWorkoutDay(t, assignedWeekday, templateId: id);
      }
    });
  } catch (_) {
    if (imagePath != null) await _deleteManagedImage(imagePath);
    rethrow;
  }
  if (imagePath != null) await _acknowledgeImageAttachment(c, imagePath);
  return s
      .rows('workout_templates')
      .where((row) => row['id'] == id)
      .firstOrNull;
}

Future<int?> _askPositiveInt(BuildContext c, String title, String initial,
    {int max = 100}) async {
  final value = await prompt(c, title, initial: initial);
  if (value == null) return null;
  final parsed = int.tryParse(value);
  if (parsed == null || parsed < 1 || parsed > max)
    throw StateError('Enter a value between 1 and $max.');
  return parsed;
}

Future<void> addExerciseToWorkout(
    BuildContext c, Store s, RowData template) async {
  final templateId = template['id'];
  final excluded = s
      .rows('template_exercises')
      .where((row) => row['template'] == templateId)
      .map((row) => row['exercise'] as int)
      .toSet();
  final selected = await open<Set<int>>(c, ExerciseLibrary(excluded: excluded));
  if (selected == null || !c.mounted) return;
  await s.write((t) async {
    final existing = await t.query('template_exercises',
        where: 'template=?', whereArgs: [templateId], orderBy: 'position DESC');
    var position =
        existing.isEmpty ? 0 : (existing.first['position'] as int) + 1;
    final included = existing.map((row) => row['exercise']).toSet();
    for (final id in selected) {
      if (!included.add(id)) continue;
      final active = await t.query('exercise_catalog',
          columns: ['id'], where: 'id=? AND archived=0', whereArgs: [id]);
      if (active.isEmpty) continue;
      await t.insert('template_exercises', {
        'template': templateId,
        'exercise': id,
        'position': position++,
      });
    }
  });
}

Future<void> editWorkoutExercise(BuildContext c, Store s, RowData plan) async {
  final exercise = s
      .rows('exercise_catalog')
      .where((e) => e['id'] == plan['exercise'])
      .firstOrNull;
  if (exercise == null) return;
  final sets =
      await _askPositiveInt(c, 'Sets', '${plan['target_sets']}', max: 20);
  if (sets == null || !c.mounted) return;
  final reps =
      await _askPositiveInt(c, 'Reps per set', '${plan['target_reps']}');
  if (reps == null || !c.mounted) return;
  final unit = exercise['unit'] as String;
  final load = unit == 'bodyweight'
      ? decimal(plan['target_load'])
      : await prompt(c, 'Planned weight ($unit)',
          initial: decimal(plan['target_load']));
  if (load == null || !c.mounted) return;
  final weight = minor(load);
  if (weight == null || weight < 0) {
    throw StateError('Enter a valid non-negative weight.');
  }
  final restInput = await prompt(c, 'Rest duration in seconds',
      initial: '${plan['rest_seconds'] ?? 90}');
  if (restInput == null || !c.mounted) return;
  final rest = int.tryParse(restInput);
  if (rest == null || rest < 0) {
    throw StateError('Enter a non-negative number of seconds.');
  }
  await s.change('template_exercises', plan['id'], {
    'target_sets': sets,
    'target_reps': reps,
    'target_load': weight,
    'rest_seconds': rest,
  });
}

Future<void> reorderWorkoutExercises(
    Store s, List<RowData> rows, int oldIndex, int newIndex) async {
  if (newIndex > oldIndex) newIndex--;
  final reordered = [...rows]
    ..removeAt(oldIndex)
    ..insert(newIndex, rows[oldIndex]);
  await s.write((t) async {
    for (var i = 0; i < reordered.length; i++) {
      await t.update('template_exercises', {'position': i},
          where: 'id=?', whereArgs: [reordered[i]['id']]);
    }
  });
}

Future<void> _setWorkoutDay(Transaction t, int day,
    {int? templateId, bool rest = false}) async {
  await t.delete('workout_schedule', where: 'weekday=?', whereArgs: [day]);
  if (templateId != null || rest) {
    await t.insert('workout_schedule', {
      'weekday': day,
      'template': templateId,
      'rest': rest ? 1 : 0,
    });
  }
}

Future<void> editWorkoutDetails(BuildContext c, RowData template) async {
  await open<void>(c, _RoutineDetailsEditor(template));
}

class _RoutineDetailsEditor extends ConsumerStatefulWidget {
  const _RoutineDetailsEditor(this.template);
  final RowData template;

  @override
  ConsumerState<_RoutineDetailsEditor> createState() =>
      _RoutineDetailsEditorState();
}

class _RoutineDetailsEditorState extends ConsumerState<_RoutineDetailsEditor> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name, muscles, description, minutes;
  late final Set<int> original;
  late final Set<int> days;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final row = widget.template;
    name = TextEditingController(text: row['name']);
    muscles = TextEditingController(text: row['muscle_groups']);
    description = TextEditingController(text: row['description']);
    minutes = TextEditingController(text: '${row['estimated_minutes'] ?? 0}');
    original = ref
        .read(storeProvider)
        .rows('workout_schedule')
        .where((schedule) => schedule['template'] == row['id'])
        .map((schedule) => schedule['weekday'] as int)
        .toSet();
    days = {...original};
  }

  @override
  void dispose() {
    name.dispose();
    muscles.dispose();
    description.dispose();
    minutes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(form.currentState?.validate() ?? false)) return;
    final store = ref.read(storeProvider);
    final id = widget.template['id'] as int;
    final additions = days.difference(original);
    final schedule = store.rows('workout_schedule');
    if (schedule.any((row) => additions.contains(row['weekday']))) {
      if (!await confirm(context, 'Replace scheduled days?',
          'The selected routine will replace the existing workouts or rest days on the newly selected weekdays.'))
        return;
      if (!mounted) return;
    }
    setState(() => saving = true);
    try {
      await store.write((t) async {
        await t.update(
            'workout_templates',
            {
              'name': name.text.trim(),
              'description': description.text.trim(),
              'muscle_groups': muscles.text.trim(),
              'estimated_minutes': int.parse(minutes.text.trim()),
            },
            where: 'id=?',
            whereArgs: [id]);
        for (final day in original.difference(days)) {
          await t.delete('workout_schedule',
              where: 'weekday=? AND template=?', whereArgs: [day, id]);
        }
        for (final day in additions) {
          await _setWorkoutDay(t, day, templateId: id);
        }
      });
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final id = widget.template['id'] as int;
    final row = store
        .rows('workout_templates')
        .where((row) => row['id'] == id)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Edit Routine')),
      body: Form(
          key: form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ListTile(
                leading: workoutImageThumbnail(row?['banner_asset']),
                title: const Text('Routine image (optional)'),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Edit routine image',
                  enabled: !saving,
                  onSelected: (action) => guard(c, () async {
                    if (action == 'remove') {
                      await _removeImageFromRecord(store,
                          table: 'workout_templates',
                          column: 'banner_asset',
                          id: id);
                    } else {
                      await _saveImageForRecord(c, store,
                          table: 'workout_templates',
                          column: 'banner_asset',
                          id: id,
                          camera: action == 'camera');
                    }
                  }),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                        value: 'gallery', child: Text('Choose image')),
                    PopupMenuItem(value: 'camera', child: Text('Take photo')),
                    PopupMenuItem(value: 'remove', child: Text('Remove image')),
                  ],
                ),
              ),
              TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Routine name'),
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter a routine name'
                      : null),
              TextField(
                  controller: description,
                  decoration: const InputDecoration(
                      labelText: 'Description (optional)'),
                  maxLines: 3),
              TextField(
                  controller: muscles,
                  decoration: const InputDecoration(
                      labelText: 'Muscle groups (optional)')),
              TextFormField(
                  controller: minutes,
                  decoration:
                      const InputDecoration(labelText: 'Estimated minutes'),
                  keyboardType: TextInputType.number,
                  validator: (value) {
                    final estimate = int.tryParse(value?.trim() ?? '');
                    return estimate == null || estimate < 0
                        ? 'Enter zero or more minutes'
                        : null;
                  }),
              const SizedBox(height: 12),
              heading('Assigned weekdays'),
              Wrap(spacing: 6, children: [
                for (var day = 1; day <= 7; day++)
                  FilterChip(
                      label: Text(workoutDayName(day)),
                      selected: days.contains(day),
                      onSelected: saving
                          ? null
                          : (selected) => setState(() {
                                if (selected) {
                                  days.add(day);
                                } else {
                                  days.remove(day);
                                }
                              })),
              ]),
              FilledButton(
                  onPressed: saving ? null : () => guard(c, _save),
                  child: const Text('Save Routine')),
            ],
          )),
    );
  }
}

final _startingWorkouts = <Store>{};

Future<void> startWorkout(BuildContext c, Store s, RowData template) async {
  if (!_startingWorkouts.add(s)) return;
  try {
    await _startOrResumeWorkout(c, s, template);
  } finally {
    _startingWorkouts.remove(s);
  }
}

Future<void> _startOrResumeWorkout(
    BuildContext c, Store s, RowData template) async {
  final current = s
      .rows('workout_sessions')
      .where((row) => row['ended'] == null)
      .firstOrNull;
  if (current != null && current['template'] != template['id']) {
    final choice = await choose(c, 'Workout already in progress', [
      'Resume workout',
      'Review and end workout',
    ]);
    if (choice == null || !c.mounted) return;
    await open<void>(
        c,
        WorkoutSessionPage(current['id'],
            reviewOnOpen: choice == 'Review and end workout'));
    return;
  }
  final id =
      current?['id'] as int? ?? await WorkoutRecords(s).start(template['id']);
  if (c.mounted) await open<void>(c, WorkoutSessionPage(id));
}

class GymDashboard extends ConsumerStatefulWidget {
  const GymDashboard({super.key});
  @override
  ConsumerState<GymDashboard> createState() => _GymDashboardState();
}

class _GymDashboardState extends ConsumerState<GymDashboard> {
  int section = 0;
  String? _recoveredImagePath;

  @override
  void initState() {
    super.initState();
    if (!Platform.isAndroid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadRecoveredImage();
    });
  }

  Future<void> _loadRecoveredImage() async {
    if (!mounted) return;
    try {
      final path =
          await Vault.device.invokeMethod<String>('retrieveLostWorkoutImage');
      if (!mounted || path == null || path.isEmpty) return;
      final store = ref.read(storeProvider);
      if (!await File(path).exists() || _imageIsReferenced(store, path)) {
        await _acknowledgeRecoveredImage(path);
        return;
      }
      setState(() => _recoveredImagePath = path);
    } on PlatformException catch (error, stackTrace) {
      debugPrint('XTrack could not retrieve a pending image: '
          '$error\n$stackTrace');
    } on MissingPluginException catch (error, stackTrace) {
      debugPrint('XTrack image recovery bridge is unavailable: '
          '$error\n$stackTrace');
    } catch (error, stackTrace) {
      debugPrint('XTrack image recovery failed: $error\n$stackTrace');
    }
  }

  Future<void> _resolveRecoveredImage() async {
    final path = _recoveredImagePath;
    if (path == null) return;
    final exists = await File(path).exists();
    if (!mounted) return;
    if (!exists) {
      await _acknowledgeRecoveredImage(path);
      if (mounted) {
        setState(() => _recoveredImagePath = null);
        message(context, 'The recovered image is no longer available.');
      }
      return;
    }
    final accepted = await _previewSelectedImage(context, path);
    if (!accepted || !mounted) return;

    final store = ref.read(storeProvider);
    final targets = <String, MapEntry<String, int>>{};
    for (final row in store.rows('workout_templates')) {
      final label = 'Routine: ${row['name']} (#${row['id']})';
      targets[label] = MapEntry('workout_templates', row['id'] as int);
    }
    for (final row in store.rows('exercise_catalog')) {
      final label = 'Exercise: ${row['name']} (#${row['id']})';
      targets[label] = MapEntry('exercise_catalog', row['id'] as int);
    }
    final discardLabel = 'Discard recovered image';
    final choice = await choose(
      context,
      'Attach this image to',
      [...targets.keys, discardLabel],
    );
    if (!mounted || choice == null) return;
    if (choice == discardLabel) {
      if (await _deleteManagedImage(path) && mounted) {
        setState(() => _recoveredImagePath = null);
      } else if (mounted) {
        message(
            context, 'Could not discard the recovered image. Please retry.');
      }
      return;
    }

    final target = targets[choice];
    if (target == null) return;
    final table = target.key;
    final id = target.value;
    final record =
        store.rows(table).where((row) => row['id'] == id).firstOrNull;
    if (record == null) {
      message(context, 'That routine or exercise is no longer available.');
      return;
    }
    final column =
        table == 'workout_templates' ? 'banner_asset' : 'image_asset';
    final oldPath = record[column] as String?;
    await store.change(table, id, {column: path});
    if (!store
        .rows(table)
        .any((row) => row['id'] == id && row[column] == path)) {
      throw StateError('The recovered image could not be attached.');
    }
    if (!await _acknowledgeRecoveredImage(path)) {
      message(
          context,
          'Image attached, but recovery could not be acknowledged. '
          'Reopen Gym to finish recovery.');
      return;
    }
    if (mounted) setState(() => _recoveredImagePath = null);
    await _deleteImageWhenUnused(store, oldPath);
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final now = DateTime.now();
    final schedule = s
        .rows('workout_schedule')
        .where((r) => r['weekday'] == now.weekday)
        .firstOrNull;
    final templateId = schedule?['template'] as int?;
    final workout = templateId == null
        ? null
        : s
            .rows('workout_templates')
            .where((r) => r['id'] == templateId)
            .firstOrNull;
    final active =
        s.rows('workout_sessions').where((r) => r['ended'] == null).firstOrNull;

    Widget workoutSection() {
      final plans = workout == null
          ? <RowData>[]
          : s
              .rows('template_exercises')
              .where((r) => r['template'] == workout['id'])
              .toList();
      final setCount =
          plans.fold<int>(0, (n, r) => n + (r['target_sets'] as int));
      final completed = s
          .rows('workout_sessions')
          .where((r) => r['ended'] != null && r['day'] == today)
          .isNotEmpty;
      final muscleText = (workout?['muscle_groups'] as String? ?? '').trim();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        panel(c, [
          Row(children: [
            const Icon(Icons.calendar_today_outlined, color: green),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
                    '${weekdays[now.weekday - 1]} · ${months[now.month - 1]} ${now.day}',
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            if (completed) const Icon(Icons.check_circle, color: green),
          ]),
          const SizedBox(height: 12),
          if (schedule?['rest'] == 1)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Rest day',
                  style: Theme.of(c)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              note('Recovery is part of the plan.'),
            ])
          else if (workout != null)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GestureDetector(
                onTap: () => openWorkoutImage(c, workout['banner_asset']),
                child: workoutBanner(workout['banner_asset']),
              ),
              const SizedBox(height: 12),
              Text(workout['name'],
                  style: Theme.of(c)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(muscleText.isEmpty ? 'Custom workout routine' : muscleText),
              const SizedBox(height: 10),
              Text(
                  '${plans.length} exercises · $setCount sets'
                  '${(workout['estimated_minutes'] as int) > 0 ? ' · ${workout['estimated_minutes']} min planned' : ''}'),
              const SizedBox(height: 12),
              SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => active != null
                        ? guard(
                            c,
                            () =>
                                open<void>(c, WorkoutSessionPage(active['id'])))
                        : guard(c, () => startWorkout(c, s, workout)),
                    icon: Icon(active != null
                        ? Icons.play_circle_outline
                        : Icons.play_arrow),
                    label: Text(
                        active != null ? 'Resume workout' : 'Start workout'),
                  )),
            ])
          else
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('No workout assigned for today.',
                  style: Theme.of(c)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              const Text(
                  'Create a routine, assign one to today, or browse exercises to get started.'),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 4, children: [
                FilledButton.icon(
                  onPressed: () => guard(c, () async {
                    final created = await createWorkoutRoutine(c, s);
                    if (created != null && c.mounted) {
                      await open<void>(c, WorkoutPlanPage(created['id']));
                    }
                  }),
                  icon: const Icon(Icons.add),
                  label: const Text('Create Workout Routine'),
                ),
                OutlinedButton.icon(
                  onPressed: () => open<void>(c, const WorkoutSchedulePage()),
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: const Text('Assign Workout'),
                ),
                TextButton.icon(
                  onPressed: () => setState(() => section = 1),
                  icon: const Icon(Icons.search),
                  label: const Text('Browse Exercises'),
                ),
              ]),
            ]),
        ]),
        if (active != null && (workout == null || schedule?['rest'] == 1))
          FilledButton.icon(
              onPressed: () => open<void>(c, WorkoutSessionPage(active['id'])),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Resume workout')),
        if (s
                .rows('workout_sessions')
                .where((row) => row['ended'] != null)
                .fold<RowData?>(
                    null,
                    (latest, row) => latest == null ||
                            (row['ended'] as int) > (latest['ended'] as int)
                        ? row
                        : latest)
            case final recent?)
          ListTile(
              leading: const Icon(Icons.history),
              title: Text(recent['name']),
              subtitle: Text(
                'Recent workout · ${recent['day']} · '
                '${_durationText(workoutMilliseconds(recent, recent['ended'] as int, active: true) ~/ 1000)} active',
              ),
              onTap: () => open<void>(
                  c, WorkoutSummaryPage(recent['id'], historical: true))),
        ListTile(
          leading: const Icon(Icons.fitness_center),
          title: const Text('Workout routines'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open<void>(c, const WorkoutRoutinesPage()),
        ),
        panel(c, [
          heading('This week’s plan',
              action: link('Schedule',
                  () => open<void>(c, const WorkoutSchedulePage()))),
          for (var day = 1; day <= 7; day++)
            Builder(builder: (_) {
              final row = s
                  .rows('workout_schedule')
                  .where((r) => r['weekday'] == day)
                  .firstOrNull;
              final routine = row == null || row['template'] == null
                  ? null
                  : s
                      .rows('workout_templates')
                      .where((r) => r['id'] == row['template'])
                      .firstOrNull;
              final rest = row?['rest'] == 1;
              final isToday = day == now.weekday;
              final weekStart = DateTime(now.year, now.month, now.day)
                  .subtract(Duration(days: now.weekday - 1));
              final dayKeyForWeek =
                  dayKey(weekStart.add(Duration(days: day - 1)));
              final done = s
                  .rows('workout_sessions')
                  .any((r) => r['ended'] != null && r['day'] == dayKeyForWeek);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: isToday
                      ? green
                      : Theme.of(c).colorScheme.surfaceContainerHighest,
                  foregroundColor: isToday ? Colors.white : null,
                  child: Text(workoutDayName(day).substring(0, 3)),
                ),
                title: Text(rest ? 'Rest' : routine?['name'] ?? 'Not assigned',
                    style: TextStyle(
                        fontWeight:
                            isToday ? FontWeight.w800 : FontWeight.w600)),
                trailing: done
                    ? const Icon(Icons.check_circle, color: green)
                    : isToday
                        ? const Icon(Icons.today, color: green)
                        : null,
                onTap: () => open<void>(c, const WorkoutSchedulePage()),
              );
            }),
        ]),
      ]);
    }

    final tabs = Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Workout')),
            ButtonSegment(value: 1, label: Text('Exercises')),
            ButtonSegment(value: 2, label: Text('History')),
            ButtonSegment(value: 3, label: Text('Progress')),
          ],
          selected: {section},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => section = v.first),
        ),
      ),
    );
    final navigation = _recoveredImagePath == null
        ? tabs
        : Column(children: [
            panel(c, [
              heading('Image saved from a previous selection'),
              const Text(
                  'Preview it, then attach it to a routine or exercise.'),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: () => guard(c, _resolveRecoveredImage),
                icon: const Icon(Icons.image_outlined),
                label: const Text('Review recovered image'),
              ),
            ]),
            tabs,
          ]);
    if (section == 1) return ExerciseLibrary(header: navigation);
    if (section == 3) return GymProgress(header: navigation);
    if (section == 2) return GymHistory(header: navigation);
    return feed([navigation, workoutSection()]);
  }
}

class WorkoutRoutinesPage extends ConsumerWidget {
  const WorkoutRoutinesPage({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final routines = s.rows('workout_templates');
    return Scaffold(
      appBar: AppBar(title: const Text('Workout routines')),
      body: routines.isEmpty
          ? const Center(child: Text('Create your first workout routine.'))
          : ListView.builder(
              itemCount: routines.length,
              itemBuilder: (c, index) {
                final routine = routines[index];
                return ListTile(
                  leading: workoutImageThumbnail(routine['banner_asset']),
                  title: Text(routine['name']),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open<void>(c, WorkoutPlanPage(routine['id'])),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => guard(c, () async {
          final routine = await createWorkoutRoutine(c, s);
          if (routine != null && c.mounted) {
            await open<void>(c, WorkoutPlanPage(routine['id']));
          }
        }),
        icon: const Icon(Icons.add),
        label: const Text('Create routine'),
      ),
    );
  }
}

class WorkoutSchedulePage extends ConsumerWidget {
  const WorkoutSchedulePage({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    return screen(
        'Workout schedule',
        feed([
          panel(c, [
            heading('Your weekly workouts'),
            note(
                'Set up each training day once. XTrack selects today’s routine automatically.'),
            for (var day = 1; day <= 7; day++)
              Builder(builder: (_) {
                final schedule = s
                    .rows('workout_schedule')
                    .where((r) => r['weekday'] == day)
                    .firstOrNull;
                final template =
                    schedule == null || schedule['template'] == null
                        ? null
                        : s
                            .rows('workout_templates')
                            .where((r) => r['id'] == schedule['template'])
                            .firstOrNull;
                final count = template == null
                    ? 0
                    : s
                        .rows('template_exercises')
                        .where((r) => r['template'] == template['id'])
                        .length;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                      backgroundColor: day == DateTime.now().weekday
                          ? green.withAlpha(22)
                          : null,
                      foregroundColor:
                          day == DateTime.now().weekday ? green : null,
                      child: Text(workoutDayName(day).substring(0, 3))),
                  title: Text(schedule?['rest'] == 1
                      ? 'Rest'
                      : template?['name'] ?? 'No workout assigned'),
                  subtitle: Text(schedule?['rest'] == 1
                      ? 'Recovery day'
                      : template == null
                          ? 'Tap to assign a routine'
                          : '$count ${count == 1 ? 'exercise' : 'exercises'}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => guard(c, () async {
                    final routines = s.rows('workout_templates').toList();
                    final choice = await choose(c, workoutDayName(day), [
                      if (routines.isNotEmpty)
                        template == null ? 'Assign routine' : 'Replace routine',
                      if (template != null) 'Edit assigned routine',
                      if (schedule != null) 'Remove assignment',
                      'Mark as rest day',
                      'Create new routine',
                    ]);
                    if (choice == null || !c.mounted) return;
                    switch (choice) {
                      case 'Mark as rest day':
                        await s
                            .write((t) => _setWorkoutDay(t, day, rest: true));
                      case 'Remove assignment':
                        await s.write((t) => _setWorkoutDay(t, day));
                      case 'Edit assigned routine':
                        if (template != null) {
                          await open<void>(c, WorkoutPlanPage(template['id']));
                        }
                      case 'Create new routine':
                        final created = await createWorkoutRoutine(c, s,
                            assignedWeekday: day);
                        if (created != null && c.mounted) {
                          await open<void>(c, WorkoutPlanPage(created['id']));
                        }
                      default:
                        final labels = routines
                            .map((row) => '${row['name']} (#${row['id']})')
                            .toList();
                        final selected =
                            await choose(c, 'Choose routine', labels);
                        if (selected != null) {
                          final routine = routines[labels.indexOf(selected)];
                          await s.write((t) => _setWorkoutDay(t, day,
                              templateId: routine['id']));
                        }
                    }
                  }),
                );
              }),
          ]),
        ]));
  }
}

class WorkoutPlanPage extends ConsumerWidget {
  const WorkoutPlanPage(this.templateId, {super.key});
  final int templateId;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final template = s
        .rows('workout_templates')
        .where((r) => r['id'] == templateId)
        .firstOrNull;
    if (template == null)
      return screen('Workout', feed([note('This workout was removed.')]));
    final items = s
        .rows('template_exercises')
        .where((r) => r['template'] == templateId)
        .toList()
      ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    final active = s
        .rows('workout_sessions')
        .where((r) => r['template'] == templateId && r['ended'] == null)
        .firstOrNull;
    final totalSets =
        items.fold<int>(0, (n, r) => n + (r['target_sets'] as int));
    return screen(
        template['name'],
        feed([
          panel(c, [
            GestureDetector(
                onTap: () => openWorkoutImage(c, template['banner_asset']),
                child: Stack(alignment: Alignment.bottomRight, children: [
                  workoutBanner(template['banner_asset']),
                  Padding(
                      padding: const EdgeInsets.all(8),
                      child: PopupMenuButton<String>(
                        tooltip: 'Routine image',
                        onSelected: (v) => guard(c, () async {
                          if (v == 'replace' || v == 'camera') {
                            await _saveImageForRecord(
                              c,
                              s,
                              table: 'workout_templates',
                              id: templateId,
                              column: 'banner_asset',
                              camera: v == 'camera',
                            );
                          } else if (v == 'remove') {
                            await _removeImageFromRecord(
                              s,
                              table: 'workout_templates',
                              id: templateId,
                              column: 'banner_asset',
                            );
                          } else if (v == 'open') {
                            if (c.mounted) {
                              await openWorkoutImage(
                                  c, template['banner_asset']);
                            }
                          }
                        }),
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                              value: 'open', child: Text('Open fullscreen')),
                          const PopupMenuItem(
                              value: 'replace', child: Text('Replace image')),
                          const PopupMenuItem(
                              value: 'camera', child: Text('Take photo')),
                          const PopupMenuItem(
                              value: 'remove', child: Text('Remove image')),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                              color: Theme.of(c)
                                  .colorScheme
                                  .surface
                                  .withAlpha(230),
                              borderRadius: BorderRadius.circular(10)),
                          child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.upload_file_outlined, size: 18),
                                SizedBox(width: 6),
                                Text('Image')
                              ]),
                        ),
                      )),
                ])),
            const SizedBox(height: 12),
            Text(
                template['muscle_groups'].toString().trim().isEmpty
                    ? 'Custom workout routine'
                    : template['muscle_groups'],
                style: const TextStyle(fontWeight: FontWeight.w700)),
            if (template['description'].toString().trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(template['description'])
            ],
            const SizedBox(height: 8),
            note(
                '${items.length} ${items.length == 1 ? 'exercise' : 'exercises'} · $totalSets sets · ${template['estimated_minutes'] as int > 0 ? '${template['estimated_minutes']} min' : 'duration not set'}'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
                onPressed: () =>
                    guard(c, () => editWorkoutDetails(c, template)),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit Routine')),
            FilledButton.icon(
                onPressed: items.isEmpty
                    ? null
                    : () => guard(c, () => startWorkout(c, s, template)),
                icon: Icon(active == null
                    ? Icons.play_arrow
                    : Icons.play_circle_outline),
                label: Text(
                    active == null ? 'Start workout' : 'Continue workout')),
          ]),
          panel(c, [
            heading('Exercise plan',
                action: FilledButton.tonalIcon(
                    onPressed: () =>
                        guard(c, () => addExerciseToWorkout(c, s, template)),
                    icon: const Icon(Icons.add),
                    label: const Text('Add exercise'))),
            if (items.isEmpty)
              note(
                  'Add your exercises and choose sets, reps, and starting weights.'),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              onReorder: (a, b) =>
                  guard(c, () => reorderWorkoutExercises(s, items, a, b)),
              itemBuilder: (ctx, i) {
                final plan = items[i];
                final ex = s
                    .rows('exercise_catalog')
                    .where((e) => e['id'] == plan['exercise'])
                    .firstOrNull;
                if (ex == null)
                  return SizedBox.shrink(key: ValueKey(plan['id']));
                final load = ex['unit'] == 'bodyweight'
                    ? 'Bodyweight'
                    : '${decimal(plan['target_load'])} ${ex['unit']}';
                return ListTile(
                  key: ValueKey(plan['id']),
                  contentPadding: EdgeInsets.zero,
                  leading: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle),
                  ),
                  title: Text(ex['name']),
                  subtitle: Text(
                      '${plan['target_sets']} sets × ${plan['target_reps']} reps · $load'),
                  trailing: PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'edit')
                          guard(c, () => editWorkoutExercise(c, s, plan));
                        if (v == 'remove')
                          guard(c,
                              () => s.remove('template_exercises', plan['id']));
                      },
                      itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'edit',
                                child: Text('Edit targets and rest')),
                            PopupMenuItem(
                                value: 'remove', child: Text('Remove exercise'))
                          ]),
                );
              },
            ),
          ]),
          if (active != null)
            panel(c, [
              heading('Workout in progress'),
              FilledButton.tonal(
                  onPressed: () =>
                      open<void>(c, WorkoutSessionPage(active['id'])),
                  child: const Text('Continue workout'))
            ]),
        ]));
  }
}

String _durationText(int seconds) {
  final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
  return h > 0
      ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
      : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}
