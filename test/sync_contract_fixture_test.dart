import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:babysense_ai/services/sync_contract_fixture.dart';

void main() {
  test('the committed payload fixture matches what the app would send', () {
    // backend/tests/test_sync_contract_fixture.py validates this same file
    // against the pydantic contract. If the fixture is stale, that test is
    // checking a payload the app no longer sends, which is exactly how the
    // notCry/not_cry mismatch reached a phone.
    final file = File('backend/tests/fixtures/on_device_payloads.json');

    expect(
      file.existsSync(),
      isTrue,
      reason: 'run: dart run tool/dump_sync_contract_fixture.dart',
    );
    expect(
      file.readAsStringSync().replaceAll('\r\n', '\n'),
      onDeviceResultContractFixture(),
      reason: 'fixture is stale; run '
          'dart run tool/dump_sync_contract_fixture.dart',
    );
  });
}
