import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:purchases_flutter/purchases_flutter.dart';
import '../core/api_config.dart';
import 'auth_service.dart';
import 'user_service.dart';
import 'store_price_service.dart';
import 'error_monitoring_service.dart';
import '../core/l10n/l10n.dart';

class RevenueCatService {
  RevenueCatService._privateConstructor();
  static final RevenueCatService instance =
      RevenueCatService._privateConstructor();

  // RevenueCat Public API Keys (Replace with your actual keys from RevenueCat Dashboard)
  static const String _appleApiKey = 'appl_KydPawFScfkuOWNyDtoJyTZHYnn';
  static const String _googleApiKey = 'goog_sutqrppuWHniyEBbZUiQmkpHkds';

  // Entitlement ID defined in RevenueCat Dashboard (default: 'premium')
  static const String premiumEntitlementId = 'premium';

  bool _isInitialized = false;
  Future<void>? _initializing;

  Function()? onPurchaseSuccess;
  Function(String)? onPurchaseError;

  /// Whether the store currently confirms the Cooked entitlement for the
  /// RevenueCat customer of this install (anonymous or signed in).
  final ValueNotifier<bool> entitled = ValueNotifier<bool>(false);

  /// The RevenueCat customer starts anonymous and stays so through the
  /// onboarding checkout; [linkAccount] attaches it to the Cooked account.
  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    try {
      if (kDebugMode) {
        await Purchases.setLogLevel(LogLevel.debug);
      }

      PurchasesConfiguration? configuration;
      if (Platform.isIOS) {
        configuration = PurchasesConfiguration(_appleApiKey);
      } else if (Platform.isAndroid) {
        configuration = PurchasesConfiguration(_googleApiKey);
      }
      if (configuration == null) return;

      await Purchases.configure(configuration);
    } catch (e) {
      _initializing = null; // can be retried
      return;
    }
    _isInitialized = true;

    Purchases.addCustomerInfoUpdateListener(_updateUserPremiumStatus);

    // Identify the RevenueCat customer with our own user id, so webhooks
    // (subscriptions, gift purchases) and server-side grants (redeemed
    // gifts) can be matched to the account instead of an anonymous id.
    UserService.instance.currentUserNotifier.addListener(_syncIdentity);
    _syncIdentity();

