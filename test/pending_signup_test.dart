import 'dart:convert';
import 'dart:io';

import 'package:cooked/l10n/app_localizations.dart';
import 'package:cooked/screens/onboarding/onboarding_screen.dart';
import 'package:cooked/screens/onboarding/onboarding_storage.dart';
import 'package:cooked/screens/onboarding/widgets/profile_signup_step.dart';
import 'package:cooked/screens/onboarding/widgets/trial_step.dart';
import 'package:cooked/services/auth_service.dart';
import 'package:cooked/services/pending_signup.dart';
import 'package:cooked/services/revenuecat_service.dart';
import 'package:cooked/services/user_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stand-in for the RevenueCat SDK: one anonymous customer who may own the
/// entitlement, aliased by logIn - as RevenueCat does for a new custom id.
class FakeRevenueCat {
  String appUserId = r'$RCAnonymousID:abc';
  bool premium = false;
  bool offline = false;
  bool mergesOnLogIn = true;
  /// A purchase left on the anonymous customer by a refused merge.
  bool orphan = false;
  final calls = <String>[];

  bool get anonymous => appUserId.startsWith(r'$RCAnonymousID:');

  Map<String, dynamic> get info {
    final entitlement = {
      'identifier': 'premium', 'isActive': true, 'willRenew': true,
      'latestPurchaseDate': '2026-12-01T00:00:00Z', 'originalPurchaseDate': '2026-12-01T00:00:00Z',
      'productIdentifier': 'cooked_yearly', 'isSandbox': true, 'ownershipType': 'PURCHASED',
      'store': 'APP_STORE', 'periodType': 'TRIAL', 'verification': 'NOT_REQUESTED',
    };
    final map = premium ? {'premium': entitlement} : <String, dynamic>{};
    return {
      'entitlements': {'all': map, 'active': map, 'verification': 'NOT_REQUESTED'},
      'allPurchaseDates': {}, 'activeSubscriptions': [], 'allPurchasedProductIdentifiers': [],
      'nonSubscriptionTransactions': [], 'firstSeen': '2026-12-01T00:00:00Z',
      'originalAppUserId': r'$RCAnonymousID:abc', 'allExpirationDates': {}, 'requestDate': '2026-12-01T00:00:00Z',
    };
  }

