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
const workoutMuscleGroups = [
  'Chest',
  'Back',
  'Shoulders',
  'Biceps',
  'Triceps',
  'Forearms',
  'Quadriceps',
  'Hamstrings',
  'Glutes',
  'Calves',
  'Abdominals',
  'Cardio',
  'General',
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
      store.rows('exercise_catalog').any((row) => row['image_asset'] == path);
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
  final createdAt = DateTime.now().millisecondsSinceEpoch;
  try {
    await s.save('workout_templates', {
      'name': name.trim(),
      'weekday': assignedWeekday,
      'banner_asset': imagePath ?? '',
      'created': createdAt,
      'description': '',
      'muscle_groups': '',
      'estimated_minutes': 0,
    });
  } catch (_) {
    if (imagePath != null) await _deleteManagedImage(imagePath);
    rethrow;
  }
  final created = s
      .rows('workout_templates')
      .where((r) => r['name'] == name.trim() && r['created'] == createdAt)
      .lastOrNull;
  if (created == null && imagePath != null) {
    await _deleteManagedImage(imagePath);
  } else if (imagePath != null) {
    await _acknowledgeImageAttachment(c, imagePath);
  }
  if (created != null && assignedWeekday != null) {
    await s.write((t) async {
      await t.delete('workout_schedule',
          where: 'weekday=?', whereArgs: [assignedWeekday]);
      await t.insert('workout_schedule', {
        'weekday': assignedWeekday,
        'template': created['id'],
        'rest': 0,
      });
    });
  }
  return created;
}

