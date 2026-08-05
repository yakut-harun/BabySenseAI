import 'dart:convert';

import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../domain/entities/app_models.dart';

/// Keycloak Authorization Code + PKCE flow for the mobile client.
final class BackendAuthService {
  BackendAuthService({
    FlutterAppAuth? appAuth,
    FlutterSecureStorage? secureStorage,
    http.Client? httpClient,
  })  : _appAuth = appAuth ?? const FlutterAppAuth(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _httpClient = httpClient ?? http.Client();

  static const _accessTokenKey = 'babysense_access_token';
  static const _refreshTokenKey = 'babysense_refresh_token';
  static const _idTokenKey = 'babysense_id_token';

  final FlutterAppAuth _appAuth;
  final FlutterSecureStorage _secureStorage;
  final http.Client _httpClient;

  Future<bool> isBackendReachable() async {
    try {
      final response = await _httpClient
          .get(Uri.parse(AppConfig.healthPath))
          .timeout(const Duration(seconds: 4));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<AppUser> signInWithKeycloak() async {
    final result = await _appAuth.authorizeAndExchangeCode(
      AuthorizationTokenRequest(
        AppConfig.keycloakClientId,
        AppConfig.oauthRedirectUri,
        serviceConfiguration: AuthorizationServiceConfiguration(
          authorizationEndpoint: AppConfig.authorizationEndpoint,
          tokenEndpoint: AppConfig.tokenEndpoint,
        ),
        scopes: const ['openid', 'profile', 'email'],
        promptValues: const ['login'],
      ),
    );

    if (result == null || result.accessToken == null) {
      throw StateError('Keycloak oturumu başlatılamadı.');
    }

    await _persistTokens(result);
    return _fetchCurrentUser(result.accessToken!);
  }

  Future<AppUser?> currentUser() async {
    final accessToken = await _secureStorage.read(key: _accessTokenKey);
    if (accessToken == null) return null;
    try {
      return await _fetchCurrentUser(accessToken);
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    await _secureStorage.delete(key: _accessTokenKey);
    await _secureStorage.delete(key: _refreshTokenKey);
    await _secureStorage.delete(key: _idTokenKey);
  }

  Future<String?> accessToken() => _secureStorage.read(key: _accessTokenKey);

  Future<void> _persistTokens(AuthorizationTokenResponse result) async {
    if (result.accessToken != null) {
      await _secureStorage.write(key: _accessTokenKey, value: result.accessToken);
    }
    if (result.refreshToken != null) {
      await _secureStorage.write(key: _refreshTokenKey, value: result.refreshToken);
    }
    if (result.idToken != null) {
      await _secureStorage.write(key: _idTokenKey, value: result.idToken);
    }
  }

  Future<AppUser> _fetchCurrentUser(String accessToken) async {
    final response = await _httpClient.get(
      Uri.parse(AppConfig.authMePath),
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    if (response.statusCode != 200) {
      throw StateError('Profil bilgisi alınamadı (${response.statusCode}).');
    }

    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final subject = payload['subject'] as String? ?? 'unknown';
    final email = _readClaim(accessToken, 'email') ?? '$subject@babysense.local';
    final name = _readClaim(accessToken, 'name') ??
        _readClaim(accessToken, 'preferred_username') ??
        'Ebeveyn';

    return AppUser(id: subject, name: name, email: email);
  }

  String? _readClaim(String accessToken, String claim) {
    final parts = accessToken.split('.');
    if (parts.length < 2) return null;
    final normalized = base64Url.normalize(parts[1]);
    final decoded = utf8.decode(base64Url.decode(normalized));
    final payload = jsonDecode(decoded) as Map<String, dynamic>;
    return payload[claim] as String?;
  }
}
