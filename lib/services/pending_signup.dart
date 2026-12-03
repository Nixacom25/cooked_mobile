import 'package:shared_preferences/shared_preferences.dart';

import 'revenuecat_service.dart';

/// A purchase confirmed by the store in onboarding, before the user saved
/// their plan (no Cooked account yet).
class PendingSignup {
  PendingSignup._();

  static const _key = 'onboarding_purchase_pending';

  static Future<void> mark() async =>
      (await SharedPreferences.getInstance()).setBool(_key, true);

  static Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(_key);

  static Future<bool> isMarked() async =>
      (await SharedPreferences.getInstance()).getBool(_key) ?? false;

  /// Signed out: must the app reopen on "Save your personalized plan"?
  /// RevenueCat decides (it also knows a purchase whose app was killed before
  /// [mark] ran); the local mark answers when the store can't be reached.
  static Future<bool> shouldResume() async {
    try {
      return await RevenueCatService.instance
          .hasAnonymousPurchase()
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return isMarked();
    }
  }
}
