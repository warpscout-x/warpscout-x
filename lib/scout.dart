import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'account_store.dart';
import 'core.dart' as core;
import 'settings_store.dart';
import 'notice.dart';

enum TargetMode { manual, previous, current }

enum ScanOrder { quality, speed, endpoint }

class AwgSettings {
  const AwgSettings({
    this.jc = 6,
    this.jmin = 10,
    this.jmax = 50,
    this.mode = 'default',
    this.packet = '',
  });

  final int jc, jmin, jmax;
  final String mode, packet;

  Map<String, Object> get wire => {
    'jc': jc,
    'jmin': jmin,
    'jmax': jmax,
    'i1Mode': mode,
    'i1': mode == 'custom' ? packet : '',
  };
}

class ScanResult {
  ScanResult(this.data)
    : rows = (data['rows'] as List).cast<Map<String, dynamic>>();

  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> rows;

  int get repeatTotal => data['repeat_total'] as int? ?? 0;
  List<Map<String, dynamic>> get changes =>
      (data['changes'] as List? ?? const []).cast<Map<String, dynamic>>();

  int number(String key) => data[key] as int;
  bool flag(String key) => data[key] == true;
  Iterable<Map<String, dynamic>> get working =>
      rows.where((row) => row['status'] == 'ok');
  Iterable<Map<String, dynamic>> get rejected =>
      rows.where((row) => row['status'] != 'ok');
}

class Scout extends ChangeNotifier {
  Scout({
    AccountStore storage = const AccountStore(),
    SettingsStore settingsStore = const SettingsStore(),
  }) : _storage = storage,
       _settingsStore = settingsStore;

  final AccountStore _storage;
  final SettingsStore _settingsStore;

  int count = 12, workers = 2, timeout = 15, port = 0;
  bool durability = true, measureSpeed = false;
  final filters = <String, Object>{...defaultFilters};
  AwgSettings awg = const AwgSettings();
  ScanResult? scan;
  AppLanguage language = AppLanguage.system;
  Notice? message;
  Notice? accountLoadError;
  bool hasAccount = false, saved = false, ready = false, busy = false;
  bool _closed = false;
  Timer? _timer;
  bool removedFilters = false;
  bool settingsReady = false;
  bool _protectSettingsFile = false;
  Notice? settingsMessage;
  int settingsRevision = 0;
  Future<void> _settingsWrites = Future.value();

  Future<void> initialize() async {
    try {
      final bytes = await _settingsStore.read();
      if (bytes != null) {
        final decoded = decodeSettings(bytes, recover: true);
        _applySettings(decoded.values);
        removedFilters = decoded.removedFilters;
        if (decoded.recovered) {
          settingsMessage = const Notice(NoticeCode.settingsPartiallyRecovered);
        }
      }
    } on UnsupportedSettingsVersion {
      _protectSettingsFile = true;
      settingsMessage = const Notice(NoticeCode.settingsVersionUnsupported);
    } on FormatException {
      _protectSettingsFile = true;
      settingsMessage = const Notice(NoticeCode.settingsUnreadable);
    } catch (_) {
      _protectSettingsFile = true;
      settingsMessage = const Notice(NoticeCode.settingsLoadFailed);
    }
    if (_closed) return;
    change(() => settingsReady = true);
    await restore();
  }

  String settingsData() => encodeSettings({
    'language': language.name,
    'count': count,
    'workers': workers,
    'timeout': timeout,
    'port': port,
    'durability': durability,
    'measureSpeed': measureSpeed,
    'awg': awg.wire,
    'filters': filters,
  });

