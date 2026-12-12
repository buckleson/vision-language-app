import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/app.dart';

void main() {
  test('onboarding comes first, regardless of models', () {
    expect(
      resolveRoute(onboardingDone: false, modelsReady: true),
      AppRoute.onboarding,
    );
    expect(
      resolveRoute(onboardingDone: false, modelsReady: false),
      AppRoute.onboarding,
    );
  });

  test('missing models route to setup', () {
    expect(
      resolveRoute(onboardingDone: true, modelsReady: false),
      AppRoute.modelSetup,
    );
  });

  test('everything ready routes to live', () {
    expect(
      resolveRoute(onboardingDone: true, modelsReady: true),
      AppRoute.live,
    );
  });
}
