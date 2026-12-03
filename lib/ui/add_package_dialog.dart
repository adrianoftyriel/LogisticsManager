import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../carriers/detect.dart';
import '../models/package.dart';

/// Returns the new package's id, or null if cancelled.
Future<String?> showAddPackageDialog(BuildContext context, AppState app) {
  return showDialog<String>(
    context: context,
    builder: (_) => _AddDialog(app: app),
  );
}

class _AddDialog extends StatefulWidget {
  const _AddDialog({required this.app});
  final AppState app;
  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  final _number = TextEditingController();
  final _label = TextEditingController();
  Carrier? _picked;

  List<Carrier> get _detected => detectCarriers(_number.text);
  Carrier get _carrier =>
      _picked ?? (_detected.isEmpty ? Carrier.unknown : _detected.first);

  @override
  void dispose() {
    _number.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final valid = TrackedPackage.normalise(_number.text).length >= 8;
    return AlertDialog(
      title: const Text('Add package'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _number,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Tracking number'),
              onChanged: (_) => setState(() => _picked = null),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _label,
              decoration: const InputDecoration(
                labelText: 'Name (optional)',
                hintText: 'e.g. Headphones',
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<Carrier>(
              initialValue: _carrier,
              key: ValueKey(_carrier),
              decoration: InputDecoration(
                labelText: 'Carrier',
                helperText: valid && _detected.isEmpty
                    ? 'Could not tell — please choose'
                    : (_detected.length > 1
                          ? 'Several carriers use this format'
                          : null),
              ),
              items: [
                for (final c in Carrier.values)
                  DropdownMenuItem(value: c, child: Text(c.label)),
              ],
              onChanged: (c) => setState(() => _picked = c),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: valid
              ? () async {
                  final p = await widget.app.store.add(
                    _number.text,
                    _carrier,
                    label: _label.text.trim(),
                  );
                  if (context.mounted) Navigator.pop(context, p.id);
                }
              : null,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
