import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'notice.dart';

const _asset = 'package:warpscout_x/core.dart';
@Native<Pointer<Utf8> Function(Pointer<Utf8>)>(
  symbol: 'WarpValidateAWG',
  assetId: _asset,
)
external Pointer<Utf8> _validate(Pointer<Utf8> settings);

@Native<Pointer<Utf8> Function()>(symbol: 'WarpProbeRegister', assetId: _asset)
external Pointer<Utf8> _register();

@Native<Pointer<Utf8> Function()>(symbol: 'WarpProbeResult', assetId: _asset)
external Pointer<Utf8> _registrationResult();

@Native<Pointer<Utf8> Function(Pointer<Uint8>, Int)>(
  symbol: 'WarpProbeImport',
  assetId: _asset,
)
external Pointer<Utf8> _importAccount(Pointer<Uint8> bytes, int size);

@Native<
  Pointer<Utf8> Function(
    Int,
    Int,
    Int,
    Int,
    Int,
    Int,
    Pointer<Utf8>,
    Pointer<Utf8>,
  )
>(symbol: 'WarpScanStart', assetId: _asset)
external Pointer<Utf8> _scan(
  int count,
  int workers,
  int timeout,
  int port,
  int durability,
  int speed,
  Pointer<Utf8> targets,
  Pointer<Utf8> settings,
);

@Native<Pointer<Utf8> Function(Pointer<Utf8>)>(
  symbol: 'WarpScanSnapshot',
  assetId: _asset,
)
external Pointer<Utf8> _snapshot(Pointer<Utf8> filters);

@Native<Void Function()>(symbol: 'WarpProbeCancel', assetId: _asset)
external void cancelOperation();

@Native<Void Function(Pointer<Utf8>)>(symbol: 'WarpProbeFree', assetId: _asset)
external void _free(Pointer<Utf8> value);

@Native<Pointer<Utf8> Function()>(symbol: 'WarpProbeAccount', assetId: _asset)
external Pointer<Utf8> _account();

@Native<Pointer<Utf8> Function()>(symbol: 'WarpProbeClear', assetId: _asset)
external Pointer<Utf8> _clear();

@Native<Pointer<Utf8> Function()>(
  symbol: 'WarpAccountSupportPath',
  assetId: _asset,
)
external Pointer<Utf8> _accountSupportPath();

String? _take(Pointer<Utf8> value) {
  if (value == nullptr) return null;
  try {
    return value.toDartString();
  } finally {
    _free(value);
  }
}

String? _withString(String value, Pointer<Utf8> Function(Pointer<Utf8>) call) {
  final pointer = value.toNativeUtf8();
  try {
    return _take(call(pointer));
  } finally {
    malloc.free(pointer);
  }
}

Notice? _issue(String? json) {
  if (json == null) return null;
  try {
    return Notice.fromWire(jsonDecode(json));
  } on FormatException {
    return const Notice(NoticeCode.unknown);
  }
}

Notice? validateSettings(Map<String, Object> settings) =>
    _issue(_withString(jsonEncode(settings), _validate));
Notice? registerAccount() => _issue(_take(_register()));
String? accountData() => _take(_account());
Notice? clearAccount() => _issue(_take(_clear()));
String? iosAccountSupportPath() => _take(_accountSupportPath());

Map<String, dynamic>? _decode(String? json) =>
    json == null ? null : jsonDecode(json) as Map<String, dynamic>;

Map<String, dynamic>? registrationResult() =>
    _decode(_take(_registrationResult()));

Map<String, dynamic>? scanSnapshot(Map<String, Object> filters) =>
    _decode(_withString(jsonEncode(filters), _snapshot));

Notice? importAccount(Uint8List data) {
  if (data.isEmpty || data.length > 65536) {
    return const Notice(NoticeCode.accountFileSize);
  }
  final pointer = calloc<Uint8>(data.length);
  try {
    pointer.asTypedList(data.length).setAll(0, data);
    return _issue(_take(_importAccount(pointer, data.length)));
  } finally {
    calloc.free(pointer);
  }
}

Notice? startScan({
  required int count,
  required int workers,
  required int timeout,
  required int port,
  required bool durability,
  required bool speed,
  required Map<String, Object> settings,
  Map<String, Object>? targets,
}) {
  final settingsData = jsonEncode(settings).toNativeUtf8();
  final Pointer<Utf8> request = targets == null
      ? nullptr
      : jsonEncode(targets).toNativeUtf8();
  try {
    return _issue(
      _take(
        _scan(
          count,
          workers,
          timeout,
          port,
          durability ? 1 : 0,
          speed ? 1 : 0,
          request,
          settingsData,
        ),
      ),
    );
  } finally {
    if (request != nullptr) malloc.free(request);
    malloc.free(settingsData);
  }
}
