import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'connectivity_service.dart';

/// Status of a queued sighting.
enum PendingStatus { pending, uploading, failed }

/// A locust sighting waiting to be delivered to Firestore.
///
/// The payload is stored as neutral, JSON-serializable primitives (no
/// `GeoPoint`/`Timestamp` objects) so it survives a database round-trip; the
/// Firestore document is reconstructed at flush time. The optional photo is
/// stored as a file on disk (not a blob) and uploaded to Cloud Storage when
/// the row is delivered.
class PendingSighting {
  PendingSighting({
    required this.id,
    required this.lat,
    required this.lng,
    required this.obsDateMillis,
    required this.scheduledTimeMillis,
    required this.country,
    required this.maturity,
    required this.breeding,
    required this.behaviour,
    required this.lifeStage,
    required this.density,
    required this.installID,
    required this.createdAtMillis,
    this.photoFilePath,
    this.status = PendingStatus.pending,
    this.attemptCount = 0,
    this.lastError,
  });

  final String id;
  final double lat;
  final double lng;
  final int obsDateMillis;
  final int scheduledTimeMillis;
  final String country;
  final String maturity;
  final String breeding;
  final String behaviour;
  final String lifeStage;
  final String density;
  final String installID;
  final int createdAtMillis;
  final String? photoFilePath;
  PendingStatus status;
  int attemptCount;
  String? lastError;

  bool get hasPhoto => photoFilePath != null && photoFilePath!.isNotEmpty;

  DateTime get createdAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAtMillis);

  Map<String, Object?> toRow() => {
        'id': id,
        'lat': lat,
        'lng': lng,
        'obsDate': obsDateMillis,
        'scheduledTime': scheduledTimeMillis,
        'country': country,
        'maturity': maturity,
        'breeding': breeding,
        'behaviour': behaviour,
        'lifeStage': lifeStage,
        'density': density,
        'installID': installID,
        'createdAt': createdAtMillis,
        'photoPath': photoFilePath,
        'status': status.name,
        'attemptCount': attemptCount,
        'lastError': lastError,
      };

  static PendingSighting fromRow(Map<String, Object?> r) => PendingSighting(
        id: r['id'] as String,
        lat: (r['lat'] as num).toDouble(),
        lng: (r['lng'] as num).toDouble(),
        obsDateMillis: (r['obsDate'] as num).toInt(),
        scheduledTimeMillis: (r['scheduledTime'] as num).toInt(),
        country: (r['country'] as String?) ?? '',
        maturity: (r['maturity'] as String?) ?? 'N/A',
        breeding: (r['breeding'] as String?) ?? 'N/A',
        behaviour: (r['behaviour'] as String?) ?? 'N/A',
        lifeStage: (r['lifeStage'] as String?) ?? 'N/A',
        density: (r['density'] as String?) ?? 'N/A',
        installID: (r['installID'] as String?) ?? '',
        createdAtMillis: (r['createdAt'] as num).toInt(),
        photoFilePath: r['photoPath'] as String?,
        status: PendingStatus.values.firstWhere(
          (s) => s.name == (r['status'] as String?),
          orElse: () => PendingStatus.pending,
        ),
        attemptCount: (r['attemptCount'] as num?)?.toInt() ?? 0,
        lastError: r['lastError'] as String?,
      );
}

/// Durable, offline-first outbox for locust sightings.
///
/// Every submission is written here first (sqflite + a photo file on disk),
/// then we attempt an immediate [flush]. When online the row delivers and is
/// removed instantly so the UX matches the old direct-submit path; when
/// offline it stays in the outbox with a visible status and auto-syncs on the
/// next connectivity-restored / app-resume / app-start event.
///
/// Idempotency: the queue row id doubles as the Firestore document id, so a
/// retry (or Firestore's own offline write queue racing us) can never create a
/// duplicate observation.
class SightingQueueService {
  SightingQueueService._internal();
  static final SightingQueueService _instance =
      SightingQueueService._internal();
  factory SightingQueueService() => _instance;

  static const String _dbName = 'field_friend_outbox.db';
  static const String _table = 'pending_sightings';
  static const String _scheduledCollection = 'scheduledLocustObservations';

  final Uuid _uuid = const Uuid();

