import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:babysense_ai/data/local/local_store.dart';
import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/domain/entities/app_models.dart';

AnalysisRecord _record(String id, DateTime createdAt) => AnalysisRecord(
      id: id,
      analysis: CryAnalysis(
        need: CryNeed.hunger,
        confidence: Confidence.medium,
        probability: 0.7,
        advice: const ['Test'],
        createdAt: createdAt,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('LocalAppStore encryption at rest', () {
    test('analysis history is not readable from SharedPreferences', () async {
      final store = await LocalAppStore.open();
      await store.saveAnalysisHistory([_record('analysis-1', DateTime.now())]);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isNot(contains('analysis_history')));
      expect(
        prefs.getKeys().any((key) => key.contains('analysis')),
        isFalse,
        reason: 'nothing derived from a recording may stay in plain prefs',
      );

      final reopened = await LocalAppStore.open();
      expect(reopened.analysisHistory.single.id, 'analysis-1');
    });

    test('legacy plaintext history is migrated and then removed', () async {
      final legacy = _record('legacy-1', DateTime.now());
      SharedPreferences.setMockInitialValues({
        'analysis_history': <String>[jsonOf(legacy)],
      });

      final store = await LocalAppStore.open();

      expect(store.analysisHistory.single.id, 'legacy-1');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('analysis_history'), isNull);
    });
  });

  group('LocalAppStore retention', () {
    test('open drops analyses older than the retention window', () async {
      final now = DateTime.now();
      final seed = await LocalAppStore.open();
      await seed.saveAnalysisHistory([
        _record('fresh', now.subtract(const Duration(days: 2))),
        _record('stale', now.subtract(const Duration(days: 45))),
      ]);

      final reopened = await LocalAppStore.open();

      expect(reopened.analysisHistory.map((r) => r.id), ['fresh']);
    });

    test('shortening the window prunes immediately', () async {
      final now = DateTime.now();
      final store = await LocalAppStore.open();
      await store.saveAnalysisHistory([
        _record('recent', now.subtract(const Duration(days: 3))),
        _record('older', now.subtract(const Duration(days: 20))),
      ]);
      expect(store.analysisHistory, hasLength(2));

      await store.saveSettings(const UserSettings(historyRetentionDays: 7));

      expect(store.analysisHistory.map((r) => r.id), ['recent']);
    });

    test('expiring an analysis also drops its feedback and queued sync',
        () async {
      final now = DateTime.now();
      final stale = _record('stale', now.subtract(const Duration(days: 40)));
      final store = await LocalAppStore.open();
      await store.saveAnalysisHistory([stale]);
      await store.saveAnalysisFeedback({'stale': true});
      await store.saveSyncQueue([
        SyncRecord(
          id: 'stale',
          analysis: stale.analysis,
          timestamp: stale.analysis.createdAt,
        ),
      ]);

      final removed = await store.enforceRetention();

      expect(removed, 1);
      expect(store.analysisHistory, isEmpty);
      expect(store.analysisFeedback, isEmpty);
      expect(store.syncQueue, isEmpty);
    });
  });

  group('LocalAppStore erasure', () {
    test('eraseAllData clears both stores and the in-memory caches', () async {
      final store = await LocalAppStore.open();
      await store.setOnboardingComplete(true);
      await store.saveSettings(const UserSettings(researchConsent: true));
      await store.saveAnalysisHistory([_record('analysis-1', DateTime.now())]);
      await store.saveAnalysisFeedback({'analysis-1': true});
      await store.saveUser(
        const AppUser(id: 'parent-1', name: 'Harun', email: 'a@b.c'),
      );

      await store.eraseAllData();

      expect(store.analysisHistory, isEmpty);
      expect(store.analysisFeedback, isEmpty);
      expect(store.syncQueue, isEmpty);
      expect(store.onboardingComplete, isFalse);
      expect(store.settings.researchConsent, isFalse);
      expect(await store.getUser(), isNull);

      final reopened = await LocalAppStore.open();
      expect(reopened.analysisHistory, isEmpty);
      expect(reopened.onboardingComplete, isFalse);
      expect(await reopened.getUser(), isNull);
    });
  });
}

String jsonOf(AnalysisRecord record) =>
    '{"id":"${record.id}","analysis":${_analysisJson(record.analysis)}}';

String _analysisJson(CryAnalysis analysis) =>
    '{"need":"${analysis.need.name}","confidence":"${analysis.confidence.name}",'
    '"probability":${analysis.probability},"advice":["Test"],'
    '"createdAt":"${analysis.createdAt.toIso8601String()}","isDemo":false}';
