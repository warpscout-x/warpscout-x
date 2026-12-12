import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account_store.dart';
import 'core.dart' as core;
import 'l10n/generated/app_localizations.dart';
import 'localization.dart';
import 'notice.dart';
import 'profile_io.dart';
import 'scout.dart';
import 'scout_theme.dart';
import 'settings_store.dart';
import 'target_dialog.dart';

void main() => runApp(const WarpScout());

const _website = 'https://warpscout-x.github.io/';
const _version = String.fromEnvironment('WARP_APP_VERSION');
const _build = String.fromEnvironment('WARP_APP_BUILD');

class WarpScout extends StatefulWidget {
  const WarpScout({
    super.key,
    this.accountStore = const AccountStore(),
    this.settingsStore = const SettingsStore(),
    this.createScout,
  });

  final AccountStore accountStore;
  final SettingsStore settingsStore;
  final Scout Function()? createScout;

  @override
  State<WarpScout> createState() => _WarpScoutState();
}

class _WarpScoutState extends State<WarpScout> {
  late final scout =
      widget.createScout?.call() ??
      Scout(storage: widget.accountStore, settingsStore: widget.settingsStore);
  AppLanguage _language = AppLanguage.system;

  @override
  void initState() {
    super.initState();
    _language = scout.language;
    scout.addListener(_languageChanged);
    scout.initialize();
  }

  void _languageChanged() {
    if (_language != scout.language) setState(() => _language = scout.language);
  }

  @override
  void dispose() {
    scout.removeListener(_languageChanged);
    scout.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'WarpScout-X',
    debugShowCheckedModeBanner: false,
    theme: ScoutTheme.build(Brightness.light),
    darkTheme: ScoutTheme.build(Brightness.dark),
    locale: _language.locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: _ScoutPage(scout: scout),
  );
}

class _ScoutPage extends StatefulWidget {
  const _ScoutPage({required this.scout});

  final Scout scout;

  @override
  State<_ScoutPage> createState() => _ScoutPageState();
}

class _ScoutPageState extends State<_ScoutPage> with WidgetsBindingObserver {
  Scout get scout => widget.scout;
  int _destination = 0;

  AppLocalizations get strings => AppLocalizations.of(context);

