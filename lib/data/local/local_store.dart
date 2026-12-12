import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/cry_analysis.dart';
import '../../domain/care_entry.dart';
import '../../domain/entities/app_models.dart';

/// Persists lightweight MVP state locally.
///
/// Everything derived from a recording — analysis history, the parent's
/// feedback on it and the pending sync queue — is personal data about a named
/// baby, so it lives in [FlutterSecureStorage] (Keystore-backed
/// EncryptedSharedPreferences on Android, Keychain on iOS) alongside the user
/// and baby profile. Only non-personal app state (onboarding flag, settings)
/// stays in plain SharedPreferences.
///
/// The encrypted blobs are read once in [open] and cached in memory, which is
/// what keeps [analysisHistory] and friends synchronous for callers that were
/// written against the old SharedPreferences-backed store.
class LocalAppStore {
  LocalAppStore(this._prefs, this._secure);

  final SharedPreferences _prefs;
  final FlutterSecureStorage _secure;

  static const _onboardingKey = 'onboarding_complete';
  static const _historyKey = 'analysis_history';
  static const _settingsKey = 'user_settings';
  static const _profileKey = 'baby_profile';
  static const _userKey = 'app_user';
  static const _syncQueueKey = 'sync_queue';
  static const _feedbackKey = 'analysis_feedback';

  List<AnalysisRecord> _history = const [];
  List<SyncRecord> _syncQueue = const [];
  Map<String, bool> _feedback = const {};
  List<CareEntry> _careEntries = const [];
  Future<void> _careWrite = Future<void>.value();

  List<CareEntry> get careEntries => List.unmodifiable(_careEntries);

  Future<void> updateCareEntries(
      List<CareEntry> Function(List<CareEntry>) update) {
    final operation = _careWrite.then((_) async {
      if (_secureReadFailed) {
        throw StateError(
            'Şifreli depoya erişilemiyor. Uygulamayı yeniden başlatın.');
      }
      final next = update(List.of(_careEntries));
      await _secure.write(
          key: 'care_entries',
          value: jsonEncode(next.map((e) => e.toJson()).toList()));
      _careEntries = List.unmodifiable(next);
    });
    _careWrite = operation.then((_) {}, onError: (Object e, StackTrace s) {});
    return operation;
  }

  /// True when secure storage could not be read at startup.
  ///
  /// The caches are empty in that case, so writing them back would erase a
  /// history that is still on disk. Writes are skipped instead of destroying
  /// data we simply failed to load.
  bool _secureReadFailed = false;

  bool get isSecureStorageAvailable => !_secureReadFailed;

  bool get onboardingComplete => _prefs.getBool(_onboardingKey) ?? false;

  Future<void> setOnboardingComplete(bool value) async {
    await _prefs.setBool(_onboardingKey, value);
  }

