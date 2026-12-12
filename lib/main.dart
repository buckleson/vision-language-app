import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'app_services.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Bootstrap());
}

/// Shows a splash while [AppServices] is created, then the app.
class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  late final Future<AppServices> _services = AppServices.create();

  @override
  Widget build(BuildContext context) => FutureBuilder<AppServices>(
    future: _services,
    builder: (context, snap) {
      final services = snap.data;
      if (services != null) return VisionLiveApp(services: services);
      final failed = snap.hasError;
      return MaterialApp(
        title: 'Vision Live',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(Brightness.light),
        darkTheme: buildAppTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: failed
                ? const Text("Couldn't start Vision Live. Please restart.")
                : Semantics(
                    label: 'Starting Vision Live',
                    child: const CircularProgressIndicator(),
                  ),
          ),
        ),
      );
    },
  );
}
