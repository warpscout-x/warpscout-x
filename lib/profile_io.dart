import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'notice.dart';
import 'settings_store.dart';

Future<Uint8List?> selectAccount() =>
    _selectJson(65536, NoticeCode.accountFileSize);

Future<Uint8List?> selectSettings() =>
    _selectJson(settingsFileLimit, NoticeCode.settingsFileSize);

Future<Uint8List?> _selectJson(int limit, NoticeCode tooLarge) async {
  final file = await openFile(
    acceptedTypeGroups: [
      const XTypeGroup(
        label: 'JSON',
        extensions: ['json'],
        mimeTypes: ['application/json'],
        uniformTypeIdentifiers: ['public.json'],
      ),
    ],
  );
  if (file == null) return null;
  return _readJson(file, limit, tooLarge);
}

Future<Uint8List> readAccountFile(XFile file) =>
    _readJson(file, 65536, NoticeCode.accountFileSize);

Future<Uint8List> _readJson(XFile file, int limit, NoticeCode tooLarge) async {
  final result = BytesBuilder();
  // Android's picker returns an in-memory XFile whose end offset must be in range.
  await for (final chunk in file.openRead()) {
    if (result.length + chunk.length > limit) {
      throw NoticeFormatException(tooLarge);
    }
    result.add(chunk);
  }
  return result.takeBytes();
}

Future<bool> exportProfile(String endpoint, String config, Rect? origin) {
  if (!RegExp(r'^\d+\.\d+\.\d+\.\d+:\d+$').hasMatch(endpoint)) {
    throw const FormatException('Invalid profile endpoint.');
  }
  return _exportFile(
    "warpscout-${endpoint.replaceAll(':', '-')}.conf",
    config,
    'application/octet-stream',
    origin,
  );
}

Future<bool> exportAccount(String data, Rect? origin) =>
    _exportFile('warpscout-account.json', data, 'application/json', origin);

Future<bool> exportSettings(String data, Rect? origin) =>
    _exportFile('warpscout-settings.json', data, 'application/json', origin);

Future<bool> _exportFile(
  String name,
  String content,
  String type,
  Rect? origin,
) async {
  final bytes = Uint8List.fromList(utf8.encode(content));
  if (Platform.isAndroid) {
    const channel = MethodChannel('warpscout_x/documents');
    return await channel.invokeMethod<bool>('save', {
          'name': name,
          'type': type,
          'bytes': bytes,
        }) ??
        false;
  }
  final file = XFile.fromData(bytes, name: name, mimeType: type);
  if (Platform.isIOS) {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [file],
        fileNameOverrides: [name],
        sharePositionOrigin: origin,
      ),
    );
    return result.status != ShareResultStatus.dismissed;
  }
  final destination = await getSaveLocation(suggestedName: name);
  if (destination == null) return false;
  await file.saveTo(destination.path);
  return true;
}
