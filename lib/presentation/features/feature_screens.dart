import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../domain/entities/app_models.dart';
import '../shared/widgets.dart';
import 'daily_screens.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});
  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    Future<void>(() async {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final route = await ref.read(launchDestinationProvider.future);
      if (mounted) context.go(route);
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.child_care, size: 72),
            SizedBox(height: 16),
            Text('BabySense AI',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
            SizedBox(height: 24),
            CircularProgressIndicator(),
          ]),
        ),
      );
}

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  var page = 0;
  final controller = PageController();
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  final pages = const [
    (
      'Bebeğinizi daha iyi anlayın',
      'Analiz varsayılan olarak cihazınızda kalır.',
      Icons.privacy_tip_outlined
    ),
    (
      'Önce güvenlik',
      'Sonuçlar bakım önerisi sunar; tıbbi teşhis değildir.',
      Icons.health_and_safety_outlined
    ),
    (
      'Hazırsınız',
      'Mikrofon iznini yalnız analiz başlatırken isteyeceğiz.',
      Icons.mic_none_outlined
    ),
  ];
  Future<void> _next() async {
    if (page < pages.length - 1) {
      await controller.nextPage(
          duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
    } else {
      await ref.read(preferencesRepositoryProvider).completeOnboarding();
      if (mounted) context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    await ref
                        .read(preferencesRepositoryProvider)
                        .completeOnboarding();
                    if (context.mounted) context.go('/login');
                  },
                  child: const Text('Atla'),
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: controller,
                  itemCount: pages.length,
                  onPageChanged: (value) => setState(() => page = value),
                  itemBuilder: (_, index) {
                    final item = pages[index];
                    return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(item.$3, size: 88),
                          const SizedBox(height: 28),
                          Text(item.$1,
                              textAlign: TextAlign.center,
                              style:
                                  Theme.of(context).textTheme.headlineMedium),
                          const SizedBox(height: 12),
                          Text(item.$2,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyLarge),
                          if (index == 1)
                            const Padding(
                                padding: EdgeInsets.only(top: 20),
                                child: SafetyNotice(compact: true)),
                        ]);
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                    pages.length,
                    (index) => Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                              color: index == page
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.grey,
                              shape: BoxShape.circle),
                        )),
              ),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: _next,
                  child: Text(page == pages.length - 1 ? 'Başla' : 'Devam')),
            ]),
          ),
        ),
      );
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final email = TextEditingController(text: 'harun@example.com');
  final password = TextEditingController(text: 'password');
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(authViewModelProvider);
    final backendAuth = ref.watch(backendAuthEnabledProvider);
    return AuthScaffold(
      title: 'Tekrar hoş geldiniz',
      subtitle: 'Bebeğinizin rutinlerini takip etmeye devam edin.',
      fields: [
        TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'E-posta')),
        const SizedBox(height: 12),
        TextField(
            controller: password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Parola')),
        const SizedBox(height: 12),
        backendAuth.when(
          data: (enabled) => enabled
              ? OutlinedButton.icon(
                  onPressed: state.isLoading
                      ? null
                      : () async {
                          if (await ref
                                  .read(authViewModelProvider.notifier)
                                  .signInWithKeycloak() &&
                              context.mounted) {
                            context.go('/home');
                          }
                        },
                  icon: const Icon(Icons.lock_outline),
                  label: Text(
                      state.isLoading ? 'Keycloak...' : 'Keycloak ile giriş'),
                )
              : const SizedBox.shrink(),
          loading: () =>
              const SizedBox(height: 40, child: LinearProgressIndicator()),
          error: (_, __) => const SizedBox.shrink(),
        ),
      ],
      actionLabel: state.isLoading ? 'Giriş yapılıyor...' : 'Giriş yap',
      onAction: state.isLoading
          ? null
          : () async {
              if (await ref
                      .read(authViewModelProvider.notifier)
                      .signIn(email.text, password.text) &&
                  context.mounted) {
                context.go('/home');
              }
            },
      footer: TextButton(
          onPressed: () => context.go('/register'),
          child: const Text('Hesabın yok mu? Kaydol')),
    );
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});
  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final name = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(authViewModelProvider);
    return AuthScaffold(
      title: 'Aileniz için hesap oluşturun',
      subtitle: 'Verileriniz demo ortamında yalnızca bu oturumda tutulur.',
      fields: [
        TextField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Adınız')),
        const SizedBox(height: 12),
        TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'E-posta')),
        const SizedBox(height: 12),
        TextField(
            controller: password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Parola')),
      ],
      actionLabel: state.isLoading ? 'Hesap oluşturuluyor...' : 'Hesap oluştur',
      onAction: state.isLoading
          ? null
          : () async {
              if (await ref
                      .read(authViewModelProvider.notifier)
                      .register(name.text, email.text, password.text) &&
                  context.mounted) {
                context.go('/home');
              }
            },
      footer: const SafetyNotice(compact: true),
    );
  }
}

