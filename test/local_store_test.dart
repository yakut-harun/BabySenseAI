import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:babysense_ai/data/local/local_store.dart';
import 'package:babysense_ai/domain/cry_analysis.dart';
import 'package:babysense_ai/domain/entities/app_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalAppStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      // History now lives in secure storage, so the store cannot round-trip
      // without a mocked platform channel for it.
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('persists onboarding and analysis history', () async {
      final store = await LocalAppStore.open();
      expect(store.onboardingComplete, isFalse);

      await store.setOnboardingComplete(true);
      final record = AnalysisRecord(
        id: 'analysis-1',
        analysis: CryAnalysis(
          need: CryNeed.uncertain,
          confidence: Confidence.low,
          probability: 0.2,
          advice: const ['Test'],
          createdAt: DateTime(2026, 8, 5),
        ),
      );
      await store.saveAnalysisHistory([record]);

      final reopened = await LocalAppStore.open();
      expect(reopened.onboardingComplete, isTrue);
      expect(reopened.analysisHistory.single.id, 'analysis-1');
    });
  });
}
