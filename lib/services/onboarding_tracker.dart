import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_config.dart';

/// Onboarding screens seen on this install, for the admin "Onboarding funnel".
///
/// Anonymous (the user has no account yet): a random install id kept on the device, no personal data.
/// Each screen is sent once per install; failures are dropped (the funnel tolerates a lost event).
class OnboardingTracker {
  OnboardingTracker._();
  static final OnboardingTracker instance = OnboardingTracker._();

  /// Page index → screen name, in the order of OnboardingScreen's PageView.
  static const screens = [
    'Meals', 'Dinner figured out', 'Frustrations', 'Savings', 'Costing more', 'Eating-out budget',
    'Groceries bad', 'Total savings', 'System loading', 'Goals', 'Age', 'Cuisines', 'Allergies', 'Dislikes',
    'Time preference', 'Cooking target', 'Healthy eating', 'Meal repetition', 'Cooked handles meals',
    'Features excited', 'Profile loading', 'Social proof', 'Profile summary', 'Free trial intro', 'Free trial guide',
    'Trial (paywall)', 'Profile sign-up', 'Account', 'OTP', 'Perfect meal',
  ];

  static const _idKey = 'onboarding_install_id';
  static const _sentKey = 'onboarding_steps_sent';

  String? _installId;
  Set<int>? _sent;

  Future<void> screenShown(int page) async {
    if (page < 0 || page >= screens.length) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _installId ??= prefs.getString(_idKey) ?? await _newId(prefs);
      _sent ??= (prefs.getStringList(_sentKey) ?? const []).map(int.parse).toSet();
      if (!_sent!.add(page)) return;
      await prefs.setStringList(_sentKey, _sent!.map((e) => '$e').toList());
      final res = await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/public/onboarding/steps'),
            headers: {...ApiConfig.clientHeaders, 'Content-Type': 'application/json'},
            body: jsonEncode({'installId': _installId, 'step': page, 'screen': screens[page]}),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode >= 500) _forget(prefs, page); // retried the next time the screen shows
    } catch (_) {
      // offline: retried the next time the screen shows
      final prefs = await SharedPreferences.getInstance();
      _forget(prefs, page);
    }
  }

  void _forget(SharedPreferences prefs, int page) {
    _sent?.remove(page);
    prefs.setStringList(_sentKey, (_sent ?? {}).map((e) => '$e').toList());
  }

  static Future<String> _newId(SharedPreferences prefs) async {
    final r = Random.secure();
    final id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await prefs.setString(_idKey, id);
    return id;
  }
}
