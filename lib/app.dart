import 'package:material_ui/material_ui.dart';

import 'app_services.dart';
import 'domain/models.dart';
import 'features/live/live_screen.dart';
import 'features/model_setup/model_setup_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'logic/model_catalog.dart';
import 'ui/theme.dart';

enum AppRoute { onboarding, modelSetup, live }

/// Which top-level screen to show.
AppRoute resolveRoute({
  required bool onboardingDone,
  required bool modelsReady,
}) {
  if (!onboardingDone) return AppRoute.onboarding;
  if (!modelsReady) return AppRoute.modelSetup;
  return AppRoute.live;
}

class VisionLiveApp extends StatefulWidget {
  const VisionLiveApp({super.key, required this.services});

  final AppServices services;

  @override
  State<VisionLiveApp> createState() => _VisionLiveAppState();
}

class _VisionLiveAppState extends State<VisionLiveApp> {
  late AppSettings _settings = widget.services.settings.load();
  late bool _onboardingDone = widget.services.settings.onboardingDone;
  bool? _modelsReady; // null while checking

  @override
  void initState() {
    super.initState();
    _refreshModels();
  }

  Future<void> _refreshModels() async {
    final engine = _settings.sttEngine;
    var ready = true;
    for (final asset in ModelCatalog.requiredFor(engine)) {
      if (!await widget.services.models.isInstalled(asset)) {
        ready = false;
        break;
      }
    }
    // Ignore a stale answer if the engine changed meanwhile.
    if (!mounted || engine != _settings.sttEngine) return;
    setState(() => _modelsReady = ready);
  }

  void _onSettingsChanged(AppSettings s) {
    setState(() {
      _settings = s;
      _modelsReady = null;
    });
    _refreshModels();
  }

  Widget _home() {
    final ready = _modelsReady;
    if (ready == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final services = widget.services;
    switch (resolveRoute(onboardingDone: _onboardingDone, modelsReady: ready)) {
      case AppRoute.onboarding:
        return OnboardingScreen(
          permissions: services.permissions,
          settings: services.settings,
          onDone: () => setState(() => _onboardingDone = true),
        );
      case AppRoute.modelSetup:
        return ModelSetupScreen(
          models: services.models,
          assets: ModelCatalog.requiredFor(_settings.sttEngine),
          onReady: () => setState(() => _modelsReady = true),
        );
      case AppRoute.live:
        return LiveScreen(
          services: services,
          settings: _settings,
          onSettingsChanged: _onSettingsChanged,
        );
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Vision Live',
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(Brightness.light),
    darkTheme: buildAppTheme(Brightness.dark),
    home: _home(),
  );
}
