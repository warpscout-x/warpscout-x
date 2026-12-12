import 'package:flutter/material.dart';

import 'l10n/generated/app_localizations.dart';
import 'notice.dart';
import 'scout.dart';
import 'settings_store.dart';

extension NoticeText on Notice {
  String localized(AppLocalizations strings) => switch (code) {
    NoticeCode.unknown => strings.unknown,
    NoticeCode.accountFileSize => strings.accountFileSize,
    NoticeCode.invalidAccountJson => strings.invalidAccountJson,
    NoticeCode.accountOpenFailed => strings.accountOpenFailed,
    NoticeCode.accountExportFailed => strings.accountExportFailed,
    NoticeCode.profileExportFailed => strings.profileExportFailed,
    NoticeCode.websiteOpenFailed => strings.websiteOpenFailed,
    NoticeCode.settingsPartiallyRecovered => strings.settingsPartiallyRecovered,
    NoticeCode.settingsVersionUnsupported => strings.settingsVersionUnsupported,
    NoticeCode.settingsUnreadable => strings.settingsUnreadable,
    NoticeCode.settingsLoadFailed => strings.settingsLoadFailed,
    NoticeCode.settingsSaveFailed => strings.settingsSaveFailed,
    NoticeCode.settingsFileSize => strings.settingsFileSize,
    NoticeCode.invalidSettingsFile => strings.invalidSettingsFile,
    NoticeCode.invalidSettingsValues => strings.invalidSettingsValues,
    NoticeCode.coreLoadFailed => strings.coreLoadFailed,
    NoticeCode.savedAccountUnreadable => strings.savedAccountUnreadable,
    NoticeCode.savedAccountInvalid => strings.savedAccountInvalid,
    NoticeCode.accountStorageFailed => strings.accountStorageFailed,
    NoticeCode.accountNotSaved => strings.accountNotSaved,
    NoticeCode.accountSaved => strings.accountSaved,
    NoticeCode.replacementNotSaved => strings.replacementNotSaved,
    NoticeCode.accountSaveFailed => strings.accountSaveFailed,
    NoticeCode.accountRemoved => strings.accountRemoved,
    NoticeCode.accountRemovalFailed => strings.accountRemovalFailed,
    NoticeCode.registering => strings.registering,
    NoticeCode.registrationFailed => strings.registrationFailed,
    NoticeCode.scanCanceled => strings.scanCanceled,
    NoticeCode.coreStartFailed => strings.coreStartFailed,
    NoticeCode.coreResultFailed => strings.coreResultFailed,
    NoticeCode.enterWholeNumbers => strings.enterWholeNumbers,
    NoticeCode.operationRunning => strings.operationRunning,
    NoticeCode.cancelActiveOperation => strings.cancelActiveOperation,
    NoticeCode.accountAlreadyLoaded => strings.accountAlreadyLoaded,
    NoticeCode.accountRequired => strings.accountRequired,
    NoticeCode.scanLimits => strings.scanLimits,
    NoticeCode.unsupportedPort => strings.unsupportedPort,
    NoticeCode.warpKeyCreation => strings.warpKeyCreation,
    NoticeCode.incompleteRegistration => strings.incompleteRegistration,
    NoticeCode.registrationRequest => strings.registrationRequest,
    NoticeCode.registrationResponse => strings.registrationResponse,
    NoticeCode.registrationNetwork => strings.registrationNetwork,
    NoticeCode.registrationHttp =>
      value == null ? strings.unknown : strings.registrationHttp(value!),
    NoticeCode.registrationCanceled => strings.registrationCanceled,
    NoticeCode.registrationTimeout => strings.registrationTimeout,
    NoticeCode.registrationComplete => strings.registrationComplete,
    NoticeCode.invalidAccountKeys => strings.invalidAccountKeys,
    NoticeCode.invalidAccountAddress => strings.invalidAccountAddress,
    NoticeCode.invalidTargetLine => strings.invalidTargetLine(value ?? 1),
    NoticeCode.targetLimit => strings.targetLimit(value ?? 24),
    NoticeCode.invalidEndpoint => strings.invalidEndpoint,
    NoticeCode.networkStack => strings.networkStack,
    NoticeCode.tunnelSettings => strings.tunnelSettings,
    NoticeCode.tunnelSocket => strings.tunnelSocket,
    NoticeCode.tunnelDns => strings.tunnelDns,
    NoticeCode.tunnelDnsAddress => strings.tunnelDnsAddress,
    NoticeCode.tunnelRequest => strings.tunnelRequest,
    NoticeCode.tunnelHttps => strings.tunnelHttps,
    NoticeCode.tunnelResponse => strings.tunnelResponse,
    NoticeCode.invalidTunnelMetadata => strings.invalidTunnelMetadata,
    NoticeCode.tunnelHttp =>
      value == null ? strings.unknown : strings.tunnelHttp(value!),
    NoticeCode.probeCanceled => strings.probeCanceled,
    NoticeCode.controlKeyCreation => strings.controlKeyCreation,
    NoticeCode.controlNoHandshake => strings.controlNoHandshake,
    NoticeCode.controlHandshake => strings.controlHandshake,
    NoticeCode.noHandshake => strings.noHandshake,
    NoticeCode.noHandshakeAnyPort => strings.noHandshakeAnyPort,
    NoticeCode.tunnelDataTimeout => strings.tunnelDataTimeout,
    NoticeCode.tunnelVerified => strings.tunnelVerified,
    NoticeCode.icmpUnavailable => strings.icmpUnavailable,
    NoticeCode.tunnelTornDown => strings.tunnelTornDown,
    NoticeCode.tunnelValidationTimeout => strings.tunnelValidationTimeout,
    NoticeCode.invalidAwgSettings => strings.invalidAwgSettings,
    NoticeCode.junkCountRange => strings.junkCountRange,
    NoticeCode.junkSizeRange =>
      value == null ? strings.unknown : strings.junkSizeRange(value!),
    NoticeCode.invalidPacketMode => strings.invalidPacketMode,
    NoticeCode.invalidPacketTags => strings.invalidPacketTags,
    NoticeCode.packetSizeRange =>
      value == null ? strings.unknown : strings.packetSizeRange(value!),
  };
}

extension AppLanguageLocale on AppLanguage {
  Locale? get locale => switch (this) {
    AppLanguage.system => null,
    AppLanguage.en => const Locale('en'),
    AppLanguage.ru => const Locale('ru'),
  };

  String label(AppLocalizations strings) => switch (this) {
    AppLanguage.system => strings.systemLanguage,
    AppLanguage.ru => 'Русский',
    AppLanguage.en => 'English',
  };
}

extension ScanOrderText on ScanOrder {
  String label(AppLocalizations strings) => switch (this) {
    ScanOrder.quality => strings.qualityOrder,
    ScanOrder.speed => strings.speedOrder,
    ScanOrder.endpoint => strings.endpointOrder,
  };
}

extension AwgPresetText on AwgSettings {
  String label(AppLocalizations strings) =>
      jc == 6 && jmin == 10 && jmax == 50 && mode != 'custom'
      ? (mode == 'off' ? strings.noI1 : strings.defaultMode)
      : strings.customMode;
}
