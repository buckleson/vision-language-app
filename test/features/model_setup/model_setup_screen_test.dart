import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vision_live/features/model_setup/model_setup_screen.dart';

import 'model_setup_controller_test.dart' show FakeModels, a1, a2;

Widget app(FakeModels m, VoidCallback onReady) => MaterialApp(
  home: ModelSetupScreen(models: m, assets: const [a1, a2], onReady: onReady),
);

void main() {
  testWidgets('lists assets, sizes and total; downloads; calls onReady', (
    tester,
  ) async {
    final m = FakeModels();
    var ready = 0;
    await tester.pumpWidget(app(m, () => ready++));
    await tester.pump();
    expect(find.text('Model A'), findsOneWidget);
    expect(find.text('1.3 GB'), findsWidgets);
    expect(find.text('1.5 GB'), findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsOneWidget);
    expect(ready, 0);

    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(m.installed, {'a1', 'a2'});
    expect(ready, 1);
  });

  testWidgets('shows error and Retry', (tester) async {
    final m = FakeModels()..failOn = 'a1';
    var ready = 0;
    await tester.pumpWidget(app(m, () => ready++));
    await tester.pump();
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Download failed'), findsOneWidget);
    expect(ready, 0);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(ready, 1);
  });

  testWidgets('calls onReady right away when already installed', (
    tester,
  ) async {
    final m = FakeModels()..installed.addAll(['a1', 'a2']);
    var ready = 0;
    await tester.pumpWidget(app(m, () => ready++));
    await tester.pumpAndSettle();
    expect(ready, 1);
  });
}
