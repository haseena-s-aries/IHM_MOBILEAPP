import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_remark_suggestion.dart';
import 'package:Auras/widgets/voice_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Widget host(TextEditingController r, TextEditingController l, AiRemarkSuggestion answer) => MaterialApp(
        home: Scaffold(
          body: Column(children: [
            AiRemarkSuggestionButton(
              remarks: r,
              locationRemarks: l,
              fetcher: ({required remarks, required locationRemarks, equipmentName, component, location,
                      hazardousMaterial}) async =>
                  answer,
              recordUse: ({required checkpointId, required appliedTo, required originalRemarks,
                      required originalLocationRemarks, required suggestion}) async =>
                  null,
              recordUndo: (_) async {},
            ),
            const VoiceLanguageChip(),
          ]),
        ),
      );

  test('server fields translatedFrom and notice are read', () {
    final s = AiRemarkSuggestion.fromJson({
      'suggestedRemarks': 'Rust observed on the ladder.',
      'translatedFrom': 'Malayalam',
      'notice': 'Translation only.',
    });
    expect(s.translatedFrom, 'Malayalam');
    expect(s.notice, 'Translation only.');
    expect(AiRemarkSuggestion.fromJson({'suggestedRemarks': 'x'}).translatedFrom, '');
  });

  testWidgets('one AI button: Malayalam text shows "Translated from", applied on Use both, Undo',
      (tester) async {
    final remarks = TextEditingController(text: 'Ladder-il rust undu');
    final location = TextEditingController(text: 'ER port side');
    await tester.pumpWidget(host(
        remarks,
        location,
        const AiRemarkSuggestion(
          suggestedRemarks: 'Rust observed on the ladder.',
          suggestedLocationRemarks: 'Engine room, port side.',
          translatedFrom: 'Malayalam',
          model: 'gemini-2.5-flash + qwen2.5:3b',
        )));
    expect(find.text('Translate to English'), findsNothing);
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    expect(find.text('Translated from Malayalam'), findsOneWidget);
    expect(find.text('Original: Ladder-il rust undu'), findsOneWidget);
    expect(remarks.text, 'Ladder-il rust undu');

    await tester.tap(find.byKey(const Key('aiUse_both')));
    await tester.pumpAndSettle();
    expect(remarks.text, 'Rust observed on the ladder.');
    expect(location.text, 'Engine room, port side.');
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(remarks.text, 'Ladder-il rust undu');
  });

  testWidgets('English text: no "Translated from"; notice shown when present', (tester) async {
    await tester.pumpWidget(host(TextEditingController(text: 'paint damaged'), TextEditingController(),
        const AiRemarkSuggestion(suggestedRemarks: 'Paint damaged.', notice: 'Translation only.')));
    await tester.tap(find.byKey(const Key('aiSuggestButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiTranslatedFrom')), findsNothing);
    expect(find.byKey(const Key('aiNotice')), findsOneWidget);
  });

  testWidgets('voice language chip: choose Malayalam, remembered', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(host(TextEditingController(), TextEditingController(), const AiRemarkSuggestion()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voiceLanguageChip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('voiceLang_ml_IN')));
    await tester.pumpAndSettle();
    expect(VoiceLanguage.current.value, 'ml_IN');
    expect(find.text('Malayalam'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('voice_input_locale'), 'ml_IN');
  });
}
