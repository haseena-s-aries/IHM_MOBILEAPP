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
  test('offline report-image selection syncs with server ids', () async {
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
    await db.insert('ihm_checkpoints', {'id': 100, 'surveyJobId': 1, 'ihmAreaId': 10, 'sampleNo': 'V', 'visualCheck': 'V'});
    final cp = IhmCheckpoint(id: 100, sampleNo: 'V', surveyJobId: 1, ihmAreaId: 10, visualCheck: 'V');

    // Offline: take a photo and tick it for the report.
    final photo = await IhmOfflineService.saveCheckpointPhoto(
      checkpoint: cp, fileBytes: Uint8List.fromList([1, 2, 3]), fileName: 'a.jpg');
    await IhmOfflineService.saveAppendixThreeSelection(checkpoint: cp, photoIds: [photo.id]);
    final local = await IhmOfflineService.getLocalCheckpointPhotos(100);
    expect(photo.id, lessThan(0));
    expect(local.single.showInAppendixThree, isTrue);

    // Online: sync.
    online = true;
    String? appendixBody;
    final client = MockClient((req) async {
      final p = req.url.path;
      if (req.method == 'POST' && p.endsWith('/checkpoints/100/photos')) {
        return http.Response(jsonEncode({'id': 900, 'filePath': '/uploads/x/900.jpg', 'ihmCheckpointId': 100}), 200);
      }
      if (p.endsWith('/appendix-three-selection')) {
        appendixBody = req.body;
        return http.Response(jsonEncode([{'id': 900, 'filePath': '/uploads/x/900.jpg', 'showInAppendixThree': true, 'appendixThreeSortOrder': 1}]), 200);
      }
      return http.Response('[]', 200);
    });
    await http.runWithClient(() => IhmOfflineService.syncPendingIhmData(), () => client);
    final after = await IhmOfflineService.getLocalCheckpointPhotos(100);
    // Sent after the upload, with the photo's server id.
    expect(jsonDecode(appendixBody!)['photoIds'], [900]);
    expect(after.single.id, 900);
    expect(after.single.showInAppendixThree, isTrue);
  });
}