  Future<Object?> handle(MethodCall call) async {
    final id = (call.arguments is Map) ? call.arguments['appUserID'] : null;
    calls.add(id == null ? call.method : '${call.method}:$id');
    if (offline) throw PlatformException(code: '10', message: 'offline');
    switch (call.method) {
      case 'logIn':
        appUserId = id as String;
        if (!mergesOnLogIn && premium) {
          orphan = true;
          premium = false;
        }
        return {'customerInfo': info, 'created': true};
      case 'logOut':
        appUserId = r'$RCAnonymousID:new';
        premium = false;
        return info;
      case 'isAnonymous':
        return anonymous;
      case 'getCustomerInfo':
        return info;
      case 'syncPurchases':
        premium = premium || orphan;
        return null;
    }
    if (call.method.startsWith('purchase')) throw PlatformException(code: '1', message: 'cancelled');
    return null;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  late FakeRevenueCat rc;
  final service = RevenueCatService.instance;

  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('cooked_test').path);
    await Hive.openBox<String>('cache_box_v3');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    rc = FakeRevenueCat();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('purchases_flutter'), rc.handle);
    UserService.instance.currentUserNotifier.value = null;
    service.debugSetInitialized();
  });

  test('anonymous trial is attached to the permanent Cooked id and stays active', () async {
    rc.premium = true; // bought with whatever store email
    expect(await service.hasAnonymousPurchase(), isTrue);

    UserService.instance.currentUserNotifier.value = {'id': 'cooked-1', 'email': 'other@cooked.test', 'subscriptionStatus': 'FREE'};
    expect(await service.identifyNow(), isTrue);
    expect(rc.calls.where((c) => c.startsWith('logIn')), ['logIn:cooked-1']);
    expect(rc.calls.join(), isNot(contains('@')));
    expect(UserService.instance.isPremium, isTrue);

    // Reopened: same account, same entitlement, no second log-in.
    expect(await service.identifyNow(), isTrue);
    expect(rc.calls.where((c) => c.startsWith('logIn')).length, 1);
  });

  test('a failed link is reported and can be retried', () async {
    rc
      ..premium = true
      ..offline = true;
    UserService.instance.currentUserNotifier.value = {'id': 'cooked-2'};
    await expectLater(service.identifyNow(), throwsA(anything));
    rc.offline = false;
    expect(await service.identifyNow(), isTrue);
    expect(rc.appUserId, 'cooked-2');
  });

  test('an unmerged purchase is not reported as premium', () async {
    rc
      ..premium = true
      ..mergesOnLogIn = false;
    UserService.instance.currentUserNotifier.value = {'id': 'cooked-3'};
    expect(await service.identifyNow(), isFalse);
  });

  test('a signed-in user is linked before the checkout, and not charged when that fails', () async {
    final package = Package('annual', PackageType.annual,
        const StoreProduct('yearly', 'd', 't', 29.99, r'$29.99', 'USD'),
        const PresentedOfferingContext('default', null, null));
    await http.runWithClient(() async {
      SharedPreferences.setMockInitialValues({'auth_token': 't'});
      UserService.instance.currentUserNotifier.value = {'id': 'cooked-4'};
      await service.buyPackage(package);
      expect(rc.calls.indexOf('logIn:cooked-4'), lessThan(rc.calls.indexWhere((c) => c.startsWith('purchase'))));
      rc
        ..calls.clear()
        ..offline = true;
      await service.buyPackage(package);
      expect(rc.calls.where((c) => c.startsWith('purchase')), isEmpty);
      await AuthService.instance.logout();
    }, () => MockClient((_) async => http.Response('', 200)));
  });

  test('signed out: never pays under the account of a previous user of the device', () async {
    final package = Package('annual', PackageType.annual,
        const StoreProduct('yearly', 'd', 't', 29.99, r'$29.99', 'USD'),
        const PresentedOfferingContext('default', null, null));
    rc.appUserId = 'previous-user'; // its log-out failed offline
    await service.buyPackage(package);
    expect(rc.calls.indexOf('logOut'), lessThan(rc.calls.indexWhere((c) => c.startsWith('purchase'))));

    rc
      ..calls.clear()
      ..appUserId = 'previous-user'
      ..offline = true;
    await service.buyPackage(package);
    expect(rc.calls.where((c) => c.startsWith('purchase')), isEmpty);
  });

  test('a new account still gets the purchase made on this device if the merge did not carry it', () async {
    rc
      ..premium = true
      ..mergesOnLogIn = false;
    UserService.instance.currentUserNotifier.value = {'id': 'cooked-5'};
    expect(await service.identifyNow(), isFalse);
    expect(await service.attachDevicePurchasesToNewAccount(), isTrue);
    expect(rc.appUserId, 'cooked-5');
  });

  test('a failed link is retried when the user comes back to the app', () async {
    rc
      ..premium = true
      ..offline = true;
    UserService.instance.currentUserNotifier.value = {'id': 'cooked-6'};
    await service.retryLinkIfNeeded();
    expect(rc.appUserId, isNot('cooked-6'));
    rc.offline = false;
    await service.retryLinkIfNeeded();
    expect(rc.appUserId, 'cooked-6');
    expect(UserService.instance.isPremium, isTrue);
    rc.calls.clear();
    await service.retryLinkIfNeeded(); // already linked: nothing to do
    expect(rc.calls, isEmpty);
  });

  test('the onboarding password is never stored on the device', () async {
    final saved = File('lib/screens/onboarding/onboarding_screen.dart').readAsStringSync();
    expect(saved.contains("'password': _password"), isFalse);
  });

  group('closing the app after paying, before signing up', () {
    test('resumes when RevenueCat knows the purchase, even if it was never marked', () async {
      rc.premium = true;
      expect(await PendingSignup.shouldResume(), isTrue);
    });
    test('falls back to the local mark when RevenueCat cannot answer', () async {
      rc.offline = true;
      expect(await PendingSignup.shouldResume(), isFalse);
      await PendingSignup.mark();
      expect(await PendingSignup.shouldResume(), isTrue);
    });
    test('does not resume for another account or without a purchase', () async {
      expect(await PendingSignup.shouldResume(), isFalse);
      rc
        ..premium = true
        ..appUserId = 'cooked-9';
      expect(await PendingSignup.shouldResume(), isFalse);
    });

    test('a failed sign-in keeps the answers of a user who paid', () async {
      await OnboardingStorage.saveProgress(25, {'cookingTarget': '5+ people'});
      await PendingSignup.mark();
      await http.runWithClient(() => AuthService.instance.logout(), () => MockClient((_) async => http.Response('', 200)));
      expect((await OnboardingStorage.loadProgress())?['cookingTarget'], '5+ people');
      expect(await PendingSignup.isMarked(), isTrue);
    });

    testWidgets('reopens on "Save your personalized plan", answers kept, no way back to the offer', (tester) async {
      tester.view
        ..physicalSize = const Size(393 * 3, 852 * 3)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      service.debugSetInitialized(); // future created in this test's zone
      rc.premium = true;
      SharedPreferences.setMockInitialValues({
        'onboarding_step': 25,
        'onboarding_data': jsonEncode({'cookingTarget': '5+ people', 'selectedAllergy': ['Peanuts']}),
        'onboarding_purchase_pending': true,
      });
      // The square test font is wider than the real one: ignore overflows only.
      final onError = FlutterError.onError;
      FlutterError.onError = (d) => d.exceptionAsString().contains('overflowed') ? null : onError?.call(d);
      addTearDown(() => FlutterError.onError = onError);
      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(393, 852),
        builder: (_, __) => MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const OnboardingScreen(resumeAtPage: OnboardingScreen.signupPage),
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(ProfileSignupStep), findsOneWidget);
      expect(find.byType(TrialStep), findsNothing);
      expect(rc.calls, contains('isAnonymous')); // the store is checked too

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      FlutterError.onError = onError;
      expect(find.byType(ProfileSignupStep), findsOneWidget);
      expect(find.byType(TrialStep), findsNothing);
      final saved = await OnboardingStorage.loadProgress();
      expect(saved?['step'], OnboardingScreen.signupPage);
      expect(saved?['cookingTarget'], '5+ people');
      expect(saved?['selectedAllergy'], ['Peanuts']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 15));
    });
  });
}
