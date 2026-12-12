import 'dart:async';
import 'dart:typed_data';
import 'dart:math';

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

  void dispose() {
    pcmSamples.fillRange(0, pcmSamples.length, 0);
  }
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
  bool _cancelled = false;
  bool _active = false;
  void Function(double level)? onLevel;

  Future<void> cancel() async {
    _cancelled = true;
    if (_active) await _recorder.stop();
  }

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
    if (_active) {
      throw const AudioCaptureException('Bir kayıt zaten devam ediyor.');
    }
    if (!await hasPermission()) {
      throw const AudioCaptureException('Mikrofon izni verilmedi.');
    }
    if (await _recorder.isRecording()) {
      await _recorder.stop();
    }

    final chunks = <Uint8List>[];
    _cancelled = false;
    _active = true;
    StreamSubscription<Uint8List>? subscription;
    Object? streamError;
    final totalMilliseconds = durationSeconds * 1000;
    final stopwatch = Stopwatch();

    try {
      final stream = await _recorder.startStream(_recordConfig);
      subscription = stream.listen((bytes) {
        chunks.add(bytes);
        final data = ByteData.sublistView(bytes);
        double sum = 0;
        for (var i = 0; i + 1 < bytes.length; i += 2) {
          final sample = data.getInt16(i, Endian.little) / 32768;
          sum += sample * sample;
        }
        if (bytes.length >= 2) {
          onLevel?.call((sqrt(sum / (bytes.length ~/ 2)) * 8).clamp(0.0, 1.0));
        }
      }, onError: (Object error) => streamError = error);
      // Native microphone initialization must not consume the recording time.
      stopwatch.start();
      while (!_cancelled &&
          streamError == null &&
          stopwatch.elapsedMilliseconds < totalMilliseconds) {
        onProgress?.call(
          (stopwatch.elapsedMilliseconds / totalMilliseconds).clamp(0, 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (_cancelled) throw const AudioCaptureCancelled();
      if (streamError != null) {
        throw const AudioCaptureException(
            'Mikrofon bağlantısı kesildi. Tekrar deneyin.');
      }
      onProgress?.call(1);
    } finally {
      try {
        await _recorder.stop();
      } finally {
        await subscription?.cancel();
        _active = false;
        onLevel?.call(0);
        if (_cancelled || streamError != null) {
          for (final bytes in chunks) { bytes.fillRange(0, bytes.length, 0); }
        }
      }
    }

    final byteLength = chunks.fold<int>(0, (sum, chunk) => sum + chunk.length);
    final merged = Uint8List(byteLength);
    var offset = 0;
    for (final chunk in chunks) {
      merged.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
      chunk.fillRange(0, chunk.length, 0);
    }

    final samples = pcmBytesToInt16List(merged);
    merged.fillRange(0, merged.length, 0);
    return CapturedAudioClip(pcmSamples: samples);
  }

  Future<void> dispose() => _recorder.dispose();
}

final class AudioCaptureCancelled implements Exception {
  const AudioCaptureCancelled();
}

final class AudioCaptureException implements Exception {
  const AudioCaptureException(this.message);
  final String message;

  @override
  String toString() => message;
}
