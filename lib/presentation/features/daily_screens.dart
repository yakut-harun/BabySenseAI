import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/providers.dart';
import '../../app/care_providers.dart';
import '../../domain/care_entry.dart';
import '../../domain/entities/app_models.dart';
import '../shared/widgets.dart';

String dateLabel(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
String timeLabel(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String durationLabel(Duration d) => d.inHours > 0
    ? '${d.inHours} sa ${d.inMinutes % 60} dk'
    : '${d.inMinutes} dk';
IconData careIcon(CareType type) => switch (type) {
      CareType.feeding => Icons.restaurant_rounded,
      CareType.diaper => Icons.water_drop_outlined,
      CareType.sleep => Icons.bedtime_outlined,
      CareType.note => Icons.edit_note,
    };

Future<bool> perform(BuildContext context, Future<void> Function() action,
    {String? success}) async {
  try {
    await action();
    if (context.mounted && success != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(success)));
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Kaydedilemedi. Lütfen tekrar deneyin.')));
    }
    return false;
  }
}

Future<bool> confirmDeletion(BuildContext context, String title) async =>
    await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(title),
                content: const Text('Bu işlem geri alınamaz.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Vazgeç')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Sil')),
                ])) ??
    false;

class ProfileSetupScreen extends ConsumerStatefulWidget {
  const ProfileSetupScreen({super.key});
  @override
  ConsumerState<ProfileSetupScreen> createState() => _ProfileSetupState();
}

class _ProfileSetupState extends ConsumerState<ProfileSetupScreen> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), notes = TextEditingController();
  DateTime? birthDate;
  bool initialized = false, saving = false;
  @override
  void dispose() {
    name.dispose();
    notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Bebek profili')),
      body: ref.watch(babyProfileProvider).when(
          loading: () => const AppLoading(),
          error: (_, __) => Center(
              child: TextButton(
                  onPressed: () => ref.invalidate(babyProfileProvider),
                  child: const Text('Profil yüklenemedi. Tekrar dene'))),
          data: (value) {
            if (!initialized) {
              initialized = true;
              name.text = value.name;
              notes.text = value.notes;
              if (value.name.isNotEmpty) birthDate = value.birthDate;
            }
            return Form(
                key: form,
                child: ListView(padding: const EdgeInsets.all(24), children: [
                  const Icon(Icons.child_care_rounded, size: 64),
                  const SizedBox(height: 24),
                  Text('Küçük bir başlangıç',
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 8),
                  const Text(
                      'Hesap oluşturmadan kullanabilirsiniz. Profil ve bakım kayıtları bu cihazda saklanır.'),
                  const SizedBox(height: 28),
                  TextFormField(
                      controller: name,
                      maxLength: 50,
                      textCapitalization: TextCapitalization.words,
                      decoration:
                          const InputDecoration(labelText: 'Bebeğinizin adı'),
                      validator: (v) => (v ?? '').trim().isEmpty
                          ? 'Bebeğinizin adını yazın.'
                          : null),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              final now = DateTime.now();
                              final date = await showDatePicker(
                                  context: context,
                                  initialDate: birthDate ?? now,
                                  firstDate: DateTime(now.year - 6),
                                  lastDate: now,
                                  helpText: 'Doğum tarihi');
                              if (date != null && mounted) {
                                setState(() => birthDate = date);
                              }
                            },
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(birthDate == null
                          ? 'Doğum tarihi seçin'
                          : dateLabel(birthDate!))),
                  const SizedBox(height: 16),
                  TextFormField(
                      controller: notes,
                      maxLength: 500,
                      maxLines: 3,
                      decoration: const InputDecoration(
                          labelText: 'Bakım notları (isteğe bağlı)')),
                  const SizedBox(height: 24),
                  FilledButton(
                      onPressed: saving
                          ? null
                          : () async {
                              if (!form.currentState!.validate()) return;
                              if (birthDate == null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content:
                                            Text('Doğum tarihini seçin.')));
                                return;
                              }
                              setState(() => saving = true);
                              final ok = await perform(context, () async {
                                await ref
                                    .read(babyRepositoryProvider)
                                    .saveProfile(value.copyWith(
                                        name: name.text.trim(),
                                        birthDate: birthDate,
                                        notes: notes.text.trim()));
                                await ref
                                    .read(preferencesRepositoryProvider)
                                    .completeOnboarding();
                                ref.invalidate(babyProfileProvider);
                              });
                              if (!context.mounted) return;
                              setState(() => saving = false);
                              if (ok) context.go('/home');
                            },
                      child: Text(saving ? 'Kaydediliyor…' : 'Profili kaydet')),
                ]));
          }));
}