  void _select(int destination) {
    if (_destination == destination) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _destination = destination);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) scout.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<bool> _confirm(String title, String action, {String? detail}) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: detail == null ? null : Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _import() async {
    if (scout.hasAccount &&
        !await _confirm(
          strings.replaceAccountQuestion,
          strings.chooseAccountFile,
        ))
      return;
    if (!mounted) return;
    try {
      final data = await selectAccount();
      if (data == null || !mounted) return;
      await scout.importAccount(data);
    } on NoticeFormatException catch (error) {
      scout.report(Notice(error.code));
    } catch (_) {
      scout.report(const Notice(NoticeCode.accountOpenFailed));
    }
    if (!mounted) return;
    if (scout.message case final message?) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message.localized(strings))));
    }
  }

  Rect? _shareOrigin(BuildContext context) {
    final box = context.findRenderObject();
    return box is RenderBox ? box.localToGlobal(Offset.zero) & box.size : null;
  }

  Future<void> _exportAccount(BuildContext anchor) async {
    final origin = _shareOrigin(anchor);
    if (!await _confirm(strings.exportAccountQuestion, strings.exportAction)) {
      return;
    }
    if (!mounted) return;
    try {
      final data = scout.accountData();
      if (data != null) await exportAccount(data, origin);
    } catch (_) {
      scout.report(const Notice(NoticeCode.accountExportFailed));
    }
  }

  Future<void> _editAwg() async {
    final settings = await Navigator.of(context).push<AwgSettings>(
      MaterialPageRoute(
        builder: (_) =>
            AwgPage(initial: scout.awg, languageAction: _LanguageMenu(scout)),
      ),
    );
    if (mounted && settings != null)
      scout.changeSettings(() => scout.awg = settings);
  }

  Widget _account() => Panel(
    title: strings.warpAccount,
    children: [
      if (scout.accountLoadError case final error?)
        Semantics(liveRegion: true, child: Text(error.localized(strings))),
      if ((!scout.ready || scout.accountLoadError != null) && !scout.busy)
        OutlinedButton(
          onPressed: scout.restore,
          child: Text(strings.retryLoadingAccount),
        ),
      if (scout.hasAccount) ...[
        Text(scout.saved ? strings.savedOnDevice : strings.loadedForSession),
        if (!scout.saved)
          TextButton(
            onPressed: scout.busy ? null : scout.saveActiveAccount,
            child: Text(strings.retrySaving),
          ),
      ],
      if (scout.ready && !scout.hasAccount) Text(strings.createOrImportHelp),
      if (scout.ready)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (!scout.hasAccount)
              OutlinedButton(
                onPressed: scout.busy
                    ? null
                    : () async {
                        if (await _confirm(
                              strings.registerQuestion,
                              strings.register,
                            ) &&
                            mounted)
                          scout.register();
                      },
                child: Text(strings.createAccount),
              ),
            OutlinedButton(
              onPressed: scout.busy ? null : _import,
              child: Text(
                scout.hasAccount
                    ? strings.replaceAccount
                    : strings.importAccount,
              ),
            ),
            if (scout.hasAccount)
              Builder(
                builder: (context) => OutlinedButton(
                  onPressed: scout.busy ? null : () => _exportAccount(context),
                  child: Text(strings.exportAccount),
                ),
              ),
            if (scout.hasAccount)
              TextButton(
                onPressed: scout.busy
                    ? null
                    : () async {
                        if (await _confirm(
                              strings.removeAccountQuestion,
                              strings.remove,
                            ) &&
                            mounted) {
                          await scout.remove();
                        }
                      },
                child: Text(strings.removeAccount),
              ),
          ],
        ),
    ],
  );

  void _settingsFeedback(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _importSettings() async {
    try {
      final bytes = await selectSettings();
      if (!mounted || bytes == null) return;
      if (!await _confirm(
            strings.importSettingsQuestion,
            strings.importAction,
            detail: decodeSettings(bytes).removedFilters
                ? strings.removedFilters
                : null,
          ) ||
          !mounted ||
          scout.busy)
        return;
      final saved = await scout.replaceSettings(bytes);
      if (!mounted) return;
      _settingsFeedback(
        saved ? strings.settingsImported : strings.settingsImportedSession,
      );
    } on UnsupportedSettingsVersion {
      if (mounted) _settingsFeedback(strings.unsupportedSettingsImport);
    } on NoticeFormatException catch (error) {
      if (mounted) _settingsFeedback(Notice(error.code).localized(strings));
    } on FormatException {
      if (mounted) _settingsFeedback(strings.invalidSettingsFile);
    } catch (_) {
      if (mounted) _settingsFeedback(strings.settingsImportFailed);
    }
  }

  Future<void> _exportSettings(BuildContext anchor) async {
    try {
      if (await exportSettings(scout.settingsData(), _shareOrigin(anchor))) {
        if (mounted) _settingsFeedback(strings.settingsExported);
      }
    } catch (_) {
      if (mounted) _settingsFeedback(strings.settingsExportFailed);
    }
  }

  Future<void> _resetSettings() async {
    if (!await _confirm(strings.resetSettingsQuestion, strings.reset) ||
        !mounted ||
        scout.busy)
      return;
    final saved = await scout.replaceSettings();
    if (!mounted) return;
    _settingsFeedback(
      saved ? strings.settingsReset : strings.settingsResetSession,
    );
  }

  Widget _settingsFiles() => Panel(
    title: strings.manageSettings,
    children: [
      if (scout.settingsMessage case final message?) _message(message),
      OutlinedButton(
        onPressed: scout.busy || !scout.settingsReady ? null : _importSettings,
        child: Text(strings.importSettings),
      ),
      Builder(
        builder: (context) => OutlinedButton(
          onPressed: scout.settingsReady
              ? () => _exportSettings(context)
              : null,
          child: Text(strings.exportSettings),
        ),
      ),
      TextButton(
        onPressed: scout.busy || !scout.settingsReady ? null : _resetSettings,
        child: Text(strings.resetSettings),
      ),
    ],
  );

  Widget _settings() => Panel(
    title: strings.scanSettings,
    children: [
      const Text('AmneziaWG · IPv4'),
      DropdownButtonFormField<int>(
        isExpanded: true,
        key: ValueKey(scout.settingsRevision),
        initialValue: scout.port,
        decoration: InputDecoration(labelText: strings.udpPort),
        items: scanPorts.map((port) {
          return DropdownMenuItem(
            value: port,
            child: Text(port == 0 ? strings.auto : '$port'),
          );
        }).toList(),
        onChanged: scout.busy
            ? null
            : (value) => scout.changeSettings(() => scout.port = value!),
      ),
      _stepper(
        strings.endpoints,
        scout.count,
        1,
        endpointLimit,
        (value) => scout.count = value,
      ),
      _stepper(
        strings.workers,
        scout.workers,
        1,
        workerLimit,
        (value) => scout.workers = value,
      ),
      _stepper(
        strings.timeoutPerAttempt,
        scout.timeout,
        minimumTimeout,
        maximumTimeout,
        (value) => scout.timeout = value,
        isTimeout: true,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(strings.awgSettings),
        subtitle: Text(scout.awg.label(strings)),
        trailing: const Icon(Icons.chevron_right),
        onTap: scout.busy ? null : _editAwg,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(strings.measureRttLoss),
        value: scout.durability,
        onChanged: scout.busy
            ? null
            : (value) => scout.changeSettings(() => scout.durability = value),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(strings.measureDownload),
        subtitle: scout.measureSpeed ? Text(strings.downloadBudget) : null,
        value: scout.measureSpeed,
        onChanged: scout.busy
            ? null
            : (value) => scout.changeSettings(() => scout.measureSpeed = value),
      ),
    ],
  );

  Widget _stepper(
    String label,
    int value,
    int min,
    int max,
    ValueChanged<int> assign, {
    bool isTimeout = false,
  }) => Row(
    children: [
      Expanded(
        child: Text(
          strings.labelValue(
            label,
            isTimeout ? strings.seconds('$value') : '$value',
          ),
        ),
      ),
      IconButton(
        tooltip: strings.reduceValue(label),
        onPressed: scout.busy || value <= min
            ? null
            : () => scout.changeSettings(() => assign(value - 1)),
        icon: const Icon(Icons.remove),
      ),
      IconButton(
        tooltip: strings.increaseValue(label),
        onPressed: scout.busy || value >= max
            ? null
            : () => scout.changeSettings(() => assign(value + 1)),
        icon: const Icon(Icons.add),
      ),
    ],
  );

  Widget _resultControls() {
    final enabled = scout.settingsReady;
    return Panel(
      title: strings.resultDisplay,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.hideDme),
          value: scout.filters['hideDme'] as bool,
          onChanged: enabled
              ? (value) => scout.setFilter('hideDme', value)
              : null,
        ),
        Text(strings.dmePolicy, style: Theme.of(context).textTheme.bodySmall),
        PopupMenuButton<ScanOrder>(
          enabled: enabled,
          tooltip: strings.sortEndpoints,
          initialValue: ScanOrder.values.byName(
            scout.filters['sort'] as String,
          ),
          onSelected: (order) => scout.setFilter('sort', order.name),
          itemBuilder: (_) => [
            for (final order in ScanOrder.values)
              PopupMenuItem(value: order, child: Text(order.label(strings))),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                const Icon(Icons.sort),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    ScanOrder.values
                        .byName(scout.filters['sort'] as String)
                        .label(strings),
                  ),
                ),
                const Icon(Icons.arrow_drop_down),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _targets([List<String>? endpoints]) async {
    if (scout.busy || !scout.hasAccount) return;
    final started = await showDialog<bool>(
      context: context,
      builder: (_) => TargetDialog(scout: scout, endpoints: endpoints),
    );
    if (mounted && started == true) _select(1);
  }

  Widget _repeatResult(ScanResult result) => Panel(
    title: strings.recheck,
    children: [
      _progressLine(
        strings.repeatProgress,
        result.changes.length,
        result.repeatTotal,
      ),
      for (final change in result.changes)
        Text(
          [
            change['endpoint'] as String,
            if (change['status'] != 'ok') strings.repeatFailed,
            for (final (field, label) in [
              ('node', strings.newNode),
              ('exit', strings.newRegion),
            ])
              if (change[field] != change['old_$field'])
                '$label · ${_knownValue(change['old_$field'])} → ${_knownValue(change[field])}',
            if (change['status'] == 'ok' &&
                change['node'] == change['old_node'] &&
                change['exit'] == change['old_exit'])
              strings.unchangedLocation,
            if (scout.filters['hideDme'] == true &&
                change['node']?.toString().toUpperCase() == 'DME')
              strings.hiddenNode,
          ].join(' · '),
        ),
    ],
  );

  Widget _attemptSummary(ScanResult result) {
    final remaining = result.number('total') - result.number('complete');
    final attempts = result.number('attempts');
    return Text(
      [
        if (result.flag('manual')) strings.manualMarker,
        strings.connectionAttempts(attempts),
        if (result.flag('canceled') && remaining > 0)
          strings.unfinishedAddresses(remaining),
      ].join(' · '),
      style: Theme.of(context).textTheme.bodySmall,
    );
  }

  Widget _progress(ScanResult result) => Panel(
    title: strings.scanProgress,
    children: [
      if (result.repeatTotal > 0)
        _progressLine(
          strings.repeatProgress,
          result.changes.length,
          result.repeatTotal,
        )
      else ...[
        if ((!result.flag('done') || result.flag('canceled')) &&
            result.number('port_checks_complete') <
                result.number('port_checks_total'))
          _progressLine(
            strings.discoveringPorts,
            result.number('port_checks_complete'),
            result.number('port_checks_total'),
          ),
        _progressLine(
          strings.endpointsChecked,
          result.number('complete'),
          result.number('total'),
        ),
        _attemptSummary(result),
        if (result.number('speed_total') > 0)
          _progressLine(
            strings.speedTested,
            result.number('speed_complete'),
            result.number('speed_total'),
          )
        else if (result.flag('speed_enabled') &&
            result.flag('done') &&
            !result.flag('canceled'))
          Text(strings.noSpeedCandidates),
      ],
    ],
  );

  Widget _progressLine(String label, int count, int total) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(strings.progressCount(label, count, total)),
      const SizedBox(height: 4),
      LinearProgressIndicator(
        value: total > 0 ? count / total : 0,
        semanticsLabel: label,
      ),
    ],
  );

  Widget _results(ScanResult result) {
    final visible = result.working.toList();
    final rejected = result.rejected.toList();
    final passed = result.number('working');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          strings.visibleResults(visible.length, passed),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (visible.isEmpty) ...[
          Text(
            passed > 0
                ? strings.allHidden
                : !result.flag('done')
                ? strings.waitingForResults
                : result.flag('canceled')
                ? strings.scanCanceled
                : strings.nonePassed,
          ),
          if (result.flag('done'))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _select(0),
                icon: const Icon(Icons.radar),
                label: Text(strings.scannerTab),
              ),
            ),
        ] else ...[
          Text(
            strings.profileKeyWarning,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final row in visible) _endpoint(row),
        ],
        if (rejected.isNotEmpty)
          Card(
            child: ExpansionTile(
              key: ValueKey((
                'rejected',
                scout.scanGeneration,
                visible.isEmpty && result.flag('done'),
              )),
              initiallyExpanded: visible.isEmpty && result.flag('done'),
              title: Text('${strings.rejectedEndpoints} (${rejected.length})'),
              children: [
                for (final row in rejected)
                  ListTile(
                    title: Text(row['endpoint'] as String),
                    trailing: scout.busy
                        ? null
                        : IconButton(
                            tooltip: strings.recheck,
                            onPressed: () =>
                                _targets([row['endpoint'] as String]),
                            icon: const Icon(Icons.refresh),
                          ),
                    subtitle: Text(
                      [
                        Notice.fromWire(row['issue']).localized(strings),
                        ..._timing(row),
                      ].join('\n'),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Iterable<String> _timing(Map<String, dynamic> row) sync* {
    if (row['plan'] case final Map plan) yield planDescription(strings, plan);
    if (row['checked_at_ms'] case final int stamp) {
      final date = DateTime.fromMillisecondsSinceEpoch(stamp);
      final locale = MaterialLocalizations.of(context);
      final time = locale.formatTimeOfDay(
        TimeOfDay.fromDateTime(date),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      yield strings.checkedAt('${locale.formatShortDate(date)} · $time');
    }
    if (row['elapsed_ms'] case final int elapsed) {
      yield strings.probeDuration(elapsed);
    }
  }

  String _knownValue(Object? value) =>
      value is String && value.isNotEmpty ? value : strings.unknownValue;

  Widget _exportButton(String endpoint, String config) => Builder(
    builder: (context) => IconButton(
      tooltip: strings.exportEndpoint(endpoint),
      icon: const Icon(Icons.ios_share),
      onPressed: () async {
        final origin = _shareOrigin(context);
        try {
          await exportProfile(endpoint, config, origin);
        } catch (_) {
          scout.report(const Notice(NoticeCode.profileExportFailed));
        }
      },
    ),
  );

  Widget _endpoint(Map<String, dynamic> row) {
    final endpoint = row['endpoint'] as String;
    final skipped = row['speed_skip'] == 'dme';
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final location = [
      strings.nodeName(_knownValue(row['colo'])),
      [
        row['city'],
        row['colo_country'],
      ].whereType<String>().where((s) => s.isNotEmpty).join(', '),
      strings.shortExit(_knownValue(row['exit'])),
    ].where((s) => s.isNotEmpty).join(' · ');
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(endpoint, style: theme.textTheme.titleMedium),
        Text(location, style: muted),
      ],
    );
    Widget metric(String name, String label, String Function(double) format) {
      final value = row[name];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value is num
                ? format(
                    name == 'rtt_ms'
                        ? (value * 10).round() / 10
                        : value.toDouble(),
                  )
                : '—',
            semanticsLabel: value is num ? null : strings.unmeasured,
            style: theme.textTheme.titleSmall,
          ),
          Text(label, style: muted),
        ],
      );
    }

    final rtt = metric('rtt_ms', 'RTT', strings.milliseconds);
    final loss = metric('loss_pct', strings.loss, strings.percent);
    final speed = metric('speed_mbps', strings.download, strings.megabits);
    final showSpeed =
        !skipped &&
        (row['speed_mbps'] != null || row['speed_attempted'] == true);
    return Card(
      key: ValueKey((scout.scanGeneration, endpoint)),
      color: theme.colorScheme.surfaceContainer,
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        expandedAlignment: Alignment.centerLeft,
        controlAffinity: ListTileControlAffinity.trailing,
        title: LayoutBuilder(
          builder: (context, box) {
            final wide =
                box.maxWidth >= 620 &&
                MediaQuery.textScalerOf(context).scale(14) <= 18;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(flex: 4, child: identity),
                    if (wide) ...[
                      Expanded(flex: 2, child: rtt),
                      Expanded(flex: 2, child: loss),
                      Expanded(
                        flex: 2,
                        child: showSpeed ? speed : const SizedBox.shrink(),
                      ),
                    ],
                    if (row['config'] case final String config)
                      if (!scout.busy || scout.scan?.repeatTotal == 0)
                        _exportButton(endpoint, config),
                  ],
                ),
                if (!wide) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 18,
                    runSpacing: 4,
                    children: [rtt, loss, if (showSpeed) speed],
                  ),
                ],
                if (skipped)
                  Text(
                    row['speed_attempted'] == true
                        ? strings.dmeChanged
                        : strings.dmeSkipped,
                    style: muted,
                  ),
              ],
            );
          },
        ),
        children: [
          Text(strings.exitRegion(_knownValue(row['exit'])), style: muted),
          for (final line in _timing(row)) Text(line, style: muted),
          if (!scout.busy)
            TextButton.icon(
              onPressed: () => _targets([endpoint]),
              icon: const Icon(Icons.refresh),
              label: Text(strings.recheck),
            ),
        ],
      ),
    );
  }

  void _about() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('WarpScout-X'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _version.isEmpty
                ? strings.developmentBuild
                : strings.releaseBuild(_version, _build),
          ),
          const SizedBox(height: 12),
          Text(strings.aboutDescription),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            try {
              if (await launchUrl(
                Uri.parse(_website),
                mode: LaunchMode.externalApplication,
              ))
                return;
            } catch (_) {
              // The platform may reject a launch even if a browser is installed.
            }
            if (context.mounted) Navigator.pop(context);
            scout.report(const Notice(NoticeCode.websiteOpenFailed));
          },
          child: Text(strings.appWebsite),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.close),
        ),
      ],
    ),
  );

  void _openPanel(
    String Function(AppLocalizations) title,
    List<Widget> Function() content,
  ) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(title(AppLocalizations.of(context))),
            actions: [_LanguageMenu(scout)],
          ),
          body: SafeArea(
            top: false,
            child: ListenableBuilder(
              listenable: scout,
              builder: (context, _) => _page(content()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(List<Widget> children, {double maxWidth = 740}) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: ListView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(
          ScoutTheme.inset,
          4,
          ScoutTheme.inset,
          ScoutTheme.inset,
        ),
        children: children,
      ),
    ),
  );

  Widget _message(Notice message) => Semantics(
    liveRegion: true,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(ScoutTheme.space),
        child: Text(message.localized(strings)),
      ),
    ),
  );

  Widget _actionRow({
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: ScoutTheme.space),
    child: Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    ),
  );

  Widget _scanAction() => scout.busy
      ? OutlinedButton.icon(
          onPressed: scout.cancel,
          icon: const Icon(Icons.stop_circle_outlined),
          label: Text(strings.cancelScanAction),
        )
      : FilledButton.icon(
          onPressed: scout.hasAccount && scout.settingsReady
              ? scout.startScan
              : null,
          icon: const Icon(Icons.radar),
          label: Text(strings.startScan),
        );

  Widget _scanner(ScanResult? result) => _page([
    _SectionHeading(
      title: scout.busy && result != null
          ? strings.scanning
          : strings.scannerHeading,
      subtitle: 'AmneziaWG · IPv4',
    ),
    if (scout.busy) ...[
      _scanAction(),
      const SizedBox(height: ScoutTheme.space),
      if (result != null && !result.flag('done')) ...[
        _progress(result),
        _stats(result),
        _actionRow(
          icon: Icons.insights_outlined,
          title: strings.partialResults,
          onTap: () => _select(1),
        ),
      ],
    ] else ...[
      _actionRow(
        icon: Icons.person_outline,
        title: strings.warpAccount,
        subtitle: scout.hasAccount
            ? scout.saved
                  ? strings.savedOnDevice
                  : strings.loadedForSession
            : strings.createOrImport,
        onTap: () => _openPanel(
          (strings) => strings.warpAccount,
          () => [
            _account(),
            if (scout.busy) _scanAction(),
            if (scout.message case final message?) _message(message),
          ],
        ),
      ),
      Panel(
        title: strings.scanPlan,
        children: [
          _Metric(strings.endpoints, '${scout.count}'),
          Text(
            [
              strings.workerCount(scout.workers),
              strings.attemptSeconds('${scout.timeout}'),
              scout.port == 0
                  ? strings.autoUdpPort
                  : strings.manualUdpPort('${scout.port}'),
            ].join(' · '),
          ),
          Text(
            [
              scout.durability ? strings.rttEnabled : strings.rttDisabled,
              scout.measureSpeed
                  ? strings.downloadEnabled
                  : strings.downloadDisabled,
            ].join(' · '),
          ),
        ],
      ),
      _scanAction(),
      if (scout.hasAccount)
        TextButton.icon(
          onPressed: () => _targets(),
          icon: const Icon(Icons.playlist_add_check),
          label: Text(strings.manualCheck),
        ),
      const SizedBox(height: ScoutTheme.space),
      _actionRow(
        icon: Icons.tune,
        title: strings.scanSettings,
        onTap: () => _openPanel(
          (strings) => strings.scanSettings,
          () => [_settings(), _settingsFiles()],
        ),
      ),
      if (result != null) ...[
        _actionRow(
          icon: Icons.insights_outlined,
          title: strings.lastScan,
          subtitle: strings.checkedSummary(
            result.number('complete'),
            result.number('total'),
          ),
          onTap: () => _select(1),
        ),
        _progress(result),
      ],
    ],
    if (scout.removedFilters) Text(strings.removedFilters),
    if (scout.settingsMessage case final message?) _message(message),
    if (scout.message case final message?) _message(message),
  ]);

  Widget _stats(ScanResult result) => Padding(
    padding: const EdgeInsets.only(bottom: ScoutTheme.space),
    child: Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        for (final (label, count) in [
          (strings.checked, result.number('complete')),
          (strings.passed, result.number('working')),
          (strings.failed, result.number('failed')),
          (strings.dropped, result.number('torn')),
          (strings.hiddenDme, result.number('complete') - result.rows.length),
        ])
          Text(
            '$label · $count',
            style: Theme.of(context).textTheme.labelLarge,
          ),
      ],
    ),
  );

  Widget _resultPage(ScanResult? result) => _page([
    _SectionHeading(
      title: strings.scanResults,
      subtitle: result == null
          ? null
          : [
              strings.checkedSummary(
                result.number('complete'),
                result.number('total'),
              ),
              result.flag('canceled')
                  ? strings.canceled
                  : result.flag('done')
                  ? strings.complete
                  : strings.inProgress,
            ].join(' · '),
    ),
    if (scout.busy) ...[
      _scanAction(),
      const SizedBox(height: ScoutTheme.space),
    ],
    if (scout.message case final message?) ...[
      _message(message),
      const SizedBox(height: ScoutTheme.space),
    ],
    if (result != null) ...[
      _attemptSummary(result),
      const SizedBox(height: ScoutTheme.space),
      _stats(result),
    ],
    if (result != null && result.repeatTotal > 0) _repeatResult(result),
    _resultControls(),
    if (!scout.busy && result != null && result.rows.length > 1)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _targets([
            for (final row in result.rows) row['endpoint'] as String,
          ]),
          icon: const Icon(Icons.checklist),
          label: Text(strings.recheckMany),
        ),
      ),
    if (result == null)
      Panel(
        title: strings.workingEndpoints,
        children: [Text(strings.resultsPlaceholder)],
      )
    else ...[
      _results(result),
    ],
  ], maxWidth: 1000);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= ScoutTheme.wideLayout;
      return Scaffold(
        appBar: AppBar(
          title: const Text('WarpScout-X'),
          actions: [
            _LanguageMenu(scout),
            IconButton(
              onPressed: _about,
              icon: const Icon(Icons.info_outline),
              tooltip: strings.aboutApp,
            ),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _destination,
                onDestinationSelected: _select,
                destinations: [
                  NavigationDestination(
                    icon: Icon(Icons.radar),
                    label: strings.scannerTab,
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.insights_outlined),
                    label: strings.resultsTab,
                  ),
                ],
              ),
        body: SafeArea(
          top: false,
          child: Row(
            children: [
              if (wide)
                NavigationRail(
                  selectedIndex: _destination,
                  onDestinationSelected: _select,
                  labelType: NavigationRailLabelType.all,
                  scrollable: true,
                  destinations: [
                    NavigationRailDestination(
                      icon: Icon(Icons.radar),
                      label: Text(strings.scannerTab),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.insights_outlined),
                      label: Text(strings.resultsTab),
                    ),
                  ],
                ),
              Expanded(
                key: const ValueKey('scout-destinations'),
                child: ListenableBuilder(
                  listenable: scout,
                  builder: (context, _) => IndexedStack(
                    index: _destination,
                    sizing: StackFit.expand,
                    children: [_scanner(scout.scan), _resultPage(scout.scan)],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu(this.scout);

  final Scout scout;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: scout,
      builder: (context, _) => PopupMenuButton<AppLanguage>(
        tooltip: strings.language,
        icon: const Icon(Icons.language),
        enabled: scout.settingsReady,
        initialValue: scout.language,
        onSelected: (language) {
          if (language != scout.language) {
            scout.changeSettings(() => scout.language = language);
          }
        },
        itemBuilder: (context) => [
          for (final language in AppLanguage.values)
            CheckedPopupMenuItem<AppLanguage>(
              value: language,
              checked: scout.language == language,
              child: Text(language.label(strings)),
            ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: ScoutTheme.space),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (subtitle case final text?)
            Text(
              text,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: theme.textTheme.titleLarge),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0) const SizedBox(height: 8),
            children[index],
          ],
        ],
      ),
    ),
  );
}

class AwgPage extends StatefulWidget {
  const AwgPage({
    super.key,
    required this.initial,
    required this.languageAction,
  });
  final AwgSettings initial;
  final Widget languageAction;

  @override
  State<AwgPage> createState() => _AwgPageState();
}

class _AwgPageState extends State<AwgPage> {
  late final jc = TextEditingController(text: '${widget.initial.jc}');
  late final jmin = TextEditingController(text: '${widget.initial.jmin}');
  late final jmax = TextEditingController(text: '${widget.initial.jmax}');
  late final packet = TextEditingController(text: widget.initial.packet);
  late String mode = widget.initial.mode;

  AppLocalizations get strings => AppLocalizations.of(context);
  Notice? error;

  void _preset(String presetMode) {
    final preset = AwgSettings(mode: presetMode);
    setState(() {
      jc.text = '${preset.jc}';
      jmin.text = '${preset.jmin}';
      jmax.text = '${preset.jmax}';
      packet.clear();
      mode = preset.mode;
      error = null;
    });
  }

  void _apply() {
    final numbers = [
      jc,
      jmin,
      jmax,
    ].map((field) => int.tryParse(field.text.trim())).toList();
    if (numbers.any((number) => number == null)) {
      setState(() => error = const Notice(NoticeCode.enterWholeNumbers));
      return;
    }
    final settings = AwgSettings(
      jc: numbers[0]!,
      jmin: numbers[1]!,
      jmax: numbers[2]!,
      mode: mode,
      packet: packet.text,
    );
    final problem = core.validateSettings(settings.wire);
    if (problem == null) {
      Navigator.pop(context, settings);
    } else {
      setState(() => error = problem);
    }
  }

  @override
  void dispose() {
    for (final field in [jc, jmin, jmax, packet]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(strings.awgSettings),
      actions: [
        widget.languageAction,
        TextButton(onPressed: _apply, child: Text(strings.apply)),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Panel(
              title: strings.junkPackets,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => _preset('default'),
                      child: Text(strings.restoreDefaults),
                    ),
                    OutlinedButton(
                      onPressed: () => _preset('off'),
                      child: Text(strings.noI1),
                    ),
                  ],
                ),
                for (final (label, field) in [
                  (strings.packetCount, jc),
                  (strings.minimumBytes, jmin),
                  (strings.maximumBytes, jmax),
                ])
                  TextField(
                    controller: field,
                    decoration: InputDecoration(labelText: label),
                    keyboardType: TextInputType.number,
                  ),
                Text(strings.junkLimits),
              ],
            ),
            Panel(
              title: strings.firstPacket,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: mode,
                  decoration: InputDecoration(labelText: strings.mode),
                  items: [
                    DropdownMenuItem(
                      value: 'default',
                      child: Text(strings.defaultMode),
                    ),
                    DropdownMenuItem(
                      value: 'off',
                      child: Text(strings.offMode),
                    ),
                    DropdownMenuItem(
                      value: 'custom',
                      child: Text(strings.customMode),
                    ),
                  ],
                  onChanged: (value) => setState(() => mode = value!),
                ),
                if (mode == 'custom')
                  TextField(
                    controller: packet,
                    decoration: InputDecoration(labelText: strings.i1Tags),
                    autocorrect: false,
                    maxLines: 4,
                  ),
              ],
            ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error!.localized(strings),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
