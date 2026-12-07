import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'core.dart' as core;

Future<Directory> applicationDataDirectory() async {
  if (!Platform.isIOS) return getApplicationSupportDirectory();
  final path = core.iosAccountSupportPath();
  if (path == null) {
    throw const FileSystemException(
      'Application support directory unavailable',
    );
  }
  return Directory(path);
}

class AccountStore {
  const AccountStore({this.directory = applicationDataDirectory});

  final Future<Directory> Function() directory;

  Future<File> _file() async {
    final folder = await directory();
    return File('${folder.path}${Platform.pathSeparator}warp-account.json');
  }

  Future<Uint8List?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    final bytes = BytesBuilder();
    await for (final chunk in file.openRead(0, 65537)) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<void> write(String data) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final staging = await file.parent.createTemp('.account-');
    final staged = File('${staging.path}${Platform.pathSeparator}account.json');
    try {
      await staged.writeAsString(data, flush: true);
      if (Platform.isLinux) {
        final mode = await Process.run('chmod', ['600', staged.path]);
        if (mode.exitCode != 0) {
          throw const FileSystemException('Could not set account permissions');
        }
      }
      await staged.rename(file.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<void> delete() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  }
}