class DailyHomeScreen extends ConsumerWidget {
  const DailyHomeScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baby = ref.watch(babyProfileProvider).valueOrNull;
    final care = ref.watch(careEntriesProvider);
    final runtime = ref.watch(analysisRuntimeProvider);
    final history = ref.watch(historyProvider).valueOrNull ?? [];
    return ListView(padding: const EdgeInsets.all(22), children: [
      Text(
          baby == null || baby.name.isEmpty
              ? 'Birlikte, her gün'
              : '${baby.name} ile bugün',
          style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 8),
      const Text('Küçük anları kaydedin, günü daha kolay takip edin.'),
      const SizedBox(height: 26),
      Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
              color: const Color(0xff153e4c),
              borderRadius: BorderRadius.circular(24)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.graphic_eq_rounded,
                color: Color(0xffa5e8db), size: 38),
            const SizedBox(height: 18),
            const Text('Ağlama kontrolü',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 25,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text(
                '10 saniye dinleyelim. Ses cihazınızda analiz edilir; kayıt saklanmaz.',
                style: TextStyle(color: Color(0xffd0e4e7), height: 1.5)),
            const SizedBox(height: 18),
            FilledButton.icon(
                onPressed: () => context.push('/audio-record'),
                icon: const Icon(Icons.mic_none_rounded),
                label: const Text('Ağlamayı kontrol et')),
            if (!runtime.isReady)
              Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                      runtime.isLoading
                          ? 'Analiz hazırlanıyor…'
                          : 'Analiz yüklenemedi. Yeniden başlatın.',
                      style: const TextStyle(color: Colors.white))),
          ])),
      const SizedBox(height: 26),
      SectionTitle('Günün özeti',
          action: TextButton(
              onPressed: () => context.go('/diary'),
              child: const Text('Günlüğü aç'))),
      care.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, __) => const Text('Bakım kayıtları yüklenemedi.'),
          data: (entries) => SummaryStrip(entries: entries)),
      const SizedBox(height: 24),
      const Text('Hızlı kayıt',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final type in [CareType.feeding, CareType.diaper, CareType.note])
          ActionChip(
              avatar: Icon(careIcon(type), size: 20),
              label: Text(type.label),
              onPressed: () => showCareEditor(context, ref, type)),
      ]),
      const SizedBox(height: 22),
      if (history.isNotEmpty)
        ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.graphic_eq),
            title: Text(history.first.analysis.label),
            subtitle: Text(
                'Son kontrol: ${dateLabel(history.first.analysis.createdAt)} ${timeLabel(history.first.analysis.createdAt)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/prediction/${history.first.id}')),
      const SizedBox(height: 16),
      const SafetyNotice(compact: true),
    ]);
  }
}

class SummaryStrip extends StatefulWidget {
  const SummaryStrip({required this.entries, super.key});
  final List<CareEntry> entries;
  @override
  State<SummaryStrip> createState() => _SummaryStripState();
}

class _SummaryStripState extends State<SummaryStrip> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = CareSummary(widget.entries, DateTime.now());
    return Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        decoration: const BoxDecoration(
            border: Border.symmetric(
                horizontal: BorderSide(color: Color(0xffd7e3e7)))),
        child: Row(children: [
          _stat('${summary.feedings}', 'Beslenme'),
          _stat('${summary.diapers}', 'Bez'),
          _stat(durationLabel(summary.sleep), 'Uyku')
        ]));
  }

  Widget _stat(String value, String label) => Expanded(
          child: Column(children: [
        Text(value,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(label)
      ]));
}

