import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/analysis_runtime.dart';
import '../services/audio_capture_service.dart';
import '../services/capture_audio_analysis_service.dart';
import '../services/ml_bootstrap.dart';
import 'app.dart';
import 'providers.dart';

/// Shows the UI immediately, then wires ML providers once assets finish loading.
class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key});

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  late CaptureAudioAnalysisService _analysisService;
  late AnalysisRuntime _runtime;
  final _capture = AudioCaptureService();

  @override
  void initState() {
    super.initState();
    _analysisService = CaptureAudioAnalysisService(
      capture: _capture,
    );
    _runtime = AnalysisRuntime.loading();
    unawaited(_loadMl());
  }

  Future<void> _loadMl() async {
    final result = await loadMlComponents();
    if (!mounted) return;
    setState(() {
      _analysisService = CaptureAudioAnalysisService(
        capture: _capture,
        featureExtractor: result.featureExtractor,
        classifier: result.classifier,
        cryGate: result.cryGate,
      );
      _runtime = AnalysisRuntime(
        featureExtractorReady: result.featureExtractor != null,
        classifierReady: result.classifier != null,
        cryGateReady: result.cryGate != null,
        modelVersion: result.cryGate?.modelVersion,
        loadError: result.loadError,
      );
    });
  }

  @override
  void dispose() {
    unawaited(_capture.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        captureAudioAnalysisServiceProvider.overrideWithValue(_analysisService),
        analysisRuntimeProvider.overrideWithValue(_runtime),
      ],
      child: const SyncLifecycleWrapper(child: BabySenseApp()),
    );
  }
}
