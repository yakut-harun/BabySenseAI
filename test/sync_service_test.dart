import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:babysense_ai/data/local/local_store.dart';
import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/services/babysense_api_client.dart';
import 'package:babysense_ai/services/sync_service.dart';

CryAnalysis _analysis({
  CryNeed need = CryNeed.hunger,
  double probability = 0.8,
}) =>
    CryAnalysis(
      need: need,
      confidence: Confidence.medium,
      probability: probability,
      advice: const ['Test'],
      createdAt: DateTime(2026, 8, 20),
      modelVersion: 'mobilenetv3_small_cry_v9',
      featureSchemaVersion: 'logmel-v2-active-window',
    );

/// Fails on the observation ids it was given, in the way it was given.
final class _StubApiClient implements OnDeviceResultSubmitter {
  _StubApiClient({this.permanentFor = const {}, this.transientFor = const {}});

  final Set<String> permanentFor;
  final Set<String> transientFor;
  final List<String> submitted = [];

  @override
  Future<void> submitOnDeviceResult({
    required String observationId,
    required CryAnalysis analysis,
  }) async {
    submitted.add(observationId);
    if (permanentFor.contains(observationId)) {
      throw const PermanentSyncFailure(statusCode: 422, body: 'invalid label');
    }
    if (transientFor.contains(observationId)) {
      throw const TransientSyncFailure(statusCode: 503);
    }
  }
}

Future<LocalAppStore> _storeWith(List<String> ids) async {
  final store = await LocalAppStore.open();
  await store.saveSyncQueue([
    for (final id in ids)
      SyncRecord(
        id: id,
        analysis: _analysis(),
        timestamp: DateTime(2026, 8, 20),
      ),
  ]);
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('SyncService', () {
    test('drains the queue when every submission succeeds', () async {
      final store = await _storeWith(['a', 'b', 'c']);
      final api = _StubApiClient();

      await SyncService(store: store, apiClient: api).syncPending();

      expect(api.submitted, ['a', 'b', 'c']);
      expect(store.syncQueue, isEmpty);
    });

    test('a permanently rejected record is dropped, not retried forever',
        () async {
      // Before this, one body the backend refuses sat at the head of the queue
      // and blocked every later result for good.
      final store = await _storeWith(['poison', 'good']);
      final api = _StubApiClient(permanentFor: {'poison'});

      await SyncService(store: store, apiClient: api).syncPending();

      expect(api.submitted, ['poison', 'good']);
      expect(store.syncQueue, isEmpty);
    });

    test('a transient failure keeps the record and stops the run', () async {
      final store = await _storeWith(['first', 'offline', 'later']);
      final api = _StubApiClient(transientFor: {'offline'});

      await SyncService(store: store, apiClient: api).syncPending();

      expect(api.submitted, ['first', 'offline']);
      expect(store.syncQueue.map((record) => record.id), ['offline', 'later']);
    });

    test('a retry after the network returns drains what was left', () async {
      final store = await _storeWith(['first', 'offline', 'later']);
      await SyncService(
        store: store,
        apiClient: _StubApiClient(transientFor: {'offline'}),
      ).syncPending();

      final recovered = _StubApiClient();
      await SyncService(store: store, apiClient: recovered).syncPending();

      expect(recovered.submitted, ['offline', 'later']);
      expect(store.syncQueue, isEmpty);
    });
  });

  group('onDeviceResultPayload', () {
    test('a predicted need carries no abstention reason', () {
      final payload = onDeviceResultPayload(_analysis());

      expect(payload['label'], 'hunger');
      expect(payload.containsKey('abstention_reason'), isFalse);
      expect(payload['feature_schema_version'], 'logmel-v2-active-window');
      expect(payload['model_version'], 'mobilenetv3_small_cry_v9');
    });

    test('a rejected clip is labelled not_cry, not notCry', () {
      // CryNeed.notCry.name is camelCase; the backend contract and
      // ai_platform.prediction_label both spell it not_cry, and sending the
      // Dart spelling was a 422 that jammed the queue.
      final payload =
          onDeviceResultPayload(_analysis(need: CryNeed.notCry, probability: 0.03));

      expect(payload['label'], 'not_cry');
      expect(payload['abstention_reason'], 'not_a_cry');
    });

    test('an abstention is reported as low confidence', () {
      final payload = onDeviceResultPayload(
        _analysis(need: CryNeed.uncertain, probability: 0.2),
      );

      expect(payload['label'], 'uncertain');
      expect(payload['abstention_reason'], 'low_confidence');
    });

    test('a result with no classifier does not name a model', () {
      final payload = onDeviceResultPayload(
        CryAnalysis(
          need: CryNeed.uncertain,
          confidence: Confidence.low,
          probability: 0,
          advice: const ['Test'],
          createdAt: DateTime(2026, 8, 20),
        ),
      );

      expect(payload['model_version'], 'none');
      expect(payload['feature_schema_version'], 'unknown');
    });
  });
}
