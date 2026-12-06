import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warpscout_x/account_store.dart';
import 'package:warpscout_x/core.dart' as core;
import 'package:warpscout_x/profile_io.dart';
import 'package:warpscout_x/scout.dart';

void main() {
  test(
    'Reads a short in-memory picker file and rejects oversized input',
    () async {
      final bytes = Uint8List.fromList(utf8.encode('{"ipv4":"192.0.2.2"}'));
      expect(await readAccountFile(XFile.fromData(bytes)), bytes);
      await expectLater(
        readAccountFile(XFile.fromData(Uint8List(65537))),
        throwsFormatException,
      );
    },
  );

  test('Imports, restores, exports and removes a local account', () async {
    final folder = await Directory.systemTemp.createTemp('warpscout-test-');
    final store = AccountStore(directory: () async => folder);
    addTearDown(() => folder.delete(recursive: true));
    addTearDown(core.clearAccount);
    final data = jsonEncode({
      'private_key': base64Encode(List.filled(32, 1)),
      'peer_public_key': base64Encode(List.filled(32, 2)),
      'ipv4': '192.0.2.2',
    });

    final first = Scout(storage: store);
    addTearDown(first.dispose);
    await first.importAccount(Uint8List.fromList(utf8.encode(data)));
    expect(first.saved, isTrue);
    expect(utf8.decode((await store.read())!), data);
    if (Platform.isLinux) {
      final mode = (await File('${folder.path}/warp-account.json').stat()).mode;
      expect(mode & 0x1ff, 0x180);
    }

    core.clearAccount();
    final reopened = Scout(storage: store);
    addTearDown(reopened.dispose);
    await reopened.restore();
    expect(reopened.hasAccount, isTrue);
    expect(reopened.accountData(), data);

    await reopened.remove();
    expect(reopened.accountData(), isNull);
    expect(await store.read(), isNull);
  });
}
