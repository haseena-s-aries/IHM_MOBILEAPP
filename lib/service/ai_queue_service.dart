import 'dart:async';
import 'dart:convert';

import 'package:Auras/Db/database_helper.dart';
import 'package:Auras/service/api_service.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// Runs one queued AI request and returns the server JSON.
typedef AiQueueRunner = Future<Map<String, dynamic>> Function(AiQueueItem item);

/// One AI request saved on the phone while offline.
class AiQueueItem {
  static const remark = 'remark';
  static const recommendation = 'recommendation';
  static const photos = 'photos';

  final int id;
  final String kind;
  final int checkpointId;
  final int? surveyJobId;

  /// Shown on the dashboard list, e.g. "S01 · Ladder".
  final String label;

  /// What was sent to the AI (remarks at the time of queuing etc.).
  final Map<String, dynamic> input;

  /// queued | running | ready | failed
  final String status;
  final int attempts;
  final Map<String, dynamic>? result;
  final String? error;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AiQueueItem({
    required this.id,
    required this.kind,
    required this.checkpointId,
    this.surveyJobId,
    this.label = '',
    this.input = const {},
    required this.status,
    this.attempts = 0,
    this.result,
    this.error,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isPending => status == 'queued' || status == 'running';
  bool get isReady => status == 'ready' && result != null;
  bool get isFailed => status == 'failed';

  String get remarks => (input['remarks'] ?? '').toString();
  String get locationRemarks => (input['locationRemarks'] ?? '').toString();

  String get kindName => kind == remark
      ? 'Remark suggestion'
      : kind == recommendation
          ? 'Recommendation'
          : 'Photo check';

  static Map<String, dynamic>? _json(Object? v) {
    if (v is! String || v.isEmpty) return null;
    try {
      final d = jsonDecode(v);
      return d is Map ? Map<String, dynamic>.from(d) : null;
    } catch (_) {
      return null;
    }
  }

  factory AiQueueItem.fromRow(Map<String, Object?> r) => AiQueueItem(
        id: r['id'] as int,
        kind: (r['kind'] ?? '').toString(),
        checkpointId: (r['checkpointId'] as num).toInt(),
        surveyJobId: (r['surveyJobId'] as num?)?.toInt(),
        label: (r['label'] ?? '').toString(),
        input: _json(r['inputJson']) ?? const {},
        status: (r['status'] ?? '').toString(),
        attempts: (r['attempts'] as num?)?.toInt() ?? 0,
        result: _json(r['resultJson']),
        error: r['error'] as String?,
        createdAt: DateTime.tryParse((r['createdAt'] ?? '').toString()) ?? DateTime.now(),
        updatedAt: DateTime.tryParse((r['updatedAt'] ?? '').toString()) ?? DateTime.now(),
      );
}

/// Offline AI queue: AI requests made without internet are saved on the phone
/// and run automatically after the next sync. Results are only shown for
/// review; nothing is applied to the checkpoint without the surveyor.
class AiQueueService {
  AiQueueService._();

  static const table = 'ihm_ai_queue';
  static const maxAttempts = 3;
  static const keepDays = 7;

  /// All queued items (newest first), for badges and the dashboard banner.
  static final ValueNotifier<List<AiQueueItem>> items = ValueNotifier<List<AiQueueItem>>(const []);

  /// Replaceable for tests.
  static Future<Database> Function() database = () => DatabaseHelper.instance.database;
  static AiQueueRunner runner = _runOnServer;

  static bool _running = false;

  static String _now() => DateTime.now().toIso8601String();

  /// Call once at app start: frees items left "running" by a closed app,
  /// removes old ones and loads the list.
  static Future<void> init() async {
    try {
      final db = await database();
      await db.update(table, {'status': 'queued'}, where: 'status = ?', whereArgs: ['running']);
      await cleanup();
    } catch (e) {
      debugPrint('AI queue init failed: $e');
    }
  }

  static Future<void> refresh() async {
    try {
      final db = await database();
      final rows = await db.query(table, orderBy: 'id DESC');
      items.value = rows.map(AiQueueItem.fromRow).toList();
    } catch (e) {
      debugPrint('AI queue load failed: $e');
    }
  }

  /// Latest item of [kind] for a checkpoint, or null.
  static AiQueueItem? latestFor(int checkpointId, String kind) {
    for (final i in items.value) {
      if (i.checkpointId == checkpointId && i.kind == kind) return i;
    }
    return null;
  }

  /// Saves a request; replaces an earlier one of the same kind for the checkpoint.
  static Future<void> enqueue({
    required String kind,
    required int checkpointId,
    int? surveyJobId,
    String label = '',
    Map<String, dynamic> input = const {},
  }) async {
    final db = await database();
    final now = _now();
    await db.transaction((txn) async {
      await txn.delete(table, where: 'kind = ? AND checkpointId = ?', whereArgs: [kind, checkpointId]);
      await txn.insert(table, {
        'kind': kind,
        'checkpointId': checkpointId,
        'surveyJobId': surveyJobId,
        'label': label,
        'inputJson': jsonEncode(input),
        'status': 'queued',
        'attempts': 0,
        'createdAt': now,
        'updatedAt': now,
      });
    });
    await refresh();
  }

  /// Removes an item (used, dismissed or cancelled).
  static Future<void> remove(int id) async {
    final db = await database();
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
    await refresh();
  }

  /// Puts a failed item back in the queue and tries it straight away.
  static Future<void> retry(int id) async {
    final db = await database();
    await db.update(table, {'status': 'queued', 'attempts': 0, 'error': null, 'updatedAt': _now()},
        where: 'id = ?', whereArgs: [id]);
    await refresh();
    unawaited(processQueue());
  }

  /// Removes items not touched for [keepDays] days.
  static Future<void> cleanup() async {
    final db = await database();
    final cutoff = DateTime.now().subtract(const Duration(days: keepDays)).toIso8601String();
    await db.delete(table, where: 'updatedAt < ?', whereArgs: [cutoff]);
    await refresh();
  }

  /// Removes everything (logout).
  static Future<void> clear() async {
    try {
      final db = await database();
      await db.delete(table);
    } catch (_) {}
    items.value = const [];
  }

  /// Runs queued requests one at a time. Called after a successful sync.
  /// Stops at the first "no internet"; other errors are retried up to
  /// [maxAttempts] times (one try per run). Returns the number finished.
  static Future<int> processQueue() async {
    if (_running) return 0;
    _running = true;
    var done = 0;
    try {
      final db = await database();
      final rows = await db.query(table, where: 'status = ?', whereArgs: ['queued'], orderBy: 'id');
      for (final row in rows) {
        final item = AiQueueItem.fromRow(row);
        await db.update(table, {'status': 'running', 'updatedAt': _now()}, where: 'id = ?', whereArgs: [item.id]);
        await refresh();
        try {
          final result = await runner(item);
          await db.update(
            table,
            {'status': 'ready', 'resultJson': jsonEncode(result), 'error': null, 'updatedAt': _now()},
            where: 'id = ?',
            whereArgs: [item.id],
          );
          done++;
        } on AiOfflineException {
          await db.update(table, {'status': 'queued', 'updatedAt': _now()}, where: 'id = ?', whereArgs: [item.id]);
          break;
        } catch (e) {
          final attempts = item.attempts + 1;
          await db.update(
            table,
            {
              'status': attempts >= maxAttempts ? 'failed' : 'queued',
              'attempts': attempts,
              'error': e is AiSuggestionException ? e.message : 'The AI request failed.',
              'updatedAt': _now(),
            },
            where: 'id = ?',
            whereArgs: [item.id],
          );
        }
      }
    } catch (e) {
      debugPrint('AI queue run failed: $e');
    } finally {
      _running = false;
      await refresh();
    }
    return done;
  }

  static Future<Map<String, dynamic>> _runOnServer(AiQueueItem item) {
    final i = item.input;
    String? str(String k) {
      final v = (i[k] ?? '').toString();
      return v.isEmpty ? null : v;
    }

    switch (item.kind) {
      case AiQueueItem.remark:
        return ApiService.fetchRemarkSuggestionJson(
          remarks: item.remarks,
          locationRemarks: item.locationRemarks,
          equipmentName: str('equipmentName'),
          component: str('component'),
          location: str('location'),
          hazardousMaterial: str('hazardousMaterial'),
        );
      case AiQueueItem.recommendation:
        return ApiService.suggestRecommendationJson(
          checkpointId: item.checkpointId,
          remarks: item.remarks,
          locationRemarks: item.locationRemarks,
        );
      case AiQueueItem.photos:
        return ApiService.checkPhotosWithAiJson(item.checkpointId);
    }
    throw AiSuggestionException('Unknown AI request.');
  }
}
