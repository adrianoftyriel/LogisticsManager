import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models/package.dart';
import '../update/updater.dart';
import 'add_package_dialog.dart';
import 'format.dart';
import 'package_page.dart';
import 'settings_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        app.store,
        app.tracking,
        app.sync,
        app.updates,
      ]),
      builder: (context, _) {
        final packages = app.store.visible;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Logistics Manager'),
            actions: [
              IconButton(
                tooltip: 'Refresh all',
                icon: app.tracking.anyRefreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                onPressed: () => app.tracking.refreshActive(force: true),
              ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => SettingsPage(app: app)),
                ),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(28),
              child: _SyncBar(app: app),
            ),
          ),
          body: Column(
            children: [
              _UpdateBanner(app: app),
              Expanded(
                child: packages.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Text(
                            'No packages yet.\nTap + to add a tracking number.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () =>
                            app.tracking.refreshActive(force: true),
                        child: ListView.builder(
                          itemCount: packages.length,
                          itemBuilder: (context, i) =>
                              _PackageTile(app: app, pkg: packages[i]),
                        ),
                      ),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            icon: const Icon(Icons.add),
            label: const Text('Add package'),
            onPressed: () async {
              final id = await showAddPackageDialog(context, app);
              if (id != null) app.tracking.refresh(id);
            },
          ),
        );
      },
    );
  }
}

class _SyncBar extends StatelessWidget {
  const _SyncBar({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final on = app.sync.running;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 16, right: 16),
      child: Row(
        children: [
          Icon(on ? Icons.wifi : Icons.wifi_off, size: 14),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              app.sync.status,
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _PackageTile extends StatelessWidget {
  const _PackageTile({required this.app, required this.pkg});
  final AppState app;
  final TrackedPackage pkg;

  @override
  Widget build(BuildContext context) {
    final busy = app.tracking.isRefreshing(pkg.id);
    final err = app.tracking.errors[pkg.id];
    final subtitle = <String>[
      pkg.carrier.label,
      if (pkg.label.isNotEmpty) pkg.trackingNumber,
      if (pkg.statusText.isNotEmpty) pkg.statusText else pkg.status.label,
      if (pkg.eta != null && pkg.status != PackageStatus.delivered)
        'ETA ${fmtDate(pkg.eta!)}',
    ];
    return ListTile(
      leading: busy
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              statusIcon(pkg.status),
              color: statusColor(context, pkg.status),
            ),
      title: Text(pkg.title),
      subtitle: Text(
        err ?? subtitle.join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: err == null
            ? null
            : TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      trailing: Text(
        pkg.status.label,
        style: TextStyle(color: statusColor(context, pkg.status)),
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PackagePage(app: app, id: pkg.id),
        ),
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final u = app.updates;
    final busy =
        u.state == UpdateState.downloading || u.state == UpdateState.installing;
    final show =
        u.available != null &&
        (u.state == UpdateState.available ||
            busy ||
            u.state == UpdateState.error);
    if (!show) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.system_update, color: cs.onPrimaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    u.state == UpdateState.available
                        ? 'Update ${u.available!.tag} available'
                        : u.message,
                    style: TextStyle(
                      color: cs.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (u.state == UpdateState.downloading)
                    LinearProgressIndicator(value: u.progress),
                  if (u.state == UpdateState.available &&
                          u.message.startsWith('Allow') ||
                      u.state == UpdateState.error)
                    Text(
                      u.message,
                      style: TextStyle(
                        color: cs.onPrimaryContainer,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (!busy)
              TextButton(onPressed: u.install, child: const Text('Install')),
          ],
        ),
      ),
    );
  }
}
