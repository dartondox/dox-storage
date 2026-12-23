import 'dart:async';
import 'dart:io';

import 'package:dox_storage/dox_storage.dart';
import 'package:dox_storage/src/drivers/helper_queue.dart';
import 'package:dox_storage/src/drivers/local_folder_reader.dart';
import 'package:test/test.dart';

/// The recursive listing before the helper isolate: one stream of the whole
/// tree. Awaited to its end, so it is safe here.
Future<List<String>> oldKeys(String root) async {
  List<String> keys = <String>[];
  await for (FileSystemEntity entity in Directory(
    root,
  ).list(recursive: true, followLinks: false)) {
    if (entity is File) keys.add(entity.path.substring(root.length + 1));
  }
  return keys;
}

void main() {
  late Directory dir;
  late LocalDriver disk;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('list-helpers-');
    disk = LocalDriver(LocalDriverConfig(root: dir.path));
    // files and folders mixed on each level
    for (String folder in <String>['', 'a/', 'a/b/', 'a/b/c/', 'd/', 'd/e/']) {
      for (int i = 0; i < 12; i++) {
        File('${dir.path}/${folder}f$i').createSync(recursive: true);
        Directory('${dir.path}/${folder}g$i').createSync();
        File('${dir.path}/${folder}g$i/h').createSync();
      }
    }
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> keys(ListOptions options) async {
    ListResult result = await disk.listAll('', options);
    return <String>[for (DriveEntry e in result.objects) e.key];
  }

  // The order comes from the file system, so it is not a fixed list here.
  // `listAll` sorts the result, so this asks the reader.
  test('a recursive read keeps the order of the old one', () async {
    List<String> expected = await oldKeys(dir.path);
    expect(expected.length, 6 * 24);
    List<DriveEntry> read = await LocalFolderReader(
      dir.path,
      hideTemp: false,
    ).entries(dir.path, recursive: true);
    expect(<String>[for (DriveEntry e in read) e.key], expected);
  }, testOn: '!windows');

  test('50 calls at once give the right results, with 2 helpers', () async {
    ListOptions all = const ListOptions(recursive: true);
    ListOptions flat = const ListOptions();
    List<String> deep = await keys(all);
    List<String> top = await keys(flat);
    List<int> running = <int>[];
    Timer watch = Timer.periodic(
      const Duration(milliseconds: 1),
      (_) => running.add(LocalFolderReader.helpers.running),
    );
    List<List<String>> results = await Future.wait(<Future<List<String>>>[
      for (int i = 0; i < 50; i++) keys(i.isEven ? all : flat),
    ]);
    watch.cancel();
    for (int i = 0; i < 50; i++) {
      expect(results[i], i.isEven ? deep : top, reason: 'call $i');
    }
    expect(running, contains(2));
    expect(running.every((int n) => n <= 2), isTrue);
    expect(LocalFolderReader.helpers.running, 0);
  });

  test('HelperQueue starts in order, and an error frees the place', () async {
    HelperQueue queue = HelperQueue(2);
    List<int> started = <int>[];
    int now = 0, most = 0;
    Future<int> task(int i) => queue.run(() async {
      started.add(i);
      if (++now > most) most = now;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      now--;
      if (i % 3 == 0) throw StateError('task $i');
      return i;
    });
    List<Object> results = await Future.wait(<Future<Object>>[
      for (int i = 0; i < 20; i++)
        task(i).then<Object>((int v) => v, onError: (Object e) => '$e'),
    ]);
    expect(results, <Object>[
      for (int i = 0; i < 20; i++) i % 3 == 0 ? 'Bad state: task $i' : i,
    ]);
    expect(started, List<int>.generate(20, (int i) => i));
    expect(most, 2);
    expect(queue.running, 0);
  });
}