Future<void> createExercise(BuildContext c, Store s) async {
  final name = await prompt(c, 'Exercise name');
  if (name == null || name.trim().isEmpty || !c.mounted) return;
  if (s.rows('exercise_catalog').any((e) =>
      (e['name'] as String).trim().toLowerCase() ==
      name.trim().toLowerCase())) {
    message(c, 'That exercise is already in your library.');
    return;
  }
  final equipment = await prompt(c, 'Equipment (optional)');
  if (equipment == null || !c.mounted) return;
  final unit = await choose(c, 'Weight unit', ['kg', 'lb', 'bodyweight']);
  if (unit == null || !c.mounted) return;
  final muscle = await choose(c, 'Muscle group', workoutMuscleGroups);
  if (muscle == null || !c.mounted) return;
  final imagePath = await _optionalNewImage(c, 'Exercise');
  if (!c.mounted) {
    if (imagePath != null) await _deleteManagedImage(imagePath);
    return;
  }
  try {
    await s.save('exercise_catalog', {
      'name': name.trim(),
      'equipment': equipment.trim(),
      'unit': unit,
      'muscle_group': muscle,
      'archived': 0,
      'image_asset': imagePath ?? '',
    });
  } catch (_) {
    if (imagePath != null) await _deleteManagedImage(imagePath);
    rethrow;
  }
  final created = s
      .rows('exercise_catalog')
      .where((row) =>
          (row['name'] as String).trim().toLowerCase() ==
          name.trim().toLowerCase())
      .lastOrNull;
  if (created == null) {
    if (imagePath != null) await _deleteManagedImage(imagePath);
  } else if (imagePath != null) {
    await _acknowledgeImageAttachment(c, imagePath);
  }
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
  var available =
      s.rows('exercise_catalog').where((e) => e['archived'] == 0).toList();
  if (available.isEmpty) {
    if (await confirm(c, 'Create an exercise first?',
            'Add each exercise to your library once, then reuse it in your weekly workouts.') &&
        c.mounted) {
      await createExercise(c, s);
      available =
          s.rows('exercise_catalog').where((e) => e['archived'] == 0).toList();
    }
  }
  if (available.isEmpty || !c.mounted) return;
  final labels = available
      .map((e) =>
          '${e['name']} · ${e['equipment'].toString().isEmpty ? e['unit'] : e['equipment']}')
      .toList();
  final selected = await choose(c, 'Choose an exercise', labels);
  if (selected == null || !c.mounted) return;
  final exercise = available[labels.indexOf(selected)];
  if (s.rows('template_exercises').any((r) =>
      r['template'] == template['id'] && r['exercise'] == exercise['id'])) {
    message(c, 'That exercise is already in this workout.');
    return;
  }
  final sets = await _askPositiveInt(c, 'Sets', '3', max: 20);
  if (sets == null || !c.mounted) return;
  final reps = await _askPositiveInt(c, 'Reps per set', '10');
  if (reps == null || !c.mounted) return;
  final unit = exercise['unit'] as String;
  final loadText = unit == 'bodyweight'
      ? '0'
      : await prompt(c, 'Starting weight ($unit)', initial: '0');
  if (loadText == null || !c.mounted) return;
  final load = unit == 'bodyweight' ? 0 : minor(loadText);
  if (load == null || load < 0)
    throw StateError('Enter a valid non-negative weight.');
  final position = s
      .rows('template_exercises')
      .where((r) => r['template'] == template['id'])
      .length;
  await s.save('template_exercises', {
    'template': template['id'],
    'exercise': exercise['id'],
    'position': position,
    'target_sets': sets,
    'target_reps': reps,
    'target_load': load,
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
  final weight = unit == 'bodyweight'
      ? 0
      : minor(await prompt(c, 'Starting weight ($unit)',
              initial: decimal(plan['target_load'])) ??
          '');
  if (weight == null || weight < 0)
    throw StateError('Enter a valid non-negative weight.');
  await s.change('template_exercises', plan['id'],
      {'target_sets': sets, 'target_reps': reps, 'target_load': weight});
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

Future<void> editWorkoutDetails(
    BuildContext c, Store s, RowData template) async {
  final name = await prompt(c, 'Routine name', initial: template['name']);
  if (name == null || name.trim().isEmpty || !c.mounted) return;
  final muscles = await prompt(c, 'Target muscle groups',
      initial: template['muscle_groups']);
  if (muscles == null || !c.mounted) return;
  final description = await prompt(c, 'Description (optional)',
      initial: template['description']);
  if (description == null || !c.mounted) return;
  final minutes = await _askPositiveInt(c, 'Estimated duration (minutes)',
      '${template['estimated_minutes'] == 0 ? 45 : template['estimated_minutes']}',
      max: 360);
  if (minutes == null || !c.mounted) return;
  await s.change('workout_templates', template['id'], {
    'name': name.trim(),
    'muscle_groups': muscles.trim(),
    'description': description.trim(),
    'estimated_minutes': minutes,
  });
}

Future<void> startWorkout(BuildContext c, Store s, RowData template) async {
  final planned = s
      .rows('template_exercises')
      .where((r) => r['template'] == template['id'])
      .toList()
    ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
  if (planned.isEmpty) {
    message(c, 'Add your exercises and set targets before starting.');
    return;
  }
  final current =
      s.rows('workout_sessions').where((r) => r['ended'] == null).firstOrNull;
  if (current != null) {
    if (c.mounted) await open<void>(c, WorkoutSessionPage(current['id']));
    return;
  }
  final started = DateTime.now().millisecondsSinceEpoch;
  var sessionId = 0;
  await s.write((t) async {
    sessionId = await t.insert('workout_sessions', {
      'template': template['id'],
      'name': template['name'],
      'weekday': (template['weekday'] as int?) ?? DateTime.now().weekday,
      'day': today,
      'banner_asset': template['banner_asset'],
      'started': started,
      'active_exercise': planned.first['exercise'],
    });
    for (final plan in planned) {
      final exerciseId = plan['exercise'] as int;
      await t.insert('workout_session_exercises', {
        'session': sessionId,
        'exercise': exerciseId,
        'position': plan['position']
      });
      final prior = await t.rawQuery('''SELECT ws.id FROM workout_sessions ws
        JOIN workout_session_exercises se ON se.session=ws.id
        WHERE se.exercise=? AND ws.ended IS NOT NULL ORDER BY ws.started DESC LIMIT 1''',
          [exerciseId]);
      List<RowData> oldSets = [];
      if (prior.isNotEmpty) {
        oldSets = await t.query('workout_sets',
            where: 'session=? AND exercise=?',
            whereArgs: [prior.first['id'], exerciseId],
            orderBy: 'set_no');
      }
      final count = plan['target_sets'] as int;
      for (var i = 0; i < count; i++) {
        final old = i < oldSets.length ? oldSets[i] : null;
        await t.insert('workout_sets', {
          'session': sessionId,
          'exercise': exerciseId,
          'set_no': i + 1,
          'reps': old?['reps'] ?? plan['target_reps'],
          'load': old?['load'] ?? plan['target_load'],
          'started_at': i == 0 && exerciseId == planned.first['exercise']
              ? started
              : null,
        });
      }
    }
  });
  if (c.mounted) await open<void>(c, WorkoutSessionPage(sessionId));
}

class GymDashboard extends ConsumerStatefulWidget {
  const GymDashboard({super.key});
  @override
  ConsumerState<GymDashboard> createState() => _GymDashboardState();
}

class _GymDashboardState extends ConsumerState<GymDashboard> {
  int section = 0;
  String exerciseQuery = '';
  String muscleFilter = 'All';
  String equipmentFilter = 'All';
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
                  '$plans.length exercises · ${workout['estimated_minutes'] as int > 0 ? '${workout['estimated_minutes']} min' : '$setCount sets'}'),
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

    final exercises =
        s.rows('exercise_catalog').where((r) => r['archived'] == 0).toList();
    final muscleGroups = exercises
        .map((e) => e['muscle_group'] as String? ?? 'General')
        .where((m) => m != 'General')
        .toSet()
        .toList()
      ..sort();
    final equipmentGroups = exercises
        .map((e) => (e['equipment'] as String? ?? '').trim())
        .where((v) => v.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final muscleFilters = ['All', ...muscleGroups];
    final equipmentFilters = ['All', ...equipmentGroups];
    final visibleExercises = exercises.where((e) {
      final name = (e['name'] as String).toLowerCase();
      final equipment = (e['equipment'] as String? ?? '').trim();
      final muscle = e['muscle_group'] as String? ?? 'General';
      return name.contains(exerciseQuery.toLowerCase()) &&
          (muscleFilter == 'All' || muscle == muscleFilter) &&
          (equipmentFilter == 'All' || equipment == equipmentFilter);
    }).toList();
    final history = s
        .rows('workout_sessions')
        .where((r) => r['ended'] != null)
        .toList()
      ..sort((a, b) => (b['ended'] as int).compareTo(a['ended'] as int));

    return feed([
      if (_recoveredImagePath != null)
        panel(c, [
          heading('Image saved from a previous selection'),
          const Text('Preview it, then attach it to a routine or exercise.'),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: () => guard(c, _resolveRecoveredImage),
            icon: const Icon(Icons.image_outlined),
            label: const Text('Review recovered image'),
          ),
        ]),
      Padding(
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
      ),
      if (section == 0) workoutSection(),
      if (section == 1)
        panel(c, [
          Text('Exercise library',
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
                onPressed: () => guard(c, () => createExercise(c, s)),
                icon: const Icon(Icons.add),
                label: const Text('Create custom exercise')),
          ),
          TextField(
            decoration: const InputDecoration(
              hintText: 'Search exercises...',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => exerciseQuery = value.trim()),
          ),
          const SizedBox(height: 8),
          filters(muscleFilters, muscleFilter,
              (v) => setState(() => muscleFilter = v)),
          filters(equipmentFilters, equipmentFilter,
              (v) => setState(() => equipmentFilter = v)),
          if (exercises.isEmpty)
            note(
                'No exercises are available yet. Create a custom exercise to get started.'),
          if (exercises.isNotEmpty && visibleExercises.isEmpty)
            note('No exercises match these filters.'),
          for (final e in visibleExercises)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: workoutImageThumbnail(e['image_asset']),
              title: Text(e['name']),
              subtitle: Text(
                  '${e['muscle_group'] ?? 'General'} · ${e['equipment'].toString().isEmpty ? 'Exercise' : e['equipment']}'),
              trailing: PopupMenuButton<String>(
                tooltip: 'Exercise options',
                onSelected: (value) => guard(c, () async {
                  if (value == 'progress') {
                    await open<void>(c, ExerciseProgress(e['id']));
                  } else if (value == 'gallery' || value == 'camera') {
                    await _saveImageForRecord(
                      c,
                      s,
                      table: 'exercise_catalog',
                      id: e['id'],
                      column: 'image_asset',
                      camera: value == 'camera',
                    );
                  } else if (value == 'remove') {
                    await _removeImageFromRecord(
                      s,
                      table: 'exercise_catalog',
                      id: e['id'],
                      column: 'image_asset',
                    );
                  }
                }),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'progress', child: Text('View progress')),
                  const PopupMenuItem(
                      value: 'gallery', child: Text('Choose image')),
                  const PopupMenuItem(
                      value: 'camera', child: Text('Take photo')),
                  if ((e['image_asset'] as String? ?? '').isNotEmpty)
                    const PopupMenuItem(
                        value: 'remove', child: Text('Remove image')),
                ],
              ),
              onTap: () => open<void>(c, ExerciseProgress(e['id'])),
            ),
        ]),
      if (section == 2)
        panel(c, [
          heading('Workout history'),
          if (history.isEmpty) note('Completed workouts will appear here.'),
          for (final session in history.take(30))
            Builder(builder: (_) {
              final sets = s
                  .rows('workout_sets')
                  .where((r) => r['session'] == session['id'])
                  .toList();
              final elapsed =
                  (((session['ended'] as int) - (session['started'] as int)) ~/
                          60000)
                      .clamp(0, 10080);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                    backgroundColor: Color(0x2216a34a),
                    foregroundColor: green,
                    child: Icon(Icons.check)),
                title: Text(session['name']),
                subtitle: Text(
                    '${session['day']} · ${sets.length} sets · $elapsed min'),
              );
            }),
        ]),
      if (section == 3)
        panel(c, [
          heading('Exercise progress'),
          if (exercises.isEmpty)
            note('Progress appears after you complete sets.'),
          for (final e in exercises)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading:
                  const CircleAvatar(child: Icon(Icons.show_chart, size: 18)),
              title: Text(e['name']),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => open<void>(c, ExerciseProgress(e['id'])),
            ),
        ]),
    ]);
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
                  onTap: () async {
                    final routines = s.rows('workout_templates').toList();
                    String label(RowData r) => '${r['name']} (#${r['id']})';
                    final options = <String>[
                      'Rest',
                      'Create new routine',
                      ...routines.map(label)
                    ];
                    final choice = await choose(
                        c, 'Assign ${workoutDayName(day)}', options);
                    if (choice == null || !c.mounted) return;
                    if (choice == 'Rest') {
                      await s.write((t) async {
                        await t.delete('workout_schedule',
                            where: 'weekday=?', whereArgs: [day]);
                        await t.insert('workout_schedule',
                            {'weekday': day, 'template': null, 'rest': 1});
                      });
                    } else if (choice == 'Create new routine') {
                      final created = await createWorkoutRoutine(c, s,
                          assignedWeekday: day);
                      if (created != null && c.mounted)
                        await open<void>(c, WorkoutPlanPage(created['id']));
                    } else {
                      final selected =
                          routines.firstWhere((r) => label(r) == choice);
                      await s.write((t) async {
                        await t.delete('workout_schedule',
                            where: 'weekday=?', whereArgs: [day]);
                        await t.insert('workout_schedule', {
                          'weekday': day,
                          'template': selected['id'],
                          'rest': 0
                        });
                      });
                    }
                  },
                );
              }),
          ]),
          panel(c, [
            heading('Exercise library',
                action: FilledButton.tonalIcon(
                    onPressed: () => createExercise(c, s),
                    icon: const Icon(Icons.add),
                    label: const Text('Add'))),
            if (s.rows('exercise_catalog').isEmpty)
              note(
                  'Add your exercises once, then select them in any day’s routine.'),
            for (final e
                in s.rows('exercise_catalog').where((e) => e['archived'] == 0))
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: workoutImageThumbnail(e['image_asset']),
                  title: Text(e['name']),
                  subtitle: Text(
                      '${e['equipment'].isEmpty ? 'Exercise' : e['equipment']} · ${e['unit']}'),
                  trailing: IconButton(
                      tooltip: 'Progress',
                      icon: const Icon(Icons.show_chart),
                      onPressed: () =>
                          open<void>(c, ExerciseProgress(e['id'])))),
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
                    guard(c, () => editWorkoutDetails(c, s, template)),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit routine details')),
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
                    onPressed: () => addExerciseToWorkout(c, s, template),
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
                  return const SizedBox.shrink(key: ValueKey('missing'));
                final load = ex['unit'] == 'bodyweight'
                    ? 'Bodyweight'
                    : '${decimal(plan['target_load'])} ${ex['unit']}';
                return ListTile(
                  key: ValueKey(plan['id']),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.drag_handle),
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
                                child: Text('Edit sets, reps and weight')),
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

