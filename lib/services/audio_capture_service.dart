import 'dart:async';
import 'dart:typed_data';

import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'audio_signal_metrics.dart';

/// Short-lived PCM buffer captured from the device microphone.
final class CapturedAudioClip {
  CapturedAudioClip({
    required this.pcmSamples,
    this.sampleRateHz = AudioSignalMetrics.sampleRateHz,
  });

  final Int16List pcmSamples;
  final int sampleRateHz;

  int get durationMilliseconds =>
      (pcmSamples.length / sampleRateHz * 1000).round();

  void dispose() {}
}

/// Captures 16 kHz mono PCM for a fixed duration after permission is granted.
abstract interface class AudioCapturePort {
  Future<bool> hasPermission();
  Future<bool> requestPermission();
  Future<CapturedAudioClip> record({
    int durationSeconds,
    void Function(double progress)? onProgress,
  });
}

final class AudioCaptureService implements AudioCapturePort {
  AudioCaptureService({AudioRecorder? recorder})
      : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;
  static const _recordConfig = RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: AudioSignalMetrics.sampleRateHz,
    numChannels: 1,
  );

  @override
  Future<bool> hasPermission() async {
    final fromRecorder = await _recorder.hasPermission();
    if (fromRecorder) return true;
    return Permission.microphone.isGranted;
  }

  @override
  Future<bool> requestPermission() async {
    if (await hasPermission()) return true;
    final status = await Permission.microphone.request();
    return status.isGranted || await _recorder.hasPermission();
  }

  @override
  Future<CapturedAudioClip> record({
    int durationSeconds = 10,
    void Function(double progress)? onProgress,
  }) async {
    if (!await hasPermission()) {
      throw const AudioCaptureException('Mikrofon izni verilmedi.');
    }
    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }

    final chunks = <Uint8List>[];
    final stream = await _recorder.startStream(_recordConfig);
    final subscription = stream.listen(chunks.add);
    final totalMilliseconds = durationSeconds * 1000;
    final stopwatch = Stopwatch()..start();

    try {
      while (stopwatch.elapsedMilliseconds < totalMilliseconds) {
        onProgress?.call(
          (stopwatch.elapsedMilliseconds / totalMilliseconds).clamp(0, 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      onProgress?.call(1);
    } finally {
      await _recorder.stop();
      await subscription.cancel();
    }

    final byteLength =
        chunks.fold<int>(0, (sum, chunk) => sum + chunk.length);
    final merged = Uint8List(byteLength);
    var offset = 0;
    for (final chunk in chunks) {
      merged.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }

    return CapturedAudioClip(
      pcmSamples: pcmBytesToInt16List(merged),
    );
  }

  Future<void> dispose() => _recorder.dispose();
}

final class AudioCaptureException implements Exception {
  const AudioCaptureException(this.message);
  final String message;

  @override
  String toString() => message;
}