Future<void> showCareEditor(
    BuildContext context, WidgetRef ref, CareType type) async {
  final controller = TextEditingController();
  DateTime at = DateTime.now();
  bool saving = false;
  await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
          builder: (context, setSheetState) => Padding(
              padding: EdgeInsets.fromLTRB(
                  24, 24, 24, MediaQuery.viewInsetsOf(context).bottom + 24),
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    Text('${type.label} kaydı',
                        style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 16),
                    TextField(
                        controller: controller,
                        maxLength: 500,
                        maxLines: 3,
                        decoration: InputDecoration(
                            labelText: type == CareType.note
                                ? 'Notunuz'
                                : 'Not (isteğe bağlı)',
                            hintText: type == CareType.feeding
                                ? 'Örn. emzirme veya 60 ml'
                                : null)),
                    TextButton.icon(
                        onPressed: saving
                            ? null
                            : () async {
                                final now = DateTime.now();
                                final date = await showDatePicker(
                                    context: context,
                                    initialDate: at,
                                    firstDate:
                                        now.subtract(const Duration(days: 90)),
                                    lastDate: now);
                                if (date == null || !context.mounted) return;
                                final time = await showTimePicker(
                                    context: context,
                                    initialTime: TimeOfDay.fromDateTime(at));
                                if (time == null || !context.mounted) return;
                                final selected = DateTime(date.year, date.month,
                                    date.day, time.hour, time.minute);
                                if (selected.isAfter(DateTime.now())) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text(
                                              'Geleceğe kayıt eklenemez.')));
                                  return;
                                }
                                setSheetState(() => at = selected);
                              },
                        icon: const Icon(Icons.schedule),
                        label: Text('${dateLabel(at)} ${timeLabel(at)}')),
                    const SizedBox(height: 12),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                if (type == CareType.note &&
                                    controller.text.trim().isEmpty) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text('Notunuzu yazın.')));
                                  return;
                                }
                                setSheetState(() => saving = true);
                                final ok = await perform(
                                    context,
                                    () => ref.read(careActionsProvider).add(
                                        type,
                                        note: controller.text,
                                        at: at));
                                if (!context.mounted) return;
                                if (ok) {
                                  Navigator.of(sheetContext).pop();
                                } else {
                                  setSheetState(() => saving = false);
                                }
                              },
                        child: Text(saving ? 'Kaydediliyor…' : 'Kaydet')),
                  ])))));
  await Future<void>.delayed(const Duration(milliseconds: 350));
  controller.dispose();
}

class CareDiaryScreen extends ConsumerStatefulWidget {
  const CareDiaryScreen({super.key});
  @override
  ConsumerState<CareDiaryScreen> createState() => _CareDiaryState();
}

class _CareDiaryState extends ConsumerState<CareDiaryScreen> {
  CareType? filter;
  bool busy = false;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ref.watch(careEntriesProvider).when(
      loading: () => const AppLoading(),
      error: (_, __) => Center(
          child: TextButton(
              onPressed: () => ref.invalidate(careEntriesProvider),
              child: const Text('Tekrar dene'))),
      data: (entries) {
        final summary = CareSummary(entries, DateTime.now());
        final visible = entries
            .where((e) => filter == null || e.type == filter)
            .toList()
          ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
        return ListView(padding: const EdgeInsets.all(22), children: [
          Text('Bakım günlüğü',
              style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 8),
          const Text('Beslenme, bez, uyku ve size özel notlar.'),
          const SizedBox(height: 20),
          SummaryStrip(entries: entries),
          const SizedBox(height: 20),
          Card(
              color: const Color(0xffe5eef8),
              child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.bedtime_outlined),
                        const SizedBox(height: 8),
                        Text(
                            summary.activeSleep == null
                                ? 'Uyku sayacı'
                                : 'Uyuyor: ${durationLabel(summary.activeSleep!.duration(DateTime.now()))}',
                            style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 6),
                        const Text(
                            'Uygulamayı kapatsanız da başlangıç saati korunur.'),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                            onPressed: busy
                                ? null
                                : () async {
                                    setState(() => busy = true);
                                    await perform(
                                        context,
                                        () => summary.activeSleep == null
                                            ? ref
                                                .read(careActionsProvider)
                                                .add(CareType.sleep)
                                            : ref
                                                .read(careActionsProvider)
                                                .stopSleep());
                                    if (mounted) setState(() => busy = false);
                                  },
                            child: Text(summary.activeSleep == null
                                ? 'Uykuyu başlat'
                                : 'Uyandı')),
                      ]))),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final type in [
              CareType.feeding,
              CareType.diaper,
              CareType.note
            ])
              ActionChip(
                  label: Text('${type.label} ekle'),
                  avatar: Icon(careIcon(type), size: 18),
                  onPressed: () => showCareEditor(context, ref, type)),
          ]),
          const SizedBox(height: 22),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                        label: const Text('Tümü'),
                        selected: filter == null,
                        onSelected: (_) => setState(() => filter = null))),
                for (final type in CareType.values)
                  Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                          label: Text(type.label),
                          selected: filter == type,
                          onSelected: (_) => setState(() => filter = type))),
              ])),
          const SizedBox(height: 12),
          if (visible.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Text(
                    'Henüz kayıt yok. İlk bakım kaydınızı yukarıdan ekleyin.')),
          for (final entry in visible)
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(careIcon(entry.type)),
                title: Text(entry.type.label),
                subtitle: Text(
                    '${dateLabel(entry.startedAt)} ${timeLabel(entry.startedAt)}'
                    '${entry.type == CareType.sleep ? ' • ${entry.isSleeping ? 'Devam ediyor' : durationLabel(entry.duration(DateTime.now()))}' : ''}'
                    '${entry.note.isNotEmpty ? '\n${entry.note}' : ''}'),
                trailing: IconButton(
                    tooltip: 'Kaydı sil',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final confirmed = await confirmDeletion(
                          context, 'Bu bakım kaydı silinsin mi?');
                      if (confirmed && context.mounted) {
                        await perform(
                            context,
                            () =>
                                ref.read(careActionsProvider).remove(entry.id));
                      }
                    })),
        ]);
      });
}

