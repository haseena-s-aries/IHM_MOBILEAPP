import 'dart:convert';
import 'dart:io';

import 'package:Auras/Db/database_helper.dart';
import 'package:Auras/ihm_area.dart';
import 'package:Auras/service/IhmOfflineService.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('offline rotate: instant local rotation, server rotations synced after upload', () async {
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
    await db.insert('ihm_checkpoints', {'id': 100, 'surveyJobId': 1, 'ihmAreaId': 10, 'sampleNo': 'S01', 'samplingCheck': 'S'});
    final cp = IhmCheckpoint(id: 100, sampleNo: 'S01', surveyJobId: 1, ihmAreaId: 10, samplingCheck: 'S');

    // A real 40x20 JPEG.
    final jpeg = Uint8List.fromList(img.encodeJpg(img.Image(width: 40, height: 20)));

    // Offline: take, tick and rotate twice.
    final photo = await IhmOfflineService.saveCheckpointPhoto(checkpoint: cp, fileBytes: jpeg, fileName: 'a.jpg');
    await IhmOfflineService.saveAppendixThreeSelection(checkpoint: cp, photoIds: [photo.id]);
    final watch = Stopwatch()..start();
    var rotated = await IhmOfflineService.rotateAppendixThreeImage(photo);
    expect(rotated.localTurns, 1);
    rotated = await IhmOfflineService.rotateAppendixThreeImage(rotated);
    expect(rotated.localTurns, 2);
    watch.stop();
    // Instant: no image decoding/encoding on the phone.
    expect(watch.elapsedMilliseconds, lessThan(1000));

    // Online: sync.
    online = true;
    final calls = <String>[];
    var rotateCount = 0;
    final client = MockClient((req) async {
      final p = req.url.path;
      if (req.method == 'POST' && p.endsWith('/checkpoints/100/photos')) {
        calls.add('upload');
        return http.Response(jsonEncode({'id': 900, 'filePath': '/uploads/x/900.jpg'}), 200);
      }
      if (p.endsWith('/appendix-three-selection')) {
        calls.add('select ${jsonDecode(req.body)['photoIds']}');
        return http.Response('[]', 200);
      }
      if (p.endsWith('/sampling-photos/900/appendix-three-rotate')) {
        rotateCount++;
        calls.add('rotate 900');
        final w = rotateCount.isOdd ? 20 : 40;
        final h = rotateCount.isOdd ? 40 : 20;
        return http.Response(jsonEncode({
          'id': 900, 'filePath': '/uploads/x/900.jpg',
          'appendixThreeEditedFilePath': '/uploads/a3/r$rotateCount.jpg',
          'appendixThreeWidth': w, 'appendixThreeHeight': h,
        }), 200);
      }
      if (p.startsWith('/uploads/a3/')) {
        calls.add('download $p');
        return http.Response.bytes(jpeg, 200);
      }
      return http.Response('[]', 200);
    });
    await http.runWithClient(() => IhmOfflineService.syncPendingIhmData(), () => client);

    expect(calls, [
      'upload', 'select [900]', 'rotate 900', 'rotate 900',
      'download /uploads/a3/r2.jpg',
    ]);
    final row = (await db.query('ihm_sampling_photos', where: 'id = 900')).single;
    expect(row['appendixThreeEditedFilePath'], '/uploads/a3/r2.jpg');
    expect(row['showInAppendixThree'], 1);
    expect(row['synced'], 1);
    // Server image downloaded, so the on-screen turn count is back to 0.
    expect(row['appendixThreeLocalTurns'], 0);
    expect(File(row['appendixThreeEditedLocalFilePath'] as String).existsSync(), isTrue);
  });
}