  /// Live list of queued sightings for badges / the Outbox sheet.
  final ValueNotifier<List<PendingSighting>> items =
      ValueNotifier<List<PendingSighting>>(const []);

  /// Convenience count notifier for badges.
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);

  Database? _db;
  bool _flushing = false;
  Directory? _photoDir;

  bool get _supported => !kIsWeb;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, _dbName);
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $_table (
            id TEXT PRIMARY KEY,
            lat REAL NOT NULL,
            lng REAL NOT NULL,
            obsDate INTEGER NOT NULL,
            scheduledTime INTEGER NOT NULL,
            country TEXT,
            maturity TEXT,
            breeding TEXT,
            behaviour TEXT,
            lifeStage TEXT,
            density TEXT,
            installID TEXT,
            createdAt INTEGER NOT NULL,
            photoPath TEXT,
            status TEXT NOT NULL,
            attemptCount INTEGER NOT NULL DEFAULT 0,
            lastError TEXT
          )
        ''');
      },
    );
    return _db!;
  }

  Future<Directory> get _photoDirectory async {
    if (_photoDir != null) return _photoDir!;
    final dir = await getApplicationDocumentsDirectory();
    final out = Directory(p.join(dir.path, 'outbox_photos'));
    if (!await out.exists()) {
      await out.create(recursive: true);
    }
    _photoDir = out;
    return out;
  }

  /// Loads queued rows into [items] (call once on first UI mount).
  Future<void> refreshItems() async {
    if (!_supported) return;
    try {
      final db = await _database;
      final rows = await db.query(_table, orderBy: 'createdAt ASC');
      final list = rows.map(PendingSighting.fromRow).toList();
      items.value = list;
      pendingCount.value = list.length;
    } catch (e) {
      debugPrint('[outbox] refreshItems failed: $e');
    }
  }

  /// Persists a sighting and returns its queue id. Always succeeds offline.
  ///
  /// [obsDate] is the user-selected sighting date; [scheduledTime] mirrors the
  /// old "+2h review delay" but is captured now so a report queued offline for
  /// days keeps its true timestamps once it finally syncs.
  Future<String> enqueue({
    required double lat,
    required double lng,
    required DateTime obsDate,
    required DateTime scheduledTime,
    required String country,
    required String maturity,
    required String breeding,
    required String behaviour,
    required String lifeStage,
    required String density,
    required String installID,
    Uint8List? photoBytes,
  }) async {
    final id = _uuid.v4();
    String? photoPath;
    if (photoBytes != null && _supported) {
      try {
        final dir = await _photoDirectory;
        final file = File(p.join(dir.path, '$id.jpg'));
        await file.writeAsBytes(photoBytes, flush: true);
        photoPath = file.path;
      } catch (e) {
        debugPrint('[outbox] failed to persist photo: $e');
      }
    }

    final sighting = PendingSighting(
      id: id,
      lat: lat,
      lng: lng,
      obsDateMillis: obsDate.millisecondsSinceEpoch,
      scheduledTimeMillis: scheduledTime.millisecondsSinceEpoch,
      country: country,
      maturity: maturity,
      breeding: breeding,
      behaviour: behaviour,
      lifeStage: lifeStage,
      density: density,
      installID: installID,
      createdAtMillis: DateTime.now().millisecondsSinceEpoch,
      photoFilePath: photoPath,
    );

    final db = await _database;
    await db.insert(_table, sighting.toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    await refreshItems();
    return id;
  }

  /// Attempts to deliver every queued sighting. No-op when offline or already
  /// running. Returns the number of rows successfully delivered.
  Future<int> flush() async {
    if (!_supported) return 0;
    if (_flushing) return 0;
    if (!ConnectivityService().isOnline.value) return 0;

    _flushing = true;
    int delivered = 0;
    try {
      final db = await _database;
      final rows = await db.query(_table, orderBy: 'createdAt ASC');
      for (final row in rows) {
        final s = PendingSighting.fromRow(row);
        if (!ConnectivityService().isOnline.value) break;
        final ok = await _deliver(db, s);
        if (ok) delivered++;
      }
    } catch (e) {
      debugPrint('[outbox] flush failed: $e');
    } finally {
      _flushing = false;
      await refreshItems();
    }
    return delivered;
  }

  /// Retries a single row immediately (from the Outbox UI).
  Future<bool> retry(String id) async {
    if (!_supported) return false;
    if (!ConnectivityService().isOnline.value) return false;
    try {
      final db = await _database;
      final rows = await db.query(_table, where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return false;
      final ok = await _deliver(db, PendingSighting.fromRow(rows.first));
      await refreshItems();
      return ok;
    } catch (e) {
      debugPrint('[outbox] retry failed: $e');
      return false;
    }
  }

  /// Removes a queued sighting and its photo file without sending it.
  Future<void> discard(String id) async {
    if (!_supported) return;
    try {
      final db = await _database;
      final rows = await db.query(_table, where: 'id = ?', whereArgs: [id]);
      if (rows.isNotEmpty) {
        await _deletePhoto(PendingSighting.fromRow(rows.first));
      }
      await db.delete(_table, where: 'id = ?', whereArgs: [id]);
      await refreshItems();
    } catch (e) {
      debugPrint('[outbox] discard failed: $e');
    }
  }

  Future<bool> _deliver(Database db, PendingSighting s) async {
    try {
      await db.update(_table, {'status': PendingStatus.uploading.name},
          where: 'id = ?', whereArgs: [s.id]);
      _patchInMemory(s.id, status: PendingStatus.uploading);

      String? photoUrl;
      String? photoStoragePath;
      if (s.hasPhoto) {
        final file = File(s.photoFilePath!);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          photoStoragePath =
              'sighting_photos/${s.installID}/${s.createdAtMillis}.jpg';
          final ref = FirebaseStorage.instance.ref().child(photoStoragePath);
          await ref
              .putData(bytes, SettableMetadata(contentType: 'image/jpeg'))
              .timeout(const Duration(seconds: 45));
          photoUrl = await ref
              .getDownloadURL()
              .timeout(const Duration(seconds: 20));
        }
      }

      final data = <String, dynamic>{
        'location': GeoPoint(s.lat, s.lng),
        'obsDate': Timestamp.fromMillisecondsSinceEpoch(s.obsDateMillis),
        'Country': s.country,
        'Maturity': s.maturity,
        'Breeding': s.breeding,
        'Behaviour': s.behaviour,
        'LifeStage': s.lifeStage,
        'Density': s.density,
        'UCG': 'Yes',
        'scheduledTime':
            Timestamp.fromMillisecondsSinceEpoch(s.scheduledTimeMillis),
        'isScheduled': true,
        'installID': s.installID,
        'Verified': '',
        if (photoUrl != null) 'photoUrl': photoUrl,
        if (photoStoragePath != null) 'photoPath': photoStoragePath,
      };

      // Deterministic doc id (== queue id) keeps the write idempotent across
      // retries and Firestore's own offline write queue.
      await FirebaseFirestore.instance
          .collection(_scheduledCollection)
          .doc(s.id)
          .set(data)
          .timeout(const Duration(seconds: 30));

      await _deletePhoto(s);
      await db.delete(_table, where: 'id = ?', whereArgs: [s.id]);
      return true;
    } catch (e) {
      debugPrint('[outbox] delivery failed for ${s.id}: $e');
      await db.update(
        _table,
        {
          'status': PendingStatus.failed.name,
          'attemptCount': s.attemptCount + 1,
          'lastError': e.toString(),
        },
        where: 'id = ?',
        whereArgs: [s.id],
      );
      _patchInMemory(s.id,
          status: PendingStatus.failed,
          attemptCount: s.attemptCount + 1,
          lastError: e.toString());
      return false;
    }
  }

  Future<void> _deletePhoto(PendingSighting s) async {
    if (!s.hasPhoto) return;
    try {
      final f = File(s.photoFilePath!);
      if (await f.exists()) await f.delete();
    } catch (e) {
      debugPrint('[outbox] photo cleanup failed: $e');
    }
  }

  void _patchInMemory(String id,
      {PendingStatus? status, int? attemptCount, String? lastError}) {
    final current = List<PendingSighting>.from(items.value);
    final idx = current.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final s = current[idx];
    if (status != null) s.status = status;
    if (attemptCount != null) s.attemptCount = attemptCount;
    if (lastError != null) s.lastError = lastError;
    items.value = current;
  }
}
