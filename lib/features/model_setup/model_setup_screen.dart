import 'package:material_ui/material_ui.dart';

import '../../services/contracts.dart';
import 'model_setup_controller.dart';

class ModelSetupScreen extends StatefulWidget {
  const ModelSetupScreen({
    super.key,
    required this.models,
    required this.assets,
    required this.onReady,
  });

  final ModelManager models;
  final List<ModelAsset> assets;
  final VoidCallback onReady;

  @override
  State<ModelSetupScreen> createState() => _ModelSetupScreenState();
}

class _ModelSetupScreenState extends State<ModelSetupScreen> {
  late final ModelSetupController _controller;
  bool _readyReported = false;

  @override
  void initState() {
    super.initState();
    _controller = ModelSetupController(
      models: widget.models,
      assets: widget.assets,
    )..addListener(_onChanged);
    _controller.refresh();
  }

  void _onChanged() {
    if (_controller.phase == ModelSetupPhase.ready && !_readyReported) {
      _readyReported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReady();
      });
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Download models')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final c = _controller;
            if (c.phase == ModelSetupPhase.checking) {
              return const Center(child: CircularProgressIndicator());
            }
            final busy = c.phase == ModelSetupPhase.downloading;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Vision Live runs entirely on your phone. It needs to '
                  'download its AI models once.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.wifi, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Wi-Fi is recommended for this download.'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Card(
                  child: Column(
                    children: [
                      for (final a in c.assets)
                        ListTile(
                          title: Text(a.displayName),
                          subtitle: Text(formatBytes(a.totalBytes)),
                          trailing: _statusIcon(context, c.statusOf(a)),
                        ),
                      const Divider(height: 1),
                      ListTile(
                        title: const Text('Total'),
                        trailing: Text(
                          formatBytes(c.totalBytes),
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (busy || c.phase == ModelSetupPhase.ready)
                  Semantics(
                    label: 'Overall download progress',
                    value: '${(c.progress * 100).round()} percent',
                    child: LinearProgressIndicator(value: c.progress),
                  ),
                if (c.phase == ModelSetupPhase.error) ...[
                  Text(
                    'Download failed: ${c.error}',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                  const SizedBox(height: 4),
                  const Text('Downloads resume where they stopped.'),
                ],
                const SizedBox(height: 16),
                if (!busy && c.phase != ModelSetupPhase.ready)
                  FilledButton.icon(
                    onPressed: c.start,
                    icon: Icon(
                      c.phase == ModelSetupPhase.error
                          ? Icons.refresh
                          : Icons.download,
                    ),
                    label: Text(
                      c.phase == ModelSetupPhase.error ? 'Retry' : 'Download',
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _statusIcon(BuildContext context, AssetStatus s) => switch (s) {
    AssetStatus.installed => Icon(
      Icons.check_circle,
      color: Theme.of(context).colorScheme.primary,
      semanticLabel: 'Installed',
    ),
    AssetStatus.downloading => const SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(
        strokeWidth: 3,
        semanticsLabel: 'Downloading',
      ),
    ),
    AssetStatus.pending => const Icon(
      Icons.cloud_download_outlined,
      semanticLabel: 'Not downloaded',
    ),
  };
}