class AuthScaffold extends StatelessWidget {
  const AuthScaffold(
      {required this.title,
      required this.subtitle,
      required this.fields,
      required this.actionLabel,
      required this.onAction,
      required this.footer,
      super.key});
  final String title, subtitle, actionLabel;
  final List<Widget> fields;
  final VoidCallback? onAction;
  final Widget footer;
  @override
  Widget build(BuildContext context) => Scaffold(
          body: SafeArea(
              child: ListView(padding: const EdgeInsets.all(24), children: [
        const Icon(Icons.child_care, size: 48),
        const SizedBox(height: 32),
        Text(title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(subtitle),
        const SizedBox(height: 28),
        ...fields,
        const SizedBox(height: 24),
        FilledButton(onPressed: onAction, child: Text(actionLabel)),
        const SizedBox(height: 16),
        footer,
      ])));
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baby = ref.watch(babyProfileProvider);
    final notifications = ref.watch(notificationsProvider).valueOrNull ?? [];
    final runtime = ref.watch(analysisRuntimeProvider);
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(
          'Merhaba${baby.valueOrNull == null ? '' : ', ${baby.valueOrNull!.name}’nin ailesi'}',
          style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 6),
      const Text('Bugün bebeğinizin ritmini birlikte takip edelim.'),
      const SizedBox(height: 20),
      const LocalCaptureBadge(),
      const SizedBox(height: 12),
      AnalysisReadyBadge(runtime: runtime),
      const SizedBox(height: 20),
      Card(
          child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Hızlı analiz',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 18)),
                    const SizedBox(height: 8),
                    Text(runtime.isReady
                        ? '8–12 saniyelik örnekle cihaz içi analiz başlatın.'
                        : 'Kayıt alınabilir; model hazır olunca sınıflandırma devreye girer.'),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                        onPressed: () => context.push('/audio-record'),
                        icon: const Icon(Icons.mic_none),
                        label: const Text('Ses analizi başlat')),
                  ]))),
      const SizedBox(height: 20),
      SectionTitle('Son uyarılar',
          action: TextButton(
              onPressed: () => context.go('/notifications'),
              child: const Text('Tümü'))),
      if (notifications.isEmpty)
        const Text('Yeni bildirim yok.')
      else
        ...notifications.take(2).map((item) => ListTile(
            leading: const Icon(Icons.notifications_none),
            title: Text(item.title),
            subtitle: Text(item.body))),
      const SizedBox(height: 12),
      const SafetyNotice(compact: true),
    ]);
  }
}

class MonitoringScreen extends ConsumerWidget {
  const MonitoringScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(monitoringViewModelProvider);
    final session = state.valueOrNull;
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text('İzleme', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      const Text('Canlı izleme, örnek ortam verisi ile simüle edilir.'),
      const SizedBox(height: 24),
      Card(
          child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(children: [
                Icon(
                    session == null
                        ? Icons.sensors_off_outlined
                        : Icons.sensors,
                    size: 56),
                const SizedBox(height: 12),
                Text(session == null ? 'İzleme kapalı' : 'İzleme aktif',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(session == null
                    ? 'Başlattığınızda ortam seviyesi ve örnek uyarılar görünür.'
                    : 'Oturum devam ediyor.'),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: state.isLoading
                        ? null
                        : () async {
                            if (session == null) {
                              final next = await ref
                                  .read(monitoringViewModelProvider.notifier)
                                  .start();
                              if (next != null && context.mounted) {
                                context.push('/live-monitoring/${next.id}');
                              }
                            } else {
                              await ref
                                  .read(monitoringViewModelProvider.notifier)
                                  .stop(session.id);
                            }
                          },
                    child: Text(session == null
                        ? 'İzlemeyi başlat'
                        : 'İzlemeyi durdur')),
              ]))),
    ]);
  }
}

