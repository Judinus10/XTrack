part of '../main.dart';

const exerciseRegions = <String, List<String>>{
  'Chest': ['Upper chest', 'Middle chest', 'Lower chest'],
  'Back': ['Lats', 'Upper back', 'Middle back', 'Lower back', 'Trapezius'],
  'Shoulders': ['Front deltoids', 'Side deltoids', 'Rear deltoids'],
  'Biceps': ['Long head', 'Short head', 'Brachialis'],
  'Triceps': ['Long head', 'Lateral head', 'Medial head'],
  'Forearms': ['Wrist flexors', 'Wrist extensors', 'Grip'],
  'Legs': [
    'Quadriceps',
    'Hamstrings',
    'Glutes',
    'Adductors',
    'Abductors',
    'Calves',
    'Tibialis'
  ],
  'Abs and Core': ['Upper abs', 'Lower abs', 'Obliques', 'Deep core'],
  'Cardio': [],
  'Full Body': [],
  'Mobility': [],
  'Custom': [],
};
const exerciseEquipment = [
  'None',
  'Dumbbell',
  'Barbell',
  'EZ Bar',
  'Cable',
  'Machine',
  'Smith Machine',
  'Kettlebell',
  'Resistance Band',
  'Weight Plate',
  'Bodyweight',
  'Treadmill',
  'Exercise Bike',
  'Ab Roller',
  'Other',
];
const exerciseTracking = {
  'weight': 'Weight and repetitions',
  'reps': 'Repetitions only',
  'duration': 'Duration',
  'distance': 'Distance and duration',
  'assisted': 'Assisted weight and repetitions',
};

Map<String, List<String>> _exerciseRegions(RowData row) => (jsonDecode(
        row['target_regions'] as String? ?? '{}') as Map<String, dynamic>)
    .map((group, values) => MapEntry(group, (values as List).cast<String>()));

List<String> _exerciseStrings(RowData row, String field) =>
    (jsonDecode(row[field] as String? ?? '[]') as List).cast<String>();

String _exerciseGroup(RowData row, Map<String, List<String>> regions) {
  final group = row['muscle_group'] as String?;
  if (group == 'Abdominals') return 'Abs and Core';
  if (exerciseRegions['Legs']!.contains(group)) return 'Legs';
  if (group != null && exerciseRegions.containsKey(group)) return group;
  return regions.keys.firstOrNull ?? 'Custom';
}

String _exerciseTrackingType(RowData row) {
  final tracking = row['tracking_type'] as String?;
  if (exerciseTracking.containsKey(tracking)) return tracking!;
  return row['unit'] == 'bodyweight' ? 'reps' : 'weight';
}

String _exerciseEquipmentName(RowData row) {
  final value = (row['equipment'] as String? ?? '').trim();
  if (value.isEmpty) return 'None';
  if (value.toLowerCase() == 'stationary bike') return 'Exercise Bike';
  return exerciseEquipment
          .where((name) => name.toLowerCase() == value.toLowerCase())
          .firstOrNull ??
      value;
}

Widget _exerciseDropdown(String label, String value,
    Map<String, String> options, ValueChanged<String> changed) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: value,
          items: [
            for (final option in options.entries)
              DropdownMenuItem(value: option.key, child: Text(option.value)),
          ],
          onChanged: (value) {
            if (value != null) changed(value);
          },
        ),
      ),
    ),
  );
}

Map<String, String> _sameLabels(Iterable<String> values) =>
    {for (final value in values) value: value};

class ExerciseLibrary extends ConsumerStatefulWidget {
  const ExerciseLibrary(
      {this.header,
      this.excluded,
      this.location = '',
      this.alternativeFor,
      this.single = false,
      super.key});
  final Widget? header;
  final Set<int>? excluded;
  final String location;
  final RowData? alternativeFor;
  final bool single;

  @override
  ConsumerState<ExerciseLibrary> createState() => _ExerciseLibraryState();
}

class _ExerciseLibraryState extends ConsumerState<ExerciseLibrary> {
  final selected = <int>{};
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String query = '', group = '', region = '', equipment = '', tracking = '';
  int section = 0;
  bool favourites = false;
  bool builtInOnly = false;
  late String location = widget.location;
  bool availableOnly = true;

