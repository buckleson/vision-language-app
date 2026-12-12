import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vision_live/data/settings_repository.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/features/settings/settings_screen.dart';
import 'package:vision_live/logic/model_catalog.dart';
import 'package:vision_live/services/contracts.dart';

class FakePerms implements PermissionsService {
  PermissionState locResult = PermissionState.granted;
  int opened = 0;
  @override
  Future<PermissionState> camera() async => PermissionState.granted;
  @override
  Future<PermissionState> microphone() async => PermissionState.granted;
  @override
  Future<PermissionState> location() async => locResult;
  @override
  Future<PermissionState> requestCamera() async => PermissionState.granted;
  @override
  Future<PermissionState> requestMicrophone() async => PermissionState.granted;
  @override
  Future<PermissionState> requestLocation() async => locResult;
  @override
  Future<void> openAppSettings() async => opened++;
}

class FakeModels implements ModelManager {
  final installed = <String>{'qwen3-asr-0.6b', 'whisper-base', 'lfm3-vl-2b'};
  @override
  Future<bool> isInstalled(ModelAsset a) async => installed.contains(a.id);
  @override
  Stream<DownloadProgress> install(ModelAsset a) => const Stream.empty();
  @override
  Future<String> pathFor(ModelAsset a, String f) async => f;
  @override
  Future<void> remove(ModelAsset a) async => installed.remove(a.id);
}

void main() {
  late SettingsRepository repo;
  late FakePerms perms;
  late FakeModels models;
  late List<AppSettings> changes;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    repo = SettingsRepository(await SharedPreferences.getInstance());
    perms = FakePerms();
    models = FakeModels();
    changes = [];
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: repo,
          permissions: perms,
          models: models,
          onChanged: changes.add,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('switching engine and speak toggle persist and notify', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Whisper (99 languages)'));
    await tester.pump();
    expect(repo.load().sttEngine, SttEngine.whisper);
    expect(changes.last.sttEngine, SttEngine.whisper);

    await tester.tap(find.text('Read answers aloud'));
    await tester.pump();
    expect(repo.load().speakReplies, isFalse);
    expect(changes.length, 2);
  });

  testWidgets('location on when granted', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Use my location'));
    await tester.pump();
    expect(repo.load().locationEnabled, isTrue);
    expect(changes.last.locationEnabled, isTrue);
  });

  testWidgets('location stays off when permanently denied; snackbar opens '
      'settings', (tester) async {
    await pump(tester);
    perms.locResult = PermissionState.permanentlyDenied;
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    expect(repo.load().locationEnabled, isFalse);
    expect(changes, isEmpty);
    await tester.tap(find.text('Open settings'));
    expect(perms.opened, 1);
  });

  testWidgets('storage status and delete of unselected STT model', (
    tester,
  ) async {
    await pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsNWidgets(3));
    expect(find.text('Not downloaded'), findsOneWidget);
    // Only Whisper (not selected) is deletable.
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(models.installed.contains(ModelCatalog.whisper.id), isFalse);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });
}
