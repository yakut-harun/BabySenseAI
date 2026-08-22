import 'dart:async';
import '../domain/cry_analysis.dart';
import '../data/local/local_store.dart';
import 'babysense_api_client.dart';

/// Manages background synchronization of analysis results to the backend.
final class SyncService {
  SyncService({
    required LocalAppStore store,
    required BabysenseApiClient apiClient,
  })  : _store = store,
        _apiClient = apiClient;

  final LocalAppStore _store;
  final BabysenseApiClient _apiClient;
  bool _isSyncing = false;

  /// Attempts to sync all pending records in the local queue.
  Future<void> syncPending() async {
    if (_isSyncing) return;
    final queue = _store.syncQueue;
    if (queue.isEmpty) return;

    _isSyncing = true;
    final successfulIds = <String>{};

    for (final record in queue) {
      try {
        await _apiClient.submitOnDeviceResult(
          observationId: record.id,
          analysis: record.analysis,
        );
        successfulIds.add(record.id);
      } catch (_) {
        // Stop processing on first network failure to preserve order and bandwidth.
        break;
      }
    }

    if (successfulIds.isNotEmpty) {
      final remaining = queue.where((r) => !successfulIds.contains(r.id)).toList();
      await _store.saveSyncQueue(remaining);
    }
    _isSyncing = false;
  }

  /// Adds a record to the sync queue and attempts an immediate sync.
  Future<void> addAndSync(String id, CryAnalysis analysis) async {
    final record = SyncRecord(
      id: id,
      analysis: analysis,
      timestamp: DateTime.now(),
    );
    final queue = [..._store.syncQueue, record];
    await _store.saveSyncQueue(queue);
    unawaited(syncPending());
  }
}
