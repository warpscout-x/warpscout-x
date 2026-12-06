import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'account_store.dart';
import 'core.dart' as core;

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
  Scout({AccountStore storage = const AccountStore()}) : _storage = storage;

  final AccountStore _storage;

  int count = 12, workers = 2, timeout = 15, port = 0;
  bool durability = true, measureSpeed = false;
  final filters = <String, Object>{
    'includeNodes': '',
    'excludeNodes': 'DME',
    'includeExit': '',
    'excludeExit': '',
    'sort': ScanOrder.quality.name,
  };
  AwgSettings awg = const AwgSettings();
  ScanResult? scan;
  String? message;
  String? accountLoadError;
  bool hasAccount = false, saved = false, ready = false, busy = false;
  bool _closed = false;
  Timer? _timer;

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
    if (busy ||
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
    change(() => filters[key] = value);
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