class AudioRecordScreen extends ConsumerWidget {
  const AudioRecordScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(audioRecordViewModelProvider);
    final runtime = ref.watch(analysisRuntimeProvider);
    final remainingSeconds = state.phase == AudioRecordPhase.recording
        ? (10 * (1 - state.recordingProgress)).ceil().clamp(0, 10)
        : 10;

    return PopScope(
        canPop: !state.isBusy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && state.isBusy) {
            ref.read(audioRecordViewModelProvider.notifier).cancel();
          }
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('Ses analizi')),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const LocalCaptureBadge(),
              const SizedBox(height: 12),
              AnalysisReadyBadge(runtime: runtime),
              const SizedBox(height: 20),
              Center(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 132,
                      height: 132,
                      child: CircularProgressIndicator(
                        value: state.phase == AudioRecordPhase.recording
                            ? state.recordingProgress
                            : state.phase == AudioRecordPhase.analysing
                                ? null
                                : 0,
                        strokeWidth: 6,
                      ),
                    ),
                    Icon(
                      state.phase == AudioRecordPhase.recording
                          ? Icons.mic
                          : Icons.mic_none_rounded,
                      size: 72,
                      color: state.phase == AudioRecordPhase.recording
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (state.phase == AudioRecordPhase.recording) ...[
                LinearProgressIndicator(value: state.audioLevel, minHeight: 8),
                const SizedBox(height: 8),
                Text(
                    state.audioLevel < .02
                        ? 'Mikrofon açık • ses bekleniyor'
                        : 'Mikrofon ses alıyor',
                    textAlign: TextAlign.center),
              ],
              Text(
                switch (state.phase) {
                  AudioRecordPhase.recording =>
                    'Kaydediliyor · $remainingSeconds sn kaldı',
                  AudioRecordPhase.analysing => 'Kayıt analiz ediliyor...',
                  AudioRecordPhase.error => 'Kayıt başarısız',
                  AudioRecordPhase.idle => '8–12 saniyelik örnek',
                },
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                state.phase == AudioRecordPhase.recording
                    ? 'Telefonu bebeğe yakın tutun; ortam mümkün olduğunca sakin olsun.'
                    : 'Mikrofon yalnızca bu ekranda açılır. Ham ses cihazda kalır ve analiz sonrası silinir.',
                textAlign: TextAlign.center,
              ),
              if (state.errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  state.errorMessage!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 20),
              const SafetyNotice(compact: true),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: state.isBusy || !runtime.isReady
                    ? null
                    : () async {
                        final record = await ref
                            .read(audioRecordViewModelProvider.notifier)
                            .startAnalysis();
                        if (record != null && context.mounted) {
                          ref.invalidate(historyProvider);
                          context.go('/prediction/${record.id}');
                        }
                      },
                icon: state.isBusy
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.fiber_manual_record),
                label: Text(
                  switch (state.phase) {
                    AudioRecordPhase.recording => 'Kaydediliyor...',
                    AudioRecordPhase.analysing => 'Analiz ediliyor...',
                    _ => 'Kaydı başlat',
                  },
                ),
              ),
              if (state.isBusy)
                TextButton(
                    onPressed: () => ref
                        .read(audioRecordViewModelProvider.notifier)
                        .cancel(),
                    child: const Text('Kaydı iptal et')),
            ],
          ),
        ));
  }
}

class LiveMonitoringScreen extends ConsumerStatefulWidget {
  const LiveMonitoringScreen({required this.sessionId, super.key});
  final String sessionId;
  @override
  ConsumerState<LiveMonitoringScreen> createState() =>
      _LiveMonitoringScreenState();
}

class _LiveMonitoringScreenState extends ConsumerState<LiveMonitoringScreen> {
  StreamSubscription<MonitoringSession>? subscription;
  MonitoringSession? session;
  @override
  void initState() {
    super.initState();
    subscription = ref
        .read(monitoringRepositoryProvider)
        .observe(widget.sessionId)
        .listen((event) => mounted ? setState(() => session = event) : null);
  }

  @override
  void dispose() {
    subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Canlı izleme')),
      body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            const DemoBadge(),
            const Spacer(),
            Icon(Icons.equalizer,
                size: 112, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 20),
            Text('${session?.environmentLevel ?? 28} dB',
                style: Theme.of(context).textTheme.displaySmall),
            const Text('Örnek ortam seviyesi'),
            const Spacer(),
            const Card(
                child: ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('Canlı veri simülasyonu'),
                    subtitle: Text(
                        'Gerçek WebSocket ve cihaz bağlantısı bu aşamada etkin değildir.'))),
            FilledButton.tonal(
                onPressed: () async {
                  await ref
                      .read(monitoringViewModelProvider.notifier)
                      .stop(widget.sessionId);
                  if (context.mounted) context.go('/monitoring');
                },
                child: const Text('İzlemeyi durdur')),
          ])));
}

