import 'package:firebase_auth/firebase_auth.dart' hide AuthProvider;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/geofence_service.dart';
import '../state/auth_provider.dart';
import '../state/ble_provider.dart';
import '../state/insole_provider.dart';
import '../state/shoe_pod_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_palette.dart';
import '../widgets/nurvosync_mark.dart';

/// Mirrors `pages/splash/splash.vue`: boots local state, resolves whether
/// the user is already logged in, and routes accordingly.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  Future<void> _boot() async {
    final auth = context.read<AuthProvider>();
    final insole = context.read<InsoleProvider>();
    final ble = context.read<BleProvider>();
    final pod = context.read<ShoePodProvider>();

    auth.onLoggedIn = (uid) {
      insole.hydrateFromCloud(uid);
      _loadSafety(ble, pod, uid);
      _configureCueing(ble, insole);
    };

    await Future.wait([
      insole.init(),
      auth.loadLocalProfile(),
      FirebaseAuth.instance.authStateChanges().first.timeout(
            const Duration(seconds: 3),
            onTimeout: () => null,
          ),
    ]);

    if (!mounted) return;

    final isLoggedIn = FirebaseAuth.instance.currentUser != null;
    if (isLoggedIn) {
      await auth.hydrateProfile();
      await insole.hydrateFromCloud(auth.uid);
      await _loadSafety(ble, pod, auth.uid);
    }
    _configureCueing(ble, insole);

    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed(isLoggedIn ? '/root' : '/login');
  }

  /// Sets the FOG rescue-cueing tempo from the patient's own historical
  /// average cadence (see `BleProvider.configureCueing`), so cueing
  /// matches their own normal walking rhythm rather than a generic
  /// default -- a no-op (keeps the default tempo) if there's no history
  /// yet.
  void _configureCueing(BleProvider ble, InsoleProvider insole) {
    final cadences = insole.list.map((r) => r.summary.cadenceSpm).where((c) => c > 0).toList();
    if (cadences.isEmpty) return;
    final avg = cadences.reduce((a, b) => a + b) / cadences.length;
    ble.configureCueing(patientCadenceSpm: avg);
  }

  /// Loads the signed-in patient's configured safe zone into both device
  /// providers so geofence breaches can be detected during capture,
  /// whichever device is worn -- see `GeofenceTracker`. A missing/failed
  /// load just means no zone is configured yet, not an error worth
  /// surfacing here.
  Future<void> _loadSafety(BleProvider ble, ShoePodProvider pod, String? uid) async {
    if (uid == null) return;
    try {
      final zone = await GeofenceService().getSafeZone(uid);
      ble.configureSafety(uid: uid, zone: zone);
      pod.configureSafety(uid: uid, updateZone: true, zone: zone);
    } catch (e) {
      debugPrint('loadSafety failed: $e');
      pod.configureSafety(uid: uid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.primaryDark, AppColors.primary],
                ),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Center(child: NurvoSyncMark(size: 60)),
            ),
            const SizedBox(height: 20),
            Text(
              'NurvoSync',
              style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}
