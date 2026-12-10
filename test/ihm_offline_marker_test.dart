import 'dart:convert';
import 'dart:io';

import 'package:Auras/Db/database_helper.dart';
import 'package:Auras/ihm_area.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('offline marker replace survives reopen, sync and download', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({'token': ''});
    final tmp = await Directory.systemTemp.createTemp('ihm');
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
    final db = await DatabaseHelper.instance.database;

    // State left by an older version: the marker placed on this phone
    // (local id 950, server id 900) plus a downloaded copy (id 900). The
    // phone copy has the higher id, so it is the one shown.
    const image = '/uploads/m/layout.jpg';
    Map<String, Object?> row(int id, double x) => {
      'id': id, 'serverId': 900, 'surveyJobId': 1, 'ihmAreaId': 10,
      'ihmCheckpointId': 100, 'imagePath': image, 'xPercent': x,
      'yPercent': 0.1, 'markerLabel': 'S01', 'deleted': 0, 'synced': 1,
      'updatedAt': '2026-12-01T10:00:00',
    };
    await db.insert('ihm_markers', row(900, 0.1));
    await db.insert('ihm_markers', row(950, 0.1));

    final cp = IhmCheckpoint(id: 100, sampleNo: 'S01', surveyJobId: 1, ihmAreaId: 10, samplingCheck: 'S');

    // Offline: replace the marker.
    await IhmOfflineService.saveMarker(checkpoint: cp, imagePath: image, xPercent: 0.7, yPercent: 0.6);

    // "Go back and come again": what the Area tab reads.
    var markers = (await IhmOfflineService.getLocalMarkers(1)).where((m) => m.ihmCheckpointId == 100).toList();
    expect(markers.length, 1);
    expect(markers.single.xPercent, 0.7);

    // Online: a download of the old server position must not undo it ...
    online = true;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/ihm-survey/markers') && req.method == 'POST') {
        final body = jsonDecode(req.body);
        return http.Response(jsonEncode({
          'id': 900, 'surveyJobId': 1, 'ihmAreaId': 10, 'ihmCheckpointId': 100,
          'imagePath': image, 'xPercent': body['xPercent'], 'yPercent': body['yPercent'],
          'markerLabel': 'S01',
        }), 200);
      }
      if (req.url.path.endsWith('/ihm-survey/jobs/1/markers')) {
        return http.Response(jsonEncode([{
          'id': 900, 'surveyJobId': 1, 'ihmAreaId': 10, 'ihmCheckpointId': 100,
          'imagePath': image, 'xPercent': 0.7, 'yPercent': 0.6, 'markerLabel': 'S01',
        }]), 200);
      }
      return http.Response('[]', 200);
    });
    await http.runWithClient(() async {
      await IhmOfflineService.syncPendingIhmData();
      // ... and after the sync, downloading leaves exactly one copy.
      await IhmOfflineService.getMarkers(1, 10);
    }, () => client);

    final rows = await db.query('ihm_markers', where: 'ihmCheckpointId = 100 AND deleted = 0');
    expect(rows.length, 1);
    expect(rows.single['xPercent'], 0.7);
    expect(rows.single['synced'], 1);
    markers = (await IhmOfflineService.getLocalMarkers(1)).where((m) => m.ihmCheckpointId == 100).toList();
    expect(markers.single.xPercent, 0.7);
  });
}
