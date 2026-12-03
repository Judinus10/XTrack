part of 'store.dart';

const _maxReceiptBytes = 8 * 1024 * 1024;
const financeBackupLimit = 32 * 1024 * 1024;

Map<String, List<RowData>> _backupRows(Map incoming) => {
      for (final entry in incoming.entries)
        if (entry.key is String && entry.value is List)
          entry.key as String: [
            for (final row in entry.value as List)
              Map<String, Object?>.from(row as Map),
          ],
    };

void _visitBackupReceipts(
    Map<String, List<RowData>> records, String? Function(String) visit) {
  void update(RowData row) {
    final path = row['receipt'];
    if (path is String && path.isNotEmpty) row['receipt'] = visit(path);
  }

  for (final tx in records['transactions'] ?? <RowData>[]) {
    update(tx);
  }
  for (final row in records['deleted_records'] ?? <RowData>[]) {
    if (row['source'] != 'transactions') continue;
    final bundle = jsonDecode(row['payload'] as String) as Map;
    final transactions = bundle['transactions'] as List? ?? [];
    for (final tx in transactions) {
      if (tx is Map<String, dynamic>) update(tx);
    }
    row['payload'] = jsonEncode(bundle);
  }
}

typedef ReceiptReader = Future<Uint8List?> Function(String path);
typedef ReceiptWriter = Future<String> Function(Uint8List data);
typedef ReceiptRemover = Future<void> Function(String path);

extension FinanceBackups on Store {
  Future<({RowData backup, int missing})> createFinanceBackup(
      ReceiptReader read) async {
    final records = _backupRows(data);
    final paths = <String>{};
    _visitBackupReceipts(records, (path) {
      paths.add(path);
      return path;
    });
    final images = <String, String?>{};
    var size = utf8.encode(jsonEncode(records)).length;
    var missing = 0;
    for (final path in paths) {
      final bytes = await read(path);
      if (bytes == null) {
        missing++;
        images[path] = null;
        continue;
      }
      if (bytes.isEmpty || bytes.length > _maxReceiptBytes) {
        throw StateError('A receipt exceeds the supported backup image size');
      }
      size += ((bytes.length + 2) ~/ 3) * 4;
      if (size >= financeBackupLimit) throw StateError('Backup exceeds 32 MB');
      images[path] = base64Encode(bytes);
    }
    return (
      backup: {'version': schemaVersion, 'data': records, 'receipts': images},
      missing: missing
    );
  }

  Future<void> restoreFinanceBackup(Object? payload, ReceiptWriter writeImage,
      ReceiptRemover removeImage) async {
    if (payload is! Map ||
        payload['version'] is! int ||
        payload['data'] is! Map) {
      throw const FormatException('Invalid XTrack backup');
    }
    if (payload['version'] < 21 && payload['receipts'] == null) {
      await restore(payload);
      return;
    }
    if (payload['version'] != schemaVersion || payload['receipts'] is! Map) {
      throw const FormatException('Unsupported receipt backup version');
    }
    final rows = _backupRows(payload['data'] as Map);
    if (tables.any((table) => !rows.containsKey(table))) {
      throw const FormatException('Backup is missing a record group');
    }
    final manifest = payload['receipts'] as Map;
    final paths = <String>{};
    _visitBackupReceipts(rows, (path) {
      paths.add(path);
      return path;
    });
    if (manifest.length != paths.length ||
        paths.any((path) => !manifest.containsKey(path))) {
      throw const FormatException('Receipt manifest is incomplete');
    }
    final staged = <String, String?>{};
    var total = 0;
    try {
      for (final path in paths) {
        final entry = manifest[path];
        if (entry == null) {
          staged[path] = null;
          continue;
        }
        if (entry is! String ||
            entry.length > ((_maxReceiptBytes + 2) ~/ 3) * 4) {
          throw const FormatException('Invalid receipt data');
        }
        final bytes = base64Decode(entry);
        total += bytes.length;
        if (bytes.isEmpty ||
            bytes.length > _maxReceiptBytes ||
            total > financeBackupLimit) {
          throw const FormatException('Invalid receipt size');
        }
        final restored = await writeImage(bytes);
        if (restored.isEmpty) throw StateError('Could not restore a receipt');
        staged[path] = restored;
      }
      _visitBackupReceipts(rows, (path) => staged[path]);
      await restore({'version': payload['version'], 'data': rows});
    } catch (_) {
      // A committed restore followed by a refresh failure must keep its files.
      try {
        final referenced = <String>{};
        _visitBackupReceipts({
          'transactions': (await db.query('transactions'))
              .map((r) => Map<String, dynamic>.from(r))
              .toList(),
          'deleted_records': (await db.query('deleted_records'))
              .map((r) => Map<String, dynamic>.from(r))
              .toList(),
        }, (path) {
          referenced.add(path);
          return path;
        });
        for (final path in staged.values.whereType<String>()) {
          if (!referenced.contains(path)) await removeImage(path);
        }
      } catch (_) {
        // Keep staged files if references cannot safely be checked.
      }
      rethrow;
    }
  }
}

Future<void> _validateRestoredFinance(DatabaseExecutor db) async {
  Future<void> requireEmpty(String sql) async {
    if ((await db.rawQuery(sql)).isNotEmpty)
      throw const FormatException(
          'Backup contains inconsistent financial records');
  }

  await requireEmpty('''
    SELECT 1 FROM transactions r LEFT JOIN transactions p ON p.id=r.refundOf
    WHERE r.activity='Refund' AND (p.id IS NULL OR p.kind<>'Expense' OR p.activity IS NOT NULL
      OR r.kind<>'Income' OR p.day>r.day)
    UNION ALL
    SELECT 1 FROM transactions r JOIN transactions p ON p.id=r.refundOf
    GROUP BY p.id HAVING SUM(r.amount)>p.amount
    UNION ALL
    SELECT 1 FROM loans l JOIN repayments r ON r.loan=l.id
    GROUP BY l.id HAVING SUM(r.principal)>l.principal
    LIMIT 1
  ''');
  final categories = {
    for (final row in await db.query('categories')) row['id']: row['kind'],
  };
  final subcategories = {
    for (final row in await db.query('finance_subcategories'))
      row['id']: row['category'],
  };
  for (final row in await db.query('transactions')) {
    _validFinanceDate(row['day'] as String);
    final minute = row['minute'];
    if (minute != null && (minute is! int || minute < 0 || minute >= 1440)) {
      throw const FormatException('Invalid transaction time in backup');
    }
    financeTags(row);
    final splits = financeSplits(row);
    if (splits.isEmpty) continue;
    if (financeKind(row) != 'Expense' ||
        splits.any((split) =>
            split['amount'] is! int ||
            (split['amount'] as int) <= 0 ||
            categories[split['category']] != 'Expense' ||
            (split['subcategory'] != null &&
                subcategories[split['subcategory']] != split['category'])) ||
        splits.fold<int>(0, (sum, split) => sum + (split['amount'] as int)) !=
            row['amount']) {
      throw const FormatException('Invalid expense allocation in backup');
    }
  }
}