  Future<void> _filters(List<String> equipmentChoices) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(builder: (c, updateSheet) {
        void update(VoidCallback change) {
          setState(change);
          updateSheet(() {});
        }

        final regions = group.isEmpty
            ? exerciseRegions.values.expand((regions) => regions).toSet()
            : exerciseRegions[group]!;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            heading('Exercise filters'),
            _exerciseDropdown(
                'Muscle group',
                group,
                {'': 'All muscle groups', ..._sameLabels(exerciseRegions.keys)},
                (value) => update(() {
                      group = value;
                      region = '';
                    })),
            _exerciseDropdown(
                'Target region',
                region,
                {'': 'All regions', ..._sameLabels(regions)},
                (value) => update(() => region = value)),
            _exerciseDropdown(
                'Equipment',
                equipment,
                {
                  '': 'All equipment',
                  ..._sameLabels({
                    if (equipment.isNotEmpty) equipment,
                    ...equipmentChoices
                  })
                },
                (value) => update(() => equipment = value)),
            _exerciseDropdown(
                'Tracking type',
                tracking,
                {'': 'All tracking types', ...exerciseTracking},
                (value) => update(() => tracking = value)),
            SwitchListTile(
              title: const Text('Favourites only'),
              value: favourites,
              onChanged: (value) => update(() => favourites = value),
            ),
            if (widget.excluded == null)
              SwitchListTile(
                title: const Text('Built-in exercises only'),
                value: builtInOnly && section != 1,
                onChanged: section == 1
                    ? null
                    : (value) => update(() => builtInOnly = value),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Done'),
            ),
          ]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext c) {
    final store = ref.watch(storeProvider);
    final selecting = widget.excluded != null;
    final all = store
        .rows('exercise_catalog')
        .where((row) =>
            row['archived'] == 0 &&
            !(widget.excluded?.contains(row['id']) ?? false))
        .toList()
      ..sort((a, b) => (a['name'] as String)
          .toLowerCase()
          .compareTo((b['name'] as String).toLowerCase()));
    final equipmentChoices = all.map(_exerciseEquipmentName).toSet().toList()
      ..sort();
    final terms = exerciseNameKey(query).split(' ');
    final available = store.homeEquipment;
    final suggestions = widget.alternativeFor == null
        ? <RowData>[]
        : store.recommendedExercises(widget.alternativeFor!,
            location: location == 'home' ||
                    (location.isEmpty && widget.location == 'home')
                ? 'home'
                : 'gym',
            excluded: widget.excluded ?? const {},
            requireEquipment: availableOnly);
    final rank = {
      for (final (index, row) in suggestions.indexed) row['id']: index
    };
    final visible = <(RowData, String, List<String>, String)>[];
    for (final row in all) {
      if (location.isNotEmpty &&
          !locationIncludes(exerciseLocation(row), location)) continue;
      if (location == 'home' &&
          availableOnly &&
          missingHomeEquipment(row, available).isNotEmpty) continue;
      final builtin = row['built_in'] == 1;
      if ((section == 1 && builtin) ||
          (section != 1 && builtInOnly && !builtin)) continue;
      if ((section == 2 || favourites) && row['favourite'] != 1) continue;
      final kit = _exerciseEquipmentName(row);
      if (equipment.isNotEmpty && kit != equipment) continue;
      if (tracking.isNotEmpty && _exerciseTrackingType(row) != tracking)
        continue;
      final regions = _exerciseRegions(row);
      final primary = _exerciseGroup(row, regions);
      final groups = {
        primary,
        ...regions.keys,
        ..._exerciseStrings(row, 'secondary_groups')
      };
      if (group.isNotEmpty && !groups.contains(group)) continue;
      final matchedRegions = group.isEmpty
          ? regions.values.expand((values) => values)
          : regions[group] ?? const <String>[];
      if (region.isNotEmpty && !matchedRegions.contains(region)) continue;
      final searchable = [
        row['name'],
        kit,
        ...groups,
        ...matchedRegions,
        ..._exerciseStrings(row, 'aliases'),
      ].join(' ');
      if (!terms.every(exerciseNameKey(searchable).contains)) continue;
      visible.add((row, primary, matchedRegions.toSet().toList(), kit));
    }
    if (rank.isNotEmpty) {
      visible.sort((a, b) {
        final order = (rank[a.$1['id']] ?? rank.length)
            .compareTo(rank[b.$1['id']] ?? rank.length);
        return order != 0
            ? order
            : (a.$1['name'] as String).compareTo(b.$1['name'] as String);
      });
    }

    final list = CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.header != null) widget.header!,
              if (!selecting) ...[
                heading('Exercise library'),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('All Exercises')),
                      ButtonSegment(value: 1, label: Text('My Exercises')),
                      ButtonSegment(value: 2, label: Text('Favourites')),
                    ],
                    selected: {section},
                    showSelectedIcon: false,
                    onSelectionChanged: (value) =>
                        setState(() => section = value.first),
                  ),
                ),
              ],
              TextField(
                controller: search,
                decoration: const InputDecoration(
                  labelText: 'Search exercises',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) => setState(() => query = value),
              ),
              if (widget.alternativeFor != null)
                note(
                    'Suggestions share training characteristics. Loads and performance records are exercise-specific.'),
              _exerciseDropdown(
                  'Exercise location',
                  location,
                  {
                    '': 'All locations',
                    ...routineLocations,
                  },
                  (value) => setState(() => location = value)),
              if (location == 'home')
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use my available home equipment'),
                  value: availableOnly,
                  onChanged: (value) => setState(() => availableOnly = value),
                ),
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: () => _filters(equipmentChoices),
                  icon: const Icon(Icons.tune),
                  label: Text(group.isNotEmpty ||
                          region.isNotEmpty ||
                          equipment.isNotEmpty ||
                          tracking.isNotEmpty ||
                          favourites ||
                          (builtInOnly && section != 1)
                      ? 'Filters active'
                      : 'Filters'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final id = await open<int>(c, const ExerciseEditor());
                    if (id != null && mounted && selecting) {
                      search.clear();
                      setState(() {
                        if (widget.single) selected.clear();
                        selected.add(id);
                        query = group = region = equipment = tracking = '';
                        favourites = false;
                      });
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: Text(selecting
                      ? 'Create New Exercise'
                      : 'Create custom exercise'),
                ),
              ]),
            ]),
          ),
        ),
        if (visible.isEmpty)
          SliverToBoxAdapter(
              child: Padding(
            padding: const EdgeInsets.all(16),
            child: note('No exercises match your selection.'),
          )),
        SliverList.builder(
          itemCount: visible.length,
          itemBuilder: (c, index) {
            final (row, primary, targets, kit) = visible[index];
            final id = row['id'] as int;
            final missing = missingHomeEquipment(row, available);
            final subtitle = Text([
              if (rank.containsKey(id)) 'Suggested alternative',
              primary,
              ...targets,
              kit,
              routineLocations[exerciseLocation(row)]!,
              if ((location == 'home' || widget.location == 'home') &&
                  missing.isNotEmpty)
                'Additional equipment: ${missing.join(', ')}',
            ].join(' · '));
            void toggle(bool checked) => setState(() {
                  if (checked) {
                    if (widget.single) selected.clear();
                    selected.add(id);
                  } else {
                    selected.remove(id);
                  }
                });
            if (selecting) {
              return CheckboxListTile(
                key: ValueKey(id),
                title: Text(row['name'] as String),
                subtitle: subtitle,
                secondary: workoutImageThumbnail(row['image_asset']),
                value: selected.contains(id),
                onChanged: (checked) => toggle(checked == true),
              );
            }
            return ListTile(
              key: ValueKey(id),
              leading: workoutImageThumbnail(row['image_asset']),
              title: Text(row['name'] as String),
              subtitle: subtitle,
              onTap: () => open<int>(c, ExerciseEditor(exercise: row)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: row['favourite'] == 1
                      ? 'Remove favourite'
                      : 'Add favourite',
                  icon: Icon(row['favourite'] == 1
                      ? Icons.favorite
                      : Icons.favorite_border),
                  onPressed: () => guard(
                      c,
                      () => store.change('exercise_catalog', id,
                          {'favourite': row['favourite'] == 1 ? 0 : 1})),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Exercise options',
                  onSelected: (action) => guard(c, () async {
                    switch (action) {
                      case 'edit':
                        await open<int>(c, ExerciseEditor(exercise: row));
                      case 'progress':
                        await open<void>(c, ExerciseProgress(id));
                      case 'alternatives':
                        await open<void>(c, _ExerciseAlternativesPage(row));
                      case 'gallery':
                      case 'camera':
                        await _saveImageForRecord(c, store,
                            table: 'exercise_catalog',
                            id: id,
                            column: 'image_asset',
                            camera: action == 'camera');
                      case 'removeImage':
                        await _removeImageFromRecord(store,
                            table: 'exercise_catalog',
                            id: id,
                            column: 'image_asset');
                      case 'archive':
                        if (await confirm(c, 'Archive exercise?',
                            'This hides it from the library and future selections. Existing routines and workout history keep it.')) {
                          await store
                              .change('exercise_catalog', id, {'archived': 1});
                        }
                    }
                  }),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                        value: 'edit', child: Text('Edit exercise')),
                    const PopupMenuItem(
                        value: 'progress', child: Text('View progress')),
                    const PopupMenuItem(
                        value: 'alternatives',
                        child: Text('Exercise alternatives')),
                    const PopupMenuItem(
                        value: 'gallery', child: Text('Choose image')),
                    const PopupMenuItem(
                        value: 'camera', child: Text('Take photo')),
                    if ((row['image_asset'] as String? ?? '').isNotEmpty)
                      const PopupMenuItem(
                          value: 'removeImage', child: Text('Remove image')),
                    const PopupMenuItem(
                        value: 'archive', child: Text('Archive exercise')),
                  ],
                ),
              ]),
            );
          },
        ),
      ],
    );
    if (!selecting) return list;
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.single ? 'Replace exercise' : 'Add exercises')),
      body: Column(children: [
        Expanded(child: list),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Text('${selected.length} selected'),
                  FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.pop(c, selected),
                    child:
                        Text(widget.single ? 'Use exercise' : 'Add Selected'),
                  ),
                ]),
          ),
        ),
      ]),
    );
  }
}

