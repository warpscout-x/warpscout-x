import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account_store.dart';
import 'core.dart' as core;
import 'profile_io.dart';
import 'scout.dart';
import 'scout_theme.dart';
import 'settings_store.dart';

void main() => runApp(const WarpScout());

const _website = 'https://warpscout-x.github.io/';
const _version = String.fromEnvironment('WARP_APP_VERSION');
const _build = String.fromEnvironment('WARP_APP_BUILD');

class WarpScout extends StatelessWidget {
  const WarpScout({
    super.key,
    this.accountStore = const AccountStore(),
    this.settingsStore = const SettingsStore(),
  });

  final AccountStore accountStore;
  final SettingsStore settingsStore;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'WarpScout-X',
    debugShowCheckedModeBanner: false,
    theme: ScoutTheme.build(Brightness.light),
    darkTheme: ScoutTheme.build(Brightness.dark),
    home: ScoutPage(
      accountStore: accountStore,
      createScout: () =>
          Scout(storage: accountStore, settingsStore: settingsStore),
    ),
  );
}

class ScoutPage extends StatefulWidget {
  const ScoutPage({super.key, required this.accountStore, this.createScout});

  final AccountStore accountStore;
  final Scout Function()? createScout;

  @override
  State<ScoutPage> createState() => _ScoutPageState();
}

class _ScoutPageState extends State<ScoutPage> with WidgetsBindingObserver {
  late final scout =
      widget.createScout?.call() ?? Scout(storage: widget.accountStore);
  int _destination = 0;

