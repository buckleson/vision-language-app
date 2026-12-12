import 'package:material_ui/material_ui.dart';

import '../../data/settings_repository.dart';
import '../../services/contracts.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.permissions,
    required this.settings,
    required this.onDone,
  });

  final PermissionsService permissions;
  final SettingsRepository settings;
  final VoidCallback onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  bool _welcomed = false;
  bool _locationSkipped = false;
  PermissionState? _camera;
  PermissionState? _mic;
  PermissionState? _location;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final p = widget.permissions;
    final camera = await p.camera();
    final mic = await p.microphone();
    final location = await p.location();
    if (!mounted) return;
    setState(() {
      _camera = camera;
      _mic = mic;
      _location = location;
    });
  }

  Future<void> _grant(
    PermissionState? current,
    Future<PermissionState> Function() request,
    void Function(PermissionState) store,
  ) async {
    if (current == PermissionState.permanentlyDenied) {
      await widget.permissions.openAppSettings();
      return;
    }
    final result = await request();
    if (!mounted) return;
    setState(() => store(result));
  }

  Future<void> _grantLocation() async {
    await _grant(
      _location,
      widget.permissions.requestLocation,
      (s) => _location = s,
    );
    if (_location == PermissionState.granted) {
      final repo = widget.settings;
      await repo.save(repo.load().copyWith(locationEnabled: true));
    }
  }

  Future<void> _continue() async {
    await widget.settings.setOnboardingDone();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(child: _welcomed ? _permissions(context) : _welcome()),
    );
  }

  Widget _welcome() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 32),
                  ExcludeSemantics(
                    child: Icon(
                      Icons.videocam,
                      size: 72,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Welcome to Vision Live',
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Point your camera at anything and just talk. An AI '
                    'looks through your camera, listens hands-free and '
                    'answers out loud, like a live video call.',
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Everything runs on your phone. Your camera, voice and '
                    'conversations never leave your device.',
                    style: theme.textTheme.bodyLarge,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => setState(() => _welcomed = true),
              child: const Text('Get started'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _permissions(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Permissions', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 16),
              _PermissionCard(
                icon: Icons.photo_camera,
                title: 'Camera',
                badge: 'Required',
                description: 'Lets the AI see what you point at.',
                state: _camera,
                onGrant: () =>
                    _grant(_camera, widget.permissions.requestCamera, (s) {
                      _camera = s;
                    }),
              ),
              _PermissionCard(
                icon: Icons.mic,
                title: 'Microphone',
                badge: 'Recommended',
                description:
                    'Needed for hands-free voice. You can continue without '
                    'it and type your questions instead.',
                state: _mic,
                onGrant: () =>
                    _grant(_mic, widget.permissions.requestMicrophone, (s) {
                      _mic = s;
                    }),
              ),
              _PermissionCard(
                icon: Icons.location_on,
                title: 'Location',
                badge: 'Optional',
                description:
                    'Used only to give answers local context and to tag '
                    'your history. You can enable it later in Settings.',
                state: _location,
                onGrant: _grantLocation,
                skipped: _locationSkipped,
                onSkip: () => setState(() => _locationSkipped = true),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _camera == PermissionState.granted ? _continue : null,
              child: const Text('Continue'),
            ),
          ),
        ),
      ],
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.icon,
    required this.title,
    required this.badge,
    required this.description,
    required this.state,
    required this.onGrant,
    this.onSkip,
    this.skipped = false,
  });

  final IconData icon;
  final String title;
  final String badge;
  final String description;
  final PermissionState? state;
  final VoidCallback onGrant;
  final VoidCallback? onSkip;
  final bool skipped;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final granted = state == PermissionState.granted;
    final permanent = state == PermissionState.permanentlyDenied;
    final status = granted
        ? 'Granted'
        : skipped
        ? 'Skipped'
        : permanent
        ? 'Denied. Enable it in app settings.'
        : 'Not granted';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '$title ($badge)',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Icon(
                  granted ? Icons.check_circle : Icons.circle_outlined,
                  color: granted
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  semanticLabel: granted ? 'Granted' : 'Not granted',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(description),
            const SizedBox(height: 4),
            Text(
              status,
              style: theme.textTheme.labelLarge?.copyWith(
                color: granted
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (!granted)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: onGrant,
                      child: Text(permanent ? 'Open settings' : 'Grant'),
                    ),
                    if (onSkip != null && !skipped)
                      TextButton(onPressed: onSkip, child: const Text('Skip')),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