  void _applySettings(Map<String, Object> values) {
    if (values['language'] case final String value) {
      language = AppLanguage.values.byName(value);
    }
    final packet = values['awg'] as Map<String, Object>;
    count = values['count'] as int;
    workers = values['workers'] as int;
    timeout = values['timeout'] as int;
    port = values['port'] as int;
    durability = values['durability'] as bool;
    measureSpeed = values['measureSpeed'] as bool;
    awg = AwgSettings(
      jc: packet['jc'] as int,
      jmin: packet['jmin'] as int,
      jmax: packet['jmax'] as int,
      mode: packet['i1Mode'] as String,
      packet: packet['i1'] as String,
    );
    filters.addAll(values['filters'] as Map<String, Object>);
    settingsRevision++;
  }

  Future<void> changeSettings(VoidCallback action) async {
    if (!settingsReady || _closed) return;
    change(action);
    await _saveSettings();
  }

  Future<bool> replaceSettings([Uint8List? bytes]) async {
    if (busy || !settingsReady || _closed) return false;
    final decoded = bytes == null ? null : decodeSettings(bytes);
    final values =
        decoded?.values ?? {...defaultSettings, 'language': language.name};
    change(() {
      _applySettings(values);
      removedFilters = decoded?.removedFilters ?? false;
      _protectSettingsFile = false;
    });
    final saved = _saveSettings();
    if (scan != null) refresh();
    return saved;
  }

  Future<bool> _saveSettings() async {
    if (_protectSettingsFile) return false;
    final data = settingsData();
    var succeeded = false;
    _settingsWrites = _settingsWrites.then((_) async {
      try {
        await _settingsStore.write(data);
        succeeded = true;
        if (settingsMessage != null && !_protectSettingsFile) {
          change(() => settingsMessage = null);
        }
      } catch (_) {
        change(
          () => settingsMessage = const Notice(NoticeCode.settingsSaveFailed),
        );
      }
    });
    await _settingsWrites;
    return succeeded;
  }

  void change(VoidCallback action) {
    if (_closed) return;
    action();
    notifyListeners();
  }

  void report(Notice notice) => change(() => message = notice);

  Future<void> restore() async {
    if (busy || hasAccount) return;
    try {
      final bridge = core.validateSettings(awg.wire);
      if (bridge != null) {
        report(bridge);
        return;
      }
    } catch (_) {
      report(const Notice(NoticeCode.coreLoadFailed));
      return;
    }
    await _operation(() async {
      Uint8List? data;
      try {
        data = await _storage.read();
      } catch (_) {
        change(() {
          ready = true;
          accountLoadError = const Notice(NoticeCode.savedAccountUnreadable);
        });
        return;
      }
      if (data != null) {
        final error = core.importAccount(data);
        if (error != null) {
          change(() {
            ready = true;
            accountLoadError = const Notice(NoticeCode.savedAccountInvalid);
          });
          return;
        }
      }
      change(() {
        hasAccount = saved = data != null;
        ready = true;
        accountLoadError = null;
        message = null;
      });
    }, const Notice(NoticeCode.accountStorageFailed));
  }

  Future<void> importAccount(Uint8List data) async {
    await _operation(() async {
      final old = core.accountData();
      final error = core.importAccount(data);
      if (error != null) {
        report(error);
        return;
      }
      try {
        await _save();
      } catch (_) {
        if (old == null) {
          change(() {
            hasAccount = ready = true;
            saved = false;
            accountLoadError = null;
            scan = null;
            message = const Notice(NoticeCode.accountNotSaved);
          });
          return;
        } else {
          core.importAccount(Uint8List.fromList(utf8.encode(old)));
        }
        // Importing replaced the prior scan in the core.
        change(() => scan = null);
        rethrow;
      }
      change(() {
        hasAccount = saved = ready = true;
        accountLoadError = null;
        scan = null;
        message = const Notice(NoticeCode.accountSaved);
      });
    }, const Notice(NoticeCode.replacementNotSaved));
  }

  Future<void> saveActiveAccount() => _operation(() async {
    await _save();
    change(() {
      saved = true;
      message = const Notice(NoticeCode.accountSaved);
    });
  }, const Notice(NoticeCode.accountSaveFailed));

