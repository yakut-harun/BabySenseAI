import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../domain/care_entry.dart';
import 'providers.dart';

final careEntriesProvider = FutureProvider<List<CareEntry>>(
    (ref) async => ref.watch(localStoreProvider).careEntries);
final careActionsProvider = Provider((ref) => CareActions(ref));

class CareActions {
  CareActions(this.ref);
  final Ref ref;
  Future<void> add(CareType type, {String note = '', DateTime? at}) async {
    final now = DateTime.now();
    if (at != null && at.isAfter(now)) {
      throw ArgumentError('Geleceğe kayıt eklenemez.');
    }
    if (type == CareType.note && note.trim().isEmpty) {
      throw ArgumentError('Not yazın.');
    }
    await ref.read(localStoreProvider).updateCareEntries((entries) {
      if (type == CareType.sleep && entries.any((e) => e.isSleeping)) {
        throw StateError('Uyku sayacı zaten çalışıyor.');
      }
      return [
        CareEntry(
            id: const Uuid().v4(),
            type: type,
            startedAt: at ?? now,
            note: note.trim()),
        ...entries
      ];
    });
    ref.invalidate(careEntriesProvider);
  }

  Future<void> stopSleep() async {
    await ref.read(localStoreProvider).updateCareEntries((entries) => entries
        .map((e) => e.isSleeping ? e.finish(DateTime.now()) : e)
        .toList());
    ref.invalidate(careEntriesProvider);
  }

  Future<void> remove(String id) async {
    await ref.read(localStoreProvider).updateCareEntries(
        (entries) => entries.where((e) => e.id != id).toList());
    ref.invalidate(careEntriesProvider);
  }
}
