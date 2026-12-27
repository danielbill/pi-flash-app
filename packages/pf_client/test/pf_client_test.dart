import 'package:pf_client/pf_client.dart';
import 'package:test/test.dart';

void main() {
  test('契约版本占位可读', () {
    expect(pfClientContractVersion, 'v0-draft');
  });
}
