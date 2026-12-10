import 'dart:io';

import 'package:Auras/ihm_area.dart';
import 'package:Auras/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('recovered camera photo opens the checkpoint, not the dashboard', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({'token': ''});
    final tmp = Directory.systemTemp.createTempSync('ihm');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity'), (c) async => 'none');
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);

    final cp = IhmCheckpoint(id: 100, sampleNo: 'S01', surveyJobId: 1, ihmAreaId: 10, samplingCheck: 'S');
    await tester.pumpWidget(MyApp(
      startScreen: const Scaffold(body: Text('DASHBOARD')),
      isDarkMode: false,
      resumeCheckpoint: cp,
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('DASHBOARD'), findsNothing); // below, not visible
    expect(find.text('DASHBOARD', skipOffstage: false), findsOneWidget); // on the back stack
    expect(find.text('IMAGES'), findsOneWidget);
    final tabController = DefaultTabController.of(tester.element(find.text('IMAGES')));
    expect(tabController.index, 2);
  });

  testWidgets('normal start still shows the dashboard', (tester) async {
    await tester.pumpWidget(const MyApp(
      startScreen: Scaffold(body: Text('DASHBOARD')),
      isDarkMode: false,
    ));
    await tester.pump();
    expect(find.text('DASHBOARD'), findsOneWidget);
  });
}
