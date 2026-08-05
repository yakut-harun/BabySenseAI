import 'package:flutter_test/flutter_test.dart';

import 'package:babysense_ai/data/repositories/mock_repositories.dart';
import 'package:babysense_ai/domain/usecases/app_usecases.dart';

void main() {
  test('launch starts with onboarding for a new parent', () async {
    final store = MockAppStore();
    final launch = GetLaunchDestination(
      MockAppPreferencesRepository(store),
      MockAuthRepository(store),
    );

    expect(await launch(), '/onboarding');
  });

  test('launch goes to home for an authenticated parent', () async {
    final store = MockAppStore()..onboardingComplete = true;
    final auth = MockAuthRepository(store);
    await auth.signIn('parent@example.com', 'password');
    final launch = GetLaunchDestination(
      MockAppPreferencesRepository(store),
      auth,
    );

    expect(await launch(), '/home');
  });
}
