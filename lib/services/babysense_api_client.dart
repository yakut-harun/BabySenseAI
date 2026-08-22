import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/config/app_config.dart';
import '../domain/cry_analysis.dart';
import 'backend_auth_service.dart';

/// Minimal API client for authenticated backend calls.
final class BabysenseApiClient {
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
      body: jsonEncode({
        // A null version means no classifier produced this result, so naming a
        // model here would attribute an abstention to a model that never ran.
        'model_version': analysis.modelVersion ?? 'none',
        'feature_schema_version': 'logmel-v1',
        'label': analysis.need.name,
        'confidence': analysis.probability,
        'abstention_reason': switch (analysis.need) {
          CryNeed.uncertain => 'low_confidence',
          // Not an abstention by the need classifier: the clip was rejected
          // upstream as not being an infant cry, and reporting it as low
          // confidence would poison the calibration telemetry.
          CryNeed.notCry => 'not_a_cry',
          _ => null,
        },
        'evidence_codes': const ['on_device_inference'],
      }),
    );
    if (response.statusCode != 202) {
      throw StateError('Analiz sonucu backend\'e iletilemedi.');
    }
  }
}
