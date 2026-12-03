import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/package.dart';
import 'format.dart';

class PackagePage extends StatelessWidget {
  const PackagePage({super.key, required this.app, required this.id});
  final AppState app;
  final String id;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.store, app.tracking]),
      builder: (context, _) {
        final p = app.store.byId(id);
        if (p == null) {
          return const Scaffold(body: Center(child: Text('Package removed')));
        }
        final err = app.tracking.errors[id];
        return Scaffold(
          appBar: AppBar(
            title: Text(p.title),
            actions: [
              IconButton(
                tooltip: 'Rename',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => _rename(context, p),
              ),
              IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await app.store.remove(id);
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () => app.tracking.refresh(id),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Icon(
                      statusIcon(p.status),
                      size: 36,
                      color: statusColor(context, p.status),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.status.label,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (p.statusText.isNotEmpty) Text(p.statusText),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SelectableText('${p.carrier.label}  ·  ${p.trackingNumber}'),
                if (p.eta != null && p.status != PackageStatus.delivered)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Estimated delivery: ${fmtDate(p.eta!)}'),
                  ),
                if (p.lastChecked != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Checked ${fmtAgo(p.lastChecked!)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      err,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      icon: app.tracking.isRefreshing(id)
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                      onPressed: () => app.tracking.refresh(id),
                    ),
                    const SizedBox(width: 12),
                    DropdownButton<Carrier>(
                      value: p.carrier,
                      items: [
                        for (final c in Carrier.values)
                          DropdownMenuItem(value: c, child: Text(c.label)),
                      ],
                      onChanged: (c) async {
                        if (c == null) return;
                        await app.store.update(p.copyWith(carrier: c));
                        app.tracking.refresh(id);
                      },
                    ),
                  ],
                ),
                const Divider(height: 32),
                if (p.events.isEmpty) const Text('No tracking events yet.'),
                for (final e in p.events)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(e.description),
                    subtitle: Text(
                      [
                        fmtDateTime(e.time),
                        if (e.location != null && e.location!.isNotEmpty)
                          e.location!,
                      ].join(' · '),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _rename(BuildContext context, TrackedPackage p) async {
    final c = TextEditingController(text: p.label);
    final v = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Name'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, c.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (v != null) await app.store.update(p.copyWith(label: v));
  }
}
