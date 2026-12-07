import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'account_store.dart';
import 'core.dart' as core;
import 'settings_store.dart';

enum ScanOrder {
  quality('Loss, then tunnel RTT'),
  speed('Download speed'),
  endpoint('Endpoint');

  const ScanOrder(this.label);
  final String label;
}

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

  String get label => jc == 6 && jmin == 10 && jmax == 50 && mode != 'custom'
      ? (mode == 'off' ? 'No I1' : 'Default')
      : 'Custom';
}

class ScanResult {
  ScanResult(this.data)
    : rows = (data['rows'] as List).cast<Map<String, dynamic>>();

  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> rows;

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
  String? message;
  String? accountLoadError;
  bool hasAccount = false, saved = false, ready = false, busy = false;
  bool _closed = false;
  Timer? _timer;
  bool settingsReady = false;
  bool _protectSettingsFile = false;
  String? settingsMessage;
  int settingsRevision = 0;
  Future<void> _settingsWrites = Future.value();

  Future<void> initialize() async {
    try {
      final bytes = await _settingsStore.read();
      if (bytes != null) {
        final decoded = decodeSettings(bytes, recover: true);
        _applySettings(decoded.values);
        if (decoded.recovered) {
          settingsMessage =
              'Some saved settings were invalid and were reset to defaults.';
        }
      }
    } on UnsupportedSettingsVersion {
      _protectSettingsFile = true;
      settingsMessage = 'Saved settings use an unsupported version. Defaults are active. Reset or import to replace the saved file.';
    } on FormatException {
      _protectSettingsFile = true;
      settingsMessage = 'The saved settings could not be read. Defaults are active. Reset or import to replace the saved file.';
    } catch (_) {
      _protectSettingsFile = true;
      settingsMessage = 'Could not load saved settings. Defaults are active. Reset or import to save settings again.';
    }
    if (_closed) return;
    change(() => settingsReady = true);
    await restore();
  }

  String settingsData() => encodeSettings({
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
    final values = bytes == null
        ? defaultSettings
        : decodeSettings(bytes).values;
    change(() {
      _applySettings(values);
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
          () => settingsMessage =
              'Could not save settings. Changes apply for this session.',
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

  void report(String text) => change(() => message = text);

  Future<void> restore() async {
    if (busy || hasAccount) return;
    try {
      final bridge = core.validateSettings(awg.wire);
      if (bridge != null) {
        report(bridge);
        return;
      }
    } catch (_) {
      report('Could not load the Go core for this platform.');
      return;
    }
    await _operation(() async {
      Uint8List? data;
      try {
        data = await _storage.read();
      } catch (_) {
        change(() {
          ready = true;
          accountLoadError = 'Could not load the saved account. You can create or import an account.';
        });
        return;
      }
      if (data != null) {
        final error = core.importAccount(data);
        if (error != null) {
          change(() {
            ready = true;
            accountLoadError =
                'The saved account is invalid. Create or import an account.';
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
    }, 'Could not open local account storage. Try again.');
  }

  Future<void> importAccount(Uint8List data) async {
    await _operation(
      () async {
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
              message = 'Account loaded for this session. It could not be saved on this device.';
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
          message = 'WARP account saved.';
        });
      },
      'Could not save the selected account. The previous account was retained.',
    );
  }

  Future<void> saveActiveAccount() => _operation(() async {
    await _save();
    change(() {
      saved = true;
      message = 'WARP account saved.';
    });
  }, 'Could not save the account on this device.');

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
      message = 'WARP account removed from this device.';
    });
  }, 'Could not remove the saved account.');

  Future<void> _save() async {
    final data = core.accountData();
    if (data == null) throw StateError('No account in the core');
    await _storage.write(data);
  }

  Future<void> _operation(Future<void> Function() work, String failure) async {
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
    change(() => message = 'Registering…');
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
              message = 'WARP account saved.';
            });
          } catch (_) {
            report(
              'Account loaded for this session. It could not be saved on this device.',
            );
          }
        } else {
          report(result['message'] as String? ?? 'Registration failed.');
        }
        change(() => busy = false);
      } catch (_) {
        _pollFailed();
      }
    });
  }

  void startScan() {
    if (!settingsReady ||
        busy ||
        !hasAccount ||
        !_start(
          () => core.startScan(
            count: count,
            workers: workers,
            timeout: timeout,
            port: port,
            durability: durability,
            speed: measureSpeed,
            filters: filters,
            settings: awg.wire,
          ),
        )) {
      return;
    }
    change(() {
      scan = null;
      message = null;
    });
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      try {
        refresh();
      } catch (_) {
        _pollFailed();
      }
    });
  }

  void refresh() {
    final data = core.scanSnapshot(filters);
    if (data == null) return;
    change(() {
      scan = ScanResult(data);
      if (busy && scan!.flag('done') && _timer?.isActive == true) {
        _timer?.cancel();
        busy = false;
        if (scan!.flag('canceled')) message = 'Scan canceled.';
      }
    });
  }

  void setFilter(String key, String value) {
    if (!settingsReady || _closed) return;
    changeSettings(() => filters[key] = value);
    if (scan != null) refresh();
  }

  bool _start(String? Function() operation) {
    try {
      final error = operation();
      if (error == null) {
        change(() => busy = true);
        return true;
      }
      report(error);
    } catch (_) {
      report('Could not start the Go operation.');
    }
    return false;
  }

  void _pollFailed() {
    core.cancelOperation();
    _timer?.cancel();
    change(() {
      busy = false;
      message = 'Could not read the Go operation result.';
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
