import 'package:material_ui/material_ui.dart';

import '../../data/settings_repository.dart';
import '../../domain/models.dart';
import '../../logic/model_catalog.dart';
import '../../services/contracts.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.permissions,
    required this.models,
    required this.onChanged,
  });

  final SettingsRepository settings;
  final PermissionsService permissions;
  final ModelManager models;
  final ValueChanged<AppSettings> onChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _assets = [
    ModelCatalog.vlm,
    ModelCatalog.vad,
    ModelCatalog.qwenAsr,
    ModelCatalog.whisper,
  ];

  late AppSettings _s = widget.settings.load();
  final Map<String, bool> _installed = {};

  @override
  void initState() {
    super.initState();
    _refreshInstalled();
  }

  Future<void> _refreshInstalled() async {
    for (final a in _assets) {
      _installed[a.id] = await widget.models.isInstalled(a);
    }
    if (mounted) setState(() {});
  }

  Future<void> _update(AppSettings next) async {
    setState(() => _s = next);
    await widget.settings.save(next);
    widget.onChanged(next);
  }

  Future<void> _setLocation(bool on) async {
    if (!on) return _update(_s.copyWith(locationEnabled: false));
    final state = await widget.permissions.requestLocation();
    if (!mounted) return;
    if (state == PermissionState.granted) {
      return _update(_s.copyWith(locationEnabled: true));
    }
    final permanent = state == PermissionState.permanentlyDenied;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Location permission was not granted.'),
        action: permanent
            ? SnackBarAction(
                label: 'Open settings',
                onPressed: widget.permissions.openAppSettings,
              )
            : null,
      ),
    );
  }

  Future<void> _delete(ModelAsset a) async {
    await widget.models.remove(a);
    await _refreshInstalled();
  }

  SttEngine? _engineOf(ModelAsset a) => switch (a.id) {
    'qwen3-asr-0.6b' => SttEngine.qwen3Asr,
    'whisper-base' => SttEngine.whisper,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget header(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
      child: Semantics(
        header: true,
        child: Text(
          t,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          header('Voice recognition'),
          RadioGroup<SttEngine>(
            groupValue: _s.sttEngine,
            onChanged: (v) {
              if (v != null) _update(_s.copyWith(sttEngine: v));
            },
            child: const Column(
              children: [
                RadioListTile<SttEngine>(
                  value: SttEngine.qwen3Asr,
                  title: Text('Qwen3-ASR (default, on-device)'),
                  subtitle: Text('Accurate and fast on most phones.'),
                ),
                RadioListTile<SttEngine>(
                  value: SttEngine.whisper,
                  title: Text('Whisper (99 languages)'),
                  subtitle: Text('Wider language coverage, smaller download.'),
                ),
              ],
            ),
          ),
          header('Speak replies'),
          SwitchListTile(
            title: const Text('Read answers aloud'),
            value: _s.speakReplies,
            onChanged: (v) => _update(_s.copyWith(speakReplies: v)),
          ),
          header('Location context'),
          SwitchListTile(
            title: const Text('Use my location'),
            subtitle: const Text(
              'Gives answers local context and tags your history.',
            ),
            value: _s.locationEnabled,
            onChanged: _setLocation,
          ),
          header('Storage'),
          for (final a in _assets) _storageTile(a),
          header('About'),
          const ListTile(
            leading: Icon(Icons.lock_outline),
            title: Text(
              'The AI models run entirely on your device. Nothing you say or '
              'show leaves your phone.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _storageTile(ModelAsset a) {
    final installed = _installed[a.id] ?? false;
    final engine = _engineOf(a);
    final canDelete = installed && engine != null && engine != _s.sttEngine;
    return ListTile(
      title: Text(a.displayName),
      subtitle: Text(installed ? 'Installed' : 'Not downloaded'),
      trailing: canDelete
          ? IconButton(
              tooltip: 'Delete ${a.displayName}',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(a),
            )
          : null,
    );
  }
}
