import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../constants/storage_constants.dart';
import '../types.dart';
import 'helper_queue.dart';

/// Reads the folders of the local disk, each call in a short helper isolate,
/// so the event loop does not wait for a big folder.
///
/// The helper lists with `listSync` on purpose. Never list a folder with the
/// async `Directory.list()`: when the isolate ends while it runs (a `dox
/// serve` reload, the end of a test file), the Dart VM uses memory that is
/// freed, and the process crashes.
///
/// The reader goes to the helper isolate with each call, so it holds only
/// plain values.
class LocalFolderReader {
  /// Shared by all disks of this isolate.
  static final HelperQueue helpers = HelperQueue(2);

  /// Absolute root folder of the disk. Keys are relative to it.
  final String root;

  /// True when the temp files of writes are not listed.
  final bool hideTemp;

  const LocalFolderReader(this.root, {required this.hideTemp});

  /// Everything directly in [path].
  Future<List<FileSystemEntity>> children(String path) {
    return _inHelper(() => Directory(path).listSync());
  }

  /// The files under [path], and with [recursive] false also its folders,
  /// in the order of the file system.
  Future<List<DriveEntry>> entries(String path, {required bool recursive}) {
    return _inHelper(() => _entries(path, recursive));
  }

  /// The [limit] keys from [offset] of the files under [path], in key order,
  /// and true when there are more.
  Future<(List<String>, bool)> page(String path, int offset, int limit) {
    return _inHelper(() => _page(path, offset, limit));
  }

  Future<T> _inHelper<T>(T Function() read) {
    return helpers.run(() => Isolate.run(read));
  }

  List<DriveEntry> _entries(String path, bool recursive) {
    List<DriveEntry> entries = <DriveEntry>[];
    _collect(path, recursive, entries);
    return entries;
  }

  /// One folder at a time, so the memory does not hold an object for every
  /// entry of the tree. A sub folder is read when it is found: the order of
  /// `listSync(recursive: true)`.
  void _collect(String path, bool recursive, List<DriveEntry> entries) {
    for (FileSystemEntity entity in Directory(
      path,
    ).listSync(followLinks: false)) {
      if (entity is File) {
        if (_isTempFile(entity.path)) continue;
        entries.add(DriveFile(_key(entity.path)));
      } else if (entity is Directory) {
        if (recursive) {
          _collect(entity.path, recursive, entries);
        } else {
          entries.add(DriveDirectory(_key(entity.path)));
        }
      }
    }
  }

  /// The walk stops after the page. So an early page does not read the
  /// whole tree.
  (List<String>, bool) _page(String path, int offset, int limit) {
    int end = offset + limit;
    int index = 0;
    List<String> keys = <String>[];
    for (String key in _sortedKeys(path)) {
      if (index >= end) return (keys, true);
      if (index >= offset) keys.add(key);
      index++;
    }
    return (keys, false);
  }

  /// Keys of the files under [path], in key order. One folder is read at a
  /// time. A folder sorts as its name plus `/`, because all its keys start
  /// with that: so `a-b` comes before the keys in `a/`.
  Iterable<String> _sortedKeys(String path) sync* {
    List<_Child> children = <_Child>[];
    for (FileSystemEntity entity in Directory(
      path,
    ).listSync(followLinks: false)) {
      String name = p.basename(entity.path);
      if (entity is File) {
        if (!_isTempFile(entity.path)) {
          children.add(_Child(name, entity.path, folder: false));
        }
      } else if (entity is Directory) {
        children.add(_Child('$name/', entity.path, folder: true));
      }
    }
    children.sort(_Child.compare);
    for (_Child child in children) {
      if (child.folder) {
        yield* _sortedKeys(child.path);
      } else {
        yield _key(child.path);
      }
    }
  }

  String _key(String path) {
    return p.split(p.relative(path, from: root)).join('/');
  }

  bool _isTempFile(String path) {
    return hideTemp &&
        p.basename(path).endsWith(StorageConstants.localTempSuffix);
  }
}

/// A file or folder in one folder, for [LocalFolderReader._sortedKeys].
class _Child {
  /// The name, with `/` at the end for a folder.
  final String sortName;
  final String path;
  final bool folder;

  const _Child(this.sortName, this.path, {required this.folder});

  static int compare(_Child a, _Child b) {
    return a.sortName.compareTo(b.sortName);
  }
}
