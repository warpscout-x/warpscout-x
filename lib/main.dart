import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account_store.dart';
import 'core.dart' as core;
import 'profile_io.dart';
import 'scout.dart';

void main() => runApp(const WarpScout());

const _website = 'https://warpscout-x.github.io/';
const _version = String.fromEnvironment('WARP_APP_VERSION');
const _build = String.fromEnvironment('WARP_APP_BUILD');

class WarpScout extends StatelessWidget {
  const WarpScout({super.key, this.accountStore = const AccountStore()});

  final AccountStore accountStore;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'WarpScout-X',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xff146f80)),
    darkTheme: ThemeData(
      colorSchemeSeed: const Color(0xff479eae),
      brightness: Brightness.dark,
    ),
    home: ScoutPage(accountStore: accountStore),
  );
}

class ScoutPage extends StatefulWidget {
  const ScoutPage({super.key, required this.accountStore});

  final AccountStore accountStore;

  @override
  State<ScoutPage> createState() => _ScoutPageState();
}

class _ScoutPageState extends State<ScoutPage> with WidgetsBindingObserver {
  late final scout = Scout(storage: widget.accountStore);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    scout.restore();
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
    if (mounted && settings != null) scout.change(() => scout.awg = settings);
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

  Widget _settings() => Panel(
    title: 'Scan settings',
    children: [
      const Text('AmneziaWG · IPv4'),
      DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: scout.port,
        decoration: const InputDecoration(labelText: 'UDP port'),
        items: const [0, 2408, 500, 1701, 4500].map((port) {
          return DropdownMenuItem(
            value: port,
            child: Text(port == 0 ? 'Auto' : '$port'),
          );
        }).toList(),
        onChanged: scout.busy
            ? null
            : (value) => scout.change(() => scout.port = value!),
      ),
      _stepper('Endpoints', scout.count, 1, 24, (value) => scout.count = value),
      _stepper(
        'Workers',
        scout.workers,
        1,
        3,
        (value) => scout.workers = value,
      ),
      _stepper(
        'Timeout per attempt',
        scout.timeout,
        8,
        30,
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
            : (value) => scout.change(() => scout.durability = value),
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
            : (value) => scout.change(() => scout.measureSpeed = value),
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
            : () => scout.change(() => assign(value - 1)),
        icon: const Icon(Icons.remove),
      ),
      IconButton(
        tooltip: 'Increase $label',
        onPressed: scout.busy || value >= max
            ? null
            : () => scout.change(() => assign(value + 1)),
        icon: const Icon(Icons.add),
      ),
    ],
  );

  Widget _filters() {
    final enabled = !scout.busy || !scout.measureSpeed;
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
            initialValue: scout.filters[key] as String,
            decoration: InputDecoration(labelText: label),
            autocorrect: false,
            enabled: enabled,
            onChanged: (value) => scout.setFilter(key, value),
          ),
        DropdownButtonFormField<ScanOrder>(
          isExpanded: true,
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

  Widget _progress() {
    final result = scout.scan;
    return Panel(
      title: 'Scan',
      children: [
        if (scout.busy)
          OutlinedButton(onPressed: scout.cancel, child: const Text('Cancel'))
        else
          FilledButton.icon(
            onPressed: scout.hasAccount ? scout.startScan : null,
            icon: const Icon(Icons.radar),
            label: const Text('Start scan'),
          ),
        if (result != null) ...[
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
          Text(
            "${result.working.length} working shown · ${result.number('failed')} failed · ${result.number('torn')} torn down",
          ),
          if (result.number('complete') > result.rows.length)
            Text(
              '${result.number('complete') - result.rows.length} hidden by filters',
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
        if (scout.message != null)
          Semantics(liveRegion: true, child: Text(scout.message!)),
      ],
    );
  }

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
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(endpoint),
      subtitle: Text(
        [
          "Node ${row['colo'] ?? 'Unknown'}${location.isEmpty ? '' : ' · $location'}",
          "Reported exit region: ${row['exit'] ?? 'Unknown'}",
          "Tunnel RTT ${_metric(row['rtt_ms'], ' ms', 1)} · Loss ${_metric(row['loss_pct'], '%', 0)}",
          if (row['speed_mbps'] != null)
            "Download ${_metric(row['speed_mbps'], ' Mbps', 1)}",
          if (row['speed_mbps'] == null && row['speed_attempted'] == true)
            'Download speed unavailable',
        ].join('\n'),
      ),
      trailing: row['config'] is String
          ? Builder(
              builder: (context) => IconButton(
                tooltip: 'Export profile for $endpoint',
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
                icon: const Icon(Icons.ios_share),
              ),
            )
          : null,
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: scout,
    builder: (context, _) => Scaffold(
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
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final result = scout.scan;
            final controls = [_account(), _settings()];
            final output = [
              _progress(),
              _filters(),
              if (result != null) _results(result),
            ];
            if (constraints.maxWidth >= 880) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 350,
                    child: ListView(
                      padding: const EdgeInsets.all(14),
                      children: controls,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(14),
                      children: output,
                    ),
                  ),
                ],
              );
            }
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [...controls, ...output],
            );
          },
        ),
      ),
    ),
  );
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