  void _select(int destination) {
    if (_destination == destination) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _destination = destination);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    scout.initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) scout.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    scout.dispose();
    super.dispose();
  }

  Future<bool> _confirm(String title, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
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
          'Replace the current WARP account?',
          'Choose account file',
        ))
      return;
    if (!mounted) return;
    try {
      final data = await selectAccount();
      if (data == null || !mounted) return;
      await scout.importAccount(data);
    } on FormatException catch (error) {
      scout.report(error.message);
    } catch (_) {
      scout.report('Could not open the selected account file.');
    }
    if (!mounted) return;
    if (scout.message case final message?) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Rect? _shareOrigin(BuildContext context) {
    final box = context.findRenderObject();
    return box is RenderBox ? box.localToGlobal(Offset.zero) & box.size : null;
  }

  Future<void> _exportAccount(BuildContext anchor) async {
    final origin = _shareOrigin(anchor);
    if (!await _confirm('Export account data and its private key?', 'Export')) {
      return;
    }
    if (!mounted) return;
    try {
      final data = scout.accountData();
      if (data != null) await exportAccount(data, origin);
    } catch (_) {
      scout.report('Could not export the account file.');
    }
  }

  Future<void> _editAwg() async {
    final settings = await Navigator.of(context).push<AwgSettings>(
      MaterialPageRoute(builder: (_) => AwgPage(initial: scout.awg)),
    );
    if (mounted && settings != null)
      scout.changeSettings(() => scout.awg = settings);
  }

  Widget _account() => Panel(
    title: 'WARP account',
    children: [
      if (scout.accountLoadError case final error?)
        Semantics(liveRegion: true, child: Text(error)),
      if ((!scout.ready || scout.accountLoadError != null) && !scout.busy)
        OutlinedButton(
          onPressed: scout.restore,
          child: const Text('Retry loading account'),
        ),
      if (scout.hasAccount) ...[
        Text(scout.saved ? 'Saved on this device' : 'Loaded for this session'),
        if (!scout.saved)
          TextButton(
            onPressed: scout.busy ? null : scout.saveActiveAccount,
            child: const Text('Retry saving'),
          ),
      ],
      if (scout.ready && !scout.hasAccount)
        const Text(
          'Create an account or import a file exported from WarpScout-X.',
        ),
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
                              'Register one WARP account?',
                              'Register',
                            ) &&
                            mounted)
                          scout.register();
                      },
                child: const Text('Create account'),
              ),
            OutlinedButton(
              onPressed: scout.busy ? null : _import,
              child: Text(
                scout.hasAccount ? 'Replace account' : 'Import account',
              ),
            ),
            if (scout.hasAccount)
              Builder(
                builder: (context) => OutlinedButton(
                  onPressed: scout.busy ? null : () => _exportAccount(context),
                  child: const Text('Export account'),
                ),
              ),
            if (scout.hasAccount)
              TextButton(
                onPressed: scout.busy
                    ? null
                    : () async {
                        if (await _confirm(
                              'Remove the account from this device?',
                              'Remove',
                            ) &&
                            mounted) {
                          await scout.remove();
                        }
                      },
                child: const Text('Remove account'),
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
      if (!await _confirm('Replace the current scan settings?', 'Import') ||
          !mounted ||
          scout.busy)
        return;
      final saved = await scout.replaceSettings(bytes);
      _settingsFeedback(
        saved ? 'Settings imported.' : 'Settings imported for this session.',
      );
    } on UnsupportedSettingsVersion {
      _settingsFeedback('This settings file uses an unsupported version.');
    } on FormatException catch (error) {
      _settingsFeedback(error.message);
    } catch (_) {
      _settingsFeedback('Could not import the selected settings file.');
    }
  }

  Future<void> _exportSettings(BuildContext anchor) async {
    try {
      if (await exportSettings(scout.settingsData(), _shareOrigin(anchor))) {
        _settingsFeedback('Settings exported.');
      }
    } catch (_) {
      _settingsFeedback('Could not export settings.');
    }
  }

  Future<void> _resetSettings() async {
    if (!await _confirm('Reset scan settings and result filters?', 'Reset') ||
        !mounted ||
        scout.busy)
      return;
    final saved = await scout.replaceSettings();
    _settingsFeedback(
      saved
          ? 'Default settings restored.'
          : 'Defaults restored for this session.',
    );
  }

  Widget _settingsFiles() => Panel(
    title: 'Manage settings',
    children: [
      if (scout.settingsMessage case final message?) _message(message),
      OutlinedButton(
        onPressed: scout.busy || !scout.settingsReady ? null : _importSettings,
        child: const Text('Import settings'),
      ),
      Builder(
        builder: (context) => OutlinedButton(
          onPressed: scout.settingsReady
              ? () => _exportSettings(context)
              : null,
          child: const Text('Export settings'),
        ),
      ),
      TextButton(
        onPressed: scout.busy || !scout.settingsReady ? null : _resetSettings,
        child: const Text('Reset settings'),
      ),
    ],
  );

  Widget _settings() => Panel(
    title: 'Scan settings',
    children: [
      const Text('AmneziaWG · IPv4'),
      DropdownButtonFormField<int>(
        isExpanded: true,
        key: ValueKey(scout.settingsRevision),
        initialValue: scout.port,
        decoration: const InputDecoration(labelText: 'UDP port'),
        items: scanPorts.map((port) {
          return DropdownMenuItem(
            value: port,
            child: Text(port == 0 ? 'Auto' : '$port'),
          );
        }).toList(),
        onChanged: scout.busy
            ? null
            : (value) => scout.changeSettings(() => scout.port = value!),
      ),
      _stepper(
        'Endpoints',
        scout.count,
        1,
        endpointLimit,
        (value) => scout.count = value,
      ),
      _stepper(
        'Workers',
        scout.workers,
        1,
        workerLimit,
        (value) => scout.workers = value,
      ),
      _stepper(
        'Timeout per attempt',
        scout.timeout,
        minimumTimeout,
        maximumTimeout,
        (value) => scout.timeout = value,
        unit: ' s',
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('AmneziaWG settings'),
        subtitle: Text(scout.awg.label),
        trailing: const Icon(Icons.chevron_right),
        onTap: scout.busy ? null : _editAwg,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Measure tunnel RTT and loss'),
        value: scout.durability,
        onChanged: scout.busy
            ? null
            : (value) => scout.changeSettings(() => scout.durability = value),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Measure download speed'),
        subtitle: scout.measureSpeed
            ? const Text('Up to 16 MiB per eligible endpoint after the scan.')
            : null,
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
    String unit = '',
  }) => Row(
    children: [
      Expanded(child: Text('$label: $value$unit')),
      IconButton(
        tooltip: 'Decrease $label',
        onPressed: scout.busy || value <= min
            ? null
            : () => scout.changeSettings(() => assign(value - 1)),
        icon: const Icon(Icons.remove),
      ),
      IconButton(
        tooltip: 'Increase $label',
        onPressed: scout.busy || value >= max
            ? null
            : () => scout.changeSettings(() => assign(value + 1)),
        icon: const Icon(Icons.add),
      ),
    ],
  );

  Widget _filters() {
    final enabled = scout.settingsReady && (!scout.busy || !scout.measureSpeed);
    return Panel(
      title: 'Results filters',
      children: [
        for (final (key, label) in const [
          ('includeNodes', 'Include nodes'),
          ('excludeNodes', 'Exclude nodes'),
          ('includeExit', 'Include exit countries'),
          ('excludeExit', 'Exclude exit countries'),
        ])
          TextFormField(
            key: ValueKey((key, scout.settingsRevision)),
            initialValue: scout.filters[key] as String,
            maxLength: 1024,
            decoration: InputDecoration(labelText: label, counterText: ''),
            autocorrect: false,
            enabled: enabled,
            onChanged: (value) => scout.setFilter(key, value),
          ),
        DropdownButtonFormField<ScanOrder>(
          isExpanded: true,
          key: ValueKey(scout.settingsRevision),
          initialValue: ScanOrder.values.byName(
            scout.filters['sort'] as String,
          ),
          decoration: const InputDecoration(
            labelText: 'Sort working endpoints',
          ),
          items: [
            for (final order in ScanOrder.values)
              DropdownMenuItem(
                value: order,
                child: Text(order.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: enabled
              ? (value) => scout.setFilter('sort', value!.name)
              : null,
        ),
      ],
    );
  }

  Widget _progress(ScanResult result) => Panel(
    title: 'Scan progress',
    children: [
      if (!result.flag('done') &&
          result.number('port_checks_complete') <
              result.number('port_checks_total'))
        _progressLine(
          'Discovering UDP ports',
          result.number('port_checks_complete'),
          result.number('port_checks_total'),
        ),
      _progressLine(
        'Endpoints checked',
        result.number('complete'),
        result.number('total'),
      ),
      if (result.number('speed_total') > 0)
        _progressLine(
          'Speed tested',
          result.number('speed_complete'),
          result.number('speed_total'),
        )
      else if (result.flag('speed_enabled') &&
          result.flag('done') &&
          !result.flag('canceled'))
        const Text('No eligible endpoints for the speed test.'),
    ],
  );

  Widget _progressLine(String label, int count, int total) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('$label: $count of $total'),
      const SizedBox(height: 4),
      LinearProgressIndicator(value: total > 0 ? count / total : 0),
    ],
  );

  Widget _results(ScanResult result) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Panel(
        title: 'Working endpoints',
        children: [
          if (result.working.isEmpty)
            Text(
              !result.flag('done')
                  ? 'Waiting for working results…'
                  : result.flag('canceled')
                  ? 'Scan canceled.'
                  : result.number('working') > 0
                  ? 'Filters hid all working endpoints. Review the filters or scan again.'
                  : 'No endpoints passed this scan.',
            ),
          if (result.working.isNotEmpty)
            const Text('Exported profiles contain the WARP private key.'),
          for (final row in result.working) _endpoint(row),
        ],
      ),
      if (result.rejected.isNotEmpty)
        Panel(
          title: 'Failed, torn down or canceled',
          children: [
            for (final row in result.rejected)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(row['endpoint'] as String),
                subtitle: Text(row['message'] as String),
              ),
          ],
        ),
    ],
  );

  String _metric(Object? value, String unit, int digits) =>
      value is num ? '${value.toStringAsFixed(digits)}$unit' : 'unmeasured';

  Widget _endpoint(Map<String, dynamic> row) {
    final endpoint = row['endpoint'] as String;
    final location = [
      row['city'],
      row['colo_country'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(', ');
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        );
        return Card(
          color: theme.colorScheme.surfaceContainer,
          child: Padding(
            padding: const EdgeInsets.all(ScoutTheme.space),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: ScoutTheme.space,
                  runSpacing: 4,
                  children: [
                    Text(endpoint, style: theme.textTheme.titleMedium),
                    Text(
                      'Passed',
                      style: muted?.copyWith(
                        color: ScoutTheme.success(context),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  "Node ${row['colo'] ?? 'Unknown'}${location.isEmpty ? '' : ' · $location'}",
                  style: muted,
                ),
                Text(
                  "Reported exit region: ${row['exit'] ?? 'Unknown'}",
                  style: muted,
                ),
                const SizedBox(height: ScoutTheme.space),
                Wrap(
                  spacing: ScoutTheme.inset,
                  runSpacing: 8,
                  children: [
                    _Metric('Tunnel RTT', _metric(row['rtt_ms'], ' ms', 1)),
                    _Metric('Loss', _metric(row['loss_pct'], '%', 0)),
                    if (row['speed_mbps'] != null ||
                        row['speed_attempted'] == true)
                      _Metric(
                        'Download',
                        _metric(row['speed_mbps'], ' Mbps', 1),
                      ),
                  ],
                ),
                if (row['config'] is String)
                  Builder(
                    builder: (context) => Tooltip(
                      message: 'Export profile for $endpoint',
                      child: TextButton.icon(
                        onPressed: () async {
                          final origin = _shareOrigin(context);
                          try {
                            await exportProfile(
                              endpoint,
                              row['config'] as String,
                              origin,
                            );
                          } catch (_) {
                            scout.report('Could not export the profile.');
                          }
                        },
                        icon: const Icon(Icons.ios_share, size: 18),
                        label: const Text('Export profile'),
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

  void _about() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('WarpScout-X'),
      scrollable: true,
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _version == '' ? 'Development build' : '$_version (build $_build)',
          ),
          SizedBox(height: 12),
          Text(
            'Tests Cloudflare WARP endpoints over AmneziaWG and exports profiles for compatible VPN clients.',
          ),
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
            scout.report('Could not open the WarpScout-X website.');
          },
          child: const Text('WarpScout-X website'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  void _openPanel(String title, List<Widget> Function() content) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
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

  Widget _message(String message) => Semantics(
    liveRegion: true,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(ScoutTheme.space),
        child: Text(message),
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
          label: const Text('Cancel'),
        )
      : FilledButton.icon(
          onPressed: scout.hasAccount && scout.settingsReady
              ? scout.startScan
              : null,
          icon: const Icon(Icons.radar),
          label: const Text('Start scan'),
        );

  Widget _scanner(ScanResult? result) => _page([
    _SectionHeading(
      title: scout.busy && result != null ? 'Scanning' : 'Endpoint scanner',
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
          title: 'View partial results',
          onTap: () => _select(1),
        ),
      ],
    ] else ...[
      _actionRow(
        icon: Icons.person_outline,
        title: 'WARP account',
        subtitle: scout.hasAccount
            ? scout.saved
                  ? 'Saved on this device'
                  : 'Loaded for this session'
            : 'Create or import an account',
        onTap: () => _openPanel(
          'WARP account',
          () => [
            _account(),
            if (scout.busy) _scanAction(),
            if (scout.message case final message?) _message(message),
          ],
        ),
      ),
      Panel(
        title: 'Scan plan',
        children: [
          _Metric('Endpoints', '${scout.count}'),
          Text(
            '${scout.workers} workers · ${scout.timeout} s per attempt · '
            '${scout.port == 0 ? 'Auto UDP port' : 'UDP port ${scout.port}'}',
          ),
          Text(
            'RTT and loss ${scout.durability ? 'on' : 'off'} · '
            'Download speed ${scout.measureSpeed ? 'on' : 'off'}',
          ),
        ],
      ),
      _scanAction(),
      const SizedBox(height: ScoutTheme.space),
      _actionRow(
        icon: Icons.tune,
        title: 'Scan settings',
        onTap: () =>
            _openPanel('Scan settings', () => [_settings(), _settingsFiles()]),
      ),
      if (result != null) ...[
        _actionRow(
          icon: Icons.insights_outlined,
          title: 'Last scan',
          subtitle:
              "${result.number('complete')} of ${result.number('total')} checked",
          onTap: () => _select(1),
        ),
        _progress(result),
      ],
    ],
    if (scout.settingsMessage case final message?) _message(message),
    if (scout.message case final message?) _message(message),
  ]);

  Widget _stats(ScanResult result) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = switch (constraints.maxWidth) {
        >= 720 => 4,
        >= 220 => 2,
        _ => 1,
      };
      final width =
          (constraints.maxWidth - (columns - 1) * ScoutTheme.space) / columns;
      return Padding(
        padding: const EdgeInsets.only(bottom: ScoutTheme.space),
        child: Wrap(
          spacing: ScoutTheme.space,
          runSpacing: ScoutTheme.space,
          children: [
            for (final (label, value) in [
              ('Checked', result.number('complete')),
              ('Passed', result.number('working')),
              ('Failed', result.number('failed')),
              (
                'Hidden by filters',
                result.number('complete') - result.rows.length,
              ),
            ])
              SizedBox(
                width: width,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(ScoutTheme.space),
                    child: _Metric(label, '$value'),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _resultPage(ScanResult? result) => _page([
    _SectionHeading(
      title: 'Scan results',
      subtitle: result == null
          ? null
          : "${result.number('complete')} of ${result.number('total')} checked"
                "${result.flag('canceled')
                    ? ' · Canceled'
                    : result.flag('done')
                    ? ' · Complete'
                    : ' · In progress'}",
    ),
    if (scout.busy) ...[
      _scanAction(),
      const SizedBox(height: ScoutTheme.space),
    ],
    if (scout.message case final message?) ...[
      _message(message),
      const SizedBox(height: ScoutTheme.space),
    ],
    if (result != null) _stats(result),
    _actionRow(
      icon: Icons.filter_list,
      title: 'Results filters',
      subtitle: ScanOrder.values.byName(scout.filters['sort'] as String).label,
      onTap: () => _openPanel('Results filters', () => [_filters()]),
    ),
    if (result == null)
      const Panel(
        title: 'Working endpoints',
        children: [Text('Results will appear after the scan starts.')],
      )
    else ...[
      if (result.number('torn') > 0) Text("${result.number('torn')} torn down"),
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
            IconButton(
              onPressed: _about,
              icon: const Icon(Icons.info_outline),
              tooltip: 'About WarpScout-X',
            ),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _destination,
                onDestinationSelected: _select,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.radar),
                    label: 'Scanner',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.insights_outlined),
                    label: 'Results',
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
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.radar),
                      label: Text('Scanner'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.insights_outlined),
                      label: Text('Results'),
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
  const AwgPage({super.key, required this.initial});
  final AwgSettings initial;

  @override
  State<AwgPage> createState() => _AwgPageState();
}

class _AwgPageState extends State<AwgPage> {
  late final jc = TextEditingController(text: '${widget.initial.jc}');
  late final jmin = TextEditingController(text: '${widget.initial.jmin}');
  late final jmax = TextEditingController(text: '${widget.initial.jmax}');
  late final packet = TextEditingController(text: widget.initial.packet);
  late String mode = widget.initial.mode;
  String? error;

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
      setState(() => error = 'Enter whole numbers for Jc, Jmin and Jmax.');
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
      title: const Text('AmneziaWG settings'),
      actions: [TextButton(onPressed: _apply, child: const Text('Apply'))],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Panel(
              title: 'Junk packets',
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => _preset('default'),
                      child: const Text('Restore defaults'),
                    ),
                    OutlinedButton(
                      onPressed: () => _preset('off'),
                      child: const Text('No I1'),
                    ),
                  ],
                ),
                for (final (label, field) in [
                  ('Packet count (Jc)', jc),
                  ('Minimum bytes (Jmin)', jmin),
                  ('Maximum bytes (Jmax)', jmax),
                ])
                  TextField(
                    controller: field,
                    decoration: InputDecoration(labelText: label),
                    keyboardType: TextInputType.number,
                  ),
                const Text('Use 1–128 packets and 1–1280 bytes per packet.'),
              ],
            ),
            Panel(
              title: 'First packet (I1)',
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: 'Mode'),
                  items: const [
                    DropdownMenuItem(value: 'default', child: Text('Default')),
                    DropdownMenuItem(value: 'off', child: Text('Off')),
                    DropdownMenuItem(value: 'custom', child: Text('Custom')),
                  ],
                  onChanged: (value) => setState(() => mode = value!),
                ),
                if (mode == 'custom')
                  TextField(
                    controller: packet,
                    decoration: const InputDecoration(labelText: 'I1 tags'),
                    autocorrect: false,
                    maxLines: 4,
                  ),
              ],
            ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
