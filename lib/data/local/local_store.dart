import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/cry_analysis.dart';
import '../../domain/entities/app_models.dart';

/// Persists lightweight MVP state locally via SharedPreferences.
///
/// This is not encrypted storage; it keeps onboarding, settings, profile and
/// analysis history across app restarts until a secure backend is wired.
class LocalAppStore {
  LocalAppStore(this._prefs);

  final SharedPreferences _prefs;

  static const _onboardingKey = 'onboarding_complete';
  static const _historyKey = 'analysis_history';
  static const _settingsKey = 'user_settings';
  static const _profileKey = 'baby_profile';
  static const _userKey = 'app_user';

  bool get onboardingComplete => _prefs.getBool(_onboardingKey) ?? false;

  Future<void> setOnboardingComplete(bool value) async {
    await _prefs.setBool(_onboardingKey, value);
  }

  UserSettings get settings {
    final raw = _prefs.getString(_settingsKey);
    if (raw == null) return const UserSettings();
    return UserSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveSettings(UserSettings settings) async {
    await _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  BabyProfile get babyProfile {
    final raw = _prefs.getString(_profileKey);
    if (raw == null) {
      return BabyProfile(
        id: 'baby-1',
        name: 'Defne',
        birthDate: DateTime(2026, 4, 18),
        notes: 'Akşam rutininde beyaz gürültü sakinleştiriyor.',
      );
    }
    return BabyProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveBabyProfile(BabyProfile profile) async {
    await _prefs.setString(_profileKey, jsonEncode(profile.toJson()));
  }

  AppUser? get user {
    final raw = _prefs.getString(_userKey);
    if (raw == null) return null;
    return AppUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveUser(AppUser? user) async {
    if (user == null) {
      await _prefs.remove(_userKey);
      return;
    }
    await _prefs.setString(_userKey, jsonEncode(user.toJson()));
  }

  List<AnalysisRecord> get analysisHistory {
    final raw = _prefs.getStringList(_historyKey) ?? const [];
    return raw
        .map(
          (entry) => AnalysisRecord.fromJson(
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

  static Future<LocalAppStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalAppStore(prefs);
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
      };

  static CryAnalysis fromJson(Map<String, dynamic> json) => CryAnalysis(
        need: CryNeed.values.byName(json['need'] as String),
        confidence: Confidence.values.byName(json['confidence'] as String),
        probability: (json['probability'] as num).toDouble(),
        advice: (json['advice'] as List<dynamic>).cast<String>(),
        createdAt: DateTime.parse(json['createdAt'] as String),
        isDemo: json['isDemo'] as bool? ?? false,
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
