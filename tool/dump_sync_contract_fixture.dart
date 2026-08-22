// Regenerates the device -> API payload fixture the backend contract test reads.
//
// Usage:
//   dart run tool/dump_sync_contract_fixture.dart
//
// test/sync_contract_fixture_test.dart fails when the committed file is stale,
// so run this after changing onDeviceResultPayload.

import 'dart:io';

import 'package:babysense_ai/services/sync_contract_fixture.dart';

void main() {
  final file = File('backend/tests/fixtures/on_device_payloads.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(onDeviceResultContractFixture());
  stdout.writeln('Wrote ${file.path}');
}
