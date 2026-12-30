import 'dart:convert';

import 'package:Auras/widgets/voice_input_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text_platform_interface/method_channel_speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'has_permission':
        case 'initialize':
        case 'listen':
          return true;
        case 'locales':
          return <String>[];
        default:
          return null;
      }
    });
  });

  Future<void> platformSends(String method, String arguments) async {
    final platform = SpeechToTextPlatform.instance as MethodChannelSpeechToText;
    await platform.processMethodCall(MethodCall(method, arguments));
  }

  String result(String words, {required bool isFinal}) => jsonEncode({
        'alternates': [
          {'recognizedWords': words, 'confidence': 0.9},
        ],
        'resultType': isFinal ? 2 : 0,
      });

  Widget field(TextEditingController controller) => MaterialApp(
        home: Scaffold(
          body: TextField(
            controller: controller,
            decoration: InputDecoration(
              suffixIcon: VoiceInputButton(controller: controller),
            ),
          ),
        ),
      );

  testWidgets('spoken words are added after the existing remarks', (tester) async {
    final controller = TextEditingController(text: 'Existing note.');
    await tester.pumpWidget(field(controller));

    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pumpAndSettle();
    expect(calls, containsAll(['initialize', 'listen']));
    expect(find.byIcon(Icons.stop_circle_rounded), findsOneWidget);

    await platformSends('textRecognition', result('insulation on', isFinal: false));
    await tester.pump();
    expect(controller.text, 'Existing note. insulation on');

    await platformSends('textRecognition', result('insulation on exhaust line', isFinal: true));
    await tester.pump();
    expect(controller.text, 'Existing note. insulation on exhaust line');

    // Tap again to stop.
    await tester.tap(find.byIcon(Icons.stop_circle_rounded));
    await tester.pumpAndSettle();
    expect(calls, contains('stop'));
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);

    // After stop the plugin waits briefly for a final result.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('offline without speech pack shows a clear message', (tester) async {
    final controller = TextEditingController();
    await tester.pumpWidget(field(controller));
    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pumpAndSettle();

    await platformSends(
      'notifyError',
      jsonEncode({'errorMsg': 'error_network', 'permanent': true}),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('offline speech pack'), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(controller.text, isEmpty);

    // Let the plugin's own listen timers run out.
    await tester.pump(const Duration(minutes: 3));
  });

  testWidgets('keeps listening after a short pause (Android ends the session early)', (tester) async {
    final controller = TextEditingController();
    await tester.pumpWidget(field(controller));
    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pumpAndSettle();
    final listensBefore = calls.where((c) => c == 'listen').length;

    await platformSends('textRecognition', result('ladder il', isFinal: true));
    await tester.pump();
    expect(controller.text, 'ladder il');

    // The engine stops by itself after a pause.
    await platformSends('notifyStatus', 'notListening');
    await platformSends('notifyStatus', 'done');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(calls.where((c) => c == 'listen').length, listensBefore + 1);
    expect(find.byIcon(Icons.stop_circle_rounded), findsOneWidget); // mic still on

    // The next session adds after the earlier words.
    await platformSends('textRecognition', result('rust undu', isFinal: true));
    await tester.pump();
    expect(controller.text, 'ladder il rust undu');

    // "No match" during a pause is not an error: keep listening, no message.
    await platformSends('notifyError', jsonEncode({'errorMsg': 'error_no_match', 'permanent': true}));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.textContaining("Didn't catch"), findsNothing);
    expect(find.byIcon(Icons.stop_circle_rounded), findsOneWidget);

    // Tap to stop: no more restarts.
    await tester.tap(find.byIcon(Icons.stop_circle_rounded));
    await tester.pumpAndSettle();
    final listensAtStop = calls.where((c) => c == 'listen').length;
    await platformSends('notifyStatus', 'done');
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((c) => c == 'listen').length, listensAtStop);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(controller.text, 'ladder il rust undu');
    await tester.pump(const Duration(minutes: 4));
  });

  testWidgets('stops by itself after a long silence', (tester) async {
    final controller = TextEditingController();
    await tester.pumpWidget(field(controller));
    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pumpAndSettle();
    // Real time is used for the silence limit; simulate by waiting past it.
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 11)));
    await platformSends('notifyStatus', 'notListening');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    await tester.pump(const Duration(minutes: 4));
  });
}