  String? accountData() => hasAccount ? core.accountData() : null;

  Future<void> remove() => _operation(() async {
    await _storage.delete();
    final error = core.clearAccount();
    if (error != null) {
      report(error);
      return;
    }
    change(() {
      hasAccount = saved = false;
      scan = null;
      message = const Notice(NoticeCode.accountRemoved);
    });
  }, const Notice(NoticeCode.accountRemovalFailed));

  Future<void> _save() async {
    final data = core.accountData();
    if (data == null) throw StateError('No account in the core');
    await _storage.write(data);
  }

  Future<void> _operation(Future<void> Function() work, Notice failure) async {
    if (busy || _closed) return;
    change(() => busy = true);
    try {
      await work();
    } catch (_) {
      report(failure);
    } finally {
      change(() => busy = false);
    }
  }

  void register() {
    if (busy || hasAccount || !ready || !_start(core.registerAccount)) return;
    change(() => message = const Notice(NoticeCode.registering));
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) async {
      try {
        final result = core.registrationResult();
        if (result == null) return;
        _timer?.cancel();
        if (result['status'] == 'registered') {
          change(() {
            hasAccount = true;
            accountLoadError = null;
          });
          try {
            await _save();
            change(() {
              saved = true;
              message = const Notice(NoticeCode.accountSaved);
            });
          } catch (_) {
            report(const Notice(NoticeCode.accountNotSaved));
          }
        } else {
          report(
            result['issue'] == null
                ? const Notice(NoticeCode.registrationFailed)
                : Notice.fromWire(result['issue']),
          );
        }
        change(() => busy = false);
      } catch (_) {
        _pollFailed();
      }
    });
  }

  int scanGeneration = 0;

  void startScan() {
    _beginScan();
  }

  bool checkTargets(TargetMode mode, List<String> lines) =>
      _beginScan(mode: mode, lines: lines);

  bool _beginScan({TargetMode? mode, List<String> lines = const []}) {
    final repeating = mode == TargetMode.previous || mode == TargetMode.current;
    if (_closed ||
        !ready ||
        !settingsReady ||
        busy ||
        !hasAccount ||
        !_start(
          () => core.startScan(
            count: count,
            workers: workers,
            timeout: timeout,
            port: port,
            durability: durability,
            speed: !repeating && measureSpeed,
            settings: awg.wire,
            targets: mode == null ? null : {'mode': mode.name, 'lines': lines},
          ),
        ))
      return false;
    change(() {
      if (!repeating) {
        scanGeneration++;
        scan = null;
      }
      message = null;
    });
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      try {
        refresh();
      } catch (_) {
        _pollFailed();
      }
    });
    return true;
  }

  void refresh() {
    final data = core.scanSnapshot(filters);
    if (data == null) return;
    change(() {
      scan = ScanResult(data);
      if (busy && scan!.flag('done') && _timer?.isActive == true) {
        _timer?.cancel();
        busy = false;
        if (scan!.flag('canceled'))
          message = const Notice(NoticeCode.scanCanceled);
      }
    });
  }

  void setFilter(String key, Object value) {
    if (!settingsReady || _closed) return;
    changeSettings(() => filters[key] = value);
    if (scan != null) refresh();
  }

  bool _start(Notice? Function() operation) {
    try {
      final error = operation();
      if (error == null) {
        change(() => busy = true);
        return true;
      }
      report(error);
    } catch (_) {
      report(const Notice(NoticeCode.coreStartFailed));
    }
    return false;
  }

  void _pollFailed() {
    core.cancelOperation();
    _timer?.cancel();
    change(() {
      busy = false;
      message = const Notice(NoticeCode.coreResultFailed);
    });
  }

  void cancel() {
    if (busy && _timer?.isActive == true) core.cancelOperation();
  }

  @override
  void dispose() {
    cancel();
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }
}
