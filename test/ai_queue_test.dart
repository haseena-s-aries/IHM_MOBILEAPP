import 'package:Auras/service/ai_queue_service.dart';
import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_remark_suggestion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _openDb() async {
  final db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false));
  await db.execute('''
    CREATE TABLE ihm_ai_queue (
      id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, checkpointId INTEGER NOT NULL,
      surveyJobId INTEGER, label TEXT, inputJson TEXT NOT NULL, status TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0, resultJson TEXT, error TEXT,
      createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL)''');
  return db;
}

const _suggestionJson = {
  'suggestedRemarks': 'Rust/corrosion observed on the ladder.',
  'suggestedLocationRemarks': '',
  'finding': {'severity': 'Medium', 'requiresFollowUp': true},
  'model': 'test',
};

void main() {
  sqfliteFfiInit();
  late Database db;

  setUp(() async {
    db = await _openDb();
    AiQueueService.database = () async => db;
    AiQueueService.items.value = const [];
  });
  tearDown(() async => db.close());

  test('queued request runs after sync and becomes ready', () async {
    await AiQueueService.enqueue(
        kind: AiQueueItem.remark, checkpointId: 5, label: 'S01 · Ladder', input: {'remarks': 'Ladder-il rust undu'});
    expect(AiQueueService.latestFor(5, AiQueueItem.remark)!.isPending, isTrue);

    final seen = <String>[];
    AiQueueService.runner = (item) async {
      seen.add(item.remarks);
      return Map<String, dynamic>.from(_suggestionJson);
    };
    expect(await AiQueueService.processQueue(), 1);
    final item = AiQueueService.latestFor(5, AiQueueItem.remark)!;
    expect(seen, ['Ladder-il rust undu']);
    expect(item.isReady, isTrue);
    expect(item.result!['suggestedRemarks'], 'Rust/corrosion observed on the ladder.');
  });

  test('queuing again replaces the earlier request of the same kind', () async {
    await AiQueueService.enqueue(kind: AiQueueItem.remark, checkpointId: 5, input: {'remarks': 'old'});
    await AiQueueService.enqueue(kind: AiQueueItem.remark, checkpointId: 5, input: {'remarks': 'new'});
    await AiQueueService.enqueue(kind: AiQueueItem.photos, checkpointId: 5);
    expect(AiQueueService.items.value.length, 2);
    expect(AiQueueService.latestFor(5, AiQueueItem.remark)!.remarks, 'new');
  });

  test('no internet stops the run and keeps the items queued', () async {
    await AiQueueService.enqueue(kind: AiQueueItem.remark, checkpointId: 1);
    await AiQueueService.enqueue(kind: AiQueueItem.recommendation, checkpointId: 2);
    var calls = 0;
    AiQueueService.runner = (item) async {
      calls++;
      throw AiOfflineException('needs internet');
    };
    expect(await AiQueueService.processQueue(), 0);
    expect(calls, 1);
    expect(AiQueueService.items.value.every((i) => i.isPending && i.attempts == 0), isTrue);
  });

  test('other errors: failed after 3 runs, retry puts it back', () async {
    await AiQueueService.enqueue(kind: AiQueueItem.photos, checkpointId: 9);
    AiQueueService.runner = (item) async => throw AiSuggestionException('AI photo check is not available right now.');
    await AiQueueService.processQueue();
    await AiQueueService.processQueue();
    expect(AiQueueService.latestFor(9, AiQueueItem.photos)!.isPending, isTrue);
    await AiQueueService.processQueue();
    final failed = AiQueueService.latestFor(9, AiQueueItem.photos)!;
    expect(failed.isFailed, isTrue);
    expect(failed.error, 'AI photo check is not available right now.');

    AiQueueService.runner = (item) async => {'summary': 'ok', 'photos': []};
    await AiQueueService.retry(failed.id); // starts a run straight away
    for (var i = 0; i < 100 && !(AiQueueService.latestFor(9, AiQueueItem.photos)!.isReady); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(AiQueueService.latestFor(9, AiQueueItem.photos)!.isReady, isTrue);
  });

  test('init frees items left running; cleanup removes items older than 7 days', () async {
    await AiQueueService.enqueue(kind: AiQueueItem.remark, checkpointId: 1);
    await AiQueueService.enqueue(kind: AiQueueItem.remark, checkpointId: 2);
    await db.update('ihm_ai_queue', {'status': 'running'}, where: 'checkpointId = 1');
    await db.update('ihm_ai_queue', {'updatedAt': DateTime.now().subtract(const Duration(days: 8)).toIso8601String()},
        where: 'checkpointId = 2');
    await AiQueueService.init();
    expect(AiQueueService.items.value.map((i) => i.checkpointId), [1]);
    expect(AiQueueService.items.value.single.status, 'queued');
  });

  group('AI suggestion button', () {
    Widget host(TextEditingController r, RemarkSuggestionFetcher f) => MaterialApp(
          home: Scaffold(
            body: AiRemarkSuggestionButton(
              remarks: r,
              locationRemarks: TextEditingController(),
              checkpointId: 7,
              checkpointLabel: 'V01 · Ladder',
              fetcher: f,
            ),
          ),
        );

    Future<AiRemarkSuggestion> offline({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async =>
        throw AiOfflineException('AI suggestion needs internet. Check the connection and try again.');

    testWidgets('offline: queue, then review the ready result and Use it', (tester) async {
      final remarks = TextEditingController(text: 'Ladder-il rust undu');
      await tester.pumpWidget(host(remarks, offline));
      await tester.tap(find.byKey(const Key('aiSuggestButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiQueueDialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('aiQueueConfirm')));
      await tester.pumpAndSettle();

      final queued = AiQueueService.latestFor(7, AiQueueItem.remark)!;
      expect(queued.remarks, 'Ladder-il rust undu');
      expect(queued.label, 'V01 · Ladder');
      expect(find.byKey(const Key('aiQueuePending_remark')), findsOneWidget);
      expect(remarks.text, 'Ladder-il rust undu');

      AiQueueService.runner = (item) async => Map<String, dynamic>.from(_suggestionJson);
      await tester.runAsync(() => AiQueueService.processQueue());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiQueueReady_remark')), findsOneWidget);
      expect(remarks.text, 'Ladder-il rust undu'); // nothing applied automatically

      await tester.tap(find.byKey(const Key('aiQueueReady_remark')));
      await tester.pumpAndSettle();
      expect(find.text('AI-assisted'), findsOneWidget);
      await tester.tap(find.byKey(const Key('aiUse_remarks')));
      await tester.pumpAndSettle();
      expect(remarks.text, 'Rust/corrosion observed on the ladder.');
      expect(AiQueueService.latestFor(7, AiQueueItem.remark), isNull);
      expect(find.byKey(const Key('aiQueueReady_remark')), findsNothing);
    });

    testWidgets('remarks changed after queuing: asks first', (tester) async {
      await AiQueueService.enqueue(kind: AiQueueItem.remark, checkpointId: 7, input: {'remarks': 'old text'});
      AiQueueService.runner = (item) async => Map<String, dynamic>.from(_suggestionJson);
      await AiQueueService.processQueue();

      final remarks = TextEditingController(text: 'new text');
      await tester.pumpWidget(host(remarks, offline));
      await tester.tap(find.byKey(const Key('aiQueueReady_remark')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('aiQueueChangedDialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('aiQueueShowAnyway')));
      await tester.pumpAndSettle();
      expect(find.text('Original: old text'), findsOneWidget);
      await tester.tap(find.byKey(const Key('aiKeep')));
      await tester.pumpAndSettle();
      expect(remarks.text, 'new text');
      expect(AiQueueService.latestFor(7, AiQueueItem.remark), isNull);
    });
  });
}