  UserSettings get settings {
    final raw = _prefs.getString(_settingsKey);
    if (raw == null) return const UserSettings();
    return UserSettingsJson.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveSettings(UserSettings settings) async {
    final previous = this.settings;
    await _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
    if (settings.historyRetentionDays < previous.historyRetentionDays) {
      await enforceRetention();
    }
  }

  Future<BabyProfile> getBabyProfile() async {
    final raw = await _secure.read(key: _profileKey);
    if (raw == null) {
      // Fallback to defaults or legacy prefs if needed during migration
      final legacyRaw = _prefs.getString(_profileKey);
      if (legacyRaw != null) {
        final profile = BabyProfileJson.fromJson(
            jsonDecode(legacyRaw) as Map<String, dynamic>);
        await saveBabyProfile(profile); // Migrate to secure
        await _prefs.remove(_profileKey);
        return profile;
      }
      return BabyProfile(
        id: 'baby-1',
        name: '',
        birthDate: DateTime.now(),
        notes: '',
      );
    }
    return BabyProfileJson.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveBabyProfile(BabyProfile profile) async {
    await _secure.write(key: _profileKey, value: jsonEncode(profile.toJson()));
  }

  Future<AppUser?> getUser() async {
    final raw = await _secure.read(key: _userKey);
    if (raw == null) {
      final legacyRaw = _prefs.getString(_userKey);
      if (legacyRaw != null) {
        final user =
            AppUserJson.fromJson(jsonDecode(legacyRaw) as Map<String, dynamic>);
        await saveUser(user);
        await _prefs.remove(_userKey);
        return user;
      }
      return null;
    }
    return AppUserJson.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveUser(AppUser? user) async {
    if (user == null) {
      await _secure.delete(key: _userKey);
      return;
    }
    await _secure.write(key: _userKey, value: jsonEncode(user.toJson()));
  }

  List<AnalysisRecord> get analysisHistory =>
      List<AnalysisRecord>.unmodifiable(_history);

  Future<void> saveAnalysisHistory(List<AnalysisRecord> records) async {
    await _writeSecureList(
      _historyKey,
      records.map((record) => record.toJson()).toList(growable: false),
    );
    _history = List<AnalysisRecord>.unmodifiable(records);
  }

  List<SyncRecord> get syncQueue => List<SyncRecord>.unmodifiable(_syncQueue);

  Future<void> saveSyncQueue(List<SyncRecord> records) async {
    _syncQueue = List<SyncRecord>.unmodifiable(records);
    await _writeSecureList(
      _syncQueueKey,
      _syncQueue.map((record) => record.toJson()).toList(growable: false),
    );
  }

  Map<String, bool> get analysisFeedback =>
      Map<String, bool>.unmodifiable(_feedback);

  Future<void> saveAnalysisFeedback(Map<String, bool> feedback) async {
    _feedback = Map<String, bool>.unmodifiable(feedback);
    if (_secureReadFailed) return;
    await _secure.write(key: _feedbackKey, value: jsonEncode(_feedback));
  }

  /// Drops history entries older than the configured retention window.
  ///
  /// Returns the number of records removed. Runs at startup and whenever the
  /// retention setting changes, so a parent who shortens the window sees it
  /// take effect immediately rather than at the next analysis.
  Future<int> enforceRetention({DateTime? now}) async {
    final cutoff = (now ?? DateTime.now()).subtract(settings.historyRetention);
    if (_careEntries.any((e) =>
        !e.isSleeping && !((e.endedAt ?? e.startedAt).isAfter(cutoff)))) {
      await updateCareEntries((entries) => entries
          .where(
              (e) => e.isSleeping || (e.endedAt ?? e.startedAt).isAfter(cutoff))
          .toList());
    }
    final kept = <AnalysisRecord>[];
    final expiredIds = <String>{};
    for (final record in _history) {
      if (record.analysis.createdAt.isAfter(cutoff)) {
        kept.add(record);
      } else {
        expiredIds.add(record.id);
      }
    }
    if (expiredIds.isEmpty) return 0;
    final removed = expiredIds.length;

    await saveAnalysisHistory(kept);
    await saveAnalysisFeedback({
      for (final entry in _feedback.entries)
        if (!expiredIds.contains(entry.key)) entry.key: entry.value,
    });
    await saveSyncQueue(
      _syncQueue
          .where((record) => !expiredIds.contains(record.id))
          .toList(growable: false),
    );
    return removed;
  }

  /// Erases every local trace of the parent and the baby.
  ///
  /// This is the KVKK erasure request, so it clears both stores rather than
  /// only the encrypted one: leaving the onboarding flag and settings behind
  /// would let the app resume as if nothing had been deleted.
  Future<void> eraseAllData() async {
    await _careWrite;
    _careEntries = const [];
    _history = const [];
    _syncQueue = const [];
    _feedback = const {};
    await _secure.deleteAll();
    await _prefs.clear();
    // A failed read no longer risks anything once everything is gone.
    _secureReadFailed = false;
  }

  Future<void> _writeSecureList(
    String key,
    List<Map<String, dynamic>> entries,
  ) async {
    if (_secureReadFailed) {
      throw StateError('Şifreli depoya erişilemiyor. Sonuç kaydedilemedi.');
    }
    await _secure.write(key: key, value: jsonEncode(entries));
  }

  Future<void> _restore() async {
    try {
      _careEntries = _decodeList(
          await _secure.read(key: 'care_entries'), CareEntry.fromJson);
      _history = _decodeList(
        await _secure.read(key: _historyKey),
        AnalysisRecordJson.fromJson,
      );
      _syncQueue = _decodeList(
        await _secure.read(key: _syncQueueKey),
        SyncRecord.fromJson,
      );
      final rawFeedback = await _secure.read(key: _feedbackKey);
      _feedback = rawFeedback == null
          ? const {}
          : (jsonDecode(rawFeedback) as Map<String, dynamic>)
              .map((key, value) => MapEntry(key, value as bool));
    } catch (error, stackTrace) {
      // Never fatal: the app must still start and record, it just cannot show
      // or extend a history it could not decrypt.
      _secureReadFailed = true;
      _history = const [];
      _syncQueue = const [];
      _feedback = const {};
      _careEntries = const [];
      debugPrint('Secure storage unavailable, local history disabled: $error');
      debugPrintStack(stackTrace: stackTrace);
      return;
    }

    await _migrateLegacyPlaintext();
  }

  /// Moves history written by builds that kept it in SharedPreferences.
  ///
  /// The plaintext copy is removed even when the encrypted one already exists,
  /// because the point of the migration is that it stops being readable.
  Future<void> _migrateLegacyPlaintext() async {
    final legacyHistory = _prefs.getStringList(_historyKey);
    if (legacyHistory != null) {
      if (_history.isEmpty) {
        await saveAnalysisHistory(
          legacyHistory
              .map((entry) => AnalysisRecordJson.fromJson(
                  jsonDecode(entry) as Map<String, dynamic>))
              .toList(growable: false),
        );
      }
      await _prefs.remove(_historyKey);
    }

    final legacyQueue = _prefs.getStringList(_syncQueueKey);
    if (legacyQueue != null) {
      if (_syncQueue.isEmpty) {
        await saveSyncQueue(
          legacyQueue
              .map((entry) => SyncRecord.fromJson(
                  jsonDecode(entry) as Map<String, dynamic>))
              .toList(growable: false),
        );
      }
      await _prefs.remove(_syncQueueKey);
    }

    final legacyFeedback = _prefs.getString(_feedbackKey);
    if (legacyFeedback != null) {
      if (_feedback.isEmpty) {
        await saveAnalysisFeedback(
          (jsonDecode(legacyFeedback) as Map<String, dynamic>)
              .map((key, value) => MapEntry(key, value as bool)),
        );
      }
      await _prefs.remove(_feedbackKey);
    }
  }

  static List<T> _decodeList<T>(
    String? raw,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (raw == null) return const [];
    return (jsonDecode(raw) as List<dynamic>)
        .map((entry) => fromJson(entry as Map<String, dynamic>))
        .toList(growable: false);
  }

  static Future<LocalAppStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    const secure = FlutterSecureStorage();
    final store = LocalAppStore(prefs, secure);
    await store._restore();
    await store.enforceRetention();
    return store;
  }
}

extension CryAnalysisJson on CryAnalysis {
  Map<String, dynamic> toJson() => {
        'need': need.name,
        'confidence': confidence.name,
        'probability': probability,
        'advice': advice,
        'createdAt': createdAt.toIso8601String(),
        'isDemo': isDemo,
        if (recordingDetails != null)
          'recordingDetails': recordingDetails!.toJson(),
        if (modelVersion != null) 'modelVersion': modelVersion,
        if (featureSchemaVersion != null)
          'featureSchemaVersion': featureSchemaVersion,
      };

  static CryAnalysis fromJson(Map<String, dynamic> json) => CryAnalysis(
        need: CryNeed.values.byName(json['need'] as String),
        confidence: Confidence.values.byName(json['confidence'] as String),
        probability: (json['probability'] as num).toDouble(),
        advice: (json['advice'] as List<dynamic>).cast<String>(),
        createdAt: DateTime.parse(json['createdAt'] as String),
        isDemo: json['isDemo'] as bool? ?? false,
        modelVersion: json['modelVersion'] as String?,
        featureSchemaVersion: json['featureSchemaVersion'] as String?,
        recordingDetails: json['recordingDetails'] == null
            ? null
            : RecordingDetails.fromJson(
                json['recordingDetails'] as Map<String, dynamic>),
      );
}

extension AppUserJson on AppUser {
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'email': email};

  static AppUser fromJson(Map<String, dynamic> json) => AppUser(
        id: json['id'] as String,
        name: json['name'] as String,
        email: json['email'] as String,
      );
}

extension BabyProfileJson on BabyProfile {
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'birthDate': birthDate.toIso8601String(),
        'notes': notes,
      };