class ExerciseEditor extends ConsumerStatefulWidget {
  const ExerciseEditor({this.exercise, super.key});
  final RowData? exercise;

  @override
  ConsumerState<ExerciseEditor> createState() => _ExerciseEditorState();
}

class _ExerciseEditorState extends ConsumerState<ExerciseEditor> {
  final form = GlobalKey<FormState>();
  late final TextEditingController name, customEquipment;
  late String group, equipment, tracking, unit, image;
  late String location, movement;
  late final Map<String, List<String>> regions;
  late final Set<String> secondary;
  String? pendingImage;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final row = widget.exercise ?? {};
    location = exerciseLocation(row);
    movement = row['movement_pattern'] as String? ?? '';
    name = TextEditingController(text: row['name'] as String?);
    final kit = _exerciseEquipmentName(row);
    equipment = exerciseEquipment.contains(kit) ? kit : 'Other';
    customEquipment = TextEditingController(
        text: equipment == 'Other' && kit != 'Other' ? kit : '');
    regions = _exerciseRegions(row);
    group = _exerciseGroup(row, regions);
    final legacyRegion = row['muscle_group'];
    if (legacyRegion is String &&
        exerciseRegions['Legs']!.contains(legacyRegion)) {
      regions.putIfAbsent('Legs', () => [legacyRegion]);
    }
    secondary = _exerciseStrings(row, 'secondary_groups').toSet()
      ..remove(group);
    tracking = _exerciseTrackingType(row);
    unit = switch (row['unit']) {
      'lb' => 'lb',
      'bodyweight' => 'bodyweight',
      _ => 'kg'
    };
    image = row['image_asset'] as String? ?? '';
  }

  @override
  void dispose() {
    name.dispose();
    customEquipment.dispose();
    final unused = pendingImage;
    if (unused != null) unawaited(_deleteManagedImage(unused));
    super.dispose();
  }

  Future<void> _chooseImage() async {
    setState(() => busy = true);
    try {
      final action = await choose(context, 'Exercise image', [
        'Choose from Gallery',
        'Take Photo',
        if (image.isNotEmpty) 'Remove image',
      ]);
      if (!mounted || action == null) return;
      // Clean up the staged selection before opening the native picker again.
      if (pendingImage != null && !await _deleteManagedImage(pendingImage!))
        return;
      if (!mounted) return;
      setState(() {
        if (pendingImage != null)
          image = widget.exercise?['image_asset'] as String? ?? '';
        pendingImage = null;
      });
      if (action == 'Remove image') {
        setState(() => image = '');
        return;
      }
      final path = action == 'Take Photo'
          ? await takeWorkoutBanner(context)
          : await pickWorkoutBanner(context);
      if (!mounted) {
        if (path != null) await _deleteManagedImage(path);
        return;
      }
      if (path != null) setState(() => image = pendingImage = path);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool get weighted => tracking == 'weight' || tracking == 'assisted';

  Future<void> _save() async {
    if (!(form.currentState?.validate() ?? false)) return;
    final store = ref.read(storeProvider);
    final old = widget.exercise;
    final title = name.text.trim();
    final titleKey = exerciseNameKey(title);
    var id = old?['id'] as int?;
    setState(() => busy = true);
    try {
      await store.write((t) async {
        final rows = await t
            .query('exercise_catalog', columns: ['id', 'name', 'aliases']);
        if (rows.any((row) =>
            row['id'] != id &&
            (exerciseNameKey(row['name'] as String) == titleKey ||
                (old?['name'] != title &&
                    _exerciseStrings(row, 'aliases').any(
                        (alias) => exerciseNameKey(alias) == titleKey))))) {
          throw StateError('That exercise is already in your library.');
        }
        final fields = <String, Object?>{
          'name': title,
          if (old != null && old['catalog_key'] != null && old['name'] != title)
            'aliases': jsonEncode({
              ..._exerciseStrings(old, 'aliases'),
              old['name'] as String,
            }.toList()),
          'equipment':
              equipment == 'Other' && customEquipment.text.trim().isNotEmpty
                  ? customEquipment.text.trim()
                  : equipment,
          'muscle_group': group,
          'target_regions': jsonEncode({
            group: regions[group] ?? <String>[],
            for (final other in secondary)
              if (regions.containsKey(other)) other: regions[other],
          }),
          'secondary_groups': jsonEncode(secondary.toList()),
          'tracking_type': tracking,
          'unit': weighted ? unit : (old?['unit'] ?? 'bodyweight'),
          'image_asset': image,
          'training_location': location,
          'movement_pattern': movement.trim(),
        };
        if (id == null) {
          id = await t.insert('exercise_catalog', fields);
        } else {
          await t.update('exercise_catalog', fields,
              where: 'id=?', whereArgs: [id]);
        }
      });
      final attached = pendingImage;
      pendingImage = null;
      if (attached != null && mounted)
        await _acknowledgeImageAttachment(context, attached);
      if (image != old?['image_asset']) {
        await _deleteImageWhenUnused(store, old?['image_asset'] as String?);
      }
      if (mounted) Navigator.pop(context, id);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => PopScope(
        canPop: !busy,
        child: Scaffold(
          appBar: AppBar(
              title: Text(widget.exercise == null
                  ? 'Create exercise'
                  : 'Edit exercise')),
          body: Form(
            key: form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ListTile(
                  leading: workoutImageThumbnail(image),
                  title: const Text('Exercise image (optional)'),
                  trailing: const Icon(Icons.add_a_photo_outlined),
                  onTap: busy ? null : () => guard(c, _chooseImage),
                ),
                TextFormField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Exercise name'),
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter an exercise name'
                      : null,
                ),
                const SizedBox(height: 12),
                _exerciseDropdown(
                    'Training location',
                    location,
                    routineLocations,
                    (value) => setState(() => location = value)),
                TextFormField(
                  initialValue: movement,
                  decoration: const InputDecoration(
                      labelText: 'Movement pattern (optional)'),
                  onChanged: (value) => movement = value,
                ),
                _exerciseDropdown(
                    'Equipment',
                    equipment,
                    _sameLabels(exerciseEquipment),
                    (value) => setState(() => equipment = value)),
                if (equipment == 'Other')
                  TextField(
                      controller: customEquipment,
                      decoration: const InputDecoration(
                          labelText: 'Custom equipment (optional)')),
                _exerciseDropdown(
                    'Primary muscle group',
                    group,
                    _sameLabels(exerciseRegions.keys),
                    (value) => setState(() {
                          group = value;
                          secondary.remove(value);
                        })),
                if (exerciseRegions[group]!.isNotEmpty) ...[
                  heading('Target muscle regions'),
                  Wrap(spacing: 6, children: [
                    for (final region in exerciseRegions[group]!)
                      FilterChip(
                        label: Text(region),
                        selected: regions[group]?.contains(region) ?? false,
                        onSelected: (checked) => setState(() {
                          final targets = regions.putIfAbsent(group, () => []);
                          if (checked) {
                            targets.add(region);
                          } else {
                            targets.remove(region);
                          }
                        }),
                      ),
                  ]),
                ],
                heading('Secondary muscle groups'),
                Wrap(spacing: 6, children: [
                  for (final other
                      in exerciseRegions.keys.where((other) => other != group))
                    FilterChip(
                      label: Text(other),
                      selected: secondary.contains(other),
                      onSelected: (checked) => setState(() {
                        if (checked) {
                          secondary.add(other);
                        } else {
                          secondary.remove(other);
                        }
                      }),
                    ),
                ]),
                const SizedBox(height: 12),
                _exerciseDropdown('Tracking type', tracking, exerciseTracking,
                    (value) => setState(() => tracking = value)),
                if (weighted)
                  _exerciseDropdown(
                      'Weight unit',
                      unit,
                      const {
                        'kg': 'kg',
                        'lb': 'lb',
                        'bodyweight': 'Bodyweight'
                      },
                      (value) => setState(() => unit = value)),
                FilledButton(
                  onPressed: busy ? null : () => guard(c, _save),
                  child: Text(busy ? 'Please wait…' : 'Save Exercise'),
                ),
              ],
            ),
          ),
        ),
      );
}
