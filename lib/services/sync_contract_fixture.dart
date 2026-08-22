import 'dart:convert';

import '../domain/cry_analysis.dart';
import 'on_device_result_payload.dart';

/// Every payload shape the device can send to
/// `POST /v1/analysis/observations/{id}/results`.
///
/// The device and the API contract are written in different languages and
/// drifted apart once already: `CryNeed.notCry.name` is `notCry`, the contract
/// spells it `not_cry`, and the resulting 422 wedged the sync queue behind a
/// record it would retry forever. This list is the shared reference. Dart
/// checks the committed fixture still matches it, and
/// `backend/tests/test_sync_contract_fixture.py` validates the same file
/// against the pydantic model, so a change on either side fails a test rather
/// than reaching a phone.
List<Map<String, dynamic>> onDeviceResultContractSamples() {
  final createdAt = DateTime.utc(2026, 8, 20, 12);
  CryAnalysis sample({
    required CryNeed need,
    required Confidence confidence,
    required double probability,
    String? modelVersion = 'mobilenetv3_small_cry_v9',
    String? featureSchemaVersion = 'logmel-v2-active-window',
  }) =>
      CryAnalysis(
        need: need,
        confidence: confidence,
        probability: probability,
        advice: const ['Test'],
        createdAt: createdAt,
        modelVersion: modelVersion,
        featureSchemaVersion: featureSchemaVersion,
      );

  return [
    onDeviceResultPayload(
      sample(
        need: CryNeed.hunger,
        confidence: Confidence.high,
        probability: 0.82,
      ),
    ),
    onDeviceResultPayload(
      sample(
        need: CryNeed.discomfort,
        confidence: Confidence.medium,
        probability: 0.61,
      ),
    ),
    onDeviceResultPayload(
      sample(
        need: CryNeed.fussiness,
        confidence: Confidence.low,
        probability: 0.44,
      ),
    ),
    onDeviceResultPayload(
      sample(
        need: CryNeed.uncertain,
        confidence: Confidence.low,
        probability: 0.31,
      ),
    ),
    onDeviceResultPayload(
      sample(
        need: CryNeed.notCry,
        confidence: Confidence.low,
        probability: 0.04,
      ),
    ),
    // What the app sends today: a cry was detected and no need was claimed.
    onDeviceResultPayload(
      sample(
        need: CryNeed.cryDetected,
        confidence: Confidence.high,
        probability: 0.93,
        modelVersion: 'cry_gate_v1',
      ),
    ),
    // No classifier loaded: the app still records an abstention, and it must
    // not name a model that never ran.
    onDeviceResultPayload(
      sample(
        need: CryNeed.uncertain,
        confidence: Confidence.low,
        probability: 0,
        modelVersion: null,
        featureSchemaVersion: null,
      ),
    ),
  ];
}

/// The fixture file's exact contents, newline-terminated.
String onDeviceResultContractFixture() =>
    '${const JsonEncoder.withIndent('  ').convert(onDeviceResultContractSamples())}\n';
