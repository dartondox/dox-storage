import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// An isolate that ends while the local disk reads a folder must not crash
/// the VM (an async `Directory.list()` does). The crash ends the whole
/// process, so the isolates run in one of their own, from a kernel file.
void main() {
  test('an isolate that ends during a listing does not crash', () async {
    Directory temp = Directory.systemTemp.createTempSync('list-end-');
    addTearDown(() => temp.deleteSync(recursive: true));
    String kernel = '${temp.path}/list_app.dill';
    ProcessResult compiled = await Process.run(
      Platform.resolvedExecutable,
      <String>['compile', 'kernel', 'test/support/list_app.dart', '-o', kernel],
    );
    expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    Process app = await Process.start(Platform.resolvedExecutable, <String>[
      kernel,
      '${temp.path}/disk',
      '40',
    ]);
    // a test that times out leaves no process
    addTearDown(() => app.kill(ProcessSignal.sigkill));
    Future<String> out = utf8.decodeStream(app.stdout);
    Future<String> errors = utf8.decodeStream(app.stderr);
    expect(await app.exitCode, 0, reason: '${await out}\n${await errors}');
    expect(await out, contains('rounds done: 40'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
