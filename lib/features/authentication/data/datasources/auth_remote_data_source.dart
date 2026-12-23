import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:injectable/injectable.dart';

import '../../../../core/error/exceptions.dart';
import '../../../../core/network/api_constants.dart';
import '../../../../core/network/dio_client.dart';
import '../../../../core/services/logging_service.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../models/user_model.dart';

/// Remote data source for authentication
@lazySingleton
class AuthRemoteDataSource {
  final DioClient dioClient;
  final SecureStorageService secureStorage;
  final CookieManager cookieManager;

  /// Cookies Open Library sets on login. `s3` carries encrypted Internet
  /// Archive credentials required to authorize borrowing — without it,
  /// general browsing works (session alone is enough) but the borrow flow
  /// silently bounces back to the login page.
  static const _cookieNames = ['session', 's3', 'pd', 'sfw'];

  /// Cookies that must be present for the borrow flow to work. `pd`/`sfw`
  /// are legitimately blank for most accounts (they encode optional
  /// preferences), so only `session` and `s3` are checked.
  static const _requiredCookieNames = ['session', 's3'];

  String? _cookieHeader;
  Set<String> _loadedCookieNames = {};
  bool _loggedIn = false;
  bool _refreshingCookies = false;

  AuthRemoteDataSource(
    this.dioClient,
    this.secureStorage,
  ) : cookieManager = CookieManager.instance();