class WorkoutSessionPage extends ConsumerStatefulWidget {
  const WorkoutSessionPage(this.sessionId, {super.key});
  final int sessionId;
  @override
  ConsumerState<WorkoutSessionPage> createState() => _WorkoutSessionState();
}

class _WorkoutSessionState extends ConsumerState<WorkoutSessionPage> {
  Timer? ticker;
  final reps = <int, TextEditingController>{};
  final loads = <int, TextEditingController>{};
  bool busy = false;
  bool restCompletionPending = false;
  @override
  void initState() {
    super.initState();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      final s = ref.read(storeProvider);
      final session = s
          .rows('workout_sessions')
          .where((r) => r['id'] == widget.sessionId)
          .firstOrNull;
      final restUntil = session?['rest_until'] as int?;
      if (session != null &&
          restUntil != null &&
          restUntil <= DateTime.now().millisecondsSinceEpoch &&
          !restCompletionPending) {
        unawaited(guard(context, () => _finishRest(s, session)));
      }
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    for (final c in reps.values) {
      c.dispose();
    }
    for (final c in loads.values) {
      c.dispose();
    }
    super.dispose();
  }

  void hydrate(Iterable<RowData> rows) {
    for (final r in rows) {
      final id = r['id'] as int;
      reps.putIfAbsent(id, () => TextEditingController(text: '${r['reps']}'));
      loads.putIfAbsent(
          id, () => TextEditingController(text: decimal(r['load'])));
    }
  }

