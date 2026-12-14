import 'package:shared_preferences/shared_preferences.dart';

/// Developer-only settings, currently just whether the app will pair with
/// an unprovisioned Shoe Pod (all-zero secret). Off by default so a
/// production build never accepts a pod that hasn't been through
/// tools/provision.py.
class DevModeService {
  static const _allowDevelopmentPodsKey = 'dev_allow_development_pods';

  Future<bool> getAllowDevelopmentPods() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_allowDevelopmentPodsKey) ?? false;
  }

  Future<void> setAllowDevelopmentPods(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_allowDevelopmentPodsKey, value);
  }
}
