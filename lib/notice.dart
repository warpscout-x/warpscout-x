enum NoticeCode {
  unknown,
  accountFileSize,
  invalidAccountJson,
  accountOpenFailed,
  accountExportFailed,
  profileExportFailed,
  websiteOpenFailed,
  settingsPartiallyRecovered,
  settingsVersionUnsupported,
  settingsUnreadable,
  settingsLoadFailed,
  settingsSaveFailed,
  settingsFileSize,
  invalidSettingsFile,
  invalidSettingsValues,
  coreLoadFailed,
  savedAccountUnreadable,
  savedAccountInvalid,
  accountStorageFailed,
  accountNotSaved,
  accountSaved,
  replacementNotSaved,
  accountSaveFailed,
  accountRemoved,
  accountRemovalFailed,
  registering,
  registrationFailed,
  scanCanceled,
  coreStartFailed,
  coreResultFailed,
  enterWholeNumbers,
  operationRunning,
  cancelActiveOperation,
  accountAlreadyLoaded,
  accountRequired,
  scanLimits,
  unsupportedPort,
  warpKeyCreation,
  incompleteRegistration,
  registrationRequest,
  registrationResponse,
  registrationNetwork,
  registrationHttp,
  registrationCanceled,
  registrationTimeout,
  registrationComplete,
  invalidAccountKeys,
  invalidAccountAddress,
  invalidEndpoint,
  invalidTargetLine,
  targetLimit,
  networkStack,
  tunnelSettings,
  tunnelSocket,
  tunnelDns,
  tunnelDnsAddress,
  tunnelRequest,
  tunnelHttps,
  tunnelResponse,
  invalidTunnelMetadata,
  tunnelHttp,
  probeCanceled,
  controlKeyCreation,
  controlNoHandshake,
  controlHandshake,
  noHandshake,
  noHandshakeAnyPort,
  tunnelDataTimeout,
  tunnelVerified,
  icmpUnavailable,
  tunnelTornDown,
  tunnelValidationTimeout,
  invalidAwgSettings,
  junkCountRange,
  junkSizeRange,
  invalidPacketMode,
  invalidPacketTags,
  packetSizeRange,
}

class Notice {
  const Notice(this.code, [this.value]);

  final NoticeCode code;
  final int? value;

  static final _codes = {for (final code in NoticeCode.values) code.name: code};

  factory Notice.fromWire(Object? data) {
    if (data is! Map) return const Notice(NoticeCode.unknown);
    final code = _codes[data['code']] ?? NoticeCode.unknown;
    final value = data['value'];
    return Notice(code, value is int ? value : null);
  }
}

// Used by file validation so callers can display a locale-specific error.
class NoticeFormatException extends FormatException {
  const NoticeFormatException(this.code);

  final NoticeCode code;
}
