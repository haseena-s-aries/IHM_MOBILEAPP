import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_remark_suggestion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const suggestion = AiRemarkSuggestion(
    suggestedRemarks: 'Paint damaged near the ladder. Repair the coating.',
    suggestedLocationRemarks: 'Near the access ladder, engine room (port side).',
    movedToRemarks: 'paint damaged',
    area: 'Engine room',
    side: 'Port side',
    severity: 'Medium',
    requiresFollowUp: true,
    model: 'qwen2.5:3b',
  );

  Widget host(TextEditingController r, TextEditingController l, RemarkSuggestionFetcher f) => MaterialApp(
        home: Scaffold(
          body: AiRemarkSuggestionButton(
            remarks: r,
            locationRemarks: l,
            equipmentName: 'Main engine',
            fetcher: f,
          ),
        ),
      );

  testWidgets('suggestion is shown first and applied only on Use both, with Undo', (tester) async {
    final remarks = TextEditingController();
    final location = TextEditingController(text: 'near ladder ER ps, paint damaged');
    Map<String, String?>? sent;
    Future<AiRemarkSuggestion> fetch({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async {
      sent = {'remarks': remarks, 'location': locationRemarks, 'equipment': equipmentName};
      return suggestion;
    }

    await tester.pumpWidget(host(remarks, location, fetch));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();

    expect(sent, {'remarks': '', 'location': 'near ladder ER ps, paint damaged', 'equipment': 'Main engine'});
    expect(find.text('AI-assisted'), findsOneWidget);
    expect(find.textContaining('Moved from Site Remarks'), findsOneWidget);
    // Nothing changed yet.
    expect(location.text, 'near ladder ER ps, paint damaged');
    expect(remarks.text, isEmpty);

    await tester.tap(find.byKey(const Key('aiUse_both')));
    await tester.pumpAndSettle();
    expect(remarks.text, suggestion.suggestedRemarks);
    expect(location.text, suggestion.suggestedLocationRemarks);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(remarks.text, isEmpty);
    expect(location.text, 'near ladder ER ps, paint damaged');
  });

  testWidgets('Keep original leaves the text alone', (tester) async {
    final remarks = TextEditingController(text: 'paint ok');
    final location = TextEditingController(text: 'ER');
    await tester.pumpWidget(host(remarks, location, ({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async => suggestion));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('aiKeep')));
    await tester.pumpAndSettle();
    expect(remarks.text, 'paint ok');
    expect(location.text, 'ER');
  });

  testWidgets('offline / server down shows a message and changes nothing', (tester) async {
    final remarks = TextEditingController(text: 'paint damaged');
    final location = TextEditingController();
    await tester.pumpWidget(host(remarks, location, ({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async => throw AiSuggestionException('AI suggestion needs internet. Check the connection and try again.')));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('needs internet'), findsOneWidget);
    expect(remarks.text, 'paint damaged');
  });

  testWidgets('empty fields: asks to type first, no request', (tester) async {
    var called = false;
    await tester.pumpWidget(host(TextEditingController(), TextEditingController(), ({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async {
      called = true;
      return suggestion;
    }));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    expect(called, isFalse);
    expect(find.textContaining('Type or speak something'), findsOneWidget);
  });

  test('parses the backend JSON', () {
    final s = AiRemarkSuggestion.fromJson({
      'suggestedRemarks': 'A.',
      'suggestedLocationRemarks': 'B.',
      'movedToRemarks': 'x',
      'location': {'area': 'Engine room', 'frame': '45'},
      'finding': {'severity': 'High', 'requiresFollowUp': true},
      'model': 'qwen2.5:3b',
    });
    expect(s.suggestedRemarks, 'A.');
    expect(s.frame, '45');
    expect(s.severity, 'High');
    expect(s.requiresFollowUp, isTrue);
  });

  testWidgets('Remarks shown as Observation / Condition / Recommendation lines; Use puts one text', (tester) async {
    const lined = AiRemarkSuggestion(
      suggestedRemarks:
          'Localized corrosion observed near the ladder. Paint coating damaged in the affected area. Clean the affected area and repair the coating.',
      observation: 'Localized corrosion observed near the ladder.',
      condition: 'Paint coating damaged in the affected area.',
      recommendation: 'Clean the affected area and repair the coating.',
      severity: 'Medium',
      requiresFollowUp: true,
    );
    final remarks = TextEditingController(text: 'some corrosion near ladder, paint damaged');
    final location = TextEditingController();
    Future<AiRemarkSuggestion> fetch({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async => lined;

    await tester.pumpWidget(host(remarks, location, fetch));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('aiLine_Observation')), findsOneWidget);
    expect(find.byKey(const Key('aiLine_Condition')), findsOneWidget);
    expect(find.byKey(const Key('aiLine_Recommendation')), findsOneWidget);
    expect(find.text('Clean the affected area and repair the coating.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('aiUse_remarks')));
    await tester.pumpAndSettle();
    expect(remarks.text, lined.suggestedRemarks);
    await tester.pump(const Duration(seconds: 5));
  });

  test('lines that do not match the suggestion are not shown (plain text instead)', () {
    const mismatch = AiRemarkSuggestion(
      suggestedRemarks: 'Battery casing cracked.',
      observation: 'Something else.',
    );
    expect(mismatch.remarkLines, isEmpty);
    expect(
      AiRemarkSuggestion.fromJson({
        'suggestedRemarks': 'Battery casing cracked. Replace the battery.',
        'finding': {'observation': 'Battery casing cracked.', 'condition': '', 'recommendation': 'Replace the battery.'},
      }).remarkLines.map((e) => e.$1).toList(),
      ['Observation', 'Recommendation'],
    );
  });

  testWidgets('Use records the AI-assisted history; Undo marks it undone', (tester) async {
    final remarks = TextEditingController(text: 'lagging torn near turbo');
    final location = TextEditingController(text: 'gen rm stbd near turbo');
    final recorded = <Map<String, Object?>>[];
    final undone = <int>[];
    Future<AiRemarkSuggestion> fetch({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async => suggestion;
    Future<int?> record({
      required int checkpointId,
      required String appliedTo,
      required String originalRemarks,
      required String originalLocationRemarks,
      required AiRemarkSuggestion suggestion,
    }) async {
      recorded.add({
        'cp': checkpointId,
        'applied': appliedTo,
        'origR': originalRemarks,
        'origL': originalLocationRemarks,
        'sugR': suggestion.suggestedRemarks,
      });
      return 42;
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AiRemarkSuggestionButton(
          remarks: remarks,
          locationRemarks: location,
          checkpointId: 77,
          fetcher: fetch,
          recordUse: record,
          recordUndo: (id) async => undone.add(id),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    expect(recorded, isEmpty); // nothing saved before Use

    await tester.tap(find.byKey(const Key('aiUse_both')));
    await tester.pumpAndSettle();
    expect(recorded, [
      {
        'cp': 77,
        'applied': 'both',
        'origR': 'lagging torn near turbo',
        'origL': 'gen rm stbd near turbo',
        'sugR': suggestion.suggestedRemarks,
      }
    ]);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, [42]);
    expect(remarks.text, 'lagging torn near turbo');
  });

  testWidgets('Keep original saves no history; a failed save still applies the text', (tester) async {
    final remarks = TextEditingController(text: 'lagging torn near turbo');
    final location = TextEditingController();
    var calls = 0;
    Future<AiRemarkSuggestion> fetch({
      required String remarks,
      required String locationRemarks,
      String? equipmentName,
      String? component,
      String? location,
      String? hazardousMaterial,
    }) async => suggestion;
    Future<int?> record({
      required int checkpointId,
      required String appliedTo,
      required String originalRemarks,
      required String originalLocationRemarks,
      required AiRemarkSuggestion suggestion,
    }) async {
      calls++;
      throw Exception('server down');
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AiRemarkSuggestionButton(
          remarks: remarks,
          locationRemarks: location,
          checkpointId: 77,
          fetcher: fetch,
          recordUse: record,
          recordUndo: (id) async {},
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('aiKeep')));
    await tester.pumpAndSettle();
    expect(calls, 0);

    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('aiUse_remarks')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(remarks.text, suggestion.suggestedRemarks);
    await tester.pump(const Duration(seconds: 5));
  });
}