class PredictionScreen extends ConsumerWidget {
  const PredictionScreen({required this.analysisId, super.key});
  final String analysisId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(historyProvider);
    return FutureBuilder(
      future: ref.read(analysisRepositoryProvider).getById(analysisId),
      builder: (context, snapshot) {
        final record = snapshot.data;
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: AppLoading());
        }
        if (snapshot.hasError || record == null) {
          return Scaffold(
              appBar: AppBar(title: const Text('Kayıt bulunamadı')),
              body: Center(
                  child: TextButton(
                      onPressed: () => context.go('/history'),
                      child: const Text('Geçmişe dön'))));
        }
        final analysis = record.analysis;
        final repository = ref.read(analysisRepositoryProvider);
        final existingFeedback = repository.feedbackFor(analysisId);
        return Scaffold(
            appBar: AppBar(title: const Text('Analiz sonucu')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              if (analysis.isDemo)
                const DemoBadge()
              else
                const LocalCaptureBadge(),
              const SizedBox(height: 22),
              Text(analysis.resultHeading,
                  style: Theme.of(context).textTheme.titleMedium),
              Text(analysis.label,
                  style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 8),
              const Text('Ses değerlendirmesi ağlamanın nedenini belirlemez.'),
              if (analysis.recordingDetails != null) ...[
                const SizedBox(height: 16),
                Text(
                    'Kayıt: ${(analysis.recordingDetails!.durationMilliseconds / 1000).toStringAsFixed(1)} saniye'),
                if (analysis.recordingDetails!.clippingRatio > .05)
                  const Text('Ses aşırı yüksek; biraz uzaktan tekrar deneyin.'),
              ],
              if (analysis.recordingNoiseNote != null) ...[
                const SizedBox(height: 12),
                Card(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: ListTile(
                    leading: const Icon(Icons.graphic_eq),
                    title: Text(analysis.recordingNoiseNote!),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Text('Deneyebileceğiniz adımlar',
                  style: Theme.of(context).textTheme.titleLarge),
              ...analysis.advice.map((text) => ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(text))),
              const SizedBox(height: 12),
              const SafetyNotice(),
              const SizedBox(height: 12),
              FilledButton.tonal(
                  onPressed: () => context.go('/diary'),
                  child: const Text('Bakım günlüğünü aç')),
              TextButton(
                  onPressed: () => context.push('/audio-record'),
                  child: const Text('Tekrar kontrol et')),
              const SizedBox(height: 16),
              Text(
                analysis.isCryDetection
                    ? 'Bu sonuç doğru muydu?'
                    : 'Bu öneri yardımcı oldu mu?',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (existingFeedback != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    existingFeedback
                        ? 'Geri bildiriminiz: Evet'
                        : 'Geri bildiriminiz: Hayır',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              else
                Wrap(spacing: 8, children: [
                  OutlinedButton(
                    onPressed: () async {
                      await repository.submitFeedback(analysisId, true);
                      ref.invalidate(historyProvider);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text('Geri bildiriminiz kaydedildi.')),
                        );
                      }
                    },
                    child: const Text('Evet'),
                  ),
                  OutlinedButton(
                    onPressed: () async {
                      await repository.submitFeedback(analysisId, false);
                      ref.invalidate(historyProvider);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text('Geri bildiriminiz kaydedildi.')),
                        );
                      }
                    },
                    child: const Text('Hayır'),
                  ),
                ]),
            ]));
      },
    );
  }
}

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(historyProvider);
    return history.when(
      loading: () => const AppLoading(),
      error: (_, __) => const Center(child: Text('Geçmiş yüklenemedi.')),
      data: (records) => ListView(padding: const EdgeInsets.all(20), children: [
        Text('Geçmiş', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text('Bu cihazdaki analiz sonuçları.'),
        const SizedBox(height: 20),
        if (records.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                      'Henüz analiz yok. Ana sayfadan bir ses örneği başlatın.')))
        else
          ...records.map((record) => Card(
                  child: ListTile(
                leading: const Icon(Icons.graphic_eq),
                title: Text(record.analysis.label),
                subtitle: Text(
                    '${dateLabel(record.analysis.createdAt)} ${timeLabel(record.analysis.createdAt)}'
                    '${record.analysis.wasRecordedInNoise ? ' · gürültülü ortam' : ''}'),
                trailing: IconButton(
                    tooltip: 'Analizi sil',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      if (!await confirmDeletion(
                              context, 'Bu analiz silinsin mi?') ||
                          !context.mounted) {
                        return;
                      }
                      await perform(context, () async {
                        await ref
                            .read(analysisRepositoryProvider)
                            .deleteRecord(record.id);
                        ref.invalidate(historyProvider);
                      });
                    }),
                onTap: () => context.push('/prediction/${record.id}'),
              ))),
      ]),
    );
  }
}

