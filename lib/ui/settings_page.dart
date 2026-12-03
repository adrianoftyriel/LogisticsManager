import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../data/settings.dart';
import '../update/updater.dart';
import 'format.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.app});
  final AppState app;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppState get app => widget.app;
  late final _name = TextEditingController(text: app.settings.deviceName);
  late final _code = TextEditingController(
    text: AppSettings.formatCode(app.settings.syncCode),
  );
  final Map<String, TextEditingController> _keys = {};

  @override
  void initState() {
    super.initState();
    for (final fields in AppSettings.keyFields.values) {
      for (final f in fields) {
        _keys[f.$1] = TextEditingController(text: app.settings.key(f.$1));
      }
    }
  }

  static String _every(int m) =>
      m < 60 ? '$m minutes' : (m == 60 ? 'hour' : '${m ~/ 60} hours');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([app.sync, app.settings, app.updates]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Checking and notifications',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              key: ValueKey(app.settings.pollMinutes),
              initialValue: app.settings.pollMinutes,
              decoration: InputDecoration(
                labelText: 'Check packages every',
                helperText: Platform.isAndroid
                    ? 'In the background Android checks at most every 15 minutes, and may delay it to save battery.'
                    : 'While the app is running (including in the tray).',
              ),
              items: [
                for (final m in AppSettings.pollChoices)
                  DropdownMenuItem(value: m, child: Text(_every(m))),
              ],
              onChanged: (m) {
                if (m != null) app.settings.update(pollMinutes: m);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Notify me when a package changes state'),
              subtitle: const Text(
                'e.g. in transit → out for delivery → delivered',
              ),
              value: app.settings.notifyEnabled,
              onChanged: (v) => app.settings.update(notifyEnabled: v),
            ),
            if (Platform.isWindows) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Minimise to the system tray'),
                subtitle: const Text(
                  'Closing or minimising keeps checking and syncing in the background. Quit from the tray icon.',
                ),
                value: app.settings.minimizeToTray,
                onChanged: (v) => app.settings.update(minimizeToTray: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Start with Windows'),
                subtitle: const Text(
                  'Starts hidden in the tray when you sign in.',
                ),
                value: app.settings.startWithWindows,
                onChanged: (v) => app.settings.update(startWithWindows: v),
              ),
            ],
            const Divider(height: 40),
            Text('Wi-Fi sync', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text(
              'Devices that share the same sync code find each other on the same Wi-Fi and keep their packages in step automatically. '
              'API keys stay on each device and are never synced.',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Sync with my other devices'),
              value: app.settings.syncEnabled,
              onChanged: (v) async {
                await app.settings.update(syncEnabled: v);
                setState(() {});
              },
            ),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'This device\'s name',
              ),
              onSubmitted: (v) => app.settings.update(deviceName: v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              decoration: InputDecoration(
                labelText: 'Sync code',
                helperText: 'Enter the same code on every device',
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Generate a new code',
                      icon: const Icon(Icons.casino_outlined),
                      onPressed: () => setState(
                        () => _code.text = AppSettings.generateCode(),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: _code.text)),
                    ),
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () async {
                  await app.settings.update(
                    syncCode: _code.text,
                    deviceName: _name.text,
                  );
                  _code.text = AppSettings.formatCode(app.settings.syncCode);
                  if (mounted) setState(() {});
                },
                child: const Text('Save sync settings'),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    app.sync.status,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: app.sync.running ? app.sync.syncAll : null,
                  icon: const Icon(Icons.sync),
                  label: const Text('Sync now'),
                ),
              ],
            ),
            for (final p in app.sync.peers)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(p.syncing ? Icons.sync : Icons.devices),
                title: Text(p.name),
                subtitle: Text(
                  p.lastError != null
                      ? 'Last sync failed: ${p.lastError}'
                      : p.lastSync != null
                      ? 'Synced ${fmtAgo(p.lastSync!)}'
                      : 'Found on ${p.address.address}',
                ),
              ),
            const Divider(height: 40),
            Text(
              'Carrier API credentials',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Each carrier gives out free API credentials from its developer site. '
              'Add the ones for the carriers you use.',
            ),
            for (final entry in AppSettings.keyFields.entries) ...[
              const SizedBox(height: 16),
              Text(entry.key, style: Theme.of(context).textTheme.titleSmall),
              for (final f in entry.value)
                TextField(
                  controller: _keys[f.$1],
                  obscureText: f.$3,
                  decoration: InputDecoration(labelText: f.$2),
                  onChanged: (v) => app.settings.update(keys: {f.$1: v}),
                ),
            ],
            const Divider(height: 40),
            Text('Updates', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Logistics Manager $appVersion ($appChannel)'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Check for updates automatically'),
              value: app.settings.autoCheckUpdates,
              onChanged: (v) => app.settings.update(autoCheckUpdates: v),
            ),
            Row(
              children: [
                FilledButton.tonalIcon(
                  icon: app.updates.state == UpdateState.checking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.system_update_alt),
                  label: const Text('Check now'),
                  onPressed: app.updates.state == UpdateState.checking
                      ? null
                      : app.updates.check,
                ),
                if (app.updates.state == UpdateState.available) ...[
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: app.updates.install,
                    child: Text('Install ${app.updates.available!.tag}'),
                  ),
                ],
              ],
            ),
            if (app.updates.message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(app.updates.message),
              ),
            if (app.updates.state == UpdateState.downloading)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(value: app.updates.progress),
              ),
          ],
        ),
      ),
    );
  }
}