  Future<bool> _saveInputs(Store s, List<RowData> rows) async {
    final values = <int, ({int reps, int load})>{};
    for (final row in rows.where((r) => r['completed_at'] == null)) {
      final id = row['id'] as int;
      final rep = int.tryParse(reps[id]?.text ?? '');
      final load = minor(loads[id]?.text ?? '');
      if (rep == null || rep < 1 || load == null || load < 0) {
        message(context,
            'Enter valid reps and a non-negative weight for every unfinished set.');
        return false;
      }
      values[id] = (reps: rep, load: load);
    }
    await s.write((t) async {
      for (final e in values.entries) {
        await t.update(
            'workout_sets', {'reps': e.value.reps, 'load': e.value.load},
            where: 'id=?', whereArgs: [e.key]);
      }
    });
    return true;
  }

  Future<void> _finishRest(Store s, RowData session) async {
    if (restCompletionPending) return;
    restCompletionPending = true;
    final now = DateTime.now().millisecondsSinceEpoch;
    final exerciseId = session['active_exercise'] as int?;
    try {
      await s.write((t) async {
        if (exerciseId != null) {
          final next = await t.query(
            'workout_sets',
            where: 'session=? AND exercise=? AND completed_at IS NULL',
            whereArgs: [widget.sessionId, exerciseId],
            orderBy: 'set_no',
            limit: 1,
          );
          if (next.isNotEmpty && next.first['started_at'] == null) {
            await t.update(
              'workout_sets',
              {'started_at': now},
              where: 'id=?',
              whereArgs: [next.first['id']],
            );
          }
        }
        await t.update(
          'workout_sessions',
          {'rest_until': null},
          where: 'id=?',
          whereArgs: [widget.sessionId],
        );
      });
    } finally {
      restCompletionPending = false;
    }
  }

