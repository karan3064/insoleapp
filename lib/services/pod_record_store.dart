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
}
