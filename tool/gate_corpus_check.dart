// Measures CryAcousticGate against real corpus audio.
//
// The unit tests use synthesised tones, which prove the pitch logic but say
// nothing about whether a real newborn recorded on a real phone survives the
// gate. That is the failure that matters most here: rejecting a genuine cry
// leaves a parent with no answer at all.
//
// Usage:
//   dart run tool/gate_corpus_check.dart <fixture-dir>
//
// where <fixture-dir> holds cry/ and not_cry/ subdirectories of 16 kHz mono
// int16 WAV files, as produced by ml/scripts/export_gate_fixtures.py.

import 'dart:io';
import 'dart:typed_data';

import 'package:babysense_ai/services/cry_acoustic_gate.dart';

/// Minimal RIFF reader for the canonical 16 kHz mono PCM_16 layout.
Int16List readWav(File file) {
  final bytes = file.readAsBytesSync();
  final view = ByteData.sublistView(bytes);

  if (bytes.length < 12 ||
      String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
      String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
    throw FormatException('${file.path} is not a RIFF/WAVE file');
  }

  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final size = view.getUint32(offset + 4, Endian.little);
    final body = offset + 8;
    if (id == 'data') {
      final end = (body + size).clamp(0, bytes.length);
      final count = (end - body) ~/ 2;
      final samples = Int16List(count);
      for (var index = 0; index < count; index++) {
        samples[index] = view.getInt16(body + index * 2, Endian.little);
      }
      return samples;
    }
    offset = body + size + (size.isOdd ? 1 : 0);
  }
  throw FormatException('${file.path} has no data chunk');
}

({
  int total,
  int accepted,
  Map<String, int> reasons,
  List<double> medianF0,
  List<String> rejected,
  List<String> rows,
}) scan(
  Directory directory,
  CryAcousticGate gate,
) {
  final reasons = <String, int>{};
  final medianF0 = <double>[];
  final rejected = <String>[];
  final rows = <String>[];
  var total = 0;
  var accepted = 0;

  final files = directory
      .listSync()
      .whereType<File>()
      .where((file) => file.path.toLowerCase().endsWith('.wav'))
      .toList()
    ..sort((left, right) => left.path.compareTo(right.path));

  for (final file in files) {
    final Int16List samples;
    try {
      samples = readWav(file);
    } on FormatException catch (error) {
      stderr.writeln('  skipped: $error');
      continue;
    }
    final result = gate.evaluate(samples);
    final name = file.uri.pathSegments.last;
    total++;
    if (result.isInfantLike) {
      accepted++;
    } else {
      rejected.add('$name  $result');
    }
    rows.add(
      '$name,${result.isInfantLike},${result.reason.name},'
      '${result.medianF0Hz?.toStringAsFixed(2) ?? ''}',
    );
    reasons[result.reason.name] = (reasons[result.reason.name] ?? 0) + 1;
    final f0 = result.medianF0Hz;
    if (f0 != null) medianF0.add(f0);
  }

  return (
    total: total,
    accepted: accepted,
    reasons: reasons,
    medianF0: medianF0,
    rejected: rejected,
    rows: rows,
  );
}

String percentiles(List<double> values) {
  if (values.isEmpty) return 'n/a';
  final sorted = [...values]..sort();
  double at(double fraction) =>
      sorted[(sorted.length * fraction).floor().clamp(0, sorted.length - 1)];
  return 'p5=${at(.05).toStringAsFixed(0)} '
      'p25=${at(.25).toStringAsFixed(0)} '
      'med=${at(.5).toStringAsFixed(0)} '
      'p75=${at(.75).toStringAsFixed(0)} '
      'p95=${at(.95).toStringAsFixed(0)}';
}

void main(List<String> arguments) {
  if (arguments.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/gate_corpus_check.dart <fixture-dir> [csv-out]',
    );
    exitCode = 64;
    return;
  }

  const gate = CryAcousticGate();
  final root = Directory(arguments.first);
  final results = <String, List<double>>{};

  // Optional per-clip export so the learned gate's verdicts can be joined
  // against these. The number that matters is how often *both* gates reject a
  // real cry, and neither runtime can measure that alone.
  final csvPath = arguments.length > 1 ? arguments[1] : null;
  final csv = StringBuffer('label,file,accepted,reason,medianF0Hz\n');

  for (final label in ['cry', 'not_cry']) {
    final directory = Directory('${root.path}/$label');
    if (!directory.existsSync()) {
      stderr.writeln('missing $label directory in ${root.path}');
      continue;
    }
    final summary = scan(directory, gate);
    if (summary.total == 0) {
      stdout.writeln('$label: no clips');
      continue;
    }
    final rate = summary.accepted / summary.total;
    final verdict = label == 'cry' ? 'accepted' : 'accepted (false positives)';
    stdout.writeln(
      '$label: ${summary.accepted}/${summary.total} $verdict '
      '= ${(rate * 100).toStringAsFixed(1)}%',
    );
    final sorted = summary.reasons.entries.toList()
      ..sort((left, right) => right.value.compareTo(left.value));
    for (final entry in sorted) {
      stdout.writeln('    ${entry.key}: ${entry.value}');
    }
    stdout.writeln('    median F0 Hz: ${percentiles(summary.medianF0)}');
    // Every rejected cry is a parent left without an answer, so name them
    // rather than reporting only an aggregate that hides which clips fail.
    if (label == 'cry' && summary.rejected.isNotEmpty) {
      stdout.writeln('    rejected cries:');
      for (final entry in summary.rejected) {
        stdout.writeln('      $entry');
      }
    }
    results[label] = summary.medianF0;
    for (final row in summary.rows) {
      csv.writeln('$label,$row');
    }
  }

  if (csvPath != null) {
    File(csvPath).writeAsStringSync(csv.toString());
    stdout.writeln('\nPer-clip verdicts written to $csvPath');
  }

  // A pitch floor is a trade: every hertz of headroom for a low-pitched cry is
  // also headroom for an adult voice. Print the curve rather than guessing.
  final cry = results['cry'];
  final notCry = results['not_cry'];
  if (cry != null && notCry != null && cry.isNotEmpty && notCry.isNotEmpty) {
    stdout.writeln('\nminMedianF0Hz sweep (voiced clips only):');
    stdout.writeln('  floor   cry kept   not_cry kept');
    for (final floor in [200, 225, 250, 275, 300, 325, 350]) {
      final kept = cry.where((value) => value >= floor).length / cry.length;
      final leaked =
          notCry.where((value) => value >= floor).length / notCry.length;
      stdout.writeln(
        '  ${floor.toString().padLeft(5)}   '
        '${(kept * 100).toStringAsFixed(1).padLeft(8)}%   '
        '${(leaked * 100).toStringAsFixed(1).padLeft(12)}%',
      );
    }
  }
}
