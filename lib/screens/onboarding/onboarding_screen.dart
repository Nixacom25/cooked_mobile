import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import '../../routes/app_routes.dart';
import '../../services/user_service.dart';
import '../../core/widgets/ios_toast.dart';
import 'widgets/savings_step.dart';
import 'widgets/meals_step.dart';
import 'widgets/dinner_figured_out_step.dart';
import 'widgets/frustrations_step.dart';
import 'widgets/costing_more_step.dart';
import 'widgets/groceries_bad_step.dart';
import 'widgets/eating_out_budget_step.dart';
import 'widgets/total_savings_step.dart';
import 'widgets/cooking_system_loading_step.dart';
import 'widgets/profile_loading_step.dart';
import 'widgets/age_step.dart';
import 'widgets/healthy_eating_intro_step.dart';
import 'widgets/meal_repetition_intro_step.dart';
import 'widgets/cooked_handles_meals_step.dart';
import 'widgets/features_excited_step.dart';
import 'widgets/goals_step.dart';
import 'widgets/allergies_step.dart';
import 'widgets/dislikes_step.dart';
import 'widgets/time_preference_step.dart';
import 'widgets/cooking_target_step.dart';
import 'widgets/cuisines_step.dart';
import 'widgets/profile_summary_step.dart';
import 'widgets/social_proof_step.dart';
import 'widgets/trial_step.dart';
import 'widgets/profile_signup_step.dart';
import 'widgets/account_step.dart';
import 'widgets/otp_step.dart';
import 'widgets/free_trial_intro_step.dart';
import 'widgets/free_trial_guide_step.dart';
import 'widgets/perfect_meal_step.dart';

import '../../services/auth_service.dart';
import '../../services/onboarding_tracker.dart';
import '../../services/pending_signup.dart';
import '../../widgets/red_header_background.dart';
import '../../services/iap_service.dart';
import '../../services/revenuecat_service.dart';
import '../../services/store_price_service.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import '../../core/services/tutorial_service.dart';
import '../../core/utils/error_helper.dart';

import '../../core/widgets/terms_validation_modal.dart';
import 'onboarding_storage.dart';
import '../../widgets/glass_icon_button.dart';
import '../../widgets/red_button.dart';
import '../../widgets/loading_text.dart';
import '../../core/theme/app_theme.dart';
import '../../core/l10n/l10n.dart';

class OnboardingScreen extends StatefulWidget {
  /// Page to resume at for an account that exists but never finished
  /// onboarding (left at the subscription step). The locally saved step is
  /// kept if it's already further along the subscription steps.
  final int? resumeAtPage;

  const OnboardingScreen({super.key, this.resumeAtPage});

  /// First subscription page (FreeTrialIntroStep), right after the plan.
  static const int subscriptionStartPage = 23;
  /// Last subscription page (TrialStep): offer, prices and checkout.
  static const int subscriptionEndPage = 25;
  /// "Save your personalized plan" (ProfileSignupStep), after the checkout.
  static const int signupPage = 26;
  static const int accountPage = 27;
  static const int otpPage = 28;
  /// PerfectMealStep.
  static const int lastPage = 29;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late PageController _pageController;
  int _currentPage = 0;
  bool _isLoading = false;
  int _analysisDotCount = 0;
  Timer? _analysisTimer;

  // RevenueCat Packages
  List<Package> _packages = [];
  bool _isIapAvailable = false;
  String _selectedPlanId = 'yearly';

  /// The store confirmed a purchase that isn't saved to an account yet.
  bool _paid = false;
  /// Signing up to redeem a referral/gift code, before any purchase.
  bool _redeemAfterSignup = false;

  // State for all steps
  String _email = '';
  String _password = '';
  bool _acceptedTerms = false;
  String _firstName = '';
  String _lastName = '';
  String _phone = '';
  String _measurementSystem = 'Imperial';
  List<String> _recipeSources = [];
  String? _otherSource;
  String? _groceryFrequency;
  List<String> _groceryStores = [];
  String? _groceryBudget;
  List<String> _excitedFeatures = [];
  Set<String> _selectedDiet = {};
  Set<String> _selectedAllergy = {};
  Set<String> _selectedDislikes = {};
  Map<String, int> _flavorDna = {};
  String _spiceLevel = 'Medium heat';
  String _cookingSkill = 'Home Cook';
  String _cookingTime = '15–30 minutes';
  final String _cookingFrequency = '2–3 times a week';
  String _cookingTarget = '3–4 people';
  List<String> _favoriteCuisines = [];
  List<String> _kitchenAppliances = [];
  List<String> _notificationPreferences = [];
  List<String> _onboardingGoals = [];
  List<String> _featuresExcited = [];

  int _eatingOutSavings = 0;
  int _grocerySavings = 0;
  String _eatingOutSelection = 'under_50';
  String _grocerySelection = 'never';
  List<String> _frustrations = ['dont_know'];
  String _ageSelection = '';

