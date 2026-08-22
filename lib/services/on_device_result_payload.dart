// Pure-Dart half of the on-device result contract.
//
// Deliberately free of any Flutter import so tool/dump_sync_contract_fixture.dart
// can run under plain `dart run`. Pulling this from babysense_api_client.dart
// would drag in flutter_appauth and, through it, dart:ui.

import '../domain/cry_analysis.dart';

/// Request body for POST /v1/analysis/observations/{id}/results.
///
/// Split out of the request so a test can assert the exact shape the backend
/// contract accepts without needing an HTTP client or a token.
Map<String, dynamic> onDeviceResultPayload(CryAnalysis analysis) {
  final abstentionReason = switch (analysis.need) {
    CryNeed.uncertain => 'low_confidence',
    // Not an abstention by the need classifier: the clip was rejected
    // upstream as not being an infant cry, and reporting it as low
    // confidence would poison the calibration telemetry.
    CryNeed.notCry => 'not_a_cry',
    // A cry was detected and no need was claimed, because the need classifier
    // is disabled by default. Recording that as a prediction would attribute a
    // care need to a model that never ran (docs/MODEL_CARD.md).
    CryNeed.cryDetected => 'need_classification_disabled',
    _ => null,
  };

  return {
    // A null version means no classifier produced this result, so naming a
    // model here would attribute an abstention to a model that never ran.
    'model_version': analysis.modelVersion ?? 'none',
    'feature_schema_version': analysis.featureSchemaVersion ?? 'unknown',
    // Not need.name: the enum is camelCase in Dart while the contract and
    // ai_platform.prediction_label both spell the rejection 'not_cry'.
    'label': analysis.wireLabel,
    'confidence': analysis.probability,
    if (abstentionReason != null) 'abstention_reason': abstentionReason,
    'evidence_codes': const ['on_device_inference'],
  };
}

/// The backend refused this body and always will.
final class PermanentSyncFailure implements Exception {
  const PermanentSyncFailure({required this.statusCode, required this.body});

  final int statusCode;
  final String body;

  @override
  String toString() => 'PermanentSyncFailure($statusCode): $body';
}

/// The backend could not be reached or failed on its side; worth retrying.
final class TransientSyncFailure implements Exception {
  const TransientSyncFailure({required this.statusCode});

  final int statusCode;

  @override
  String toString() => 'TransientSyncFailure($statusCode)';
}
