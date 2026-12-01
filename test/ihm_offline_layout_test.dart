import 'dart:convert';
import 'dart:io';

import 'package:Auras/model/survey_job.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('each area gets its own layout offline', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({'token': '', 'isLoggedIn': true});
    final tmp = await Directory.systemTemp.createTemp('ihm');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => 'wifi',
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
    final dbPath = await getDatabasesPath();
    final f = File('$dbPath/auras.db');
    if (f.existsSync()) f.deleteSync();

    final client = MockClient((req) async {
      final p = req.url.path;
      if (p.endsWith('/ihm-survey/jobs/1/areas-with-checkpoints')) {
        return http.Response(jsonEncode([
          {'id': 10, 'areaName': 'A10', 'checkpoints': [
            {'id': 100, 'surveyJobId': 1, 'ihmAreaId': 10, 'sampleNo': 'S', 'samplingCheck': 'S'}]},
          {'id': 20, 'areaName': 'A20', 'checkpoints': [
            {'id': 200, 'surveyJobId': 1, 'ihmAreaId': 20, 'sampleNo': 'V', 'visualCheck': 'V'}]},
          {'id': 30, 'areaName': 'A30', 'checkpoints': [
            {'id': 300, 'surveyJobId': 1, 'ihmAreaId': 30, 'sampleNo': 'S', 'samplingCheck': 'S'}]},
        ]), 200);
      }
      if (p.endsWith('/ihm-survey/jobs/1/area-layouts')) {
        return http.Response(jsonEncode([
          {'areaId': 10, 'layouts': [{'id': 500, 'ihmAreaId': null, 'filePath': '/uploads/m/machinery.jpg', 'originalFileName': 'm.jpg', 'isCommon': false}]},
          {'areaId': 20, 'layouts': [{'id': 600, 'ihmAreaId': null, 'filePath': '/uploads/m/machinery2.jpg', 'originalFileName': 'm2.jpg', 'isCommon': false}]},
          {'areaId': 30, 'layouts': [{'id': 400, 'ihmAreaId': null, 'filePath': '/uploads/ga/ga.jpg', 'originalFileName': 'ga.jpg', 'isCommon': true}]},
        ]), 200);
      }
      if (p.endsWith('/markers')) return http.Response('[]', 200);
      if (p.endsWith('/checkpoint-photos')) return http.Response('[]', 200);
      if (p.startsWith('/uploads/')) return http.Response.bytes(utf8.encode('IMG:$p'), 200);
      return http.Response('not found $p', 404);
    });

    await http.runWithClient(() async {
      final job = SurveyJob.fromJson({'id': 1, 'surveyType': 'IHM Survey', 'moduleType': 'IhmSurvey'});
      try {
        await IhmOfflineService.cacheJobForOffline(job);
      } catch (e) {
        // Partial-cache warnings are not relevant here.
      }
    }, () => client);

    // Each area resolves to its own layout, offline, with the file on disk.
    final expected = {
      10: '/uploads/m/machinery.jpg',
      20: '/uploads/m/machinery2.jpg',
      30: '/uploads/ga/ga.jpg',
    };
    for (final entry in expected.entries) {
      final layouts = await IhmOfflineService.getLocalLayouts(1, entry.key);
      expect(layouts.map((l) => l.filePath).toList(), [entry.value]);
      final local = layouts.first.localFilePath;
      expect(local, isNotNull);
      expect(File(local!).readAsStringSync(), 'IMG:${entry.value}');
    }
  });
}
