import 'package:flutter_test/flutter_test.dart';
import 'package:qaq_app/src/connector/ischool_plus_connector.dart';
import 'package:qaq_app/src/task/iplus/iplus_system_task.dart';

void main() {
  Future<(IPlusReturnStatus, int)> run(List<IPlusReturnStatus> statuses) async {
    var calls = 0;
    final value = await IPlusSystemTask<void>(
      'test',
    ).fetchWithSession<int>(() async => ReturnWithStatus<int>()..status = statuses[calls++]);
    return (value.status, calls);
  }

  test('retries a failed fetch once', () async {
    expect(await run([IPlusReturnStatus.fail, IPlusReturnStatus.success]), (IPlusReturnStatus.success, 2));
  });

  test('gives up after the second failure', () async {
    expect(await run([IPlusReturnStatus.fail, IPlusReturnStatus.fail]), (IPlusReturnStatus.fail, 2));
  });

  test('does not retry success or a missing course', () async {
    expect(await run([IPlusReturnStatus.success]), (IPlusReturnStatus.success, 1));
    expect(await run([IPlusReturnStatus.noPermission]), (IPlusReturnStatus.noPermission, 1));
  });
}