  Future<void> _selectExercise(
      Store s, RowData session, List<RowData> allSets, int exerciseId) async {
    if (session['active_exercise'] == exerciseId) return;
    if (session['rest_until'] != null) {
      await _finishRest(s, session);
      if (!mounted) return;
    }
    if (!await _saveInputs(s, allSets) || !mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await s.write((t) async {
      final activeId = session['active_exercise'] as int?;
      if (activeId != null) {
        final running = allSets
            .where((r) =>
                r['exercise'] == activeId &&
                r['completed_at'] == null &&
                r['started_at'] != null)
            .firstOrNull;
        if (running != null) {
          final seconds = (running['elapsed_seconds'] as int) +
              ((now - (running['started_at'] as int)) ~/ 1000)
                  .clamp(0, 86400)
                  .toInt();
          await t.update(
              'workout_sets', {'elapsed_seconds': seconds, 'started_at': null},
              where: 'id=?', whereArgs: [running['id']]);
        }
      }
      final next = allSets
          .where(
              (r) => r['exercise'] == exerciseId && r['completed_at'] == null)
          .toList()
        ..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
      if (next.isNotEmpty && next.first['started_at'] == null)
        await t.update('workout_sets', {'started_at': now},
            where: 'id=?', whereArgs: [next.first['id']]);
      await t.update('workout_sessions', {'active_exercise': exerciseId},
          where: 'id=?', whereArgs: [widget.sessionId]);
    });
  }

  Future<void> _completeSet(Store s, RowData session, List<RowData> allSets,
      List<RowData> exerciseOrder, RowData activeSet) async {
    if (!await _saveInputs(s, allSets) || !mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final currentId = activeSet['exercise'] as int;
    final activeStarted = activeSet['started_at'] as int? ?? now;
    final elapsed = (activeSet['elapsed_seconds'] as int) +
        ((now - activeStarted) ~/ 1000).clamp(0, 86400).toInt();
    final currentSets = allSets
        .where((r) => r['exercise'] == currentId)
        .toList()
      ..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int));
    final nextSet = currentSets
        .where((r) => r['completed_at'] == null && r['id'] != activeSet['id'])
        .firstOrNull;
    RowData? nextExercise;
    if (nextSet == null) {
      final currentIndex =
          exerciseOrder.indexWhere((r) => r['exercise'] == currentId);
      final after = [
        ...exerciseOrder.skip(currentIndex + 1),
        ...exerciseOrder.take(currentIndex + 1)
      ];
      for (final item in after) {
        if (allSets.any((r) =>
            r['exercise'] == item['exercise'] &&
            r['completed_at'] == null &&
            r['id'] != activeSet['id'])) {
          nextExercise = item;
          break;
        }
      }
    }
    await s.write((t) async {
      await t.update('workout_sets',
          {'completed_at': now, 'elapsed_seconds': elapsed, 'started_at': null},
          where: 'id=?', whereArgs: [activeSet['id']]);
      await t.update(
        'workout_sessions',
        {
          'rest_until': nextSet != null || nextExercise != null
              ? now + const Duration(seconds: 60).inMilliseconds
              : null,
          if (nextExercise != null) 'active_exercise': nextExercise['exercise'],
        },
        where: 'id=?',
        whereArgs: [widget.sessionId],
      );
    });
  }

  Future<void> _changeBanner(Store s, RowData session) async {
    final oldSessionPath = session['banner_asset'] as String?;
    await _saveImageForRecord(
      context,
      s,
      table: 'workout_sessions',
      id: widget.sessionId,
      column: 'banner_asset',
      camera: false,
    );
    final sessionPath = s
        .rows('workout_sessions')
        .where((row) => row['id'] == widget.sessionId)
        .firstOrNull?['banner_asset'];
    if (sessionPath == null || sessionPath == oldSessionPath) return;
    final templateId = session['template'] as int?;
    if (templateId == null) return;
    final oldTemplatePath = s
        .rows('workout_templates')
        .where((row) => row['id'] == templateId)
        .firstOrNull?['banner_asset'] as String?;
    await s.change('workout_templates', templateId, {
      'banner_asset': sessionPath,
    });
    await _deleteImageWhenUnused(s, oldTemplatePath);
  }

