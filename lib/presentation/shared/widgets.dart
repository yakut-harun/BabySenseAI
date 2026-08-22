import 'package:flutter/material.dart';

import '../../domain/safety_content.dart';
import '../../services/analysis_runtime.dart';

class SafetyNotice extends StatelessWidget {
  const SafetyNotice({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Önce güvenlik',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(compact ? 'Bu uygulama tıbbi tanı koymaz.' : medicalDisclaimer),
              if (!compact) ...[
                const SizedBox(height: 8),
                Text(redFlagAction),
              ],
            ],
          ),
        ),
      );
}

class LocalCaptureBadge extends StatelessWidget {
  const LocalCaptureBadge({super.key});
  @override
  Widget build(BuildContext context) => Chip(
        avatar: const Icon(Icons.mic, size: 18),
        label: const Text('Cihaz içi kayıt'),
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      );
}

class AnalysisReadyBadge extends StatelessWidget {
  const AnalysisReadyBadge({required this.runtime, super.key});
  final AnalysisRuntime runtime;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              runtime.isLoading
                  ? Icons.hourglass_top_outlined
                  : runtime.isReady
                      ? Icons.psychology_outlined
                      : Icons.info_outline,
              color: runtime.isLoading
                  ? colors.primary
                  : runtime.isReady
                      ? colors.primary
                      : colors.error,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    runtime.statusLabel,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (runtime.detailMessage != null) ...[
                    const SizedBox(height: 4),
                    Text(runtime.detailMessage!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DemoBadge extends StatelessWidget {
  const DemoBadge({super.key});
  @override
  Widget build(BuildContext context) => Chip(
        avatar: const Icon(Icons.science_outlined, size: 18),
        label: const Text('Demo · simülasyon'),
        backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
      );
}

class AppLoading extends StatelessWidget {
  const AppLoading({super.key});
  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator());
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action});
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.titleLarge),
          ),
          if (action != null) action!,
        ],
      );
}
