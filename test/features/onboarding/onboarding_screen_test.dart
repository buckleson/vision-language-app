import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vision_live/data/settings_repository.dart';
import 'package:vision_live/features/onboarding/onboarding_screen.dart';
import 'package:vision_live/services/contracts.dart';

class FakePermissions implements PermissionsService {
  PermissionState cam = PermissionState.denied;
  PermissionState mic = PermissionState.denied;
  PermissionState loc = PermissionState.denied;
  PermissionState camAfterRequest = PermissionState.granted;
  PermissionState locAfterRequest = PermissionState.granted;
  int settingsOpened = 0;

  @override
  Future<PermissionState> camera() async => cam;
  @override
  Future<PermissionState> microphone() async => mic;
  @override
  Future<PermissionState> location() async => loc;
  @override
  Future<PermissionState> requestCamera() async => cam = camAfterRequest;
  @override
  Future<PermissionState> requestMicrophone() async =>
      mic = PermissionState.granted;
  @override
  Future<PermissionState> requestLocation() async => loc = locAfterRequest;
  @override
  Future<void> openAppSettings() async => settingsOpened++;
}

void main() {
  late FakePermissions perms;
  late SettingsRepository settings;
  var done = 0;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsRepository(await SharedPreferences.getInstance());
    perms = FakePermissions();
    done = 0;
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          permissions: perms,
          settings: settings,
          onDone: () => done++,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Get started'));
    await tester.pump();
  }

  bool continueEnabled(WidgetTester tester) =>
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed !=
      null;

  testWidgets('welcome explains on-device', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final s = SettingsRepository(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          permissions: FakePermissions(),
          settings: s,
          onDone: () {},
        ),
      ),
    );
    expect(find.textContaining('runs on your phone'), findsOneWidget);
  });

  testWidgets('Continue requires camera and then finishes onboarding', (
    tester,
  ) async {
    await pump(tester);
    expect(continueEnabled(tester), isFalse);

    await tester.tap(find.widgetWithText(FilledButton, 'Grant').first);
    await tester.pump();
    await tester.pump();
    expect(continueEnabled(tester), isTrue);

    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(settings.onboardingDone, isTrue);
    expect(done, 1);
  });

  testWidgets('permanently denied opens app settings', (tester) async {
    await pump(tester);
    perms.cam = PermissionState.permanentlyDenied;
    await tester.pumpWidget(Container());
    await pump(tester);
    perms.cam = PermissionState.permanentlyDenied;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Open settings'));
    await tester.pump();
    expect(perms.settingsOpened, 1);
  });

  testWidgets('re-checks status on resume', (tester) async {
    await pump(tester);
    expect(continueEnabled(tester), isFalse);
    perms.cam = PermissionState.granted;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(continueEnabled(tester), isTrue);
  });

  testWidgets('granting location saves the setting; skip hides button', (
    tester,
  ) async {
    await pump(tester);
    await tester.ensureVisible(find.text('Skip'));
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text('Skipped'), findsOneWidget);
    expect(find.text('Skip'), findsNothing);

    // Grant location via its card's Grant button (last one).
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Grant').last);
    await tester.tap(find.widgetWithText(FilledButton, 'Grant').last);
    await tester.pump();
    await tester.pump();
    expect(settings.load().locationEnabled, isTrue);
  });

  testWidgets('can continue without microphone', (tester) async {
    await pump(tester);
    perms.cam = PermissionState.granted;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(perms.mic, PermissionState.denied);
    expect(continueEnabled(tester), isTrue);
  });
}