  @override
  Widget build(BuildContext c) {
    final s = ref.watch(storeProvider);
    final session = s
        .rows('workout_sessions')
        .where((r) => r['id'] == widget.sessionId)
        .firstOrNull;
    if (session == null)
      return screen('Workout',
          feed([note('This workout session is no longer available.')]));
    final finished = session['ended'] != null;
    final order = s
        .rows('workout_session_exercises')
        .where((r) => r['session'] == widget.sessionId)
        .toList()
      ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
    final allSets = s
        .rows('workout_sets')
        .where((r) => r['session'] == widget.sessionId)
        .toList();
    hydrate(allSets);
    final activeExercise = session['active_exercise'] as int?;
    final selectedExercise =
        order.where((r) => r['exercise'] == activeExercise).firstOrNull ??
            order.firstOrNull;
    final exerciseId = selectedExercise?['exercise'] as int?;
    final selectedIndex =
        selectedExercise == null ? -1 : order.indexOf(selectedExercise);
    final exercise = exerciseId == null
        ? null
        : s
            .rows('exercise_catalog')
            .where((e) => e['id'] == exerciseId)
            .firstOrNull;
    final exerciseSets = exerciseId == null
        ? <RowData>[]
        : (allSets.where((r) => r['exercise'] == exerciseId).toList()
          ..sort((a, b) => (a['set_no'] as int).compareTo(b['set_no'] as int)));
    final activeSet =
        exerciseSets.where((r) => r['completed_at'] == null).firstOrNull;
    final started = session['started'] as int;
    final ended = session['ended'] as int?;
    final elapsed =
        (((ended ?? DateTime.now().millisecondsSinceEpoch) - started) ~/ 1000)
            .clamp(0, 7 * 86400)
            .toInt();
    final restUntil = session['rest_until'] as int?;
    final isResting = !finished &&
        restUntil != null &&
        restUntil > DateTime.now().millisecondsSinceEpoch;
    final completedSets =
        allSets.where((r) => r['completed_at'] != null).length;
    final totalSets = allSets.length;
    final completedExercises = order
        .where((e) => allSets
            .where((r) => r['exercise'] == e['exercise'])
            .every((r) => r['completed_at'] != null))
        .length;

    Future<void> saveProgress() async {
      if (busy) return;
      setState(() => busy = true);
      try {
        if (await _saveInputs(s, allSets) && c.mounted) {
          message(c, 'Progress saved. The workout timer is still running.');
        }
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }

    Future<void> finishWorkout() async {
      if (busy) return;
      setState(() => busy = true);
      try {
        if (!await confirm(c, 'Finish this workout?',
            'The automatic timer will stop and your completed sets and workout duration will be saved.')) {
          return;
        }
        if (!c.mounted || !await _saveInputs(s, allSets)) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        final current = allSets
            .where((r) =>
                r['exercise'] == session['active_exercise'] &&
                r['completed_at'] == null &&
                r['started_at'] != null)
            .firstOrNull;
        await s.write((t) async {
          if (current != null) {
            final setSeconds = (current['elapsed_seconds'] as int) +
                ((now - (current['started_at'] as int)) ~/ 1000)
                    .clamp(0, 86400)
                    .toInt();
            await t.update('workout_sets',
                {'elapsed_seconds': setSeconds, 'started_at': null},
                where: 'id=?', whereArgs: [current['id']]);
          }
          await t.update('workout_sessions', {'ended': now, 'rest_until': null},
              where: 'id=?', whereArgs: [widget.sessionId]);
        });
        if (c.mounted) {
          await Navigator.pushReplacement<void, void>(
            c,
            MaterialPageRoute(
              builder: (_) => WorkoutSummaryPage(widget.sessionId),
            ),
          );
        }
      } finally {
        if (mounted) setState(() => busy = false);
      }
    }

    return Scaffold(
      appBar: AppBar(
          title: Text(
              '${session['name']} · ${workoutDayName(session['weekday'])}')),
      body: SafeArea(
          child: feed([
        panel(c, [
          Stack(alignment: Alignment.bottomRight, children: [
            workoutBanner(session['banner_asset']),
            Padding(
                padding: const EdgeInsets.all(8),
                child: FilledButton.tonalIcon(
                    onPressed: finished
                        ? null
                        : () => guard(c, () => _changeBanner(s, session)),
                    icon: const Icon(Icons.upload_file_outlined),
                    label: const Text('Upload banner')))
          ]),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.timer_outlined, color: green),
            const SizedBox(width: 8),
            Text(_durationText(elapsed),
                style: Theme.of(c)
                    .textTheme
                    .headlineMedium
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ]),
          const Text('Timer tracks automatically until you finish.'),
          const SizedBox(height: 10),
          Text(
              '$completedExercises of ${order.length} exercises · $completedSets of $totalSets sets'),
          const SizedBox(height: 6),
          LinearProgressIndicator(
              value: totalSets == 0 ? 0 : completedSets / totalSets,
              color: green,
              minHeight: 7,
              borderRadius: BorderRadius.circular(8)),
        ]),
        if (exercise != null)
          panel(c, [
            if ((exercise['image_asset'] as String? ?? '').isNotEmpty) ...[
              GestureDetector(
                onTap: () => open<void>(
                  c,
                  WorkoutImageViewer(
                    exercise['image_asset'],
                    title: 'Exercise image',
                  ),
                ),
                child: workoutBanner(exercise['image_asset']),
              ),
              const SizedBox(height: 8),
            ],
            heading(exercise['name'],
                action: IconButton(
                    tooltip: 'Exercise progress',
                    onPressed: () =>
                        open<void>(c, ExerciseProgress(exercise['id'])),
                    icon: const Icon(Icons.show_chart))),
            if (exercise['equipment'].toString().isNotEmpty)
              note('${exercise['equipment']} · ${exercise['unit']}'),
            if (isResting)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: green.withAlpha(18),
                    borderRadius: BorderRadius.circular(14)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.hourglass_bottom, color: green),
                      const SizedBox(width: 8),
                      Text(
                          'Rest · ${((restUntil - DateTime.now().millisecondsSinceEpoch) / 1000).ceil()} sec'),
                      TextButton(
                        onPressed: () =>
                            guard(c, () => _finishRest(s, session)),
                        child: const Text('Skip'),
                      ),
                    ]),
              ),
            if (activeSet != null && !finished)
              Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: green.withAlpha(18),
                      borderRadius: BorderRadius.circular(14)),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.timer, color: green),
                        const SizedBox(width: 8),
                        Text(
                            'Set ${activeSet['set_no']} time · ${_durationText((activeSet['elapsed_seconds'] as int) + (activeSet['started_at'] == null ? 0 : ((DateTime.now().millisecondsSinceEpoch - (activeSet['started_at'] as int)) ~/ 1000)))}',
                            style: const TextStyle(fontWeight: FontWeight.w700))
                      ])),
            for (final set in exerciseSets)
              _WorkoutSetRow(
                row: set,
                repController: reps[set['id']]!,
                loadController: loads[set['id']]!,
                unit: exercise['unit'],
                isActive: set['id'] == activeSet?['id'],
                readOnly: finished || set['completed_at'] != null,
                onComplete: set['id'] == activeSet?['id'] &&
                        !finished &&
                        !isResting
                    ? () => guard(
                        c, () => _completeSet(s, session, allSets, order, set))
                    : null,
              ),
            if (activeSet == null)
              note(
                  'All sets for this exercise are complete. Select another exercise below or finish the workout.'),
          ]),
        if (exerciseId != null && order.length > 1 && selectedIndex >= 0)
          panel(c, [
            OutlinedButton.icon(
              onPressed: finished || selectedIndex == 0
                  ? null
                  : () => guard(
                        c,
                        () => _selectExercise(
                          s,
                          session,
                          allSets,
                          order[selectedIndex - 1]['exercise'],
                        ),
                      ),
              icon: const Icon(Icons.chevron_left),
              label: const Text('Previous'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: finished || selectedIndex == order.length - 1
                  ? null
                  : () => guard(
                        c,
                        () => _selectExercise(
                          s,
                          session,
                          allSets,
                          order[selectedIndex + 1]['exercise'],
                        ),
                      ),
              icon: const Icon(Icons.chevron_right),
              label: const Text('Next'),
            ),
          ]),
        panel(c, [
          heading('Exercises · tap to switch'),
          for (final item in order)
            Builder(builder: (_) {
              final ex = s
                  .rows('exercise_catalog')
                  .where((r) => r['id'] == item['exercise'])
                  .firstOrNull;
              if (ex == null) return const SizedBox.shrink();
              final sets = allSets
                  .where((r) => r['exercise'] == item['exercise'])
                  .toList();
              final done = sets.where((r) => r['completed_at'] != null).length;
              final selected = item['exercise'] == exerciseId;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                    backgroundColor: selected ? green.withAlpha(22) : null,
                    foregroundColor: selected ? green : null,
                    child: Text('${item['position'] + 1}')),
                title: Text(ex['name'],
                    style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.normal)),
                subtitle: Text('$done/${sets.length} sets'),
                trailing: selected
                    ? const Icon(Icons.radio_button_checked, color: green)
                    : const Icon(Icons.chevron_right),
                onTap: finished || selected
                    ? null
                    : () => guard(
                        c,
                        () => _selectExercise(
                            s, session, allSets, item['exercise'])),
              );
            }),
        ]),
      ])),
      bottomNavigationBar: finished
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                            onPressed:
                                busy ? null : () => guard(c, saveProgress),
                            child: const Text('Save progress'))),
                    const SizedBox(height: 8),
                    SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                            onPressed:
                                busy ? null : () => guard(c, finishWorkout),
                            icon: const Icon(Icons.check),
                            label: const Text('Finish workout'))),
                  ]))),
    );
  }
}

