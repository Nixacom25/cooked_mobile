import 'package:flutter/material.dart';

import '../core/l10n/l10n.dart';
import '../core/widgets/ios_toast.dart';
import '../routes/app_routes.dart';
import '../screens/onboarding/onboarding_screen.dart';
import '../screens/onboarding/onboarding_storage.dart';
import 'pending_signup.dart';
import 'revenuecat_service.dart';
import 'user_service.dart';

/// Where a signed-in user goes (after login or on app start):
/// - account created but onboarding abandoned at the subscription step
///   → back into onboarding at that step (the only case that is blocked);
/// - everyone else, including lapsed subscriptions → Home. Premium actions
///   then open the paywall on their own (see SubscriptionAwareClient).
class AccountRouter {
  static Future<void> routeSignedInUser(NavigatorState nav, {bool announce = true}) async {
    // Fresh subscription state from RevenueCat first (bounded, so a slow
    // store can never hold the user on the login/splash screen).
    bool? entitled; // null = RevenueCat didn't answer
    try {
      entitled = await RevenueCatService.instance.identifyNow().timeout(const Duration(seconds: 5));
    } catch (_) {}

    // Paid in onboarding, then signed in: never show another purchase prompt.
    final paid = await PendingSignup.isMarked();
    if (paid && entitled == true) {
      await PendingSignup.clear();
      await OnboardingStorage.clear();
    } else if (paid && entitled == false) {
      final ctx = nav.context;
      if (ctx.mounted) {
        IosToast.show(ctx, message: ctx.l10n.onbPurchaseNotLinked, type: ToastType.warning);
      }
    }

    final user = UserService.instance.currentUserNotifier.value;
    // Older backends don't send the flag: treat as completed.
    final completed = user?['onboardingCompleted'] != false;

    if (!paid && !completed && !UserService.instance.isPremium) {
      if (announce) {
        final ctx = nav.context;
        IosToast.show(
          ctx,
          message: 'Your account isn\'t finished yet - complete the last step to start cooking.',
          type: ToastType.warning,
        );
      }
      nav.pushNamedAndRemoveUntil(
        AppRoutes.preferences,
        (route) => false,
        arguments: {'resumeAtPage': OnboardingScreen.subscriptionStartPage},
      );
      return;
    }

    nav.pushNamedAndRemoveUntil(AppRoutes.home, (route) => false);
  }
}