class LocalSettingsScreen extends ConsumerWidget {
  const LocalSettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(settingsProvider).when(
          loading: () => const AppLoading(),
          error: (_, __) => const Center(child: Text('Ayarlar yüklenemedi.')),
          data: (value) =>
              ListView(padding: const EdgeInsets.all(22), children: [
                Text('Size ait bir alan',
                    style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 12),
                const Text(
                    'Bakım günlüğü ve ses kontrolleri internetsiz kullanılabilir.'),
                const SizedBox(height: 24),
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.child_care),
                    title: const Text('Bebek profilini düzenle'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/baby-profile')),
                const Divider(),
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.auto_delete_outlined),
                    title: const Text('Kayıtları saklama süresi'),
                    subtitle: const Text(
                        'Bakım ve analiz geçmişi için. Devam eden uyku korunur.'),
                    trailing: DropdownButton<int>(
                        value: value.historyRetentionDays,
                        items: [
                          for (final days in UserSettings.retentionChoices)
                            DropdownMenuItem(
                                value: days, child: Text('$days gün'))
                        ],
                        onChanged: (days) async {
                          if (days == null) return;
                          await perform(context, () async {
                            await ref.read(settingsRepositoryProvider).save(
                                value.copyWith(historyRetentionDays: days));
                            ref.invalidate(settingsProvider);
                            ref.invalidate(careEntriesProvider);
                            ref.invalidate(historyProvider);
                          });
                        })),
                const Divider(),
                const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.lock_outline),
                    title: Text('Verileriniz bu cihazda'),
                    subtitle: Text(
                        'Profil, bakım ve analiz kayıtları şifreli depoda tutulur. Ham ses analizden sonra bellekten temizlenir.')),
                const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.info_outline),
                    title: Text('Analiz ne yapar?'),
                    subtitle: Text(
                        'Kaydın bebek ağlamasına benzeyip benzemediğini değerlendirir. Ağlamanın nedenini veya bir hastalığı belirlemez.')),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                    onPressed: () async {
                      if (!await confirmDeletion(context,
                              'Bu cihazdaki tüm veriler silinsin mi?') ||
                          !context.mounted) {
                        return;
                      }
                      final ok = await perform(context, () async {
                        await ref
                            .read(privacyRepositoryProvider)
                            .eraseAllLocalData();
                        ref.invalidate(settingsProvider);
                        ref.invalidate(careEntriesProvider);
                        ref.invalidate(historyProvider);
                        ref.invalidate(babyProfileProvider);
                      });
                      if (ok && context.mounted) context.go('/onboarding');
                    },
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: const Text('Tüm yerel verilerimi sil')),
                const SizedBox(height: 24),
                const SafetyNotice(compact: true),
              ]));
}
