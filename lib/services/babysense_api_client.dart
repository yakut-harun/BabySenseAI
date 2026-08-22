import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../domain/cry_analysis.dart';
import 'backend_auth_service.dart';
import 'on_device_result_payload.dart';

export 'on_device_result_payload.dart'
    show PermanentSyncFailure, TransientSyncFailure, onDeviceResultPayload;

/// What [SyncService] needs from the backend, and nothing more.
///
/// The queue is the part worth testing in isolation — which failures it drops
/// and which it keeps — and that should not require an HTTP client, a token
/// and a running API to set up.
abstract interface class OnDeviceResultSubmitter {
  Future<void> submitOnDeviceResult({
    required String observationId,
    required CryAnalysis analysis,
  });
}

/// Minimal API client for authenticated backend calls.
final class BabysenseApiClient implements OnDeviceResultSubmitter {
  BabysenseApiClient({
    required BackendAuthService authService,
    http.Client? httpClient,
  })  : _authService = authService,
        _httpClient = httpClient ?? http.Client();

  final BackendAuthService _authService;
  final http.Client _httpClient;

  Future<Map<String, dynamic>> fetchOAuthConfiguration() async {
    final response = await _httpClient.get(Uri.parse(AppConfig.oauthConfigPath));
    if (response.statusCode != 200) {
      throw StateError('OAuth yapılandırması alınamadı.');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  @override
  Future<void> submitOnDeviceResult({
    required String observationId,
    required CryAnalysis analysis,
  }) async {
    if (!AppConfig.useBackendAuth) return;
    final token = await _authService.accessToken();
    if (token == null) return;

    final response = await _httpClient.post(
      Uri.parse('${AppConfig.apiBaseUrl}/v1/analysis/observations/$observationId/results'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(onDeviceResultPayload(analysis)),
    );
    if (response.statusCode == 202) return;

    // 4xx means this exact body will never be accepted, however many times it
    // is resent. Separating the two lets the queue drop a poisoned record
    // instead of retrying it in front of every later result forever.
    if (response.statusCode >= 400 && response.statusCode < 500) {
      throw PermanentSyncFailure(
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    throw TransientSyncFailure(statusCode: response.statusCode);
  }
}
