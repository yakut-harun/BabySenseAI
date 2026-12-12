enum CareType { feeding, diaper, sleep, note }

extension CareTypeLabel on CareType {
  String get label => switch (this) {
        CareType.feeding => 'Beslenme',
        CareType.diaper => 'Bez değişimi',
        CareType.sleep => 'Uyku',
        CareType.note => 'Not',
      };
}

class CareEntry {
  const CareEntry(
      {required this.id,
      required this.type,
      required this.startedAt,
      this.endedAt,
      this.note = ''});
  final String id;
  final CareType type;
  final DateTime startedAt;
  final DateTime? endedAt;
  final String note;
  bool get isSleeping => type == CareType.sleep && endedAt == null;
  Duration duration(DateTime now) => (endedAt ?? now).difference(startedAt);
  CareEntry finish(DateTime now) => CareEntry(
      id: id, type: type, startedAt: startedAt, endedAt: now, note: note);
  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'startedAt': startedAt.toIso8601String(),
        'endedAt': endedAt?.toIso8601String(),
        'note': note
      };
  factory CareEntry.fromJson(Map<String, dynamic> json) => CareEntry(
      id: json['id'] as String,
      type: CareType.values.byName(json['type'] as String),
      startedAt: DateTime.parse(json['startedAt'] as String),
      endedAt: json['endedAt'] == null
          ? null
          : DateTime.parse(json['endedAt'] as String),
      note: json['note'] as String? ?? '');
}

class CareSummary {
  CareSummary(List<CareEntry> entries, DateTime now) {
    final midnight = DateTime(now.year, now.month, now.day);
    for (final entry in entries) {
      if (entry.startedAt.isAfter(now)) continue;
      if (entry.type == CareType.feeding && !entry.startedAt.isBefore(midnight)) {
        feedings++;
      }
      if (entry.type == CareType.diaper && !entry.startedAt.isBefore(midnight)) {
        diapers++;
      }
      if (entry.type == CareType.sleep) {
        if (entry.isSleeping) activeSleep = entry;
        final start =
            entry.startedAt.isBefore(midnight) ? midnight : entry.startedAt;
        final end = entry.endedAt ?? now;
        if (end.isAfter(start)) sleep += end.difference(start);
      }
      if (entry.type == CareType.feeding &&
          (lastFeeding == null || entry.startedAt.isAfter(lastFeeding!))) {
        lastFeeding = entry.startedAt;
      }
    }
  }
  int feedings = 0, diapers = 0;
  Duration sleep = Duration.zero;
  DateTime? lastFeeding;
  CareEntry? activeSleep;
}