    // Initial check (offline: the listener above catches up later).
    try {
      _updateUserPremiumStatus(await Purchases.getCustomerInfo());
    } catch (_) {}
  }

  @visibleForTesting
  void debugSetInitialized() {
    _isInitialized = true;
    _initializing = Future.value();
    _identifiedUserId = null;
    entitled.value = false;
  }

  /// Cooked id RevenueCat has confirmed; null while anonymous or unconfirmed.
  String? _identifiedUserId;

  /// Identity changes run one after the other: a log-in in flight is never
  /// overtaken by a refresh or a log-out.
  Future<void> _identityQueue = Future.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _identityQueue.then((_) => operation());
    _identityQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  String? get _currentUserId {
    final id = UserService.instance.currentUserNotifier.value?['id']
        ?.toString();
    return id == null || id.isEmpty ? null : id;
  }

  void _syncIdentity() {
    final id = _currentUserId;
    if (id != null) {
      if (id != _identifiedUserId) {
        // Failed here (offline): retried by identifyNow / before a purchase.
        linkAccount(id).then((_) {}, onError: (_) {});
      }
    } else {
      logOut();
    }
  }

  static bool hasEntitlement(CustomerInfo info) =>
      info.entitlements.all[premiumEntitlementId]?.isActive ?? false;

  /// Attaches the current RevenueCat customer (and the purchase it just made
  /// anonymously) to the permanent Cooked account id. Returns whether the
  /// returned customer info carries the active entitlement; throws when
  /// RevenueCat couldn't be reached.
  Future<bool> linkAccount(String cookedUserId) async {
    await initialize();
    if (!_isInitialized) throw StateError('RevenueCat is not available');
    return _serialized(() async {
      final CustomerInfo info;
      if (_identifiedUserId == cookedUserId) {
        await Purchases.invalidateCustomerInfoCache();
        info = await Purchases.getCustomerInfo();
      } else {
        info = (await Purchases.logIn(cookedUserId)).customerInfo;
        _identifiedUserId = cookedUserId;
      }
      _updateUserPremiumStatus(info);
      return hasEntitlement(info);
    });
  }

  /// Links the signed-in user and reads fresh entitlements before the app
  /// decides where to send them. The backend's copy of the subscription can
  /// lag behind (missed webhook), which made a subscribed user see
  /// "subscription required" until they relaunched.
  Future<bool> identifyNow() async {
    final id = _currentUserId;
    if (id == null) return false;
    return linkAccount(id);
  }

  /// True when this install holds a confirmed purchase that no Cooked account
  /// owns yet. Throws when RevenueCat can't answer.
  Future<bool> hasAnonymousPurchase() async {
    await initialize();
    if (!_isInitialized) throw StateError('RevenueCat is not available');
    if (!await Purchases.isAnonymous) return false;
    return hasEntitlement(await Purchases.getCustomerInfo());
  }

  /// The checkout always runs under the right RevenueCat customer, or not at
  /// all (a failure here stops it before any charge):
  /// - signed in: the Cooked account, linked first;
  /// - signed out: a fresh anonymous customer - never the account of someone
  ///   who used this device before (a log-out that failed offline).
  Future<void> _linkBeforePurchase() async {
    final token = await AuthService.instance.getToken();
    if (token == null || token.isEmpty) {
      await _serialized(() async {
        if (await Purchases.isAnonymous) return;
        final info = await Purchases.logOut();
        _identifiedUserId = null;
        _updateUserPremiumStatus(info);
      });
      return;
    }
    if (_currentUserId == null) await UserService.instance.getCurrentUser();
    await linkAccount(_currentUserId!);
  }

  /// Last resort for an account created on this device right after paying
  /// here: RevenueCat re-reads this device's store purchases for the account
  /// (no prompt). Never used for an existing account, whose ownership of a
  /// purchase must be checked by a restore the user asks for.
  Future<bool> attachDevicePurchasesToNewAccount() async {
    final id = _currentUserId;
    if (id == null) return false;
    return _serialized(() async {
      if (_identifiedUserId != id) {
        await Purchases.logIn(id);
        _identifiedUserId = id;
      }
      await Purchases.syncPurchases();
      await Purchases.invalidateCustomerInfoCache();
      final info = await Purchases.getCustomerInfo();
      _updateUserPremiumStatus(info);
      return hasEntitlement(info);
    });
  }

  /// Back in the app: a signed-in user RevenueCat hasn't confirmed yet (the
  /// link failed, e.g. offline) is linked again, without waiting for a restart.
  Future<void> retryLinkIfNeeded() async {
    if (!_isInitialized) return;
    final id = _currentUserId;
    if (id == null || id == _identifiedUserId) return;
    try {
      await linkAccount(id);
    } catch (_) {
      // next time the app comes back
    }
  }

  // ── Gifts (consumable in-app purchases) ────────────────────────────────
  static const String giftOneYearProductId = 'gift_1_year';
  static const String giftThreeMonthsProductId = 'gift_3_months';

  Future<List<StoreProduct>> getGiftProducts() async {
    try {
      return await Purchases.getProducts([
        giftOneYearProductId,
        giftThreeMonthsProductId,
      ], productCategory: ProductCategory.nonSubscription);
    } catch (e) {
      return [];
    }
  }

  /// Buys one gift card. Returns false if the user cancelled; throws on
  /// store errors. The gift code itself is created by the backend once
  /// RevenueCat's webhook confirms the purchase.
  Future<bool> purchaseGift(StoreProduct product) async {
    try {
      await Purchases.purchase(PurchaseParams.storeProduct(product));
      return true;
    } on PlatformException catch (e) {
      if (PurchasesErrorHelper.getErrorCode(e) ==
          PurchasesErrorCode.purchaseCancelledError) {
        return false;
      }
      await ErrorMonitoringService.instance.recordPaymentFailure(
        productId: product.identifier,
        reason: e.message ?? 'Gift purchase error',
      );
      rethrow;
    }
  }

  /// Re-reads entitlements after the backend granted premium (redeemed gift).
  Future<void> refreshCustomerInfo() async {
    if (!_isInitialized) return;
    try {
      await Purchases.invalidateCustomerInfoCache();
      _updateUserPremiumStatus(await Purchases.getCustomerInfo());
    } catch (e) {}
  }

  Future<String?> getSubscriptionManagementUrl() async {
    if (!_isInitialized) return null;
    final customerInfo = await Purchases.getCustomerInfo();
    return customerInfo.managementURL;
  }

  Future<void> logOut() => _serialized(() async {
    if (!_isInitialized || _identifiedUserId == null) return;
    // Signed back in meanwhile (profile reload): nothing to undo.
    if (_currentUserId == _identifiedUserId) return;
    try {
      final info = await Purchases.logOut();
      _identifiedUserId = null;
      _updateUserPremiumStatus(info);
    } catch (e) {}
  });

  Future<Offerings?> getOfferings() async {
    try {
      return await Purchases.getOfferings();
    } catch (e) {
      return null;
    }
  }

  /// Whether this Apple/Google account is actually eligible for the
  /// product's configured free trial / intro price - not just whether the
  /// product *has* one configured. Apple only grants a subscription-group
  /// trial once per account, so a returning subscriber can have an
  /// introductoryPrice on the product while being ineligible to receive it
  /// again. Defaults to false (don't promise a trial) if this can't be
  /// determined, since promising one Apple won't honor is worse than not
  /// showing the badge.
  Future<bool> isEligibleForTrial(String productIdentifier) async {
    try {
      final result = await Purchases.checkTrialOrIntroductoryPriceEligibility([
        productIdentifier,
      ]);
      return result[productIdentifier]?.status ==
          IntroEligibilityStatus.introEligibilityStatusEligible;
    } catch (e) {
      return false;
    }
  }

  Future<bool> buyPackage(Package package) async {
    try {
      await _linkBeforePurchase();
    } catch (e) {
      onPurchaseError?.call(appL10n.payCouldNotStart);
      return false;
    }
    try {
      final purchaseResult = await Purchases.purchase(
        PurchaseParams.package(package),
      );
      CustomerInfo customerInfo = purchaseResult.customerInfo;
      bool isSubscribed =
          customerInfo.entitlements.all[premiumEntitlementId]?.isActive ??
          false;

      _updateUserPremiumStatus(customerInfo);

      if (isSubscribed) {
        onPurchaseSuccess?.call();
        return true;
      }
      // Purchase succeeded but subscription not active
      onPurchaseError?.call(appL10n.errPurchaseNotActive);
      return false;
    } on PlatformException catch (e) {
      var errorCode = PurchasesErrorHelper.getErrorCode(e);
      if (errorCode == PurchasesErrorCode.purchaseCancelledError) {
        // User cancelled - notify UI to reset loading
        onPurchaseError?.call('cancelled');
      } else {
        await ErrorMonitoringService.instance.recordPaymentFailure(
          productId: package.identifier,
          reason: e.message ?? 'Purchase error occurred',
        );
        onPurchaseError?.call(e.message ?? appL10n.errPurchase);
      }
      return false;
    } catch (e) {
      await ErrorMonitoringService.instance.recordPaymentFailure(
        productId: package.identifier,
        reason: e.toString(),
      );
      onPurchaseError?.call(e.toString());
      return false;
    }
  }

  Future<bool> restorePurchases() async {
    try {
      CustomerInfo customerInfo = await Purchases.restorePurchases();
      bool isSubscribed =
          customerInfo.entitlements.all[premiumEntitlementId]?.isActive ??
          false;

      _updateUserPremiumStatus(customerInfo);

      if (isSubscribed) {
        onPurchaseSuccess?.call();
        return true;
      } else {
        onPurchaseError?.call(appL10n.subNothingToRestore);
        return false;
      }
    } catch (e) {
      onPurchaseError?.call(appL10n.payRestoreFailed(e.toString()));
      return false;
    }
  }

  Future<bool> isPremium() async {
    try {
      CustomerInfo customerInfo = await Purchases.getCustomerInfo();
      return customerInfo.entitlements.all[premiumEntitlementId]?.isActive ??
          false;
    } catch (e) {
      return false;
    }
  }

  void _updateUserPremiumStatus(CustomerInfo customerInfo) {
    final bool isSubscribed =
        customerInfo.entitlements.all[premiumEntitlementId]?.isActive ?? false;
    final entitlementInfo = customerInfo.entitlements.all[premiumEntitlementId];
    entitled.value = isSubscribed;

    if (isSubscribed) {
      UserService.instance.updateLocalUserPremiumStatus(true);

      // Sync subscription details with backend
      _syncSubscriptionWithBackend(customerInfo, entitlementInfo);
    } else {
      UserService.instance.updateLocalUserPremiumStatus(false);

      // Check if subscription expired and sync with backend
      if (entitlementInfo != null && entitlementInfo.expirationDate != null) {
        _syncSubscriptionWithBackend(customerInfo, entitlementInfo);
      }
    }
  }

  Future<void> _syncSubscriptionWithBackend(
    CustomerInfo customerInfo,
    EntitlementInfo? entitlementInfo,
  ) async {
    try {
      final user = UserService.instance.currentUserNotifier.value;
      if (user == null || user['id'] == null) return;

      // Real localized store price of the subscribed plan (e.g.
      // "29,99 €/year") so backend reminders never use a hardcoded price.
      String? priceLabel;
      final productId = entitlementInfo?.productIdentifier;
      if (productId != null) {
        try {
          await StorePriceService.instance.load().timeout(
            const Duration(seconds: 5),
          );
          priceLabel = StorePriceService.instance.prices.value.labelFor(
            productId,
          );
        } catch (_) {}
      }

      final Map<String, dynamic> subscriptionData = {
        'isActive': entitlementInfo?.isActive ?? false,
        'expirationDate': entitlementInfo?.expirationDate ?? '',
        'productId': entitlementInfo?.productIdentifier,
        'latestPurchaseDate': entitlementInfo?.latestPurchaseDate ?? '',
        'willRenew': entitlementInfo?.willRenew,
        'periodType': entitlementInfo?.periodType.toString(),
        'revenueCatCustomerId': customerInfo.originalAppUserId,
        if (priceLabel != null) 'priceLabel': priceLabel,
      };

      // Send subscription data to backend
      final authToken = await AuthService.instance.getToken();
      if (authToken == null || authToken.isEmpty) return;

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/user/sync-subscription'),
        headers: ApiConfig.authHeaders(authToken),
        body: jsonEncode(subscriptionData),
      );

      if (response.statusCode == 200) {}
    } catch (e) {}
  }
}
