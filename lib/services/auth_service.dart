import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/api_config.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import '../models/device_session.dart';
import 'recipe_service.dart';
import 'cookbook_service.dart';
import 'user_service.dart';
import 'history_service.dart';
import 'grocery_service.dart';
import 'pending_signup.dart';
import 'push_notification_service.dart';
import '../core/services/tutorial_service.dart';
import 'error_monitoring_service.dart';
import '../core/l10n/l10n.dart';

class AuthService {
  // Singleton pattern
  AuthService._privateConstructor();
  static final AuthService instance = AuthService._privateConstructor();

  static const String _tokenKey = 'auth_token';
  String? _token;

  bool get isLoggedIn => _token != null && _token!.isNotEmpty;

  /// Signed in AND the user's profile is loaded (see [ensureSession]).
  bool get hasSession => isLoggedIn && UserService.instance.currentUserNotifier.value != null;

  void _clearAllServiceData() {
    RecipeService.instance.clearData();
    CookbookService.instance.clearData();
    UserService.instance.clearData();
    HistoryService.instance.clearData();
    GroceryService.instance.clearData();
  }

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: ApiConfig.googleClientId,
    // On iOS, the clientId is usually different from the serverClientId. 
    // Providing it here helps ensure a native modal experience.
  );

  // Helper method to retrieve token
  Future<String?> getToken() async {
    if (_token != null) return _token;
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_tokenKey);
    return _token;
  }

  // Helper method to save token
  Future<void> _saveToken(String token) async {
    _token = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    // Fire-and-forget: the FCM token may have been fetched before login (when
    // registration was a no-op), so re-send it now that we're authenticated.
    PushNotificationService.instance.registerCurrentToken();
  }

  Future<Map<String, dynamic>> register({
    required String firstname,
    required String lastname,
    required String email,
    required String password,
    String? phone,
    String? photo,
    String? provider,
    String? discoverySource,
    String? otherDiscoverySource,
    List<String>? dietaryPreferences,
    List<String>? allergies,
    List<String>? foodDislikes,
    Map<String, dynamic>? flavorDna,
    String? spiceLevel,
    String? cookingSkill,
    String? cookingTimePreference,
    String? cookingFrequency,
    String? cookingTarget,
    List<String>? favoriteCuisines,
    List<String>? kitchenAppliances,
    String? groceryFrequency,
    List<String>? groceryStores,
    String? groceryBudget,
    List<String>? excitedFeatures,
    List<String>? notificationPreferences,
    List<String>? onboardingGoals,
    List<String>? frustrations,
    String? ageSelection,
    String? eatingOutSelection,
    String? grocerySelection,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/register');
    

    // Clear any previous session data before starting fresh
    _clearAllServiceData();
    
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({
        'firstname': firstname,
        'lastname': lastname,
        'email': email,
        'password': password,
        'phone': phone,
        'photo': photo,
        'provider': provider ?? 'LOCAL',
        'discoverySource': discoverySource,
        'otherDiscoverySource': otherDiscoverySource,
        'dietaryPreferences': dietaryPreferences,
        'allergies': allergies,
        'foodDislikes': foodDislikes,
        'flavorDna': flavorDna,
        'spiceLevel': spiceLevel,
        'cookingSkill': cookingSkill,
        'cookingTimePreference': cookingTimePreference,
        'cookingFrequency': cookingFrequency,
        'cookingTarget': cookingTarget,
        'favoriteCuisines': favoriteCuisines,
        'kitchenAppliances': kitchenAppliances,
        'groceryFrequency': groceryFrequency,
        'groceryStores': groceryStores,
        'groceryBudget': groceryBudget,
        'excitedFeatures': excitedFeatures,
        'notificationPreferences': notificationPreferences,
        'onboardingGoals': onboardingGoals,
        'frustrations': frustrations,
        'ageSelection': ageSelection,
        'eatingOutSelection': eatingOutSelection,
        'grocerySelection': grocerySelection,
      }),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      if (response.body.isNotEmpty) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['token'] != null) {
          await _saveToken(data['token']);
        }
        return data is Map<String, dynamic> ? data : {};
      }
      return {};
    } else {
      final errorMessage = _extractErrorMessage(
        response.body,
        appL10n.errRegistration,
      );

      // Record authentication failure
      await ErrorMonitoringService.instance.recordAuthFailure(
        reason: errorMessage,
        authMethod: provider ?? 'LOCAL',
      );

      bool accountExists = response.statusCode == 409 ||
          errorMessage.toLowerCase().contains('already exists') ||
          errorMessage.toLowerCase().contains('already associated') ||
          errorMessage.toLowerCase().contains('email in use') ||
          errorMessage.toLowerCase().contains('existe déjà');

      if (accountExists) {
        try {
          final loginResult = await login(
            identifier: email,
            password: password,
            provider: provider ?? 'LOCAL',
          );
          loginResult['info_message'] = appL10n.authAccountExistsLoggedIn;
          return loginResult;
        } catch (e) {
          // Signed up earlier but closed the app before typing the code:
          // send a new one and go on to the verification step.
          if (e.toString().toLowerCase().contains('verify your account')) {
            await resendCode(email);
            return {};
          }
          if (provider == 'GOOGLE' || provider == 'APPLE') {
            throw Exception('Ce compte existe déjà, mais la connexion via $provider a échoué.');
          } else {
            throw Exception('Ce compte existe déjà, mais les identifiants sont incorrects. Veuillez utiliser "Mot de passe oublié".');
          }
        }
      }

      throw Exception(errorMessage);
    }
  }

  Future<Map<String, dynamic>> login({
    required String identifier, // email or phone
    required String password,
    String provider = 'LOCAL',
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/login');
    
    // Clear any previous session data before logging in
    _clearAllServiceData();
    
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({
        'identifier': identifier,
        'password': password,
        'provider': provider,
      }),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      if (data['token'] != null) {
        await _saveToken(data['token']);
        await TutorialService.instance.completeHome();
      }
      return data;
    } else {
      
      // Record authentication failure
      await ErrorMonitoringService.instance.recordAuthFailure(
        reason: _extractErrorMessage(response.body, appL10n.errInvalidCredentials),
        authMethod: provider,
      );
      
      throw Exception(
        _extractErrorMessage(
          response.body,
          appL10n.errInvalidCredentialsRetry,
        ),
      );
    }
  }

  Future<Map<String, dynamic>> signInWithGoogle({
    bool isSignup = false,
    bool isManualBackendCall = true, // If false, just return token + user info
    String? firstname,
    String? lastname,
    String? phone,
  }) async {
    try {
      // 1. Google Sign-In attempt
      
      // Force account selection by signing out first
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
      
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      
      if (googleUser == null) {
        throw Exception('Google sign in cancelled');
      }
      

      // 2. Obtain Authentication Details
      final GoogleSignInAuthentication googleAuth = await googleUser.authentication;
      final String? idToken = googleAuth.idToken;

      if (idToken == null) {
        throw Exception('Missing ID Token from Google');
      }


      if (!isManualBackendCall) {
        return {
          'success': true,
          'email': googleUser.email,
          'idToken': idToken,
          'firstname': googleUser.displayName?.split(' ').first ?? '',
          'lastname': googleUser.displayName?.split(' ').last ?? '',
          'photo': googleUser.photoUrl,
        };
      }

      final url = Uri.parse('${ApiConfig.baseUrl}/auth/login');
      final requestBody = {
        'identifier': googleUser.email,
        'password': idToken,
        'provider': 'GOOGLE',
        'isSignup': isSignup,
        'firstname': firstname,
        'lastname': lastname,
        'phone': phone,
      };
      
      // Clear any previous session data before starting fresh
      _clearAllServiceData();
      
      final response = await http.post(
        url,
        headers: ApiConfig.defaultHeaders,
        body: jsonEncode(requestBody),
      ).timeout(const Duration(seconds: 15));


      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['token'] != null) {
          await _saveToken(data['token']);
          if (!isSignup) await TutorialService.instance.completeHome();
        }
        return data;
      } else {
        await ErrorMonitoringService.instance.recordAuthFailure(
          reason: _extractErrorMessage(response.body, appL10n.errInvalidCredentials),
          authMethod: 'GOOGLE',
        );
        throw Exception(_extractErrorMessage(response.body, appL10n.errInvalidCredentialsRetry));
      }
    } catch (e) {
      await ErrorMonitoringService.instance.recordAuthFailure(
        reason: e.toString(),
        authMethod: 'GOOGLE',
      );
      throw Exception(_extractErrorMessage(e.toString(), appL10n.errInvalidCredentialsRetry));
    }
  }

  // Support for min function
  int min(int a, int b) => a < b ? a : b;

  Future<Map<String, dynamic>> signInWithApple({
    bool isSignup = false,
    bool isManualBackendCall = true,
    String? firstname,
    String? lastname,
    String? phone,
  }) async {
    try {
      final credential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        webAuthenticationOptions: WebAuthenticationOptions(
          clientId: 'com.cookedapp.app.service',
          // Must exactly match a Return URL registered for this Service ID
          // in the Apple Developer portal, or Apple rejects the request with
          // "invalid_client" before the user even sees a sign-in screen.
          // This used to point at a stale cooked-backend-latest.onrender.com
          // URL left over from before the app moved to api.cookedapp.com,
          // and the backend never had a route at that path either.
          redirectUri: Uri.parse(
            '${ApiConfig.baseUrl}/auth/apple/callback',
          ),
        ),
      );

      final identityToken = credential.identityToken;
      if (identityToken == null) throw Exception('Missing ID Token from Apple');

      if (!isManualBackendCall) {
        String? email = credential.email;
        if (email == null || email.isEmpty) {
          // Fallback: Decode JWT to get email if not provided by SDK (common on 2nd login)
          try {
            final parts = identityToken.split('.');
            if (parts.length > 1) {
              final payload = jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
              );
              email = payload['email'];
            }
          } catch (e) {
          }
        }

        return {
          'success': true,
          'email': email ?? '',
          'idToken': identityToken,
          'firstname': credential.givenName ?? '',
          'lastname': credential.familyName ?? '',
        };
      }

      final url = Uri.parse('${ApiConfig.baseUrl}/auth/login');

      // Clear any previous session data before starting fresh
      _clearAllServiceData();

      final response = await http.post(
        url,
        headers: ApiConfig.defaultHeaders,
        body: jsonEncode({
          'identifier': credential.email ?? 'apple_user',
          'password': identityToken,
          'provider': 'APPLE',
          'isSignup': isSignup,
          'firstname': firstname ?? credential.givenName,
          'lastname': lastname ?? credential.familyName,
          'phone': phone,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['token'] != null) {
          await _saveToken(data['token']);
          if (!isSignup) await TutorialService.instance.completeHome();
        }
        return data;
      } else {
        await ErrorMonitoringService.instance.recordAuthFailure(
          reason: _extractErrorMessage(response.body, appL10n.errInvalidCredentials),
          authMethod: 'APPLE',
        );
        throw Exception(
          _extractErrorMessage(
            response.body,
            appL10n.errInvalidCredentialsRetry,
          ),
        );
      }
    } catch (e) {
      await ErrorMonitoringService.instance.recordAuthFailure(
        reason: e.toString(),
        authMethod: 'APPLE',
      );
      throw Exception(
        _extractErrorMessage(
          e.toString(),
          appL10n.errInvalidCredentialsRetry,
        ),
      );
    }
  }

  Future<Map<String, dynamic>> verifyEmail({
    required String identifier,
    required String otpCode,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/verify-email');
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({'identifier': identifier, 'otpCode': otpCode}),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      if (data['token'] != null) {
        await _saveToken(data['token']);
      }
      return data;
    } else {
      throw Exception(
        _extractErrorMessage(
          response.body,
          appL10n.errCodeExpired,
        ),
      );
    }
  }

  Future<void> resendCode(String identifier) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/resend-code');
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({'identifier': identifier}),
    );

    if (response.statusCode != 200) {
      throw Exception(
        _extractErrorMessage(
          response.body,
          appL10n.errResendCode,
        ),
      );
    }
  }

  Future<void> forgotPassword(String identifier) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/forgot-password');
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({'identifier': identifier}),
    );

    if (response.statusCode != 200) {
      throw Exception(
        _extractErrorMessage(
          response.body,
          appL10n.errResetStart,
        ),
      );
    }
  }

  Future<void> verifyResetCode({
    required String identifier,
    required String code,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/verify-reset-code');
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({'identifier': identifier, 'otpCode': code}),
    );

    if (response.statusCode != 200) {
      throw Exception(
        _extractErrorMessage(
          response.body,
          appL10n.errResetCodeExpired,
        ),
      );
    }
  }

  Future<Map<String, dynamic>> resetPassword({
    required String identifier,
    required String password,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/auth/reset-password');
    final response = await http.post(
      url,
      headers: ApiConfig.defaultHeaders,
      body: jsonEncode({'identifier': identifier, 'newPassword': password}),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      if (data['token'] != null) {
        await _saveToken(data['token']);
      }
      return data;
    } else {
      throw Exception(
        _extractErrorMessage(
          response.body,
          appL10n.errResetPassword,
        ),
      );
    }
  }

  Future<void> logout() async {
    final token = await getToken();
    if (token != null) {
      final url = Uri.parse('${ApiConfig.baseUrl}/auth/logout');
      try {
        await http.post(url, headers: ApiConfig.authHeaders(token)).timeout(const Duration(seconds: 5));
      } catch (_) {
        // Server unreachable: the local session is still cleared below.
      }
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
    }

    // Always reset local state, even when the server call failed - otherwise
    // the in-memory token keeps the app "signed in" with no profile loaded.
    _clearAllServiceData();
    _token = null;

    // Deep cleanup: Delete all local data to avoid leaks - except the answers
    // of a user who paid in onboarding and isn't attached to an account yet
    // (e.g. a failed sign-in): they must find their plan again.
    final prefs = await SharedPreferences.getInstance();
    if (await PendingSignup.isMarked()) {
      for (final key in prefs.getKeys().toList()) {
        if (!key.startsWith('onboarding_')) await prefs.remove(key);
      }
    } else {
      await prefs.clear();
    }
  }

  /// A usable session = a token AND the signed-in user's profile loaded from
  /// the backend. Loads the profile when only the token is known; if that
  /// fails the half-open session is closed, so no screen can render without
  /// (or with someone else's) user data.
  Future<bool> ensureSession() async {
    final token = await getToken();
    if (token == null || token.isEmpty) return false;
    if (UserService.instance.currentUserNotifier.value != null) return true;
    try {
      await UserService.instance.getCurrentUser();
      return true;
    } catch (_) {
      await logout();
      return false;
    }
  }

  Future<void> deleteAccount() async {
    final token = await getToken();
    if (token == null) return;

    final url = Uri.parse('${ApiConfig.baseUrl}/user/me');
    try {
      final response = await http.delete(
        url,
        headers: ApiConfig.authHeaders(token),
      ).timeout(const Duration(seconds: 45));

      if (response.statusCode == 200 || response.statusCode == 204) {
        // Successful deletion on backend, now clear local session
        await _googleSignIn.signOut();
        _clearAllServiceData();
        _token = null;
        final prefs = await SharedPreferences.getInstance();
        await prefs.clear();
      } else {
        throw Exception(_extractErrorMessage(response.body, appL10n.errDeleteAccount));
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<List<DeviceSession>> getSessions() async {
    final token = await getToken();
    if (token == null) return [];

    final url = Uri.parse('${ApiConfig.baseUrl}/sessions');
    final response = await http.get(url, headers: ApiConfig.authHeaders(token));

    if (response.statusCode == 200) {
      final List data = jsonDecode(response.body);
      return data.map((e) => DeviceSession.fromJson(e)).toList();
    } else {
      throw Exception('Unable to load active sessions.');
    }
  }

  Future<void> revokeSession(String sessionId) async {
    final token = await getToken();
    if (token == null) return;

    final url = Uri.parse('${ApiConfig.baseUrl}/sessions/$sessionId');
    final response = await http.delete(
      url,
      headers: ApiConfig.authHeaders(token),
    );

    if (response.statusCode != 200) {
      throw Exception('Failed to revoke session.');
    }
  }

  String _extractErrorMessage(String responseBody, String defaultMessage) {
    try {
      final decoded = jsonDecode(responseBody);
      final backendError = decoded['message'] ?? decoded['error'];
      if (backendError != null) {
        return backendError;
      }
    } catch (_) {
    }
    return defaultMessage;
  }
}
