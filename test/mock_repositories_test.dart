import 'package:flutter_test/flutter_test.dart';

import 'package:babysense_ai/data/repositories/mock_repositories.dart';
import 'package:babysense_ai/services/audio_analysis_service.dart';

void main() {
  group('Mock repositories', () {
    test('analysis result is available from history', () async {
      final store = MockAppStore();
      final repository =
          MockAnalysisRepository(store, DemoAudioAnalysisService());

      final record = await repository.analyseRecording();

      expect((await repository.getHistory()).single.id, record.id);
      expect((await repository.getById(record.id))?.analysis.isDemo, isTrue);
    });

    test('premium activation changes the subscription', () async {
      final repository = MockPremiumRepository(MockAppStore());

      final subscription = await repository.activateMockPremium();

      expect(subscription.isPremium, isTrue);
    });

    test('profile changes are stored by the repository', () async {
      final store = MockAppStore();
      final repository = MockBabyProfileRepository(store);
      final changed = store.baby.copyWith(name: 'Ada');

      await repository.saveProfile(changed);

      expect((await repository.getProfile()).name, 'Ada');
    });
  });
}
