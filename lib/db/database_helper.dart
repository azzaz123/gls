import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../models/scan_record.dart';
import '../models/route_timer.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._();

  DatabaseHelper._();

  Future<Database>? _opening;

  Future<Database> get database => _opening ??= _init();

  Future<Database> _init() async => openDatabase(
        join(await getDatabasesPath(), 'scans.db'),
        version: 8,
        onCreate: (db, v) async {
          await db.execute(
            "CREATE TABLE scans("
            "id INTEGER PRIMARY KEY AUTOINCREMENT, "
            "nombre TEXT, "
            "apellido TEXT, "
            "telefono TEXT, "
            "direccion TEXT, "
            "lat REAL, "
            "lng REAL, "
            "visible INTEGER, "
            "fecha TEXT, "
            "tipo TEXT NOT NULL DEFAULT 'E')",
          );

          await _createTimerTable(db);
          await db.execute('ALTER TABLE route_timers ADD COLUMN scan_id INTEGER');
          await _createHistory(db);
          await _createPauses(db);
        },
        onUpgrade: (db, old, v) async {
          if (old < 2) {
            await _createTimerTable(db);
          }

          if (old < 3) {
            await db.execute(
              "ALTER TABLE scans ADD COLUMN "
              "tipo TEXT NOT NULL DEFAULT 'E'",
            );

            if (old >= 2) {
              await db.execute(
                'ALTER TABLE route_timers ADD COLUMN '
                'collected_packages INTEGER NOT NULL DEFAULT 0',
              );
            }
          }

          if (old < 4 && old >= 2) {
            await db.execute(
              'ALTER TABLE route_timers ADD COLUMN '
              'initial_delivered_packages INTEGER',
            );

            await db.execute(
              'ALTER TABLE route_timers ADD COLUMN '
              'initial_collected_packages INTEGER',
            );
          }

          if (old >= 2 && old < 5) {
            await db.execute(
              "ALTER TABLE route_timers ADD COLUMN "
              "tipo TEXT NOT NULL DEFAULT 'E'",
            );

            await db.execute(
              "UPDATE route_timers SET tipo = 'R' "
              "WHERE collected_packages > 0 "
              "AND collected_packages = deleted_packages",
            );
          }
          if (old < 6) await _createHistory(db);
          if (old < 7) await _createPauses(db);
          if (old < 8) await db.execute('ALTER TABLE route_timers ADD COLUMN scan_id INTEGER');
        },
      );

  // =====================================================
  // TABLA DEL CRONÓMETRO
  // =====================================================

  Future<void> _createTimerTable(Database db) => db.execute(
        "CREATE TABLE IF NOT EXISTS route_timers("
        "id INTEGER PRIMARY KEY AUTOINCREMENT, "
        "tipo TEXT NOT NULL DEFAULT 'E', "
        "started_at INTEGER NOT NULL, "
        "ended_at INTEGER, "
        "paused_at INTEGER, "
        "paused_ms INTEGER NOT NULL DEFAULT 0, "
        "initial_packages INTEGER NOT NULL DEFAULT 0, "
        "initial_delivered_packages INTEGER, "
        "initial_collected_packages INTEGER, "
        "deleted_packages INTEGER NOT NULL DEFAULT 0, "
        "collected_packages INTEGER NOT NULL DEFAULT 0, "
        "status TEXT NOT NULL DEFAULT 'running', "
        "finish_reason TEXT)",
      );

  Future<void> _createPauses(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS route_pauses(id INTEGER PRIMARY KEY AUTOINCREMENT, route_id INTEGER NOT NULL, started_at INTEGER NOT NULL, ended_at INTEGER)');
  }
  Future<void> _closePause(DatabaseExecutor db, RouteTimer t, int end) async {
    final n = await db.update('route_pauses', {'ended_at': end}, where: 'route_id = ? AND ended_at IS NULL', whereArgs: [t.id]);
    if (n == 0 && t.pausedAt != null) await db.insert('route_pauses', {'route_id': t.id, 'started_at': t.pausedAt!.millisecondsSinceEpoch, 'ended_at': end});
  }
  Future<List<Map<String, Object?>>> getPauses(int id) async => (await database).query('route_pauses', where: 'route_id = ?', whereArgs: [id], orderBy: 'started_at');
  Future<List<Map<String, Object?>>> getRoutePackages(int id) async => (await database).query('package_history', where: 'route_id = ?', whereArgs: [id], orderBy: 'completed_at, id');
  Future<List<Map<String, Object?>>> getAllPackageHistory() async => (await database).query('package_history', orderBy: 'completed_at, id');
  Future<List<RouteTimer>> getAllReportRoutes() async => (await (await database).query('route_timers', orderBy: 'started_at')).map(RouteTimer.fromMap).toList();

  Future<void> _createHistory(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS package_history(id INTEGER PRIMARY KEY AUTOINCREMENT, scan_id INTEGER, route_id INTEGER, tipo TEXT, nombre TEXT, apellido TEXT, telefono TEXT, direccion TEXT, started_at INTEGER, completed_at INTEGER NOT NULL, work_ms INTEGER, route_work_ms INTEGER, batch_size INTEGER NOT NULL DEFAULT 1)');
    await db.execute('CREATE INDEX IF NOT EXISTS package_history_day ON package_history(completed_at)');
    await db.execute('CREATE INDEX IF NOT EXISTS package_history_route ON package_history(route_id, id)');
  }

  Future<List<Map<String, Object?>>> getPackageHistory(DateTime day) async {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    return (await database).query('package_history', where: 'completed_at >= ? AND completed_at < ?', whereArgs: [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch], orderBy: 'completed_at, id');
  }

  Future<void> _archive(DatabaseExecutor db, Map<String, Object?> row, DateTime now, int batchSize) async {
    final tipo = (row['tipo'] as String?) ?? 'E';
    final active = await _active(db, tipo);
    final bound = active == null ? null : await _boundScan(db, active.id!);
    final t = bound == null || bound == row['id'] ? active : null;
    int? start, work, cumulative;
    if (t != null) {
      cumulative = ((t.pausedAt ?? now).difference(t.startedAt).inMilliseconds - t.pausedMilliseconds).clamp(0, 9007199254740991).toInt();
      final previous = await db.query('package_history', where: 'route_id = ?', whereArgs: [t.id], orderBy: 'id DESC', limit: 1);
      if (previous.isNotEmpty) {
        start = previous.first['completed_at'] as int;
        final prior = previous.first['route_work_ms'] as int?;
        if (prior != null) work = (cumulative - prior).clamp(0, 9007199254740991).toInt();
      } else if (t.deletedPackages == 0) {
        start = t.startedAt.millisecondsSinceEpoch;
        work = cumulative;
      }
      if (start != null) {
        final pauses = await db.query('route_pauses', where: 'route_id = ? AND started_at <= ? AND ended_at > ?', whereArgs: [t.id, start, start], orderBy: 'ended_at DESC', limit: 1);
        if (pauses.isNotEmpty) start = pauses.first['ended_at'] as int;
      }
      if (batchSize > 1) { start = null; work = null; }
    }
    await db.insert('package_history', {
      'scan_id': row['id'], 'route_id': t?.id, 'tipo': tipo,
      'nombre': row['nombre'], 'apellido': row['apellido'], 'telefono': row['telefono'], 'direccion': row['direccion'],
      'started_at': start, 'completed_at': now.millisecondsSinceEpoch,
      'work_ms': work, 'route_work_ms': cumulative, 'batch_size': batchSize,
    });
  }

  Future<RouteTimer?> _active(
    DatabaseExecutor db,
    String tipo,
  ) async {
    final rows = await db.query(
      'route_timers',
      where: "status IN ('running','paused') AND tipo = ?",
      whereArgs: [tipo],
      orderBy: 'id DESC',
      limit: 1,
    );

    return rows.isEmpty
        ? null
        : RouteTimer.fromMap(rows.first);
  }

  Future<RouteTimer?> getActiveTimer([
    String tipo = 'E',
  ]) async =>
      _active(await database, tipo);

  Future<List<RouteTimer>> getActiveTimers() async =>
      (await (await database).query(
        'route_timers',
        where: "status IN ('running','paused')",
      ))
          .map(RouteTimer.fromMap)
          .toList();

  Future<RouteTimer?> _byId(
    DatabaseExecutor db,
    int id,
  ) async {
    final rows = await db.query(
      'route_timers',
      where: "id = ? AND status IN ('running','paused')",
      whereArgs: [id],
    );

    return rows.isEmpty
        ? null
        : RouteTimer.fromMap(rows.first);
  }

  Future<int> _count(DatabaseExecutor db) async =>
      Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM scans'),
      ) ??
      0;

  // =====================================================
  // INICIAR CRONÓMETRO
  // =====================================================

  Future<int> startRouteTimer(String tipo, {int? scanId}) async =>
      (await database).transaction((tx) async {
        final active = await _active(tx, tipo);

        if (active != null) {
          return active.id!;
        }

        final count = Sqflite.firstIntValue(
              await tx.rawQuery(
                'SELECT COUNT(*) FROM scans WHERE tipo = ?',
                [tipo],
              ),
            ) ??
            0;

        if (count == 0) {
          throw StateError(
            'No hay paquetes para iniciar la ruta.',
          );
        }

        if (scanId != null) {
          final rows = await tx.query('scans', where: 'id = ? AND tipo = ?', whereArgs: [scanId, tipo]);
          if (rows.isEmpty) throw StateError('El paquete ya no está pendiente.');
        }
        return tx.insert(
          'route_timers',
          RouteTimer(
            tipo: tipo,
            startedAt: DateTime.now(),
            initialPackages: 1,
            initialDeliveredPackages: tipo == 'E' ? 1 : 0,
            initialCollectedPackages: tipo == 'R' ? 1 : 0,
          ).toMap()
            ..remove('id')
            ..['scan_id'] = scanId,
        );
      });

  // =====================================================
  // PAUSAR CRONÓMETRO
  // =====================================================

  Future<void> pauseRouteTimer(int id) async {
    await (await database).transaction((tx) async {
      final t = await _byId(tx, id);
      if (t == null || !t.isRunning) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await tx.update('route_timers', {'status': 'paused', 'paused_at': now}, where: 'id = ?', whereArgs: [id]);
      await tx.insert('route_pauses', {'route_id': id, 'started_at': now});
    });
  }

  // =====================================================
  // REANUDAR CRONÓMETRO
  // =====================================================

  Future<void> resumeRouteTimer(int id) async =>
      (await database).transaction((tx) async {
        final t = await _byId(tx, id);

        if (t == null || t.id != id || !t.isPaused) {
          return;
        }

        await _closePause(tx, t, DateTime.now().millisecondsSinceEpoch);
        await tx.update(
          'route_timers',
          {
            'status': 'running',
            'paused_at': null,
            'paused_ms': t.restDuration.inMilliseconds,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      });

  // =====================================================
  // FINALIZAR CRONÓMETRO
  // =====================================================

  Future<void> _finishTimer(
    DatabaseExecutor db,
    int id,
    String reason,
  ) async {
    final t = await _byId(db, id);

    if (t == null || t.id != id) {
      return;
    }

    final now = DateTime.now();

    if (t.isPaused) await _closePause(db, t, now.millisecondsSinceEpoch);
    final paused = t.pausedMilliseconds +
        (t.isPaused && t.pausedAt != null
            ? now
                .difference(t.pausedAt!)
                .inMilliseconds
                .clamp(0, 9007199254740991)
                .toInt()
            : 0);

    await db.update(
      'route_timers',
      {
        'status': 'finished',
        'ended_at': now.millisecondsSinceEpoch,
        'paused_at': null,
        'paused_ms': paused,
        'finish_reason': reason,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> stopRouteTimer(
    int id, {
    String reason = 'manual',
  }) async =>
      (await database).transaction(
        (tx) => _finishTimer(tx, id, reason),
      );

  // =====================================================
  // HISTORIAL
  // =====================================================

  // Borra únicamente rutas finalizadas iniciadas en el día seleccionado
  // y paquetes sin ruta finalizados ese día. Conserva las rutas activas.
  Future<void> clearDayHistory(DateTime day) async {
    final start = DateTime(day.year, day.month, day.day).millisecondsSinceEpoch;
    final end = DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;
    await (await database).transaction((tx) async {
      final rows = await tx.query('route_timers', columns: ['id'],
        where: "status = 'finished' AND started_at >= ? AND started_at < ?",
        whereArgs: [start, end]);
      for (final row in rows) {
        final id = row['id'];
        await tx.delete('package_history', where: 'route_id = ?', whereArgs: [id]);
        await tx.delete('route_pauses', where: 'route_id = ?', whereArgs: [id]);
        await tx.delete('route_timers', where: "id = ? AND status = 'finished'", whereArgs: [id]);
      }
      await tx.delete('package_history',
        where: 'route_id IS NULL AND completed_at >= ? AND completed_at < ?',
        whereArgs: [start, end]);
    });
  }

  Future<List<RouteTimer>> getTimerHistory() async =>
      (await (await database).query(
        'route_timers',
        where: "status = 'finished'",
        orderBy: 'started_at DESC',
      ))
          .map(RouteTimer.fromMap)
          .toList();

  Future<int?> _boundScan(DatabaseExecutor db, int timerId) async {
    final rows = await db.query('route_timers', columns: ['scan_id'], where: 'id = ?', whereArgs: [timerId]);
    return rows.isEmpty ? null : rows.first['scan_id'] as int?;
  }

  Future<int?> getTimerScanId(int timerId) async => _boundScan(await database, timerId);

  Future<int> finishTimedPackage(int timerId) async => (await database).transaction((tx) async {
    final t = await _byId(tx, timerId);
    if (t == null) throw StateError('El cronómetro ya está finalizado.');
    final id = await _boundScan(tx, timerId);
    if (id == null) throw StateError('Cronómetro anterior sin paquete asociado.');
    final rows = await tx.query('scans', where: 'id = ? AND tipo = ?', whereArgs: [id, t.tipo]);
    if (rows.isEmpty) throw StateError('El paquete asociado ya no está pendiente.');
    await _deletePackage(tx, rows.first, DateTime.now(), 1);
    return 1;
  });

  Future<int> _deletePackage(DatabaseExecutor db, Map<String, Object?> row, DateTime now, int batchSize) async {
    final tipo = (row['tipo'] as String?) ?? 'E';
    final t = await _active(db, tipo);
    final bound = t == null ? null : await _boundScan(db, t.id!);
    final matches = t != null && (bound == null || bound == row['id']);
    await _archive(db, row, now, bound != null && matches ? 1 : batchSize);
    final n = await db.delete('scans', where: 'id = ?', whereArgs: [row['id']]);
    if (n > 0 && matches && t != null) {
      await db.update('route_timers', {
        'deleted_packages': t.deletedPackages + 1,
        'collected_packages': t.collectedPackages + (tipo == 'R' ? 1 : 0),
      }, where: 'id = ?', whereArgs: [t.id]);
      await _finishTimer(db, t.id!, 'automatic');
    }
    return n;
  }

  // =====================================================
  // INSERTAR NUEVA ETIQUETA
  // =====================================================

  Future<int> insert(ScanRecord r) async =>
      (await database).insert(
        'scans',
        r.toMap()..remove('id'),
      );

  // =====================================================
  // MODIFICAR ETIQUETA EXISTENTE (NUEVO)
  // =====================================================

  Future<int> update(ScanRecord r) async {
    if (r.id == null) {
      throw ArgumentError(
        'La etiqueta no tiene ID.',
      );
    }

    final db = await database;

    final updated = await db.update(
      'scans',
      r.toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [r.id],
    );

    if (updated == 0) {
      throw StateError(
        'No se encontró la etiqueta que deseas modificar.',
      );
    }

    return updated;
  }

  // =====================================================
  // OBTENER ETIQUETAS VISIBLES
  // =====================================================

  Future<List<ScanRecord>> getAllVisible() async =>
      (await (await database).query(
        'scans',
        where: 'visible = 1',
        orderBy: 'id DESC',
      ))
          .map(ScanRecord.fromMap)
          .toList();

  // =====================================================
  // OBTENER TODAS LAS ETIQUETAS
  // =====================================================

  Future<List<ScanRecord>> getAll() async =>
      (await (await database).query(
        'scans',
        orderBy: 'id DESC',
      ))
          .map(ScanRecord.fromMap)
          .toList();

  // =====================================================
  // BUSCAR POR DIRECCIÓN
  // =====================================================

  Future<ScanRecord?> findByAddress(
    String address,
  ) async {
    final target = _normalizeAddress(address);

    if (target.isEmpty) {
      return null;
    }

    for (final record in await getAll()) {
      if (_normalizeAddress(record.direccion) == target) {
        return record;
      }
    }

    return null;
  }

  static String _normalizeAddress(String address) {
    var value = address.toLowerCase().trim();

    const accents = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
    };

    accents.forEach(
      (from, to) => value = value.replaceAll(from, to),
    );

    return value
        .replaceAll('°', 'º')
        .replaceAll(RegExp(r'\s*[,;]+\s*'), ',')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'\s*º\s*'), 'º')
        .replaceAll(RegExp(r'^,+|,+$'), '');
  }

  // =====================================================
  // ELIMINAR UNA ETIQUETA
  // =====================================================

  Future<int> delete(int id) => deleteMany({id});

  // =====================================================
  // ELIMINAR VARIAS ETIQUETAS
  // =====================================================

  Future<int> deleteMany(Set<int> ids) async =>
      (await database).transaction((tx) async {
        var count = 0;
        final now = DateTime.now();
        for (final id in ids) {
          final rows = await tx.query('scans', where: 'id = ?', whereArgs: [id]);
          if (rows.isNotEmpty) count += await _deletePackage(tx, rows.first, now, ids.length);
        }
        return count;
      });

  // =====================================================
  // OCULTAR TODAS LAS ETIQUETAS
  // =====================================================

  Future<int> hideAll() async =>
      (await database).update(
        'scans',
        {'visible': 0},
      );

  // =====================================================
  // ELIMINAR TODAS LAS ETIQUETAS
  // =====================================================

  Future<int> deleteAll() async =>
      (await database).transaction((tx) async {
        final rows = await tx.query('scans');
        final now = DateTime.now();
        var n = 0;
        for (final row in rows) { n += await _deletePackage(tx, row, now, rows.length); }
        return n;
      });
}
