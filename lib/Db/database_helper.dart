import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:Auras/model/CarogDetails_model.dart';
import 'package:Auras/model/Recommendation.dart';
import 'package:Auras/model/loadout.dart';
import 'package:Auras/model/towage.dart';
import 'package:Auras/model/seafastening.dart';
import 'package:Auras/screen/screen/Seafastening_certificate_screen.dart';
import 'package:Auras/service/api_service.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:Auras/model/DRecommendation.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();
  static Database? _database;

  DatabaseHelper._internal();

  factory DatabaseHelper() => instance;
  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await initDB();
    return _database!;
  }

  Future<Database> initDB() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'auras.db');

    return await openDatabase(
      path,
      version: 17,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE towage_certificates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        headerImagePath TEXT,
        certificateType TEXT,
        jobNumber TEXT,
        projectTitle TEXT,
        certificateNumber TEXT,
        clientName TEXT,
        cargo TEXT,
        departurePort TEXT,
        arrivalPort TEXT,
        issuedDate TEXT,
        noDateCheckbox INTEGER,
        surveyedBy TEXT,
        reviewedBy TEXT,
        towName TEXT,
        tugName TEXT,
        stampPath TEXT,
        signaturePath TEXT,
        signatureClient TEXT,
        isCargoDetailsNA INTEGER,
        includeAnnexure2 INTEGER,
        includeCargoDetails INTEGER,
        synced INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE seafastening_certificates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        userId TEXT,
        headerImagePath TEXT,
        certificateTitle TEXT,
        issuedBy TEXT,
        client TEXT,
        transportUnit TEXT,
        projectTitle TEXT,
        fromPort TEXT,
        toPort TEXT,
        jobNumber TEXT,
        certificateNumber TEXT,
        issuedDate TEXT,
        slNo INTEGER,
        stampPath TEXT,
        signaturePath TEXT,
        signatureClient TEXT,
        isCargoDetailsNA INTEGER,
        includeCargoDetails INTEGER,
        cargo TEXT,
        serialNo INTEGER,
        location TEXT,
        idMarkings TEXT,
        weight TEXT,
        dimensions TEXT,
        remarks TEXT,
        includeAnnexure2 INTEGER,
        synced INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE default_recommendations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        certificateId INTEGER,
        recommendationText TEXT,
        FOREIGN KEY (certificateId) REFERENCES towage_certificates(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE recommendations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        certificateId INTEGER,
        recommendationText TEXT,
        FOREIGN KEY (certificateId) REFERENCES seafastening_certificates(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE cargo_details (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        certificateId INTEGER,
        serialNo INTEGER,
        location TEXT,
        cargos TEXT,
        idMarkings TEXT,
        weight TEXT,
        dimensions TEXT,
        remarks TEXT,
        FOREIGN KEY (certificateId) REFERENCES towage_certificates(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE loadout_certificates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        headerImagePath TEXT,
        certificateTitle TEXT,
        operationType TEXT,
        jobNumber TEXT,
        projectTitle TEXT,
        certificateNumber TEXT,
        client TEXT,
        cargo TEXT,
        modeOfOperation TEXT,
        bargeVessel TEXT,
        issuedBy TEXT,
        location TEXT,
        issuedDate TEXT,
        noDateCheckbox INTEGER,
        stampPath TEXT,
        signaturePath TEXT,
        signatureClient TEXT,
        includeCargoDetails INTEGER,
        isCargoDetailsNA INTEGER,
        synced INTEGER DEFAULT 0
      )
    ''');

    await _createIhmOfflineTables(db);
    await _createExSurveyOfflineTables(db);
    await _createSurveyJobCacheTables(db);
    await _createSyncMetadataTables(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE towage_certificates ADD COLUMN synced INTEGER DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE seafastening_certificates ADD COLUMN synced INTEGER DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE loadout_certificates ADD COLUMN synced INTEGER DEFAULT 0',
      );
    }

    if (oldVersion < 4) {
      await _createIhmOfflineTables(db);
    }

    if (oldVersion < 5) {
      await _createIhmOfflineTables(db);
      await _createExSurveyOfflineTables(db);
    }

    if (oldVersion < 6) {
      await _createSurveyJobCacheTables(db);
    }

    if (oldVersion >= 4 && oldVersion < 7) {
      await _addColumnIfMissing(
        db,
        tableName: 'ihm_layout_images',
        columnName: 'localFilePath',
        definition: 'TEXT',
      );
    }

    if (oldVersion < 8) {
      await _createSyncMetadataTables(db);
    }

    if (oldVersion < 9) {
      await _addColumnIfMissing(
        db,
        tableName: 'ihm_checkpoints',
        columnName: 'auditStatus',
        definition: "TEXT DEFAULT 'Pending'",
      );
    }

    if (oldVersion < 10) {
      await _addIhmSamplingPhotoOfflineColumns(db);
    }

    if (oldVersion < 11) {
      await _addColumnIfMissing(
        db,
        tableName: 'ihm_sampling_photos',
        columnName: 'appendixThreeEditedLocalFilePath',
        definition: 'TEXT',
      );
    }

    if (oldVersion < 12) {
      // Area -> layout mapping so shared layouts (machinery / GA) resolve
      // correctly per area while offline.
      await _createIhmOfflineTables(db);
    }

    if (oldVersion < 13) {
      await _movePendingIhmPhotosToNegativeIds(db);
    }

    if (oldVersion < 15) {
      // Quarter turns shown on top of the local image while a rotation is
      // waiting for the server (makes rotate instant).
      await _addColumnIfMissing(
        db,
        tableName: 'ihm_sampling_photos',
        columnName: 'appendixThreeLocalTurns',
        definition: 'INTEGER DEFAULT 0',
      );
    }

    if (oldVersion < 16) {
      // Checkpoint recommendations table (created only if missing).
      await _createIhmOfflineTables(db);
    }

    if (oldVersion < 17) {
      // Offline AI queue (created only if missing).
      await _createIhmOfflineTables(db);
    }

    if (oldVersion < 14) {
      // Excel row order for checkpoint cards.
      await _addColumnIfMissing(
        db,
        tableName: 'ihm_checkpoints',
        columnName: 'sourceRowNumber',
        definition: 'INTEGER',
      );
    }
  }

  /// Offline photos used to get positive auto-increment ids, the same id space
  /// as server photo ids. Caching a server photo with the same id then
  /// overwrote (lost) the pending offline photo. Pending photos now use
  /// negative ids; move any existing ones (and their queue entries).
  Future<void> _movePendingIhmPhotosToNegativeIds(Database db) async {
    try {
      await db.transaction((txn) async {
        final pending = await txn.query(
          'ihm_sampling_photos',
          columns: ['id'],
          where: 'id > 0 AND synced = 0 AND (serverId IS NULL OR serverId = 0)',
        );
        for (final row in pending) {
          final oldId = int.tryParse(row['id']?.toString() ?? '') ?? 0;
          if (oldId <= 0) continue;
          final newId = -oldId;
          await txn.update(
            'ihm_sampling_photos',
            {'id': newId},
            where: 'id = ?',
            whereArgs: [oldId],
          );
          final queueRows = await txn.query(
            'ihm_sync_queue',
            columns: ['id', 'payloadJson'],
            where: "entityType = 'photo' AND entityLocalId = ?",
            whereArgs: [oldId],
          );
          for (final queueRow in queueRows) {
            Map<String, dynamic> payload;
            try {
              payload = Map<String, dynamic>.from(
                jsonDecode(queueRow['payloadJson']?.toString() ?? '{}') as Map,
              );
            } catch (_) {
              payload = {};
            }
            payload['localId'] = newId;
            await txn.update(
              'ihm_sync_queue',
              {'entityLocalId': newId, 'payloadJson': jsonEncode(payload)},
              where: 'id = ?',
              whereArgs: [queueRow['id']],
            );
          }
        }
      });
    } catch (error) {
      debugPrint('DB upgrade: moving pending IHM photo ids failed: $error');
    }
  }

  Future<void> _addIhmSamplingPhotoOfflineColumns(Database db) async {
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'localFilePath',
      definition: 'TEXT',
    );
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'showInAppendixThree',
      definition: 'INTEGER DEFAULT 0',
    );
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'appendixThreeSortOrder',
      definition: 'INTEGER DEFAULT 0',
    );
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'appendixThreeEditedFilePath',
      definition: 'TEXT',
    );
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'appendixThreeEditedLocalFilePath',
      definition: 'TEXT',
    );
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'appendixThreeWidth',
      definition: 'INTEGER',
    );
    await _addColumnIfMissing(
      db,
      tableName: 'ihm_sampling_photos',
      columnName: 'appendixThreeHeight',
      definition: 'INTEGER',
    );
  }

  Future<void> _addColumnIfMissing(
    Database db, {
    required String tableName,
    required String columnName,
    required String definition,
  }) async {
    final columns = await db.rawQuery('PRAGMA table_info($tableName)');
    final exists = columns.any(
      (column) =>
          column['name']?.toString().toLowerCase() ==
          columnName.toLowerCase(),
    );
    if (!exists) {
      await db.execute('ALTER TABLE $tableName ADD COLUMN $columnName $definition');
    }
  }

  Future<void> _createSurveyJobCacheTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS survey_jobs_cache (
        id INTEGER NOT NULL,
        surveyType TEXT NOT NULL,
        userId INTEGER NOT NULL,
        isAdmin INTEGER NOT NULL DEFAULT 0,
        payloadJson TEXT NOT NULL,
        updatedAt TEXT,
        PRIMARY KEY (id, surveyType, userId, isAdmin)
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS IX_survey_jobs_cache_scope
        ON survey_jobs_cache(surveyType, userId, isAdmin)
    ''');
  }

  Future<void> _createSyncMetadataTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_metadata (
        key TEXT PRIMARY KEY,
        value TEXT,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_cached_files (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        surveyJobId INTEGER NOT NULL,
        fileType TEXT NOT NULL,
        serverPath TEXT,
        localPath TEXT,
        fileName TEXT,
        updatedAt TEXT,
        UNIQUE(surveyJobId, fileType, serverPath)
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS IX_ihm_cached_files_job_type
        ON ihm_cached_files(surveyJobId, fileType)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS survey_job_sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        surveyJobId INTEGER NOT NULL,
        entityType TEXT NOT NULL,
        operation TEXT NOT NULL,
        payloadJson TEXT NOT NULL,
        status INTEGER DEFAULT 0,
        retryCount INTEGER DEFAULT 0,
        lastError TEXT,
        createdAt TEXT,
        updatedAt TEXT
      )
    ''');
  }

  Future<void> _createIhmOfflineTables(Database db) async {
    // AI requests made offline, run after the next sync (see AiQueueService).
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_ai_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        checkpointId INTEGER NOT NULL,
        surveyJobId INTEGER,
        label TEXT,
        inputJson TEXT NOT NULL,
        status TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        resultJson TEXT,
        error TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_areas (
        id INTEGER PRIMARY KEY,
        surveyJobId INTEGER NOT NULL,
        areaName TEXT,
        description TEXT,
        sortOrder INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_checkpoints (
        id INTEGER PRIMARY KEY,
        surveyJobId INTEGER NOT NULL,
        ihmAreaId INTEGER NOT NULL,
        sampleNo TEXT,
        description TEXT,
        tableType TEXT,
        location TEXT,
        equipmentName TEXT,
        component TEXT,
        tableAB TEXT,
        hazardousMaterial TEXT,
        quantityUnitKg TEXT,
        quantityNo TEXT,
        quantityTotalKg TEXT,
        manufacturerBrandName TEXT,
        documentAnalysisResult TEXT,
        samplingCheck TEXT,
        visualCheck TEXT,
        checkResult TEXT,
        result TEXT,
        auditStatus TEXT DEFAULT 'Pending',
        remarks TEXT,
        isPchm INTEGER DEFAULT 0,
        locationRemarks TEXT,
        sourceRowNumber INTEGER,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_markers (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        surveyJobId INTEGER NOT NULL,
        ihmAreaId INTEGER,
        ihmCheckpointId INTEGER,
        imagePath TEXT,
        xPercent REAL,
        yPercent REAL,
        markerLabel TEXT,
        notes TEXT,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_sampling_photos (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        surveyJobId INTEGER NOT NULL,
        ihmAreaId INTEGER,
        ihmCheckpointId INTEGER NOT NULL,
        filePath TEXT,
        localFilePath TEXT,
        caption TEXT,
        showInAppendixThree INTEGER DEFAULT 0,
        appendixThreeSortOrder INTEGER DEFAULT 0,
        appendixThreeEditedFilePath TEXT,
        appendixThreeEditedLocalFilePath TEXT,
        appendixThreeWidth INTEGER,
        appendixThreeHeight INTEGER,
        appendixThreeLocalTurns INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_layout_images (
        id INTEGER PRIMARY KEY,
        surveyJobId INTEGER NOT NULL,
        ihmAreaId INTEGER,
        filePath TEXT,
        localFilePath TEXT,
        originalFileName TEXT,
        contentType TEXT,
        isCommon INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    // Approved checkpoint recommendations (one per checkpoint). json holds the
    // recommendation; synced = 0 while a change waits for the server.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_checkpoint_recommendations (
        checkpointId INTEGER PRIMARY KEY,
        surveyJobId INTEGER,
        json TEXT,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    // One layout file can apply to many areas (a machinery layout assigned to
    // several areas, or the common GA layout). ihm_layout_images is keyed by
    // the server layout id, so the per-area assignment is stored here.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_area_layouts (
        surveyJobId INTEGER NOT NULL,
        ihmAreaId INTEGER NOT NULL,
        layoutId INTEGER NOT NULL,
        sortOrder INTEGER DEFAULT 0,
        updatedAt TEXT,
        PRIMARY KEY (surveyJobId, ihmAreaId, layoutId)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ihm_sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entityType TEXT NOT NULL,
        entityLocalId INTEGER NOT NULL,
        operation TEXT NOT NULL,
        payloadJson TEXT NOT NULL,
        status INTEGER DEFAULT 0,
        retryCount INTEGER DEFAULT 0,
        lastError TEXT,
        createdAt TEXT,
        updatedAt TEXT
      )
    ''');
  }

  Future<void> _createExSurveyOfflineTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_equipment (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        surveyJobId INTEGER NOT NULL,
        equipmentId TEXT,
        rfidTag TEXT,
        area TEXT,
        location TEXT,
        equipmentType TEXT,
        description TEXT,
        manufacturer TEXT,
        model TEXT,
        serialNumber TEXT,
        isActive INTEGER DEFAULT 1,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_checklist_questions (
        id INTEGER PRIMARY KEY,
        questionCode TEXT,
        inspectionType TEXT,
        questionText TEXT,
        sortOrder INTEGER DEFAULT 0,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_checklist_answers (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        exEquipmentId INTEGER NOT NULL,
        exChecklistQuestionId INTEGER NOT NULL,
        inspectionType TEXT,
        result TEXT,
        comment TEXT,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT,
        UNIQUE(exEquipmentId, exChecklistQuestionId) ON CONFLICT REPLACE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_defects (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        surveyJobId INTEGER NOT NULL,
        exEquipmentId INTEGER NOT NULL,
        equipmentCode TEXT,
        defectNumber TEXT,
        description TEXT,
        severity TEXT,
        recommendation TEXT,
        status TEXT,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_photos (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        surveyJobId INTEGER NOT NULL,
        exEquipmentId INTEGER,
        originalFileName TEXT,
        filePath TEXT,
        localFilePath TEXT,
        uploadedAt TEXT,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_documents (
        id INTEGER PRIMARY KEY,
        serverId INTEGER,
        surveyJobId INTEGER NOT NULL,
        documentType TEXT,
        originalFileName TEXT,
        filePath TEXT,
        localFilePath TEXT,
        sizeBytes INTEGER DEFAULT 0,
        deleted INTEGER DEFAULT 0,
        synced INTEGER DEFAULT 1,
        updatedAt TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS ex_sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entityType TEXT NOT NULL,
        entityLocalId INTEGER NOT NULL,
        operation TEXT NOT NULL,
        payloadJson TEXT NOT NULL,
        status INTEGER DEFAULT 0,
        retryCount INTEGER DEFAULT 0,
        lastError TEXT,
        createdAt TEXT,
        updatedAt TEXT
      )
    ''');
  }

  //synced all certficate
  Future<void> syncAllCertificates() async {
    final db = DatabaseHelper.instance;
    final isOnline = await isConnected();

    if (!isOnline) {
      print("📴 Offline – Sync postponed.");
      return;
    }

    try {
      // ✅ 1. Towage Certificates
      final unsyncedTowage = await db.getUnsyncedTowageCertificates();
      for (final cert in unsyncedTowage) {
        final certJson = cert.toJson()
          ..['model'] = 'Towage'
          ..remove('id'); // Remove local ID

        final response = await ApiService.submitTowageCertificate(certJson);
        print("✅ Synced Towage: $response");
        await db.markTowageCertificateAsSynced(cert.id!);
      }

      // ✅ 2. Seafastening Certificates
      final unsyncedSeafastening = await db
          .getUnsyncedSeaFasteningCertificates();
      for (final cert in unsyncedSeafastening) {
        final certJson = cert.toJson()
          ..['model'] = 'Seafastening'
          ..remove('id');

        // Fix nested list items if needed
        if (certJson['cargoDetails'] != null &&
            certJson['cargoDetails'] is List) {
          certJson['cargoDetails'] = (certJson['cargoDetails'] as List).map((
            item,
          ) {
            final fixed = Map<String, dynamic>.from(item);
            fixed.remove('id');
            return fixed;
          }).toList();
        }

        final response = await ApiService.submitSeafasteningCertificate(
          certJson,
        );
        print("✅ Synced Seafastening: $response");
        await db.markSeaFasteningCertificateAsSynced(cert.id!);
      }

      // ✅ 3. Loadout Certificates
      final unsyncedLoadout = await db.getUnsyncedLoadoutCertificates();
      for (final cert in unsyncedLoadout) {
        final certJson = cert.toJson()
          ..['model'] = 'Loadout'
          ..remove('id');

        if (certJson['cargoDetails'] != null &&
            certJson['cargoDetails'] is List) {
          certJson['cargoDetails'] = (certJson['cargoDetails'] as List).map((
            item,
          ) {
            final fixed = Map<String, dynamic>.from(item);
            fixed.remove('id');
            return fixed;
          }).toList();
        }

        final response = await ApiService.submitLoadoutCertificate(certJson);
        print("✅ Synced Loadout: $response");
        await db.markLoadoutCertificateAsSynced(cert.id!);
      }

      print("🟢 All offline certificates synced successfully.");
    } catch (e) {
      print("❌ Sync failed: $e");
    }
  }

  ///UNSYNCED METHODS

  Future<List<TowageCertificate>> getUnsyncedTowageCertificates() async {
    final db = await database;
    final maps = await db.query('towage_certificates', where: 'synced = 0');
    return maps.map((map) => TowageCertificate.fromMap(map)).toList();
  }

  Future<List<SeaFasteningCertificate>>
  getUnsyncedSeaFasteningCertificates() async {
    final db = await database;
    final maps = await db.query(
      'seafastening_certificates',
      where: 'synced = 0',
    );
    return maps.map((map) => SeaFasteningCertificate.fromMap(map)).toList();
  }

  Future<List<LoadoutCertificate>> getUnsyncedLoadoutCertificates() async {
    final db = await database;
    final maps = await db.query('loadout_certificates', where: 'synced = 0');
    return maps.map((map) => LoadoutCertificate.fromMap(map)).toList();
  }

  ///End unsynced method

  ///
  ///SYNCED METHOD
  Future<void> markTowageCertificateAsSynced(int id) async {
    final db = await database;
    await db.update(
      'towage_certificates',
      {'synced': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> markSeaFasteningCertificateAsSynced(int id) async {
    final db = await database;
    await db.update(
      'seafastening_certificates',
      {'synced': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> markLoadoutCertificateAsSynced(int id) async {
    final db = await database;
    await db.update(
      'loadout_certificates',
      {'synced': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  ///END SYNCED METHOD

  /// TOWAGE OPERATIONS
  Future<int> insertCertificate(TowageCertificate cert) async {
    final db = await database;
    return await db.insert('towage_certificates', cert.toMap());
  }

  Future<List<TowageCertificate>> getAllCertificates() async {
    final db = await database;
    final maps = await db.query('towage_certificates');

    List<TowageCertificate> list = [];

    for (final map in maps) {
      final cert = TowageCertificate.fromMap(map);
      cert.defaultRecommendations = await getRecommendations(cert.id!);
      cert.cargoDetails = await getCargoDetails(cert.id!);
      list.add(cert);
    }

    return list;
  }

  Future<void> upsertTowageCertificate(Map<String, dynamic> certData) async {
    final db = await database;
    final id = certData['id'];

    final existing = await db.query(
      'towage_certificates',
      where: 'id = ?',
      whereArgs: [id],
    );

    if (existing.isEmpty) {
      // Insert if not present
      certData['synced'] = 1;
      await db.insert('towage_certificates', certData);
    }
  }

  Future<TowageCertificate?> getTowageCertificateById(int id) async {
    final db = await database;
    final maps = await db.query(
      'towage_certificates',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isNotEmpty) {
      return TowageCertificate.fromMap(maps.first);
    }
    return null;
  }

  Future<void> deleteCertificate(int id) async {
    final db = await database;
    await db.delete('towage_certificates', where: 'id = ?', whereArgs: [id]);
  }

  ///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////

  /// SEAFASTENING OPERATIONS
  Future<int> insertSeaFastening(SeaFasteningCertificate cert) async {
    final db = await database;
    return await db.insert(
      'seafastening_certificates',
      cert.toMap(forInsert: true),
    );
  }

  Future<List<SeaFasteningCertificate>>
  getAllUnsyncedSeaFasteningCertificates() async {
    final db = await database;

    final maps = await db.query(
      'seafastening_certificates',
      where: 'synced = ?',
      whereArgs: [0],
    );
    List<SeaFasteningCertificate> list = [];

    for (final map in maps) {
      final cert = SeaFasteningCertificate.fromMap(map);
      cert.recommendations = await getSeafasteningRecommendations(cert.id!);
      cert.cargoDetails = await getCargoDetails(cert.id!);
      list.add(cert);
    }

    return list;
  }

  Future<SeaFasteningCertificate?> getSeafasteningCertificateById(
    int id,
  ) async {
    final db = await database;
    final maps = await db.query(
      'seafastening_certificates',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isNotEmpty) {
      return SeaFasteningCertificate.fromMap(maps.first);
    }
    return null;
  }

  Future<void> deleteSeaFastening(int id) async {
    final db = await database;
    await db.delete(
      'seafastening_certificates',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// COMMON CHILD TABLES
  Future<void> insertRecommendations(
    List<DefaultRecommendation> recommendations,
    int certificateId,
  ) async {
    final db = await database;
    for (final recommendation in recommendations) {
      await db.insert('default_recommendations', {
        'certificateId': certificateId,
        'recommendationText': recommendation.recommendationText,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<void> insertSeafasteningRecommendations(
    List<Recommendation> recommendations,
    int certificateId,
  ) async {
    final db = await database;
    for (final r in recommendations) {
      await db.insert('recommendations', {
        'certificateId': certificateId,
        'recommendationText': r.recommendationText,
      });
    }
  }

  Future<List<DefaultRecommendation>> getRecommendations(
    int certificateId,
  ) async {
    final db = await database;
    final maps = await db.query(
      'default_recommendations',
      where: 'certificateId = ?',
      whereArgs: [certificateId],
    );
    return List.generate(
      maps.length,
      (i) => DefaultRecommendation.fromJson(maps[i]),
    );
  }

  Future<List<Recommendation>> getSeafasteningRecommendations(
    int certificateId,
  ) async {
    final db = await database;
    final maps = await db.query(
      'recommendations',
      where: 'certificateId = ?',
      whereArgs: [certificateId],
    );
    return List.generate(maps.length, (i) => Recommendation.fromMap(maps[i]));
  }

  Future<List<String>> fetchSeafasteningRecommendationTexts(
    int certificateId,
  ) async {
    final db = await database;
    final maps = await db.query(
      'recommendations',
      where: 'certificateId = ?',
      whereArgs: [certificateId],
    );
    return List<String>.from(
      maps.map((row) => row['recommendationText'] as String),
    );
  }

  Future<void> insertCargoDetails(List<CargoDetail> list) async {
    final db = await database;
    for (var item in list) {
      await db.insert('cargo_details', item.toJson(forInsert: true));
    }
  }

  Future<List<CargoDetail>> getCargoDetails(int certificateId) async {
    final db = await database;
    final maps = await db.query(
      'cargo_details',
      where: 'certificateId = ?',
      whereArgs: [certificateId],
    );

    return List.generate(maps.length, (i) => CargoDetail.fromJson(maps[i]));
  }

  /////////////////////////////////////////////////////////////////////////////////////////////////////////////////////

  /// LOADOUT OPERATIONS
  Future<int> insertLoadoutCertificate(LoadoutCertificate cert) async {
    final db = await database;
    return await db.insert('loadout_certificates', cert.toMap());
  }

  Future<List<LoadoutCertificate>> getAllLoadoutCertificates() async {
    final db = await database;
    final maps = await db.query('loadout_certificates');
    return List.generate(
      maps.length,
      (i) => LoadoutCertificate.fromMap(maps[i]),
    );
  }

  Future<LoadoutCertificate?> getLoadoutCertificateById(int id) async {
    final db = await database;
    final result = await db.query(
      'loadout_certificates',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (result.isNotEmpty) {
      return LoadoutCertificate.fromMap(result.first);
    }
    return null;
  }

  Future<void> deleteLoadoutCertificate(int id) async {
    final db = await database;
    await db.delete('loadout_certificates', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> logTableSchema(String table) async {
    final db = await database;
    final result = await db.rawQuery('PRAGMA table_info($table)');
    print('🧩 Table schema for $table:');
    for (final row in result) {
      print(row);
    }
  }
}
