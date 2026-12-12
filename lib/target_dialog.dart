import 'package:flutter/material.dart';

import 'l10n/generated/app_localizations.dart';
import 'localization.dart';
import 'scout.dart';

String planDescription(AppLocalizations strings, Map plan) {
  final mode = switch (plan['mode']) {
    'off' => strings.offMode,
    'default' => strings.defaultMode,
    _ => strings.customMode,
  };
  return [
    "Jc ${plan['jc']}",
    "Jmin ${plan['jmin']}",
    "Jmax ${plan['jmax']}",
    "I1 · $mode",
    strings.attemptSeconds("${plan['timeout']}"),
    plan['durability'] == true ? strings.rttEnabled : strings.rttDisabled,
  ].join(' · ');
}

class TargetDialog extends StatefulWidget {
  const TargetDialog({super.key, required this.scout, this.endpoints});
  final Scout scout;
  // Null opens manual input. A single result is preselected.
  final List<String>? endpoints;

  @override
  State<TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<TargetDialog> {
  final selected = <String>{};
  String input = '';
  String? error;
  bool previous = true;

  @override
  void initState() {
    super.initState();
    if (widget.endpoints?.length == 1) selected.add(widget.endpoints!.single);
  }

  void _submit() {
    final scout = widget.scout;
    final strings = AppLocalizations.of(context);
    final mode = widget.endpoints == null
        ? TargetMode.manual
        : previous
        ? TargetMode.previous
        : TargetMode.current;
    final lines = mode == TargetMode.manual
        ? input.split(RegExp(r'\r\n?|\n'))
        : selected.toList();
    if (scout.checkTargets(mode, lines)) {
      Navigator.pop(context, true);
    } else {
      setState(
        () => error =
            scout.message?.localized(strings) ?? strings.coreStartFailed,
      );
      // Keep input errors in the dialog while the user corrects the list.
      scout.change(() => scout.message = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final scout = widget.scout;
    final endpoints = widget.endpoints;
    final manual = endpoints == null;
    return AlertDialog(
      scrollable: true,
      title: Text(manual ? strings.manualCheck : strings.recheck),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(manual ? strings.manualHelp : strings.recheckHelp),
            const SizedBox(height: 12),
            if (manual)
              TextField(
                minLines: 3,
                maxLines: 6,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration(labelText: strings.manualHint),
                onChanged: (value) => setState(() {
                  input = value;
                  error = null;
                }),
              )
            else ...[
              if (endpoints.length == 1)
                Text(
                  endpoints.single,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(strings.previousPlan),
                value: previous,
                onChanged: (value) => setState(() => previous = value),
              ),
            ],
            if (!manual && previous && endpoints.length == 1)
              for (final row
                  in scout.scan?.rows ?? const <Map<String, dynamic>>[])
                if (row['endpoint'] == endpoints.single && row['plan'] is Map)
                  Text(planDescription(strings, row['plan'] as Map)),
            if (manual || !previous)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  [
                    strings.currentPlan,
                    planDescription(strings, {
                      ...scout.awg.wire,
                      'mode': scout.awg.mode,
                      'timeout': scout.timeout,
                      'durability': scout.durability,
                    }),
                    if (manual)
                      scout.measureSpeed
                          ? strings.downloadEnabled
                          : strings.downloadDisabled,
                  ].join(' · '),
                ),
              ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (endpoints != null && endpoints.length > 1)
              for (final endpoint in endpoints)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(endpoint),
                  value: selected.contains(endpoint),
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      selected.add(endpoint);
                    } else {
                      selected.remove(endpoint);
                    }
                  }),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: (manual ? input.trim().isEmpty : selected.isEmpty)
              ? null
              : _submit,
          child: Text(strings.checkNow),
        ),
      ],
    );
  }
}
