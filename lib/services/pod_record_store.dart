import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../devices/shoe_pod/pod_protocol.dart';

/// Minimal durable storage for the pod's synced step records, enough to
/// satisfy ShoePodDriver's contract (saved durably before it tells the pod
/// to clear). Stands in for the real SQLite-backed HealthStore that spec
/// section 14 calls for ("New: HealthStore (step merge, daily totals)") --
/// that's step 4 of the integration order, not yet built. Swap this out
/// without changing ShoePodDriver's `saveRecords` contract.
class PodRecordStore {
  static const _key = 'pod_step_records_v1';

  /// Matches ShoePodDriver's SavePodRecords signature.
  Future<void> save(String serialHex, List<PodStepRecord> records) async {
    if (records.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final existing = await _load(prefs);

    final seen = existing.map(_dedupeKey).toSet();
    for (final r in records) {
      final entry = {
        'serial': serialHex,
        'time': r.time,
        'steps': r.steps,
        'flags': r.flags,
      };
      final key = _dedupeKey(entry);
      if (seen.add(key)) existing.add(entry);
    }

    await prefs.setString(_key, jsonEncode(existing));
  }

  Future<List<Map<String, dynamic>>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    return _load(prefs);
  }

  Future<List<Map<String, dynamic>>> _load(SharedPreferences prefs) async {
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  // De-duplicate on (serial, time, steps) per ShoePodDriver's contract.
  String _dedupeKey(Map<String, dynamic> e) => '${e['serial']}|${e['time']}|${e['steps']}';

  /// Synced step records summed per local calendar day, for the last [days]
  /// days including today (oldest first, zero-filled for days with no
  /// synced data). Only records with the real-Unix-time flag set (bit0 of
  /// [PodStepRecord.flags], not pod-uptime-only) are counted, since an
  /// uptime-only record's day can't be known.
  Future<List<MapEntry<DateTime, int>>> dailyTotals({int days = 7}) async {
    final records = await loadAll();
    final today = DateTime.now();
    final startOfToday = DateTime(today.year, today.month, today.day);

    final totals = <DateTime, int>{
      for (var i = days - 1; i >= 0; i--) startOfToday.subtract(Duration(days: i)): 0,
    };

    for (final r in records) {
      final flags = r['flags'] as int? ?? 0;
      if (flags & 0x01 == 0) continue; // not a real Unix timestamp
      final time = (r['time'] as num).toInt();
      final day = DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true).toLocal();
      final dayKey = DateTime(day.year, day.month, day.day);
      if (totals.containsKey(dayKey)) {
        totals[dayKey] = totals[dayKey]! + (r['steps'] as num? ?? 0).toInt();
      }
    }

    return totals.entries.toList();
  }
}