  @override
  void initState() {
    super.initState();
    _pageController = PageController(); // Initial fallback
    // Opened there only for a purchase already confirmed (splash).
    _paid = widget.resumeAtPage == OnboardingScreen.signupPage;
    _restoreProgress();
    _loadUser();
    _initIap();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadAssets();
    });
  }

  void _initIap() async {
    IapService.instance.initialize();
    // Real store prices for the trial/plan texts (never hardcoded).
    StorePriceService.instance.load();
    // The actual purchase on this screen goes through RevenueCatService
    // (see buyPackage() below) - its own success/error callbacks are what
    // fire, not IapService's, so they must be wired here too or the
    // "Connecting..." loading state never clears after a successful purchase.
    RevenueCatService.instance.onPurchaseSuccess = _onPurchaseConfirmed;
    // A purchase the store confirms late (app killed during the checkout).
    RevenueCatService.instance.entitled.addListener(_onEntitlementChanged);
    _checkExistingPurchase();
    RevenueCatService.instance.onPurchaseError = (error) {
      if (mounted) {
        setState(() => _isLoading = false);
        IosToast.show(
          context,
          message: ErrorHelper.getFriendlyMessage(error),
          type: ToastType.error);
      }
    };

    await _loadPackages();
  }

  Future<void> _loadPackages() async {
    await RevenueCatService.instance.initialize();
    final offerings = await RevenueCatService.instance.getOfferings();
    if (mounted && offerings?.current != null) {
      setState(() {
        _packages = offerings!.current!.availablePackages;
        _isIapAvailable = _packages.isNotEmpty;
      });
    }
  }

  /// The store confirmed the purchase: save the plan to an account, or finish
  /// when the user is already signed in.
  Future<void> _onPurchaseConfirmed() async {
    if (AuthService.instance.isLoggedIn) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (_currentPage <= OnboardingScreen.subscriptionEndPage) {
        _pageController.jumpToPage(OnboardingScreen.lastPage);
      }
      return;
    }
    await PendingSignup.mark();
    if (!mounted) return;
    setState(() {
      _paid = true;
      _isLoading = false;
    });
    if (_currentPage < OnboardingScreen.signupPage) {
      _pageController.jumpToPage(OnboardingScreen.signupPage);
    }
  }

  void _onEntitlementChanged() {
    // Only on the subscription pages: earlier, the quiz comes first.
    if (RevenueCatService.instance.entitled.value &&
        !_paid &&
        !AuthService.instance.isLoggedIn &&
        _currentPage >= OnboardingScreen.subscriptionStartPage &&
        _currentPage <= OnboardingScreen.subscriptionEndPage) {
      _checkExistingPurchase(advance: true);
    }
  }

  Future<void> _checkExistingPurchase({bool advance = false}) async {
    if (await AuthService.instance.getToken() != null) return;
    if (!await PendingSignup.shouldResume() || !mounted) return;
    if (advance) {
      await _onPurchaseConfirmed();
    } else {
      setState(() => _paid = true);
    }
  }

  void _preloadAssets() {
    final svgs = [
      'assets/icones/Vector.svg',
      'assets/icones/google.svg',
      'assets/icones/apple.svg',
      // Common onboarding icons
      'assets/icones/cook-light-skin.svg',
      'assets/icones/pan.svg',
      'assets/icones/clock.svg',
      'assets/icones/fire.svg',
    ];

    // Preloading assets into memory cache
    for (final asset in svgs) {
      DefaultAssetBundle.of(context).load(asset);
    }

    final images = ['assets/images/fond.png'];

    for (final image in images) {
      precacheImage(AssetImage(image), context);
    }
  }

  Future<void> _loadUser() async {
    try {
      final user = await UserService.instance.getCurrentUser();
      if (!mounted) return;
      setState(() {
        _firstName = user['firstname'] ?? '';
        _lastName = user['lastname'] ?? '';
      });
    } catch (_) {
      // Ignore
    }
  }

  @override
  void dispose() {
    IapService.instance.dispose();
    RevenueCatService.instance.onPurchaseSuccess = null;
    RevenueCatService.instance.onPurchaseError = null;
    RevenueCatService.instance.entitled.removeListener(_onEntitlementChanged);
    _pageController.dispose();
    _analysisTimer?.cancel();
    super.dispose();
  }

  void _onStepChanged(int page) {
    setState(() {
      _currentPage = page;
    });
    _saveProgress();
    OnboardingTracker.instance.screenShown(page);
  }

  Future<void> _saveProgress() async {
    // Finished: nothing left to resume.
    if (_currentPage == OnboardingScreen.lastPage) return;
    final data = {
      'email': _email,
      'acceptedTerms': _acceptedTerms,
      'firstName': _firstName,
      'lastName': _lastName,
      'phone': _phone,
      'measurementSystem': _measurementSystem,
      'source': _recipeSources.join(','),
      'groceryFrequency': _groceryFrequency,
      'groceryStores': _groceryStores,
      'groceryBudget': _groceryBudget,
      'excitedFeatures': _excitedFeatures,
      'otherSource': _otherSource,
      'selectedDiet': _selectedDiet.toList(),
      'selectedAllergy': _selectedAllergy.toList(),
      'selectedDislikes': _selectedDislikes.toList(),
      'flavorDna': _flavorDna,
      'spiceLevel': _spiceLevel,
      'cookingSkill': _cookingSkill,
      'cookingTime': _cookingTime,
      'cookingTarget': _cookingTarget,
      'favoriteCuisines': _favoriteCuisines,
      'kitchenAppliances': _kitchenAppliances,
      'notificationPreferences': _notificationPreferences,
      'onboardingGoals': _onboardingGoals,
      'featuresExcited': _featuresExcited,
      'frustrations': _frustrations,
      'ageSelection': _ageSelection,
      'eatingOutSelection': _eatingOutSelection,
      'grocerySelection': _grocerySelection,
      'eatingOutSavings': _eatingOutSavings,
      'grocerySavings': _grocerySavings,
    };
    await OnboardingStorage.saveProgress(_currentPage, data);
  }

  Future<void> _restoreProgress() async {
    final progress = await OnboardingStorage.loadProgress();
    final resumeAt = widget.resumeAtPage;
    // The PageView reports page changes only: the first screen shown is recorded here.
    if (progress == null && resumeAt == null) OnboardingTracker.instance.screenShown(0);
    if (progress == null) {
      if (resumeAt != null && mounted) {
        setState(() => _currentPage = resumeAt);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_pageController.hasClients) _pageController.jumpToPage(resumeAt);
        });
      }
      return;
    }

    if (!mounted) return;

    setState(() {
      _currentPage = progress['step'] ?? 0;
      _email = progress['email'] ?? '';
      _acceptedTerms = progress['acceptedTerms'] ?? false;
      _firstName = progress['firstName'] ?? '';
      _lastName = progress['lastName'] ?? '';
      _phone = progress['phone'] ?? '';
      _measurementSystem = progress['measurementSystem'] ?? 'Imperial';
      _recipeSources = (progress['source'] as String?)?.split(',').where((e) => e.isNotEmpty).toList() ?? [];
      _groceryFrequency = progress['groceryFrequency'] as String?;
      _groceryStores = (progress['groceryStores'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
      _groceryBudget = progress['groceryBudget'] as String?;
      _excitedFeatures = (progress['excitedFeatures'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
      _otherSource = progress['otherSource'] as String?;
      
      if (progress['selectedDiet'] != null) {
        _selectedDiet = (progress['selectedDiet'] as List).cast<String>().toSet();
      }
      if (progress['selectedAllergy'] != null) {
        _selectedAllergy = (progress['selectedAllergy'] as List).cast<String>().toSet();
      }
      if (progress['selectedDislikes'] != null) {
        _selectedDislikes = (progress['selectedDislikes'] as List).cast<String>().toSet();
      }
      if (progress['flavorDna'] != null) {
        _flavorDna = Map<String, int>.from(progress['flavorDna']);
      }
      
      _spiceLevel = progress['spiceLevel'] ?? 'Medium heat';
      _cookingSkill = progress['cookingSkill'] ?? 'Home Cook';
      _cookingTime = progress['cookingTime'] ?? '15–30 minutes';
      _cookingTarget = progress['cookingTarget'] ?? _cookingTarget;
      
      if (progress['favoriteCuisines'] != null) {
        _favoriteCuisines = (progress['favoriteCuisines'] as List).cast<String>();
      }
      if (progress['kitchenAppliances'] != null) {
        _kitchenAppliances = (progress['kitchenAppliances'] as List).cast<String>();
      }
      
      if (progress['notificationPreferences'] != null) {
        _notificationPreferences = (progress['notificationPreferences'] as List).cast<String>();
      }
      if (progress['onboardingGoals'] != null) {
        _onboardingGoals = (progress['onboardingGoals'] as List).cast<String>();
      }
      if (progress['featuresExcited'] != null) {
        _featuresExcited = (progress['featuresExcited'] as List).cast<String>();
      }
      if (progress['frustrations'] != null) {
        _frustrations = (progress['frustrations'] as List).cast<String>();
      }
      _ageSelection = progress['ageSelection'] ?? '';
      _eatingOutSelection = progress['eatingOutSelection'] ?? '';
      _grocerySelection = progress['grocerySelection'] ?? '';
      _eatingOutSavings = progress['eatingOutSavings'] ?? 0;
      _grocerySavings = progress['grocerySavings'] ?? 0;
    });

    // Existing account that never finished: go to the subscription steps,
    // unless the saved progress is already somewhere within them.
    // A paid purchase without an account always reopens on "Save your plan".
    if (resumeAt != null &&
        (resumeAt == OnboardingScreen.signupPage ||
            _currentPage < resumeAt ||
            _currentPage > OnboardingScreen.subscriptionEndPage)) {
      _currentPage = resumeAt;
    }

    if (_currentPage > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pageController.hasClients) {
          _pageController.jumpToPage(_currentPage);
        }
      });
    }
  }

  int _getEffectiveStep() {
    if (_currentPage == 8 || _currentPage == 20) return _currentPage;
    return _currentPage < 29 ? _currentPage + 1 : 29;
  }

  int _calculateRecipeCount() {
    int baseCount = 2847;
    baseCount -= _selectedAllergy.length * 123;
    baseCount -= _selectedDiet.where((d) => d.toLowerCase() != 'none').length * 215;
    baseCount -= _selectedDislikes.length * 67;
    baseCount += _favoriteCuisines.length * 142;
    
    if (baseCount < 400) baseCount = 450 + (baseCount % 100);
    return baseCount;
  }

  Future<void> _onContinue() async {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    if (_currentPage == 0) {
      // LanguageRegionStep - No mandatory fields for now, or check country
    }

    if (_currentPage == 2) {
      // FrustrationsStep
    } else if (_currentPage == 3) {
      // SpendEatingOutStep
    } else if (_currentPage == 4) {
      // GroceriesBadStep
    } else if (_currentPage == 5) {
      // FridgeScannerStep
    } else if (_currentPage == 6) {
      // TakeoutSpendingStep
    } else if (_currentPage == 7) {
      // CookMoreSaveMoneyStep
    } else if (_currentPage == 8) {
      // CookingSystemStep
    } else if (_currentPage == 9) {
      // AgeStep
    } else if (_currentPage == 10) {
      // GoalsStep
    } else if (_currentPage == 11) {
      // HealthGoalsStep
    } else if (_currentPage == 12) {
      // FrustrationsIntroStep
    } else if (_currentPage == 13) {
      // CookingSkillStep
    } else if (_currentPage == 14) {
      // CuisinesStep
    } else if (_currentPage == 15) {
      // MealRepetitionStep
    }

    if (_currentPage < OnboardingScreen.subscriptionEndPage) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut);
    } else if (_currentPage == OnboardingScreen.accountPage) {
      // AccountStep -> Submit and potentially OTP
      _submitPreferences(isGuest: false);
    } else if (_currentPage == OnboardingScreen.subscriptionEndPage) {
      // TrialStep Payment Trigger
      if (_paid) {
        // Already bought on this install: never charge twice.
        await _onPurchaseConfirmed();
        return;
      }
      if (_packages.isEmpty) await _loadPackages();
      if (!mounted) return;
      if (!_isIapAvailable || _packages.isEmpty) {
        if (kDebugMode) {
          // Dev only: skip billing when the store is unavailable.
          _skipTrial();
        } else {
          IosToast.show(
            context,
            message: context.l10n.payCouldNotStart,
            type: ToastType.error);
        }
        return;
      }

      setState(() => _isLoading = true);
      Package? packageToBuy;
      for (var p in _packages) {
        if ((_selectedPlanId == 'yearly' && p.packageType == PackageType.annual) ||
            (_selectedPlanId == 'monthly' && p.packageType == PackageType.monthly)) {
          packageToBuy = p;
          break;
        }
      }
      packageToBuy ??= _packages.first;

      try {
        final success = await RevenueCatService.instance.buyPackage(packageToBuy);
        if (!success && mounted) {
          // Purchase was cancelled or failed - reset loading
          setState(() => _isLoading = false);
        }
      } catch (e) {
        setState(() => _isLoading = false);
        if (mounted) {
          IosToast.show(
            context,
            message: context.l10n.payCouldNotStart,
            type: ToastType.error);
        }
      }
    }
  }

  /// Leaves the trial page without a purchase (dev skip, redeemed code).
  void _skipTrial() {
    _pageController.jumpToPage(AuthService.instance.isLoggedIn
        ? OnboardingScreen.lastPage
        : OnboardingScreen.signupPage);
  }

  void _onBack() {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    if (_currentPage == OnboardingScreen.lastPage) return;
    // Already paid: never back to the offer.
    if (_currentPage == OnboardingScreen.signupPage && _paid) return;
    if (_currentPage == 20 || _currentPage == 8) return; // Prevent going back during loading steps
    if (_currentPage == 21) {
      // Skip ProfileLoadingStep (20) when going back from SocialProofStep (21)
      _pageController.jumpToPage(19);
      return;
    }

    if (_currentPage == 9) {
      // Skip CookingSystemLoadingStep (8) when going back from GoalsStep
      _pageController.jumpToPage(7);
      return;
    }
    
    if (_currentPage > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut);
    } else {
      Navigator.pushReplacementNamed(context, AppRoutes.welcome);
    }
  }

  Future<void> _submitPreferences({
    bool isGuest = false,
    String provider = 'LOCAL',
  }) async {
    HapticFeedback.selectionClick();

    if (_acceptedTerms || isGuest) {
      // Immediate loading to prevent visible delay before social picker
      _submitPreferencesActual(provider: provider, isGuest: isGuest);
      return;
    }

    TermsValidationModal.show(context, onAccepted: () async {
      setState(() => _acceptedTerms = true);
      
      _submitPreferencesActual(provider: provider, isGuest: isGuest);
    });
  }

  Future<void> _submitPreferencesActual({
    bool isGuest = false,
    String provider = 'LOCAL',
  }) async {
    bool isSocial = provider == 'GOOGLE' || provider == 'APPLE';
    
    // Validation before final submission
    if (!isGuest &&
        !isSocial &&
        (_email.isEmpty || _password.isEmpty || !_acceptedTerms)) {
      _pageController.jumpToPage(OnboardingScreen.accountPage);
      IosToast.show(
        context,
        message: context.l10n.onbCompleteAccountInfo,
        type: ToastType.warning);
      return;
    }

    // If not already set (e.g. for LOCAL flow)
    if (!isSocial && !_isLoading) {
      _startAnalysisLoading();
      setState(() => _isLoading = true);
    }

    try {
      Map<String, dynamic>? registerResult;
      if (!isGuest) {
        if (!isSocial) {
          // Standard Email Signup
          // Split name if it contains a space and lastname is empty
          String finalFirst = _firstName.isNotEmpty ? _firstName : 'Chef';
          String finalLast = _lastName;
          if (_lastName.isEmpty && _firstName.contains(' ')) {
            final trimmedName = _firstName.trim();
            final lastSpaceIndex = trimmedName.lastIndexOf(' ');
            finalFirst = trimmedName.substring(0, lastSpaceIndex).trim();
            finalLast = trimmedName.substring(lastSpaceIndex + 1).trim();
          }

          registerResult = await AuthService.instance.register(
            firstname: finalFirst,
            lastname: finalLast,
            email: _email,
            password: _password,
            phone: _phone,
            discoverySource: _recipeSources.join(','),
            otherDiscoverySource: _otherSource,
            dietaryPreferences: _selectedDiet.toList(),
            allergies: _selectedAllergy.toList(),
            foodDislikes: _selectedDislikes.toList(),
            flavorDna: _flavorDna,
            spiceLevel: _spiceLevel,
            cookingSkill: _cookingSkill,
            cookingTimePreference: _cookingTime,
            cookingFrequency: _cookingFrequency,
            cookingTarget: _cookingTarget,
            favoriteCuisines: _favoriteCuisines,
            kitchenAppliances: _kitchenAppliances,
            groceryFrequency: _groceryFrequency,
            groceryStores: _groceryStores,
            groceryBudget: _groceryBudget,
            excitedFeatures: _featuresExcited, // Use correct list
            notificationPreferences: _notificationPreferences,
            onboardingGoals: _onboardingGoals,
            frustrations: _frustrations,
            ageSelection: _ageSelection,
            eatingOutSelection: _eatingOutSelection,
            grocerySelection: _grocerySelection);
        } else {
          // Atomic Social Registration Flow
          Map<String, dynamic> socialRes;
          if (provider == 'GOOGLE') {
            socialRes = await AuthService.instance.signInWithGoogle(
              isSignup: true,
              isManualBackendCall: false);
          } else {
            socialRes = await AuthService.instance.signInWithApple(
              isSignup: true,
              isManualBackendCall: false);
          }

          // Start loading ONLY after the social modal has been dismissed by the user
          _startAnalysisLoading();
          setState(() => _isLoading = true);


          if (socialRes['success'] != true) {
            throw Exception('Social authentication failed');
          }

          // Fallback logic for missing social info (common with Apple)
          String finalEmail = (socialRes['email'] != null && socialRes['email'].toString().isNotEmpty)
              ? socialRes['email']
              : _email;

          String finalFirst = _firstName.isNotEmpty ? _firstName : (socialRes['firstname']?.toString().isNotEmpty == true ? socialRes['firstname'] : 'Chef');
          String finalLast = _lastName.isNotEmpty ? _lastName : (socialRes['lastname'] ?? '');
          
          if (finalLast.isEmpty && finalFirst.contains(' ')) {
            final trimmedName = finalFirst.trim();
            final lastSpaceIndex = trimmedName.lastIndexOf(' ');
            finalFirst = trimmedName.substring(0, lastSpaceIndex).trim();
            finalLast = trimmedName.substring(lastSpaceIndex + 1).trim();
          }

          if (finalEmail.isEmpty) {
             throw Exception('Email is required for registration. Please provide your email in the previous step.');
          }


          // Now call register with ALL preferences + social identity
          registerResult = await AuthService.instance.register(
            firstname: finalFirst,
            lastname: finalLast,
            email: finalEmail,
            password: socialRes['idToken'], // Send token as password for verification
            provider: provider,
            phone: _phone,
            photo: socialRes['photo'],
            discoverySource: _recipeSources.join(','),
            otherDiscoverySource: _otherSource,
            dietaryPreferences: _selectedDiet.toList(),
            allergies: _selectedAllergy.toList(),
            foodDislikes: _selectedDislikes.toList(),
            flavorDna: _flavorDna,
            spiceLevel: _spiceLevel,
            cookingSkill: _cookingSkill,
            cookingTimePreference: _cookingTime,
            cookingFrequency: _cookingFrequency,
            cookingTarget: _cookingTarget,
            favoriteCuisines: _favoriteCuisines,
            kitchenAppliances: _kitchenAppliances,
            groceryFrequency: _groceryFrequency,
            groceryStores: _groceryStores,
            groceryBudget: _groceryBudget,
            excitedFeatures: _featuresExcited, // Use correct list
            notificationPreferences: _notificationPreferences,
            onboardingGoals: _onboardingGoals,
            frustrations: _frustrations,
            ageSelection: _ageSelection,
            eatingOutSelection: _eatingOutSelection,
            grocerySelection: _grocerySelection);
        }
      } else {
        await Future.delayed(const Duration(seconds: 2));
      }

      if (!mounted) return;
      setState(() => _isLoading = false);

      // Reset tutorial for new accounts
      if (!isGuest) TutorialService.instance.reset();

      // Email sign-up: the account opens once the code is verified. The
      // answers stay saved until then, in case the app is closed.
      if (!isGuest && !AuthService.instance.isLoggedIn) {
        _pageController.jumpToPage(OnboardingScreen.otpPage);
        return;
      }
      if (isGuest) {
        _pageController.jumpToPage(OnboardingScreen.lastPage);
        return;
      }

      final info = registerResult?['info_message'];
      if (info != null) {
        IosToast.show(context, message: info, type: ToastType.success);
      }
      await _finishSignIn(existingAccount: info != null);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _stopAnalysisLoading();

      final errorMsg = ErrorHelper.getFriendlyMessage(e).replaceAll('Exception: ', '');
      
      // Security Logic: Block navigation and show clear fallback instructions
      String finalMsg = errorMsg;
      if (isSocial && !errorMsg.contains('already exists')) {
        finalMsg = context.l10n.onbGoogleSignupTip(errorMsg);
      }
      
      IosToast.show(
        context,
        message: finalMsg,
        type: ToastType.error);
    }
  }

  /// Signed in (new or existing account): attach the anonymous purchase to
  /// the Cooked account, then open the app with the plan and the entitlement.
  Future<void> _finishSignIn({bool existingAccount = false}) async {
    bool entitled;
    while (true) {
      if (!mounted) return;
      setState(() => _isLoading = true);
      try {
        await UserService.instance.getCurrentUser();
        entitled = await RevenueCatService.instance
            .identifyNow()
            .timeout(const Duration(seconds: 20));
        // Paid on this device, account just created for it: RevenueCat
        // always aliases a new account, but if the purchase still isn't
        // there, attach this device's purchase to it.
        if (!entitled && _paid && !existingAccount) {
          entitled = await RevenueCatService.instance
              .attachDevicePurchasesToNewAccount()
              .timeout(const Duration(seconds: 30));
        }
        break;
      } catch (_) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        // Nothing paid: a store outage must not hold a new account here.
        if (!_paid && UserService.instance.currentUserNotifier.value != null) {
          entitled = false;
          break;
        }
        await _showLinkRetry();
      }
    }
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (entitled) {
      // The store status RevenueCat returned unlocks the app.
      UserService.instance.updateLocalUserPremiumStatus(true);
      await PendingSignup.clear();
      await OnboardingStorage.clear();
      if (!mounted) return;
      if (existingAccount) {
        _goHome();
      } else {
        _pageController.jumpToPage(OnboardingScreen.lastPage);
      }
      return;
    }

    if (_paid) {
      // E.g. an existing account RevenueCat doesn't merge with: no second
      // purchase prompt, the user can restore from Subscription.
      IosToast.show(
        context,
        message: context.l10n.onbPurchaseNotLinked,
        type: ToastType.warning);
      _goHome();
    } else if (existingAccount) {
      _goHome();
    } else if (_redeemAfterSignup) {
      _redeemAfterSignup = false;
      _pageController.jumpToPage(OnboardingScreen.subscriptionEndPage);
    } else {
      _pageController.jumpToPage(OnboardingScreen.lastPage);
    }
  }

  Future<void> _showLinkRetry() => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text(ctx.l10n.onbLinkRetryTitle),
            content: Text(ctx.l10n.onbLinkRetryBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.l10n.commonTryAgain)),
            ])));

  void _goHome() {
    Navigator.pushNamedAndRemoveUntil(
      context,
      AppRoutes.home,
      (route) => false,
      arguments: {'initialTab': 0});
  }

  void _startAnalysisLoading() {
    _analysisDotCount = 0;
    _analysisTimer?.cancel();
    _analysisTimer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
      if (mounted) {
        setState(() {
          _analysisDotCount = (_analysisDotCount + 1) % 4;
        });
      }
    });
  }

  void _stopAnalysisLoading() {
    _analysisTimer?.cancel();
  }

  Widget _buildFullScreenLoading() {
    return Container(
      color: Colors.black.withValues(alpha: 0.7),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/images/logo2.png',
              width: 100.w,
              fit: BoxFit.contain),
            SizedBox(height: 24.h),
            LoadingText(
              text: context.l10n.commonConnecting,
              style: TextStyle(
                color: Colors.white,
                fontSize: 18.sp,
                fontWeight: FontWeight.w700,
                fontFamily: 'SF Pro')),
          ])));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _onBack();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const Positioned.fill(
                child: RedHeaderBackground(),
              ),
                SafeArea(
                  bottom: false,
                  child: Container(
                    margin: EdgeInsets.only(top: 20.h),
                    decoration: BoxDecoration(
                      color: context.colors.surface,
                      borderRadius: BorderRadius.vertical(top: Radius.circular(32.r))),
                  child: Column(
                    children: [
                      // Header: Progress & Back
                      if (_currentPage != 8 && _currentPage != 20)
                        Padding(
                          padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 4.h),
                          child: Row(
                            children: [
                              GlassIconButton(
                                onTap: _onBack,
                                size: 40.r,
                                child: Icon(
                                  Icons.arrow_back_rounded,
                                  size: 20.sp,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                              SizedBox(width: 16.w),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10.r),
                                  child: Stack(
                                    children: [
                                      Container(
                                        height: 6.h,
                                        color: context.colors.pageBackground),
                                      AnimatedFractionallySizedBox(
                                        duration: const Duration(milliseconds: 400),
                                        widthFactor: (_getEffectiveStep() / 29).clamp(0.0, 1.0),
                                        child: Container(
                                          height: 6.h,
                                          decoration: BoxDecoration(
                                            color: context.colors.accent,
                                            borderRadius: BorderRadius.circular(10.r)))),
                                    ]))),
                              SizedBox(width: 8.w),
                            ])),

                      // Content
                      Expanded(
                        child: PageView(
                    controller: _pageController,
                    physics: const NeverScrollableScrollPhysics(),
                    onPageChanged: _onStepChanged,
                    children: [
                      MealsStep(onContinue: _onContinue), // Step 1
                      DinnerFiguredOutStep(onContinue: _onContinue), // Step 2
                      FrustrationsStep(
                        initialSelected: _frustrations,
                        onChanged: (val) => setState(() => _frustrations = val),
                        onContinue: _onContinue), // Step 3
                      SavingsStep(onContinue: _onContinue), // Step 4
                      CostingMoreStep(onContinue: _onContinue), // Step 5
                      EatingOutBudgetStep(
                        initialSelected: _eatingOutSelection,
                        onChanged: (val) => setState(() => _eatingOutSelection = val),
                        onContinue: (savings) {
                          setState(() => _eatingOutSavings = savings);
                          _onContinue();
                        }), // Step 6
                      GroceriesBadStep(
                        initialSelected: _grocerySelection,
                        onChanged: (val) => setState(() => _grocerySelection = val),
                        onContinue: (savings) {
                          setState(() => _grocerySavings = savings);
                          _onContinue();
                        }), // Step 7
                      TotalSavingsStep(
                        eatingOutSavings: _eatingOutSavings,
                        grocerySavings: _grocerySavings,
                        onContinue: _onContinue), // Step 8
                      CookingSystemLoadingStep(onContinue: _onContinue), // Step 9
                      GoalsStep( // Step 10
                        onContinue: _onContinue,
                        initialSelected: _onboardingGoals.where((g) => [
                          'save_money', 'eat_healthier', 'gain_muscle', 'lose_weight',
                          'waste_less', 'learn_cook', 'discover_recipes', 'meal_prep'
                        ].contains(g)).toList(),
                        onChanged: (selections) {
                          setState(() {
                            final healthGoals = _onboardingGoals.where((g) => [
                              'weight_loss', 'muscle_gain', 'high_protein', 'healthy_heart', 
                              'quick_meals', 'budget_friendly', 'no_goal'
                            ].contains(g)).toList();
                            _onboardingGoals = [...selections, ...healthGoals];
                          });
                        }),
                      AgeStep(
                        initialSelected: _ageSelection,
                        onChanged: (val) => setState(() => _ageSelection = val),
                        onContinue: _onContinue), // Step 11
                      CuisinesStep( // Step 12
                        initialSelected: _favoriteCuisines,
                        onChanged: (val) => setState(() => _favoriteCuisines = val),
                        onContinue: _onContinue),
                      AllergiesStep( // Step 13
                        initialSelected: _selectedAllergy,
                        onChanged: (selected) =>
                            setState(() => _selectedAllergy = selected),
                        onContinue: _onContinue),
                      DislikesStep( // Step 14
                        initialSelected: _selectedDislikes,
                        onChanged: (selected) =>
                            setState(() => _selectedDislikes = selected),
                        onContinue: _onContinue),
                      TimePreferenceStep( // Step 15
                        initialSelected: _cookingTime,
                        onChanged: (selected) =>
                            setState(() => _cookingTime = selected),
                        onContinue: _onContinue),
                      CookingTargetStep( // Step 16
                        initialTarget: _cookingTarget,
                        onChanged: (target) =>
                            setState(() => _cookingTarget = target),
                        onContinue: _onContinue),
                      
                      HealthyEatingIntroStep( // Step 17
                        onContinue: _onContinue),
                      MealRepetitionIntroStep( // Step 18
                        onContinue: _onContinue),
                      CookedHandlesMealsStep( // Step 19
                        onContinue: _onContinue),
                      FeaturesExcitedStep( // Step 20
                        initialSelected: _featuresExcited,
                        onChanged: (selected) =>
                            setState(() => _featuresExcited = selected),
                        onContinue: _onContinue),
                      ProfileLoadingStep(onComplete: _onContinue), // step 21
                      SocialProofStep(
                        favoriteCuisines: _favoriteCuisines,
                        onContinue: _onContinue), // step 22
                      ProfileSummaryStep(
                        favoriteCuisines: _favoriteCuisines,
                        flavorDna: _flavorDna.keys.toList(),
                        recipeCount: _calculateRecipeCount(),
                        totalSavings: _eatingOutSavings + _grocerySavings,
                        goals: _onboardingGoals,
                        onContinue: _onContinue), // step 23
                      FreeTrialIntroStep(
                        onContinue: () {
                          _pageController.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
                        }),
                      FreeTrialGuideStep(
                        onContinue: () {
                          _pageController.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
                        }), // step 25
                      TrialStep(
                        onPlanSelected: (plan) {
                          setState(() => _selectedPlanId = plan);
                          _onContinue();
                        },
                        onSkip: _skipTrial,
                        onAccountNeeded: () {
                          _redeemAfterSignup = true;
                          _pageController.jumpToPage(OnboardingScreen.signupPage);
                        },
                        favoriteCuisines: _favoriteCuisines,
                        // Referral/gift code redeemed: Premium is active, skip paying.
                        onRedeemed: _skipTrial), // step 26
                      ProfileSignupStep(
                        onSignupEmail: () {
                          TermsValidationModal.show(
                            context,
                            onAccepted: () {
                              setState(() => _acceptedTerms = true);
                              _pageController.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
                            });
                        },
                        onSignupGoogle: () =>
                            _submitPreferences(provider: 'GOOGLE'),
                        onSignupApple: () =>
                            _submitPreferences(provider: 'APPLE'),
                        onSignIn: () => Navigator.pushNamed(context, AppRoutes.login),
                        onGuest: () => _submitPreferences(isGuest: true)), // step 27
                      AccountStep(
                        initialEmail: _email,
                        initialPassword: _password,
                        initialPhone: _phone,
                        initialAcceptedTerms: _acceptedTerms,
                        onContinue: () {
                          _submitPreferences(isGuest: false);
                        },
                        onChanged:
                            ({
                              required email,
                              required password,
                              required phone,
                              required acceptedTerms,
                              firstname,
                              lastname,
                            }) {
                              setState(() {
                                _email = email;
                                _password = password;
                                _phone = phone;
                                _acceptedTerms = acceptedTerms;
                                _firstName = firstname ?? '';
                                _lastName = lastname ?? '';
                              });
                            }),
                      OtpStep(
                        email: _email,
                        onComplete: () => _finishSignIn()),
                      PerfectMealStep(
                        favoriteCuisines: _favoriteCuisines,
                        goals: _onboardingGoals,
                        cookingTime: _cookingTime,
                        onStartCooking: () {
                          if (mounted) {
                            // Send welcome email after onboarding completion
                            UserService.instance.sendWelcomeEmail().catchError((e) {
                            });
                            OnboardingStorage.clear();
                            _goHome();
                          }
                        },
                        onViewMore: () {
                          if (mounted) {
                            // Send welcome email after onboarding completion
                            UserService.instance.sendWelcomeEmail().catchError((e) {
                            });
                            OnboardingStorage.clear();
                            _goHome();
                          }
                        }),  // step 27
                    ].map((step) => Container(child: step)).toList())),

                // Footer: Continue Button
                if (_currentPage != 0 && // MealsStep
                    _currentPage != 1 && // DinnerFiguredOutStep
                    _currentPage != 2 && // FrustrationsStep
                    _currentPage != 3 && // SavingsStep
                    _currentPage != 4 && // CostingMoreStep
                    _currentPage != 5 && // EatingOutBudgetStep
                    _currentPage != 6 && // GroceriesBadStep
                    _currentPage != 7 && // TotalSavingsStep
                    _currentPage != 8 && // CookMoreSaveMoneyStep
                    _currentPage != 9 && // CookingSystemStep
                    _currentPage != 10 && // GoalsStep
                    _currentPage != 11 && // HealthGoalsStep
                    _currentPage != 12 && // AllergiesStep
                    _currentPage != 13 && // DislikesStep
                    _currentPage != 14 && // TimePreferenceStep
                    _currentPage != 15 && // CookingTargetStep
                    _currentPage != 16 && // HealthyEatingIntroStep
                    _currentPage != 17 && // MealRepetitionIntroStep
                    _currentPage != 18 && // MealRepetitionStep
                    _currentPage != 19 && // Loading transition before features
                    _currentPage != 20 && // ProfileLoadingStep
                    _currentPage != 21 && // SocialProofStep
                    _currentPage != 22 && // ProfileSummaryStep
                    _currentPage != 23 && // FreeTrialIntroStep
                    _currentPage != 24 && // FreeTrialGuideStep
                    _currentPage != 25 && // TrialStep
                    _currentPage != 26 && // ProfileSignupStep
                    _currentPage != 27 && // AccountStep
                    _currentPage != 28 && // OtpStep
                    _currentPage != 29)  // PerfectMealStep
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(24.w, 5.h, 24.w, 15.h),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_currentPage == 18) ...[
                            // Dislikes step Skip button
                            GestureDetector(
                              onTap: _onContinue,
                              child: Container(
                                width: double.infinity,
                                padding: EdgeInsets.symmetric(vertical: 16.h),
                                decoration: BoxDecoration(
                                  color: context.colors.divider,
                                  borderRadius: BorderRadius.circular(50.r)),
                                child: Center(
                                  child: Text(
                                    context.l10n.onbSkipEatMost,
                                    style: TextStyle(
                                      fontFamily: 'SF Pro',
                                      fontSize: 18.sp,
                                      fontWeight: FontWeight.w700,
                                      color: context.colors.textSecondary))))),
                            SizedBox(height: 12.h),
                          ],
                          RedButton(
                            label: _currentPage == 36
                                ? context.l10n.onbStartTrial
                                : context.l10n.commonContinue,
                            loadingLabel: _currentPage == 36 ? context.l10n.commonProcessing : context.l10n.commonContinuing,
                            isLoading: _isLoading,
                            isDisabled: (_currentPage == 22 && (_groceryFrequency == null || _groceryStores.isEmpty || _groceryBudget == null)) ||
                                (_currentPage == 24 && _recipeSources.isEmpty) ||
                                (_currentPage == 25 && _excitedFeatures.isEmpty) ||
                                (_currentPage == 33 && (_email.isEmpty || _password.isEmpty || !_acceptedTerms)),
                            onTap: _currentPage == 36 ? () {
                              if (mounted) {
                                _pageController.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
                              }
                            } : _onContinue, // Trial step skips billing and goes home
                            height: 55.h,
                            fontSize: 18.sp),
                          if (_currentPage == 36) ...[
                            // TrialStep
                            SizedBox(height: 12.h),
                            Text(
                              _selectedPlanId == 'yearly'
                                  ? StorePriceService.instance.prices.value.trialThenYearly(context.l10n)
                                  : (StorePriceService.instance.prices.value.monthly != null
                                      ? context.l10n.priceBilledPerMonth(StorePriceService.instance.prices.value.monthly!)
                                      : context.l10n.priceBilledMonthly),
                              style: TextStyle(
                                fontSize: 14.sp,
                                color: context.colors.textMuted,
                                fontFamily: 'SF Pro')),
                          ],
                          // "Sign In" link only for the first onboarding step
                          if (_currentPage == 0) ...[
                            SizedBox(height: 16.h),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  context.l10n.welcomeHaveAccount,
                                  style: TextStyle(
                                    fontSize: 14.sp,
                                    color: context.colors.textMuted,
                                    fontFamily: 'SF Pro')),
                                GestureDetector(
                                  onTap: () => Navigator.pushNamed(
                                    context,
                                    AppRoutes.login),
                                  child: Text(
                                    context.l10n.commonSignIn,
                                    style: TextStyle(
                                      fontSize: 14.sp,
                                      fontWeight: FontWeight.w700,
                                      color: context.colors.accent,
                                      fontFamily: 'SF Pro'))),
                              ]),
                          ],
                        ]))),
                ]))),
          if (_isLoading) _buildFullScreenLoading(),
        ]))));
  }
}
