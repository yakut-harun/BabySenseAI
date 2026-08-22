import '../cry_analysis.dart';

class AppUser {
  const AppUser({required this.id, required this.name, required this.email});
  final String id;
  final String name;
  final String email;
}

class BabyProfile {
  const BabyProfile({
    required this.id,
    required this.name,
    required this.birthDate,
    this.notes = '',
  });
  final String id;
  final String name;
  final DateTime birthDate;
  final String notes;

  BabyProfile copyWith({String? name, DateTime? birthDate, String? notes}) =>
      BabyProfile(
        id: id,
        name: name ?? this.name,
        birthDate: birthDate ?? this.birthDate,
        notes: notes ?? this.notes,
      );
}

class AnalysisRecord {
  const AnalysisRecord({required this.id, required this.analysis});
  final String id;
  final CryAnalysis analysis;
}

class MonitoringSession {
  const MonitoringSession({
    required this.id,
    required this.startedAt,
    this.isActive = true,
    this.environmentLevel = 28,
  });
  final String id;
  final DateTime startedAt;
  final bool isActive;
  final int environmentLevel;
}

enum NotificationSeverity { info, warning, critical }

class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAt,
    this.severity = NotificationSeverity.info,
    this.isRead = false,
  });
  final String id;
  final String title;
  final String body;
  final DateTime createdAt;
  final NotificationSeverity severity;
  final bool isRead;

  AppNotification markRead() => AppNotification(
        id: id,
        title: title,
        body: body,
        createdAt: createdAt,
        severity: severity,
        isRead: true,
      );
}

class UserSettings {
  const UserSettings({
    this.notificationsEnabled = true,
    this.researchConsent = false,
    this.historyRetentionDays = defaultHistoryRetentionDays,
  });

  /// Retention choices offered in settings, in days.
  ///
  /// There is deliberately no "keep forever" option. KVKK requires a stated,
  /// bounded retention period, and an unbounded local history is the one
  /// setting a parent can never undo after the fact.
  static const List<int> retentionChoices = [7, 30, 90];
  static const int defaultHistoryRetentionDays = 30;

  final bool notificationsEnabled;
  final bool researchConsent;

  /// Analyses older than this are deleted from local history automatically.
  final int historyRetentionDays;

  Duration get historyRetention => Duration(days: historyRetentionDays);

  UserSettings copyWith({
    bool? notificationsEnabled,
    bool? researchConsent,
    int? historyRetentionDays,
  }) =>
      UserSettings(
        notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
        researchConsent: researchConsent ?? this.researchConsent,
        historyRetentionDays: historyRetentionDays ?? this.historyRetentionDays,
      );
}

class Subscription {
  const Subscription({this.isPremium = false, this.planName = 'Ücretsiz'});
  final bool isPremium;
  final String planName;
}