class BabyProfileScreen extends ConsumerStatefulWidget {
  const BabyProfileScreen({super.key});
  @override
  ConsumerState<BabyProfileScreen> createState() => _BabyProfileScreenState();
}

class _BabyProfileScreenState extends ConsumerState<BabyProfileScreen> {
  final name = TextEditingController();
  final notes = TextEditingController();
  @override
  void dispose() {
    name.dispose();
    notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(babyProfileProvider);
    return profile.when(
      loading: () => const Scaffold(body: AppLoading()),
      error: (_, __) =>
          const Scaffold(body: Center(child: Text('Profil yüklenemedi.'))),
      data: (value) {
        if (name.text.isEmpty) {
          name.text = value.name;
          notes.text = value.notes;
        }
        return Scaffold(
            appBar: AppBar(title: const Text('Bebek profili')),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              CircleAvatar(
                radius: 36,
                child: Text(value.name.substring(0, 1).toUpperCase()),
              ),
              const SizedBox(height: 20),
              TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Bebeğin adı')),
              const SizedBox(height: 14),
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Doğum tarihi'),
                  subtitle: Text(
                      '${value.birthDate.day}.${value.birthDate.month}.${value.birthDate.year}'),
                  leading: const Icon(Icons.cake_outlined)),
              TextField(
                  controller: notes,
                  maxLines: 3,
                  decoration:
                      const InputDecoration(labelText: 'Bakım notları')),
              const SizedBox(height: 20),
              FilledButton(
                  onPressed: () async {
                    await ref.read(babyRepositoryProvider).saveProfile(
                        value.copyWith(name: name.text, notes: notes.text));
                    ref.invalidate(babyProfileProvider);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Profil kaydedildi.')));
                    }
                  },
                  child: const Text('Kaydet')),
            ]));
      },
    );
  }
}

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifications = ref.watch(notificationsProvider);
    return notifications.when(
      loading: () => const AppLoading(),
      error: (_, __) => const Center(child: Text('Bildirimler yüklenemedi.')),
      data: (items) => ListView(padding: const EdgeInsets.all(20), children: [
        SectionTitle('Bildirimler',
            action: TextButton(
                onPressed: () async {
                  await ref.read(notificationRepositoryProvider).markAllRead();
                  ref.invalidate(notificationsProvider);
                },
                child: const Text('Tümünü oku'))),
        const SizedBox(height: 8),
        if (items.isEmpty)
          const Text('Bildirim yok.')
        else
          ...items.map((item) => Card(
                  child: ListTile(
                leading: Icon(item.severity == NotificationSeverity.critical
                    ? Icons.warning_amber
                    : Icons.notifications_none),
                title: Text(item.title,
                    style: item.isRead
                        ? null
                        : const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(item.body),
                onTap: () => context.go('/monitoring'),
              ))),
      ]),
    );
  }
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    return settings.when(
      loading: () => const AppLoading(),
      error: (_, __) => const Center(child: Text('Ayarlar yüklenemedi.')),
      data: (value) => ListView(padding: const EdgeInsets.all(20), children: [
        Text('Ayarlar', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        SwitchListTile(
          value: value.notificationsEnabled,
          title: const Text('Bildirimler'),
          subtitle: const Text('İzleme uyarıları ve hatırlatmalar'),
          onChanged: (next) async {
            await ref
                .read(settingsRepositoryProvider)
                .save(value.copyWith(notificationsEnabled: next));
            ref.invalidate(settingsProvider);
          },
        ),
        SwitchListTile(
          value: value.researchConsent,
          title: const Text('Araştırma geri bildirimi'),
          subtitle: const Text(
              'Kapalı. Açmak ses kaydı göndermez; üretimde ayrıca açık rıza istenir.'),
          onChanged: (next) async {
            await ref
                .read(settingsRepositoryProvider)
                .save(value.copyWith(researchConsent: next));
            ref.invalidate(settingsProvider);
          },
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.auto_delete_outlined),
          title: const Text('Geçmiş saklama süresi'),
          subtitle: const Text(
              'Bu süreden eski analizler cihazdan otomatik silinir.'),
          trailing: DropdownButton<int>(
            value: value.historyRetentionDays,
            onChanged: (next) async {
              if (next == null) return;
              await ref
                  .read(settingsRepositoryProvider)
                  .save(value.copyWith(historyRetentionDays: next));
              ref.invalidate(settingsProvider);
              ref.invalidate(historyProvider);
            },
            items: [
              for (final days in UserSettings.retentionChoices)
                DropdownMenuItem(value: days, child: Text('$days gün')),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.privacy_tip_outlined),
          title: const Text('Gizlilik ve KVKK'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(
              title: const Text('Gizlilik'),
              content: Text(
                'Ham ses kaydı cihazdan çıkmaz ve analizden sonra saklanmaz.\n\n'
                'Analiz geçmişi, geri bildirimleriniz ve bebek profili cihazın '
                'donanım destekli şifreli deposunda tutulur.\n\n'
                'Geçmiş ${value.historyRetentionDays} gün sonra otomatik silinir; '
                'aşağıdaki "Tüm verilerimi sil" ile her şeyi anında kaldırabilirsiniz.',
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Kapat'))
              ],
            ),
          ),
        ),
        ListTile(
          leading: Icon(Icons.delete_forever_outlined,
              color: Theme.of(context).colorScheme.error),
          title: Text('Tüm verilerimi sil',
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
          subtitle: const Text(
              'Geçmiş, geri bildirim, profil ve ayarlar geri alınamaz biçimde silinir.'),
          onTap: () => _confirmErase(context, ref),
        ),
        ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Çıkış yap'),
            onTap: () async {
              await ref.read(authRepositoryProvider).signOut();
              if (context.mounted) context.go('/login');
            }),
      ]),
    );
  }

  /// Two-step on purpose: erasure is irreversible and unwinds onboarding too,
  /// so a mis-tap on a phone held in one hand must not be enough to trigger it.
  Future<void> _confirmErase(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Tüm verileriniz silinsin mi?'),
        content: const Text(
          'Analiz geçmişi, geri bildirimler, bebek profili, hesap bilgisi ve '
          'ayarlar bu cihazdan kalıcı olarak silinir. Bu işlem geri alınamaz.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Vazgeç')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Kalıcı olarak sil'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await ref.read(privacyRepositoryProvider).eraseAllLocalData();
    ref.invalidate(settingsProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(babyProfileProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Tüm yerel verileriniz silindi.')),
    );
    context.go('/onboarding');
  }
}

