import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/cry_analysis.dart';
import '../../domain/entities/app_models.dart';

/// Persists lightweight MVP state locally via SharedPreferences and SecureStorage.
///
/// Onboarding and settings are kept in SharedPreferences, while AppUser and
/// BabyProfile are kept in encrypted SecureStorage.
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
    await _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  Future<BabyProfile> getBabyProfile() async {
    final raw = await _secure.read(key: _profileKey);
    if (raw == null) {
      // Fallback to defaults or legacy prefs if needed during migration
      final legacyRaw = _prefs.getString(_profileKey);
      if (legacyRaw != null) {
        final profile = BabyProfileJson.fromJson(jsonDecode(legacyRaw) as Map<String, dynamic>);
        await saveBabyProfile(profile); // Migrate to secure
        await _prefs.remove(_profileKey);
        return profile;
      }
      return BabyProfile(
        id: 'baby-1',
        name: 'Defne',
        birthDate: DateTime(2026, 4, 18),
        notes: 'Akşam rutininde beyaz gürültü sakinleştiriyor.',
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
        final user = AppUserJson.fromJson(jsonDecode(legacyRaw) as Map<String, dynamic>);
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

  List<AnalysisRecord> get analysisHistory {
    final raw = _prefs.getStringList(_historyKey) ?? const [];
    return raw
        .map(
          (entry) => AnalysisRecordJson.fromJson(
            jsonDecode(entry) as Map<String, dynamic>,
          ),
        )
        .toList(growable: false);
  }

  Future<void> saveAnalysisHistory(List<AnalysisRecord> records) async {
    await _prefs.setStringList(
      _historyKey,
      records.map((record) => jsonEncode(record.toJson())).toList(growable: false),
    );
  }

  List<SyncRecord> get syncQueue {
    final raw = _prefs.getStringList(_syncQueueKey) ?? const [];
    return raw
        .map((entry) => SyncRecord.fromJson(jsonDecode(entry) as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveSyncQueue(List<SyncRecord> records) async {
    await _prefs.setStringList(
      _syncQueueKey,
      records.map((r) => jsonEncode(r.toJson())).toList(),
    );
  }

  Map<String, bool> get analysisFeedback {
    final raw = _prefs.getString(_feedbackKey);
    if (raw == null) return const {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map((key, value) => MapEntry(key, value as bool));
  }

  Future<void> saveAnalysisFeedback(Map<String, bool> feedback) async {
    await _prefs.setString(_feedbackKey, jsonEncode(feedback));
  }

  static Future<LocalAppStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    const secure = FlutterSecureStorage();
    return LocalAppStore(prefs, secure);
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
        if (modelVersion != null) 'modelVersion': modelVersion,
      };

  static CryAnalysis fromJson(Map<String, dynamic> json) => CryAnalysis(
        need: CryNeed.values.byName(json['need'] as String),
        confidence: Confidence.values.byName(json['confidence'] as String),
        probability: (json['probability'] as num).toDouble(),
        advice: (json['advice'] as List<dynamic>).cast<String>(),
        createdAt: DateTime.parse(json['createdAt'] as String),
        isDemo: json['isDemo'] as bool? ?? false,
        modelVersion: json['modelVersion'] as String?,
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
        analysis: CryAnalysisJson.fromJson(json['analysis'] as Map<String, dynamic>),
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
        analysis: CryAnalysisJson.fromJson(json['analysis'] as Map<String, dynamic>),
        timestamp: DateTime.parse(json['timestamp'] as String),
      );
}

extension UserSettingsJson on UserSettings {
  Map<String, dynamic> toJson() => {
        'notificationsEnabled': notificationsEnabled,
        'researchConsent': researchConsent,
      };

  static UserSettings fromJson(Map<String, dynamic> json) => UserSettings(
        notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
        researchConsent: json['researchConsent'] as bool? ?? false,
      );
}
