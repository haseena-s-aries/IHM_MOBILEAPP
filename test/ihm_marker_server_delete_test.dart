import 'dart:convert';
import 'dart:io';

import 'package:Auras/Db/database_helper.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('markers removed on the web disappear from the phone after sync', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({'token': ''});
    final tmp = await Directory.systemTemp.createTemp('ihm');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'), (c) async => 'wifi');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    final f = File('${await getDatabasesPath()}/auras.db');
    if (f.existsSync()) f.deleteSync();
    final db = await DatabaseHelper.instance.database;

    Map<String, Object?> row(int id, int serverId, int checkpointId, {int synced = 1}) => {
      'id': id, 'serverId': serverId, 'surveyJobId': 1, 'ihmAreaId': 10,
      'ihmCheckpointId': checkpointId, 'imagePath': '/uploads/m/l.jpg',
      'xPercent': 0.2, 'yPercent': 0.2, 'markerLabel': 'S0$checkpointId',
      'deleted': 0, 'synced': synced, 'updatedAt': '2026-12-01T10:00:00',
    };
    await db.insert('ihm_markers', row(901, 901, 1)); // still on server
    await db.insert('ihm_markers', row(902, 902, 2)); // removed on the web
    await db.insert('ihm_markers', row(950, 903, 3)); // removed on the web (phone-made copy)
    await db.insert('ihm_markers', row(960, 904, 4, synced: 0)); // edited offline, not sent yet

    final client = MockClient((req) async {
      if (req.url.path.endsWith('/ihm-survey/jobs/1/markers')) {
        return http.Response(jsonEncode([{
          'id': 901, 'surveyJobId': 1, 'ihmAreaId': 10, 'ihmCheckpointId': 1,
          'imagePath': '/uploads/m/l.jpg', 'xPercent': 0.2, 'yPercent': 0.2, 'markerLabel': 'S01',
        }]), 200);
      }
      return http.Response('[]', 200);
    });
    await http.runWithClient(
      () => IhmOfflineService.getMarkers(1, 10), () => client);

    final checkpoints = (await IhmOfflineService.getLocalMarkers(1))
        .map((m) => m.ihmCheckpointId).toList()..sort();
    // 2 and 3 removed; 1 kept; the unsent offline edit (4) kept.
    expect(checkpoints, [1, 4]);
  });
}