class WorkoutSummaryPage extends ConsumerWidget {
  const WorkoutSummaryPage(this.sessionId, {super.key});
  final int sessionId;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final session = s
        .rows('workout_sessions')
        .where((r) => r['id'] == sessionId)
        .firstOrNull;
    if (session == null) {
      return screen(
          'Workout summary', feed([note('Workout summary unavailable.')]));
    }
    final sets =
        s.rows('workout_sets').where((r) => r['session'] == sessionId).toList();
    final completed = sets.where((r) => r['completed_at'] != null).toList();
    final elapsed =
        (((session['ended'] as int) - (session['started'] as int)) ~/ 1000)
            .clamp(0, 7 * 86400);
    final order = s
        .rows('workout_session_exercises')
        .where((r) => r['session'] == sessionId)
        .toList();
    final repetitions =
        completed.fold<int>(0, (total, set) => total + (set['reps'] as int));

    return screen(
        'Workout summary',
        feed([
          panel(c, [
            const Icon(Icons.check_circle, color: green, size: 44),
            const SizedBox(height: 8),
            Text(session['name'],
                textAlign: TextAlign.center,
                style: Theme.of(c).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    )),
            const SizedBox(height: 4),
            Text(session['day'], textAlign: TextAlign.center),
          ]),
          panel(c, [
            heading('Session totals'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.timer_outlined, color: green),
              title: const Text('Duration'),
              trailing: Text(_durationText(elapsed)),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.fitness_center, color: green),
              title: const Text('Exercises'),
              trailing: Text('${order.length}'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.checklist, color: green),
              title: const Text('Sets completed'),
              trailing: Text('${completed.length} / ${sets.length}'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.repeat, color: green),
              title: const Text('Repetitions completed'),
              trailing: Text('$repetitions'),
            ),
          ]),
          FilledButton.icon(
            onPressed: () => Navigator.pop(c),
            icon: const Icon(Icons.check),
            label: const Text('Done'),
          ),
        ]));
  }
}

