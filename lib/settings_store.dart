import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'account_store.dart';
import 'core.dart' as core;
import 'notice.dart';

const settingsFileLimit = 65536;
const scanPorts = [0, 2408, 500, 1701, 4500];
const endpointLimit = 24;
const workerLimit = 3;
const minimumTimeout = 8;
const maximumTimeout = 30;

enum AppLanguage { system, ru, en }

const defaultFilters = {
  'includeNodes': '',
  'excludeNodes': 'DME',
  'includeExit': '',
  'excludeExit': '',
  'sort': 'quality',
};

const _defaultAwg = {
  'jc': 6,
  'jmin': 10,
  'jmax': 50,
  'i1Mode': 'default',
  'i1': '',
};

const defaultSettings = <String, Object>{
  'language': 'system',
  'count': 12,
  'workers': 2,
  'timeout': 15,
  'port': 0,
  'durability': true,
  'measureSpeed': false,
  'awg': _defaultAwg,
  'filters': defaultFilters,
};

class UnsupportedSettingsVersion implements Exception {
  const UnsupportedSettingsVersion();
}

String encodeSettings(Map<String, Object> values) => jsonEncode({
  'format': 'warpscout-x-settings',
  'version': 1,
  'settings': values,
});

({Map<String, Object> values, bool recovered}) decodeSettings(
  Uint8List bytes, {
  bool recover = false,
}) {
  if (bytes.length > settingsFileLimit) {
    throw const NoticeFormatException(NoticeCode.settingsFileSize);
  }
  final root = jsonDecode(utf8.decode(bytes));
  if (root is! Map ||
      root['format'] != 'warpscout-x-settings' ||
      root['settings'] is! Map) {
    throw const NoticeFormatException(NoticeCode.invalidSettingsFile);
  }
  if (root['version'] is! int || root['version'] != 1) {
    throw const UnsupportedSettingsVersion();
  }
  final raw = root['settings'] as Map;
  var recovered = false;
  Object field(
    Map values,
    String name,
    Object fallback,
    bool Function(Object?) valid,
  ) {
    final value = values[name];
    if (valid(value)) return value as Object;
    if (!recover) {
      throw const NoticeFormatException(NoticeCode.invalidSettingsValues);
    }
    recovered = true;
    return fallback;
  }

  bool inRange(Object? value, int min, int max) =>
      value is int && value >= min && value <= max;

  bool validAwg(Object? value) {
    if (value is! Map ||
        value['jc'] is! int ||
        value['jmin'] is! int ||
        value['jmax'] is! int ||
        value['i1Mode'] is! String ||
        value['i1'] is! String) {
      return false;
    }
    return core.validateSettings({
          for (final name in _defaultAwg.keys) name: value[name] as Object,
        }) ==
        null;
  }

  final awg = field(raw, 'awg', _defaultAwg, validAwg) as Map;
  final rawFilters =
      field(raw, 'filters', defaultFilters, (v) => v is Map) as Map;
  final values = <String, Object>{
    // Schema v1 files created before localization have no language field.
    if (raw.containsKey('language'))
      'language': field(
        raw,
        'language',
        AppLanguage.system.name,
        (v) => AppLanguage.values.any((language) => language.name == v),
      ),
    'count': field(raw, 'count', 12, (v) => inRange(v, 1, endpointLimit)),
    'workers': field(raw, 'workers', 2, (v) => inRange(v, 1, workerLimit)),
    'timeout': field(
      raw,
      'timeout',
      15,
      (v) => inRange(v, minimumTimeout, maximumTimeout),
    ),
    'port': field(raw, 'port', 0, (v) => v is int && scanPorts.contains(v)),
    'durability': field(raw, 'durability', true, (v) => v is bool),
    'measureSpeed': field(raw, 'measureSpeed', false, (v) => v is bool),
    'awg': <String, Object>{
      for (final name in _defaultAwg.keys)
        name: name == 'i1' && awg['i1Mode'] != 'custom'
            ? ''
            : awg[name] as Object,
    },
    'filters': <String, Object>{
      for (final entry in defaultFilters.entries)
        entry.key: field(rawFilters, entry.key, entry.value, (v) {
          if (entry.key == 'sort') {
            return const ['quality', 'speed', 'endpoint'].contains(v);
          }
          return v is String && v.length <= 1024;
        }),
    },
  };
  return (values: values, recovered: recovered);
}

class SettingsStore {
  const SettingsStore({this.directory = applicationDataDirectory});

  final Future<Directory> Function() directory;

  Future<File> _file() async {
    final folder = await directory();
    return File('${folder.path}${Platform.pathSeparator}scan-settings.json');
  }

  Future<Uint8List?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    final bytes = BytesBuilder();
    await for (final chunk in file.openRead(0, settingsFileLimit + 1)) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<void> write(String data) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final staging = await file.parent.createTemp('.settings-');
    try {
      final staged = File(
        '${staging.path}${Platform.pathSeparator}settings.json',
      );
      await staged.writeAsString(data, flush: true);
      await staged.rename(file.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }
}
