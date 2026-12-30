import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_remark_suggestion.dart';
import 'package:Auras/widgets/voice_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Widget host(TextEditingController r, TextEditingController l, RemarkTranslator t,
          {AiSuggestionUseRecorder? record}) =>
      MaterialApp(
        home: Scaffold(
          body: Column(children: [
            AiRemarkSuggestionButton(
              remarks: r,
              locationRemarks: l,
              translate: true,
              translator: t,
              checkpointId: 9,
              recordUse: record ??
                  ({required checkpointId, required appliedTo, required originalRemarks,
                          required originalLocationRemarks, required suggestion}) async =>
                      null,
              recordUndo: (_) async {},
            ),
            const VoiceLanguageChip(),
          ]),
        ),
      );

  testWidgets('Malayalam text: translation shown first, applied on Use both, Undo restores',
      (tester) async {
    final remarks = TextEditingController(text: 'Ladder-il rust undu');
    final location = TextEditingController(text: 'ER port side fr 32');
    Map<String, String>? sent;
    String? loggedModel;
    Future<RemarkTranslation> translate({required String remarks, required String locationRemarks}) async {
      sent = {'r': remarks, 'l': locationRemarks};
      return const RemarkTranslation(
        language: 'Malayalam',
        remarks: 'Rust/corrosion was observed on the ladder.',
        locationRemarks: 'Engine room, port side, frame 32.',
        model: 'gemini-2.5-flash',
      );
    }

    await tester.pumpWidget(host(remarks, location, translate,
        record: ({required checkpointId, required appliedTo, required originalRemarks,
            required originalLocationRemarks, required suggestion}) async {
      loggedModel = suggestion.model;
      return 1;
    }));
    expect(find.text('Translate to English'), findsOneWidget);
    await tester.tap(find.byKey(const Key('aiTranslateButton')));
    await tester.pumpAndSettle();

    expect(sent, {'r': 'Ladder-il rust undu', 'l': 'ER port side fr 32'});
    expect(find.text('English translation (from Malayalam)'), findsOneWidget);
    expect(find.text('Original: Ladder-il rust undu'), findsOneWidget);
    expect(remarks.text, 'Ladder-il rust undu'); // nothing changed yet

    await tester.tap(find.byKey(const Key('aiUse_both')));
    await tester.pumpAndSettle();
    expect(remarks.text, 'Rust/corrosion was observed on the ladder.');
    expect(location.text, 'Engine room, port side, frame 32.');
    expect(loggedModel, 'gemini-2.5-flash (translation)');
    expect(find.text('English translation applied. Tap Save to keep it.'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(remarks.text, 'Ladder-il rust undu');
    expect(location.text, 'ER port side fr 32');
  });

  testWidgets('already English: no sheet, short message', (tester) async {
    final r = TextEditingController(text: 'Paint damaged');
    await tester.pumpWidget(host(r, TextEditingController(),
        ({required remarks, required locationRemarks}) async =>
            const RemarkTranslation(language: 'English', isEnglish: true, remarks: 'Paint damaged.')));
    await tester.tap(find.byKey(const Key('aiTranslateButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('already in English'), findsOneWidget);
    expect(find.byKey(const Key('aiUse_remarks')), findsNothing);
    expect(r.text, 'Paint damaged');
  });

  testWidgets('field left out for safety: notice shown, only the other field offered', (tester) async {
    final r = TextEditingController(text: 'rust 3 idathu');
    final l = TextEditingController(text: 'ER');
    await tester.pumpWidget(host(r, l,
        ({required remarks, required locationRemarks}) async => const RemarkTranslation(
              language: 'Malayalam',
              locationRemarks: 'Engine room.',
              message: 'The Remarks translation added details that are not in your text, so it is not shown.',
            )));
    await tester.tap(find.byKey(const Key('aiTranslateButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiNotice')), findsOneWidget);
    expect(find.byKey(const Key('aiUse_remarks')), findsNothing);
    expect(find.byKey(const Key('aiUse_location')), findsOneWidget);
  });

  testWidgets('server error is shown; empty text asks to type first', (tester) async {
    final r = TextEditingController();
    final l = TextEditingController();
    var calls = 0;
    await tester.pumpWidget(host(r, l, ({required remarks, required locationRemarks}) async {
      calls++;
      throw AiSuggestionException('The translation limit has been reached for now.');
    }));
    await tester.tap(find.byKey(const Key('aiTranslateButton')));
    await tester.pump();
    expect(find.textContaining('Type or speak something'), findsOneWidget);
    expect(calls, 0);

    r.text = 'Ladder-il rust undu';
    await tester.tap(find.byKey(const Key('aiTranslateButton')));
    await tester.pumpAndSettle();
    expect(find.text('The translation limit has been reached for now.'), findsOneWidget);
  });

  testWidgets('voice language chip: choose Malayalam, remembered', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(host(TextEditingController(), TextEditingController(),
        ({required remarks, required locationRemarks}) async => const RemarkTranslation()));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    await tester.tap(find.byKey(const Key('voiceLanguageChip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voiceLang_ml_IN')));
    await tester.pumpAndSettle();
    expect(VoiceLanguage.current.value, 'ml_IN');
    expect(find.text('Malayalam'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('voice_input_locale'), 'ml_IN');
  });
}
