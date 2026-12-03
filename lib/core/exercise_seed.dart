part of 'store.dart';

String exerciseNameKey(String name) => name
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

Future<void> _seedExerciseCatalog(DatabaseExecutor db) async {
  final asset = await rootBundle.loadString('assets/exercise_catalog.json');
  final catalog = (jsonDecode(asset) as List).cast<Map<String, dynamic>>();
  final legacy = await rootBundle.loadString('assets/v9.sql');
  final legacyNames = RegExp(r"\('([^']+)','([^']*)','([^']*)','([^']*)',0\)")
      .allMatches(legacy)
      .map((match) => match.group(1)!)
      .toSet();
  final rows = await db.query('exercise_catalog', orderBy: 'id');
  final byName = <String, RowData>{};
  final assigned = <Object?>{};
  for (final row in rows) {
    final name = row['name'] as String;
    byName.putIfAbsent(exerciseNameKey(name), () => row);
    if (row['catalog_key'] != null) assigned.add(row['catalog_key']);
  }

  for (final entry in catalog) {
    final key = entry['id'] as String;
    if (assigned.contains(key)) continue;
    final name = entry['name'] as String;
    final aliases = (entry['aliases'] as List).cast<String>();
    final existing = [name, ...aliases]
        .map((label) => byName[exerciseNameKey(label)])
        .whereType<RowData>()
        .where((row) => row['catalog_key'] == null)
        .firstOrNull;
    final metadata = <String, Object?>{
      'catalog_key': key,
      'built_in': 1,
      'target_regions': jsonEncode(entry['regions']),
      'secondary_groups': jsonEncode(entry['secondary']),
      'aliases': jsonEncode([
        if (existing != null && existing['name'] != name) name,
        ...aliases.where((alias) => alias != existing?['name']),
      ]),
      'tracking_type': entry['tracking'],
    };
    if (existing == null) {
      await db.insert('exercise_catalog', {
        ...metadata,
        'name': name,
        'equipment': entry['equipment'],
        'unit': entry['unit'],
        'muscle_group': entry['group'],
      });
      continue;
    }
    // Keep the original name, equipment, units, and image for existing rows.
    // A custom exercise can already cover a movement from the catalog.
    if (!legacyNames.contains(existing['name'])) metadata['built_in'] = 0;
    await db.update('exercise_catalog', metadata,
        where: 'id=?', whereArgs: [existing['id']]);
  }
}
