import 'dart:convert';
import 'dart:io';

import 'package:Auras/Db/database_helper.dart';
import 'package:Auras/model/checkpoint_recommendation.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/checkpoint_recommendation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('card', () {
    late TextEditingController remarks;
    late TextEditingController location;
    late List<CheckpointRecommendation> saved;
    late int deletes;

    setUp(() {
      remarks = TextEditingController(text: 'Corrosion found near the ladder and paint is damaged.');
      location = TextEditingController(text: 'Main deck');
      saved = [];
      deletes = 0;
    });

    Widget app({
      CheckpointRecommendation? existing,
      Future<RecommendationSuggestion> Function()? suggest,
      bool pending = false,
    }) =>
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CheckpointRecommendationCard(
                checkpointId: 7,
                surveyJobId: 1,
                remarks: remarks,
                locationRemarks: location,
                load: (_) async => existing,
                suggest: ({required checkpointId, required remarks, required locationRemarks}) =>
                    suggest!(),
                save: (rec, {surveyJobId}) async {
                  saved.add(rec);
                  return rec.copyWith(pendingSync: pending, approvedBy: pending ? null : 'Ravi');
                },
                delete: (id, {surveyJobId}) async => deletes++,
              ),
            ),
          ),
        );

    final draft = const CheckpointRecommendation(
      checkpointId: 7,
      action: 'Remove the corrosion and repair the affected area.',
      steps: ['Remove the corrosion.', 'Inspect for metal loss.', 'Apply a protective coating.'],
      priority: 'Medium',
      requiresFollowUp: true,
    );

    testWidgets('AI draft is reviewed, edited and approved', (tester) async {
      await tester.pumpWidget(app(
        suggest: () async => RecommendationSuggestion(needed: true, draft: draft, model: 'qwen2.5:3b'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('recForm')), findsNothing);

      await tester.tap(find.byKey(const Key('recSuggestButton')));
      await tester.pumpAndSettle();
      expect(find.text('AI draft - please review before approving'), findsOneWidget);
      expect(find.text('Remove the corrosion.'), findsOneWidget);
      expect(saved, isEmpty, reason: 'nothing is saved before Approve');

      await tester.enterText(find.byKey(const Key('recStep1')), 'Inspect for metal loss and measure thickness');
      await tester.ensureVisible(find.byKey(const Key('recApproveButton')));
      await tester.tap(find.byKey(const Key('recApproveButton')));
      await tester.pumpAndSettle();

      expect(saved.length, 1);
      final rec = saved.single;
      expect(rec.steps, ['Remove the corrosion.', 'Inspect for metal loss and measure thickness', 'Apply a protective coating.']);
      expect(rec.isAiAssisted, isTrue);
      expect(rec.aiDraft?['steps'], hasLength(3));
      expect(rec.model, 'qwen2.5:3b');
      expect(rec.requiresFollowUp, isTrue);
      expect(rec.remarksAtApproval, remarks.text);
      expect(find.byKey(const Key('recView')), findsOneWidget);
      expect(find.text('1. Remove the corrosion.'), findsOneWidget);
      expect(find.text('Medium priority'), findsOneWidget);
      expect(find.text('AI-assisted'), findsOneWidget);
    });

    testWidgets('no defect: no recommendation needed', (tester) async {
      await tester.pumpWidget(app(
        suggest: () async => const RecommendationSuggestion(
            needed: false, message: 'No defect is described in the remarks, so no recommendation is needed.'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recSuggestButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('No defect is described'), findsOneWidget);
      expect(find.byKey(const Key('recForm')), findsNothing);
    });

    testWidgets('offline: AI message, write manually, approve saved on phone', (tester) async {
      await tester.pumpWidget(app(
        pending: true,
        suggest: () async => throw AiSuggestionException(
            'AI suggestion needs internet. You can still write the recommendation yourself.'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recSuggestButton')));
      await tester.pumpAndSettle();
      expect(find.textContaining('needs internet'), findsOneWidget);

      await tester.tap(find.byKey(const Key('recWriteButton')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('recApproveButton')));
      await tester.tap(find.byKey(const Key('recApproveButton')));
      await tester.pumpAndSettle();
      expect(find.text('Write the required action first.'), findsOneWidget);
      expect(saved, isEmpty);

      await tester.enterText(find.byKey(const Key('recActionField')), 'Replace the damaged gasket.');
      await tester.tap(find.byKey(const Key('recApproveButton')));
      await tester.pumpAndSettle();
      expect(saved.single.isAiAssisted, isFalse);
      expect(saved.single.steps, isEmpty);
      expect(find.text('Waiting to sync'), findsOneWidget);
      expect(find.textContaining('will be sent on the next sync'), findsOneWidget);
    });

    testWidgets('existing: edit keeps AI label, remarks changed warning, remove', (tester) async {
      await tester.pumpWidget(app(
        existing: draft.copyWith(approvedBy: 'Ravi', remarksChanged: true).toLocalJson().let(
            (j) => CheckpointRecommendation.fromJson({...j, 'isAiAssisted': true})),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('remarks changed after'), findsOneWidget);
      expect(find.byKey(const Key('recWriteButton')), findsNothing);

      await tester.tap(find.byKey(const Key('recEditButton')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('recActionField')), 'Remove corrosion and recoat.');
      await tester.ensureVisible(find.byKey(const Key('recApproveButton')));
      await tester.tap(find.byKey(const Key('recApproveButton')));
      await tester.pumpAndSettle();
      expect(saved.single.isAiAssisted, isTrue);
      expect(saved.single.aiDraft, isNull);

      await tester.tap(find.byKey(const Key('recRemoveButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(deletes, 1);
      expect(find.byKey(const Key('recView')), findsNothing);
    });
  });

  test('approve offline, then sync sends only the latest; delete syncs too', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({'token': ''});
    final tmp = await Directory.systemTemp.createTemp('ihmrec');
    var online = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => online ? 'wifi' : 'none',
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
    final f = File('${await getDatabasesPath()}/auras.db');
    if (f.existsSync()) f.deleteSync();
    await DatabaseHelper.instance.database;

    // Offline: approve twice (second one replaces the first).
    await IhmOfflineService.saveRecommendation(
      const CheckpointRecommendation(checkpointId: 100, action: 'First version', priority: 'Low'),
      surveyJobId: 1,
    );
    final local = await IhmOfflineService.saveRecommendation(
      const CheckpointRecommendation(
          checkpointId: 100, action: 'Remove the corrosion.', steps: ['Remove', 'Recoat'], priority: 'High',
          requiresFollowUp: true, remarksAtApproval: 'Corrosion near ladder'),
      surveyJobId: 1,
    );
    expect(local.pendingSync, isTrue);
    expect((await IhmOfflineService.getRecommendation(100))?.action, 'Remove the corrosion.');

    online = true;
    final requests = <String>[];
    final client = MockClient((req) async {
      requests.add('${req.method} ${req.url.path}');
      if (req.method == 'PUT' && req.url.path.endsWith('/checkpoints/100/recommendation')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['priority'], 'High');
        expect(body['steps'], ['Remove', 'Recoat']);
        expect(body['remarks'], 'Corrosion near ladder');
        return http.Response(jsonEncode({...body, 'checkpointId': 100, 'approvedBy': 'Ravi', 'remarksChanged': false}), 200);
      }
      if (req.method == 'GET' && req.url.path.endsWith('/checkpoints/100/recommendation')) {
        return http.Response(jsonEncode({'canEdit': true, 'recommendation': null}), 200);
      }
      if (req.method == 'DELETE' && req.url.path.endsWith('/checkpoints/100/recommendation')) {
        return http.Response('{"deleted":true}', 200);
      }
      return http.Response('[]', 200);
    });
    await http.runWithClient(() async {
      await IhmOfflineService.syncPendingIhmData();
      expect(requests.where((r) => r.startsWith('PUT')).length, 1, reason: 'only the latest version is sent');
      final synced = await IhmOfflineService.getLocalRecommendationForTest(100);
      expect(synced?.pendingSync, isFalse);
      expect(synced?.approvedBy, 'Ravi');

      // Removed on the server later: the next online read clears the copy.
      expect(await IhmOfflineService.getRecommendation(100), isNull);

      // Delete offline, then sync.
      online = false;
      await IhmOfflineService.saveRecommendation(
          const CheckpointRecommendation(checkpointId: 100, action: 'Again'), surveyJobId: 1);
      await IhmOfflineService.deleteRecommendation(100, surveyJobId: 1);
      expect(await IhmOfflineService.getRecommendation(100), isNull);
      online = true;
      requests.clear();
      await IhmOfflineService.syncPendingIhmData();
      expect(requests.length, 1);
      expect(requests.single, startsWith('DELETE'));
      expect(requests.single, endsWith('/ihm-survey/checkpoints/100/recommendation'));
    }, () => client);
  });
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