  /// Login with username and password
  ///
  /// Returns [UserModel] on success
  /// Throws [AuthException] on failure
  Future<UserModel> login({
    required String username,
    required String password,
  }) async {
    try {
      // Clear existing cookies
      await cookieManager.deleteAllCookies();

      // Step 1: POST login credentials
      final response = await dioClient.post(
        '${ApiConstants.openLibraryBaseUrl}${ApiConstants.loginPath}',
        data: {
          'username': username,
          'password': password,
          'redirect': '/',
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      if (response.statusCode == 303) {
        // Extract cookies from response
        final cookies = response.headers['set-cookie'];
        if (cookies != null && cookies.isNotEmpty) {
          await _setCookieHeader(cookies);
        }
        
        // Store credentials for auto-login
        await secureStorage.write('username', username);
        await secureStorage.write('password', password);

        // Get user info
        final user = await _getUserInfo();
        _loggedIn = true;
        return user;
      } else {
        if (response.statusCode == 200) {
          throw const AuthException('Login failed. Please check your credentials.', 200);
        } else {
          throw AuthException(
            'Login failed: ${response.statusMessage}',
            response.statusCode,
          );
        }
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        throw const AuthException('Invalid username or password', 401);
      }
      throw NetworkException(e.message ?? 'Network error during login');
    } catch (e) {
      // Rethrow any AppException (includes NetworkException, AuthException, etc.)
      if (e is AppException) rethrow;
      throw AuthException('Login failed: $e');
    }
  }

  /// Logout current user
  Future<void> logout() async {
    try {
      // Clear cookies
      await cookieManager.deleteAllCookies();
      _cookieHeader = null;
      _loadedCookieNames = {};
      _loggedIn = false;

      // Clear stored credentials and session
      await secureStorage.delete('username');
      await secureStorage.delete('password');
      await secureStorage.delete('userId');
      await secureStorage.delete('displayName');
      // Clear session cookies to prevent auto-login on hot reload
      for (final name in _cookieNames) {
        await secureStorage.delete('${name}_cookie');
      }
      // NOTE: We intentionally do NOT clear 'last_oauth_callback' here
      // It should persist to prevent reprocessing old callbacks even after logout
      // It's only cleared when starting a NEW OAuth flow
    } catch (e) {
      throw CacheException('Logout failed: $e');
    }
  }

  /// Check if user is logged in
  ///
  /// [forceCheck] - Force check with server instead of using cached status
  Future<bool> isLoggedIn({bool forceCheck = false}) async {
    if (_loggedIn && !forceCheck) {
      return true;
    }

    try {
      // Try to get stored cookies
      await _loadStoredCookies();

      if (_cookieHeader != null) {
        final isValid = await _verifyLogin();
        _loggedIn = isValid;
        return isValid;
      }

      return false;
    } catch (e) {
      _loggedIn = false;
      return false;
    }
  }

  /// Get current user info
  Future<UserModel> getCurrentUser() async {
    if (!_loggedIn) {
      throw const AuthException('Not logged in');
    }

    try {
      return await _getUserInfo();
    } catch (e) {
      throw AuthException('Failed to get user info: $e');
    }
  }

  /// Get stored credentials
  Future<Map<String, String>?> getStoredCredentials() async {
    try {
      final username = await secureStorage.read('username');
      final password = await secureStorage.read('password');

      if (username != null && password != null) {
        return {'username': username, 'password': password};
      }
      return null;
    } catch (e) {
      throw CacheException('Failed to get stored credentials: $e');
    }
  }

  /// Verify login by checking account page
  Future<bool> _verifyLogin() async {
    try {
      if (_cookieHeader == null) return false;

      // Make a GET request to /account (not /account/login which doesn't accept GET)
      final response = await dioClient.get(
        '${ApiConstants.openLibraryBaseUrl}/account',
        options: Options(
          headers: {'Cookie': _cookieHeader},
          validateStatus: (status) => status! < 500, // Accept any non-server-error status
        ),
      );

      // If we get a successful response and it's not redirecting to login, we're logged in
      // The account page will contain user info if logged in, or redirect to login if not
      final responseStr = response.data.toString();
      return response.statusCode == 200 &&
             !responseStr.contains('account/login') &&
             responseStr.isNotEmpty;
    } catch (e) {
      LoggingService.debug('Session verification failed: $e');
      return false;
    }
  }

  /// Get user information from cookie
  Future<UserModel> _getUserInfo() async {
    if (_cookieHeader == null) {
      throw const AuthException('No session cookie available');
    }

    // Extract user ID from cookie. Open Library may send the session value
    // quoted, with commas escaped as octal \054 (session="/people/<id>\054..."),
    // instead of unquoted and percent-encoded (session=/people/<id>%2C...).
    final RegExp userIdReg = RegExp(r'session="?/people/([^%",;\\]+)');
    String userId = '';

    if (userIdReg.hasMatch(_cookieHeader!)) {
      userId = userIdReg.firstMatch(_cookieHeader!)!.group(1) ?? '';
    }

    // Get username from secure storage
    final username = await secureStorage.read('username') ?? '';

    // Try to get display name (default to username if not available)
    String displayName = username;
    try {
      final response = await dioClient.get(
        '${ApiConstants.openLibraryBaseUrl}${ApiConstants.accountEndpoint}',
        options: Options(
          headers: {'Cookie': _cookieHeader},
        ),
      );

      // Try to extract displayname from response
      final RegExp displayNameReg = RegExp(r'displayname["\s:]+([^"]+)"');
      if (displayNameReg.hasMatch(response.data.toString())) {
        displayName = displayNameReg.firstMatch(response.data.toString())!.group(1) ?? username;
      }
    } catch (e) {
      // If we can't get display name, use username
    }

    return UserModel(
      userId: userId,
      username: username,
      displayName: displayName,
    );
  }

  /// Load cookies from cookie manager
  Future<void> _loadStoredCookies() async {
    try {
      final url = WebUri(ApiConstants.openLibraryBaseUrl);
      final uri = Uri.parse(ApiConstants.openLibraryBaseUrl);
      final domain = uri.host;
      final isSecure = uri.scheme == 'https';

      final cookies = await cookieManager.getCookies(url: url);
      final values = <String, String>{
        for (final c in cookies)
          if (_cookieNames.contains(c.name) && c.value.toString().isNotEmpty)
            c.name: c.value.toString(),
      };

      // Fill in anything missing from the WebView jar (e.g. after a fresh
      // install or hot reload) from secure storage, and re-sync it into the
      // jar so the WebView has the full cookie set OpenLibrary needs.
      for (final name in _cookieNames) {
        if (values.containsKey(name)) continue;
        final stored = await secureStorage.read('${name}_cookie');
        if (stored == null || stored.isEmpty) continue;

        values[name] = stored;
        try {
          await cookieManager.setCookie(
            url: url,
            name: name,
            value: stored,
            domain: domain,
            path: '/',
            isSecure: isSecure,
          );
        } catch (e) {}
      }

      if (values.containsKey('session')) {
        _cookieHeader = values.entries.map((e) => '${e.key}=${e.value}').join('; ');
        _loadedCookieNames = values.keys.toSet();
      } else {
        _cookieHeader = null;
        _loadedCookieNames = {};
      }
    } catch (e) {
      _cookieHeader = null;
      _loadedCookieNames = {};
    }
  }

  /// Capture every cookie Open Library sets on login — not just `session`.
  /// `s3` in particular carries the encrypted Internet Archive credentials
  /// needed to authorize borrowing; without it the session still passes
  /// general auth checks but the borrow flow bounces back to the login page.
  Future<void> _setCookieHeader(List<String> setCookieHeaders) async {
    final values = <String, String>{};
    for (final header in setCookieHeaders) {
      final firstPart = header.split(';').first.trim();
      final eqIndex = firstPart.indexOf('=');
      if (eqIndex <= 0) continue;

      final name = firstPart.substring(0, eqIndex);
      final value = firstPart.substring(eqIndex + 1);
      if (_cookieNames.contains(name) && value.isNotEmpty) {
        values[name] = value;
      }
    }

    if (!values.containsKey('session')) return;

    _cookieHeader = values.entries.map((e) => '${e.key}=${e.value}').join('; ');
    _loadedCookieNames = values.keys.toSet();

    final url = WebUri(ApiConstants.openLibraryBaseUrl);
    final uri = Uri.parse(ApiConstants.openLibraryBaseUrl);
    final domain = uri.host;
    final isSecure = uri.scheme == 'https';

    for (final entry in values.entries) {
      // Save to secure storage as backup (survives hot reload)
      try {
        await secureStorage.write('${entry.key}_cookie', entry.value);
      } catch (e) {}

      // Save cookie to cookie manager so the WebView can use it
      try {
        await cookieManager.setCookie(
          url: url,
          name: entry.key,
          value: entry.value,
          domain: domain,
          path: '/',
          isSecure: isSecure,
        );
      } catch (e) {}
    }
  }

  /// Get cookie header (for use by other services)
  String? get cookieHeader {
    // If cookie not in memory, try to load from cookie manager
    if (_cookieHeader == null) {
      // This is synchronous, so we can't await here
      // The caller should ensure cookies are loaded first
      // by calling isLoggedIn() before using cookieHeader
    }
    return _cookieHeader;
  }

  /// Ensure cookies are loaded (call this before using cookieHeader)
  ///
  /// If the loaded session is missing a cookie the borrow flow needs (e.g. an
  /// older session captured before this app started saving `s3`), silently
  /// re-authenticates in the background to pick up the full set — so the
  /// user doesn't have to notice and manually log out and back in.
  Future<void> ensureCookiesLoaded() async {
    if (_cookieHeader == null) {
      await _loadStoredCookies();
    }

    if (_cookieHeader != null &&
        !_requiredCookieNames.every(_loadedCookieNames.contains)) {
      await _refreshMissingCookies();
    }
  }

  /// Re-runs login with the stored credentials to refresh the full cookie
  /// set. No-op if credentials aren't available (e.g. an OAuth-only login,
  /// which doesn't persist a reusable password) — that case still falls back
  /// to the reader's existing login-redirect recovery, which will prompt the
  /// user rather than silently failing.
  Future<void> _refreshMissingCookies() async {
    if (_refreshingCookies) return;
    _refreshingCookies = true;

    try {
      final credentials = await getStoredCredentials();
      final username = credentials?['username'];
      final password = credentials?['password'];
      if (username == null || password == null) return;

      LoggingService.debug(
        'Session is missing required cookies (have: $_loadedCookieNames) '
        '— refreshing via background login',
      );
      await login(username: username, password: password);
    } catch (e) {
      LoggingService.debug('Background cookie refresh failed: $e');
    } finally {
      _refreshingCookies = false;
    }
  }
}
