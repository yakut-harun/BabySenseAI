import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/cry_analysis.dart';
import '../data/local/local_store.dart';
import 'babysense_api_client.dart';

/// Manages background synchronization of analysis results to the backend.
final class SyncService {
  SyncService({
    required LocalAppStore store,
    required OnDeviceResultSubmitter apiClient,
  })  : _store = store,
        _apiClient = apiClient;

  final LocalAppStore _store;
  final OnDeviceResultSubmitter _apiClient;
  bool _isSyncing = false;

  /// Attempts to sync all pending records in the local queue.
  Future<void> syncPending() async {
    if (_isSyncing) return;
    final queue = _store.syncQueue;
    if (queue.isEmpty) return;

    _isSyncing = true;
    final resolvedIds = <String>{};

    try {
      for (final record in queue) {
        try {
          await _apiClient.submitOnDeviceResult(
            observationId: record.id,
            analysis: record.analysis,
          );
          resolvedIds.add(record.id);
        } on PermanentSyncFailure catch (error) {
          // Dropped, not retried. Resending a body the backend has already
          // refused cannot succeed, and leaving it at the head of the queue
          // blocks every result recorded after it — one malformed record
          // would stop syncing for good.
          debugPrint('Dropping unsyncable analysis ${record.id}: $error');
          resolvedIds.add(record.id);
        } catch (_) {
          // Transient: stop here to preserve order and bandwidth, and keep
          // this record for the next attempt.
          break;
        }
      }
    } finally {
      if (resolvedIds.isNotEmpty) {
        final remaining = _store.syncQueue
            .where((record) => !resolvedIds.contains(record.id))
            .toList();
        await _store.saveSyncQueue(remaining);
      }
      _isSyncing = false;
    }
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