  static BabyProfile fromJson(Map<String, dynamic> json) => BabyProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        birthDate: DateTime.parse(json['birthDate'] as String),
        notes: json['notes'] as String? ?? '',
      );
}

extension AnalysisRecordJson on AnalysisRecord {
  Map<String, dynamic> toJson() => {
        'id': id,
        'analysis': analysis.toJson(),
      };

  static AnalysisRecord fromJson(Map<String, dynamic> json) => AnalysisRecord(
        id: json['id'] as String,
        analysis:
            CryAnalysisJson.fromJson(json['analysis'] as Map<String, dynamic>),
      );
}

class SyncRecord {
  const SyncRecord({
    required this.id,
    required this.analysis,
    required this.timestamp,
  });
  final String id;
  final CryAnalysis analysis;
  final DateTime timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'analysis': analysis.toJson(),
        'timestamp': timestamp.toIso8601String(),
      };

  factory SyncRecord.fromJson(Map<String, dynamic> json) => SyncRecord(
        id: json['id'] as String,
        analysis:
            CryAnalysisJson.fromJson(json['analysis'] as Map<String, dynamic>),
        timestamp: DateTime.parse(json['timestamp'] as String),
      );
}

extension UserSettingsJson on UserSettings {
  Map<String, dynamic> toJson() => {
        'notificationsEnabled': notificationsEnabled,
        'researchConsent': researchConsent,
        'historyRetentionDays': historyRetentionDays,
      };

  static UserSettings fromJson(Map<String, dynamic> json) => UserSettings(
        notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
        researchConsent: json['researchConsent'] as bool? ?? false,
        historyRetentionDays: json['historyRetentionDays'] as int? ??
            UserSettings.defaultHistoryRetentionDays,
      );
}
