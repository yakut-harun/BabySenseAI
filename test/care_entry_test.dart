import 'package:babysense_ai/domain/care_entry.dart';
import 'package:babysense_ai/data/local/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  test('sleep crossing midnight counts only the current day', () {
    final now = DateTime(2026, 10, 6, 2);
    final summary = CareSummary([
      CareEntry(
          id: 'sleep',
          type: CareType.sleep,
          startedAt: DateTime(2026, 10, 5, 23),
          endedAt: now),
    ], now);
    expect(summary.sleep, const Duration(hours: 2));
  });
  test(
      'care writes preserve concurrent additions and active sleep across reopen',
      () async {
    final store = await LocalAppStore.open();
    final now = DateTime.now();
    await Future.wait([
      store.updateCareEntries((entries) => [
            CareEntry(id: 'feed', type: CareType.feeding, startedAt: now),
            ...entries
          ]),
      store.updateCareEntries((entries) => [
            CareEntry(id: 'sleep', type: CareType.sleep, startedAt: now),
            ...entries
          ]),
    ]);
    final reopened = await LocalAppStore.open();
    expect(reopened.careEntries, hasLength(2));
    expect(CareSummary(reopened.careEntries, now).activeSleep?.id, 'sleep');
    expect((await SharedPreferences.getInstance()).getString('care_entries'),
        isNull);
  });
  test('retention prunes completed entries and preserves active sleep',
      () async {
    final store = await LocalAppStore.open();
    final old = DateTime.now().subtract(const Duration(days: 45));
    await store.updateCareEntries((_) => [
          CareEntry(id: 'old', type: CareType.feeding, startedAt: old),
          CareEntry(id: 'active', type: CareType.sleep, startedAt: old),
        ]);
    await store.enforceRetention();
    expect(store.careEntries.single.id, 'active');
    await store.eraseAllData();
    expect((await LocalAppStore.open()).careEntries, isEmpty);
  });
}