class PremiumScreen extends ConsumerWidget {
  const PremiumScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subscription = ref.watch(subscriptionProvider);
    return subscription.when(
      loading: () => const Scaffold(body: AppLoading()),
      error: (_, __) =>
          const Scaffold(body: Center(child: Text('Plan yüklenemedi.'))),
      data: (value) => Scaffold(
          appBar: AppBar(title: const Text('BabySense Premium')),
          body: ListView(padding: const EdgeInsets.all(20), children: [
            Icon(Icons.workspace_premium_outlined,
                size: 72, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(value.planName,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 24),
            const Card(
                child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Premium ile',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                          SizedBox(height: 10),
                          Text(
                              '• Gelişmiş geçmiş özetleri\n• Bakım verenlerle paylaşım\n• Öncelikli deneysel özellikler'),
                        ]))),
            const SizedBox(height: 20),
            FilledButton(
                onPressed: value.isPremium
                    ? null
                    : () async {
                        await ref
                            .read(premiumRepositoryProvider)
                            .activateMockPremium();
                        ref.invalidate(subscriptionProvider);
                      },
                child: Text(value.isPremium
                    ? 'Premium aktif'
                    : 'Demo Premium’u etkinleştir')),
            const SizedBox(height: 8),
            const Text(
                'Ödeme alınmaz; bu ekran yalnız abonelik akışının mock sürümüdür.',
                textAlign: TextAlign.center),
          ])),
    );
  }
}
