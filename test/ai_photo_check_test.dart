import 'package:Auras/service/api_service.dart';
import 'package:Auras/widgets/ai_photo_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sample = AiPhotoCheck.fromJson({
    'photos': [
      {
        'photoId': 12,
        'usable': true,
        'findings': [
          {'type': 'Corrosion or rust', 'area': 'Lower ladder section', 'confidence': 'High',
           'text': 'Possible corrosion detected on the lower ladder section.'},
        ],
      },
      {'photoId': 11, 'usable': true, 'findings': []},
      {'photoId': 14, 'usable': false, 'unusableReason': 'Too dark.', 'findings': []},
    ],
    'summary': 'Possible corrosion detected on the lower ladder section (photo 1, high confidence). The images should be reviewed by the surveyor.',
    'suggestedRemark': 'Possible corrosion on the lower ladder section.',
    'skipped': 1,
    'model': 'gemini-2.5-flash',
  });

  Widget host(TextEditingController remarks, AiPhotoChecker checker,
          {List<int> ids = const [11, 12, 14], int unsynced = 0}) =>
      MaterialApp(
        home: Scaffold(
          body: AiPhotoCheckButton(
            checkpointId: 7,
            photoIds: ids,
            unsyncedCount: unsynced,
            remarks: remarks,
            checker: checker,
          ),
        ),
      );

  test('parses the server result', () {
    expect(sample.photos.length, 3);
    expect(sample.photos.first.findings.single.confidence, 'High');
    expect(sample.photos.last.usable, isFalse);
    expect(sample.skipped, 1);
  });

  testWidgets('shows findings per photo (grid order) and adds to Remarks only on tap', (tester) async {
    final remarks = TextEditingController(text: 'Existing note.');
    int? asked;
    await tester.pumpWidget(host(remarks, (id) async {
      asked = id;
      return sample;
    }, unsynced: 1));
    await tester.tap(find.byKey(const Key('aiPhotoCheckButton')));
    await tester.pumpAndSettle();

    expect(asked, 7);
    expect(find.text('AI photo check'), findsOneWidget);
    expect(find.text('PHOTO 2'), findsOneWidget); // id 12 is second in the grid
    expect(find.textContaining('Possible corrosion detected on the lower ladder section.'), findsWidgets);
    expect(find.text('No obvious defect visible.'), findsOneWidget);
    expect(find.text('Too dark.'), findsOneWidget);
    expect(find.byKey(const Key('aiPhotoNote')), findsOneWidget); // skipped + unsynced
    expect(remarks.text, 'Existing note.'); // nothing changed yet

    await tester.tap(find.byKey(const Key('aiPhotoAdd')));
    await tester.pumpAndSettle();
    expect(remarks.text, 'Existing note. Possible corrosion on the lower ladder section.');
    expect(find.textContaining('Added to Remarks'), findsOneWidget);
  });

  testWidgets('dismiss keeps remarks; no Add button when nothing found', (tester) async {
    final remarks = TextEditingController(text: 'Note');
    await tester.pumpWidget(host(remarks, (_) async => const AiPhotoCheck(
          photos: [AiPhotoResult(photoId: 11)],
          summary: 'No obvious defect is visible in these photos.',
        )));
    await tester.tap(find.byKey(const Key('aiPhotoCheckButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiPhotoAdd')), findsNothing);
    await tester.tap(find.byKey(const Key('aiPhotoDismiss')));
    await tester.pumpAndSettle();
    expect(remarks.text, 'Note');
  });

  testWidgets('errors and unsynced-only photos give clear messages', (tester) async {
    final remarks = TextEditingController();
    var calls = 0;
    await tester.pumpWidget(host(remarks, (_) async {
      calls++;
      throw AiSuggestionException('AI photo check needs internet. Check the connection and try again.');
    }, ids: const []));
    await tester.tap(find.byKey(const Key('aiPhotoCheckButton')));
    await tester.pumpAndSettle();
    // Only offline photos: offers to queue the check; Cancel explains why.
    expect(find.byKey(const Key('aiQueueDialog')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('must sync first'), findsOneWidget);
    expect(calls, 0);

    await tester.pumpWidget(host(remarks, (_) async {
      calls++;
      throw AiSuggestionException('AI photo check needs internet. Check the connection and try again.');
    }));
    await tester.tap(find.byKey(const Key('aiPhotoCheckButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('needs internet'), findsOneWidget);
    expect(calls, 1);
  });
}
