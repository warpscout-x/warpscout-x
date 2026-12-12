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

const defaultFilters = <String, Object>{'hideDme': true, 'sort': 'quality'};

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
  // Keep the v1 file readable by older clients without retaining custom lists.
  'settings': {
    ...values,
    'filters': {
      'includeNodes': '',
      'excludeNodes': (values['filters'] as Map)['hideDme'] == false
          ? ''
          : 'DME',
      'includeExit': '',
      'excludeExit': '',
      'sort': (values['filters'] as Map)['sort'],
    },
  },
});

({Map<String, Object> values, bool recovered, bool removedFilters})
decodeSettings(Uint8List bytes, {bool recover = false}) {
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
  var removedFilters = false;
  bool hideDme() {
    // Older versions accepted comma- and whitespace-separated lists.
    final split = RegExp(r'[,\s]+');
    for (final key in ['includeNodes', 'includeExit', 'excludeExit']) {
      final value = rawFilters[key];
      if (value is String && value.split(split).any((code) => code.isNotEmpty))
        removedFilters = true;
    }
    final excluded = rawFilters['excludeNodes'];
    if (excluded is! String || excluded.length > 1024) {
      recovered = true;
      return true;
    }
    final codes = excluded
        .toUpperCase()
        .split(split)
        .where((code) => code.isNotEmpty);
    if (codes.any((code) => !RegExp(r'^[A-Z]{3}$').hasMatch(code))) {
      recovered = true;
      removedFilters = true;
      return true;
    }
    if (codes.any((code) => code != 'DME')) removedFilters = true;
    return codes.contains('DME');
  }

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
      'hideDme': hideDme(),
      'sort': field(
        rawFilters,
        'sort',
        'quality',
        (v) => const ['quality', 'speed', 'endpoint'].contains(v),
      ),
    },
  };
  return (values: values, recovered: recovered, removedFilters: removedFilters);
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