class _WorkoutSetRow extends StatelessWidget {
  const _WorkoutSetRow(
      {required this.row,
      required this.repController,
      required this.loadController,
      required this.unit,
      required this.isActive,
      required this.readOnly,
      this.onComplete});
  final RowData row;
  final TextEditingController repController, loadController;
  final String unit;
  final bool isActive, readOnly;
  final VoidCallback? onComplete;
  @override
  Widget build(BuildContext c) {
    final done = row['completed_at'] != null;
    final elapsed = _durationText(row['elapsed_seconds'] as int);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: done ? green.withAlpha(18) : null,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: isActive ? green : Theme.of(c).dividerColor,
              width: isActive ? 1.5 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Set ${row['set_no']}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        if (done)
          Row(children: [
            const Icon(Icons.check_circle, color: green, size: 18),
            const SizedBox(width: 4),
            Text('Done · $elapsed')
          ])
        else if (isActive)
          const Text('Current set',
              style: TextStyle(color: green, fontWeight: FontWeight.w700))
        else
          const Text('Up next'),
        const SizedBox(height: 6),
        TextField(
            controller: repController,
            readOnly: readOnly,
            keyboardType: TextInputType.number,
            decoration:
                const InputDecoration(labelText: 'Reps', isDense: true)),
        const SizedBox(height: 8),
        TextField(
            controller: loadController,
            readOnly: readOnly || unit == 'bodyweight',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                labelText: unit == 'bodyweight' ? 'Load' : 'Weight ($unit)',
                isDense: true)),
        if (onComplete != null)
          Align(
            alignment: Alignment.centerRight,
            child: IconButton.filled(
                onPressed: onComplete,
                tooltip: 'Complete set',
                icon: const Icon(Icons.check)),
          ),
      ]),
    );
  }
}

class ExerciseProgress extends ConsumerWidget {
  const ExerciseProgress(this.exerciseId, {super.key});
  final int exerciseId;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final s = ref.watch(storeProvider);
    final exercise = s
        .rows('exercise_catalog')
        .where((r) => r['id'] == exerciseId)
        .firstOrNull;
    if (exercise == null)
      return screen('Exercise progress', feed([note('Exercise not found.')]));
    final sessions = s
        .rows('workout_sessions')
        .where((session) =>
            session['ended'] != null &&
            s.rows('workout_session_exercises').any((e) =>
                e['session'] == session['id'] && e['exercise'] == exerciseId))
        .toList()
      ..sort((a, b) => (a['started'] as int).compareTo(b['started'] as int));
    final points = <FlSpot>[];
    for (var i = 0; i < sessions.length; i++) {
      final sets = s
          .rows('workout_sets')
          .where((r) =>
              r['session'] == sessions[i]['id'] && r['exercise'] == exerciseId)
          .toList();
      if (sets.isNotEmpty)
        points.add(FlSpot(
            i.toDouble(),
            sets.map((r) => r['load'] as int).reduce((a, b) => a > b ? a : b) /
                100));
    }
    return screen(
        '${exercise['name']} progress',
        feed([
          panel(c, [
            if ((exercise['image_asset'] as String? ?? '').isNotEmpty) ...[
              GestureDetector(
                onTap: () => open<void>(
                    c,
                    WorkoutImageViewer(
                      exercise['image_asset'],
                      title: 'Exercise image',
                    )),
                child: workoutBanner(exercise['image_asset']),
              ),
              const SizedBox(height: 8),
            ],
            heading(
              'Weight over completed sessions',
              action: PopupMenuButton<String>(
                tooltip: 'Exercise image',
                onSelected: (value) => guard(c, () async {
                  if (value == 'gallery' || value == 'camera') {
                    await _saveImageForRecord(
                      c,
                      s,
                      table: 'exercise_catalog',
                      id: exerciseId,
                      column: 'image_asset',
                      camera: value == 'camera',
                    );
                  } else if (value == 'remove') {
                    await _removeImageFromRecord(
                      s,
                      table: 'exercise_catalog',
                      id: exerciseId,
                      column: 'image_asset',
                    );
                  }
                }),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'gallery', child: Text('Choose image')),
                  const PopupMenuItem(
                      value: 'camera', child: Text('Take photo')),
                  if ((exercise['image_asset'] as String? ?? '').isNotEmpty)
                    const PopupMenuItem(
                        value: 'remove', child: Text('Remove image')),
                ],
              ),
            ),
            if (points.isEmpty)
              note('Complete a workout with this exercise to start the chart.'),
            if (points.isNotEmpty)
              SizedBox(
                  height: 210,
                  child: LineChart(LineChartData(
                      minX: 0,
                      maxX: (points.length - 1).clamp(1, 1 << 20).toDouble(),
                      titlesData: const FlTitlesData(show: false),
                      gridData: const FlGridData(show: false),
                      borderData: FlBorderData(show: false),
                      lineBarsData: [
                        LineChartBarData(
                            spots: points,
                            color: green,
                            barWidth: 3,
                            dotData: const FlDotData(show: true))
                      ])))
          ]),
          panel(c, [
            heading('Recent workouts'),
            for (final session in sessions.reversed.take(12))
              Builder(builder: (_) {
                final sets = s
                    .rows('workout_sets')
                    .where((r) =>
                        r['session'] == session['id'] &&
                        r['exercise'] == exerciseId)
                    .toList();
                return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(session['day']),
                    subtitle: Text('${sets.length} sets'),
                    trailing: Text(
                        '${decimal(sets.map((r) => r['load'] as int).fold<int>(0, (a, b) => a > b ? a : b))} ${exercise['unit']}'));
              })
          ]),
        ]));
  }
}
