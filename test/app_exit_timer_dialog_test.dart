import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:pure_live/common/services/settings/exit_settings_controller.dart';
import 'package:pure_live/common/services/settings_service.dart';
import 'package:pure_live/common/utils/hive_pref_util.dart';
import 'package:pure_live/get/get.dart';
import 'package:pure_live/modules/live_play/dialogs/app_exit_timer_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The room menu now edits the app-wide exit timer instead of pausing the room,
/// so the dialog has to drive [ExitSettingsController] and nothing else.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory hiveDirectory;
  late Map<String, Map<String, dynamic>> translations;
  late ExitSettingsController exitSettings;

  setUpAll(() async {
    hiveDirectory = await Directory.systemTemp.createTemp('pure-live-app-exit-timer-test-');
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    Hive.init(hiveDirectory.path);
    await HivePrefUtil.init();
    translations = {
      for (final language in ['zh', 'en'])
        language: jsonDecode(await File('assets/translations/$language.json').readAsString()) as Map<String, dynamic>,
    };
  });

  setUp(() async {
    Get.testMode = true;
    Get.reset();
    await HivePrefUtil.clear();
    exitSettings = Get.put(ExitSettingsController());
    Get.put<SettingsService>(_ExitSettingsService(exitSettings), permanent: true);
  });

  tearDown(() {
    Get.deleteAll(force: true);
    Get.reset();
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDirectory.delete(recursive: true);
  });

  testWidgets('a debounced write that lands after dispose does not touch the stopwatch', (tester) async {
    // The controller persists through 500 ms debounce workers. Disposing while
    // one is queued used to reach the disposed StopWatchTimer and throw
    // "Cannot add new events after calling close" outside any test frame.
    exitSettings.autoShutDownTime.value = 42;
    Get.delete<ExitSettingsController>(force: true);
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel leaves the exit timer configuration untouched', (tester) async {
    exitSettings.changeShutDownConfig(60, false);
    final restarts = exitSettings.timerRestartCount;
    await _openHost(tester, translations: translations, language: 'en');
    await _showDialog(tester);

    await tester.tap(find.byKey(const ValueKey('app-exit-timer-enabled')));
    await _pumpFrames(tester);
    await tester.tap(find.text('Cancel'));
    await _pumpFrames(tester);

    expect(find.byType(Dialog), findsNothing);
    expect(exitSettings.enableAutoShutDownTime.value, isFalse);
    expect(exitSettings.autoShutDownTime.value, 60);
    expect(exitSettings.timerRestartCount, restarts);
    await _settleTimers(tester);
  });

  testWidgets('disabling keeps the last valid duration', (tester) async {
    // Enabled flag without a running stopwatch: the dialog only reads the flag.
    exitSettings.autoShutDownTime.value = 90;
    exitSettings.enableAutoShutDownTime.value = true;
    await _openHost(tester, translations: translations, language: 'en');
    await _showDialog(tester);

    await tester.tap(find.byKey(const ValueKey('app-exit-timer-enabled')));
    await _pumpFrames(tester);
    await tester.enterText(find.byKey(const ValueKey('app-exit-timer-duration')), '');
    await tester.tap(find.byKey(const ValueKey('app-exit-timer-confirm')));
    await _pumpFrames(tester);

    expect(find.byType(Dialog), findsNothing);
    expect(exitSettings.enableAutoShutDownTime.value, isFalse);
    expect(exitSettings.autoShutDownTime.value, 90);
    await _settleTimers(tester);
  });

  testWidgets('enabled out-of-range duration stays open without committing', (tester) async {
    exitSettings.autoShutDownTime.value = 45;
    exitSettings.enableAutoShutDownTime.value = true;
    await _openHost(tester, translations: translations, language: 'en');
    await _showDialog(tester);

    await tester.enterText(find.byKey(const ValueKey('app-exit-timer-duration')), '0');
    await tester.tap(find.byKey(const ValueKey('app-exit-timer-confirm')));
    await _pumpFrames(tester);

    expect(find.byKey(const ValueKey('app-exit-timer-confirm')), findsOneWidget);
    expect(find.text('Enter 1–525600 minutes'), findsWidgets);
    expect(exitSettings.enableAutoShutDownTime.value, isTrue);
    expect(exitSettings.autoShutDownTime.value, 45);
    await _settleTimers(tester);
  });

  testWidgets('preset and custom duration commit once with one restart', (tester) async {
    exitSettings.changeShutDownConfig(30, false);
    final restarts = exitSettings.timerRestartCount;
    await _openHost(tester, translations: translations, language: 'zh');
    await _showDialog(tester);

    await tester.tap(find.byKey(const ValueKey('app-exit-timer-enabled')));
    await _pumpFrames(tester);
    await tester.tap(find.text('120 分钟'));
    await _pumpFrames(tester);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('app-exit-timer-duration'))).controller!.text, '120');
    await tester.enterText(find.byKey(const ValueKey('app-exit-timer-duration')), '75');
    await tester.tap(find.byKey(const ValueKey('app-exit-timer-confirm')));
    await _pumpFrames(tester);

    expect(find.byType(Dialog), findsNothing);
    expect(exitSettings.enableAutoShutDownTime.value, isTrue);
    expect(exitSettings.autoShutDownTime.value, 75);
    expect(exitSettings.timerRestartCount, restarts + 1);
    await _settleTimers(tester);
  });

  testWidgets('320x480 at 3x text keeps every control reachable', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    exitSettings.autoShutDownTime.value = 60;
    exitSettings.enableAutoShutDownTime.value = true;
    await _openHost(tester, translations: translations, language: 'en', textScale: 3);
    await _showDialog(tester);

    expect(tester.takeException(), isNull);
    final content = find.byKey(const ValueKey('app-exit-timer-scroll'));
    expect(content, findsOneWidget);
    final scrollable = find.descendant(of: content, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('480 min'), 100, scrollable: scrollable, maxScrolls: 20);
    await _pumpFrames(tester);
    expect(find.text('480 min').hitTestable(), findsOneWidget);
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('app-exit-timer-confirm')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _settleTimers(tester);
  });
}

/// The countdown feeds a StreamBuilder, so `pumpAndSettle` would never settle.
Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Lets the controller's 500 ms persistence debounce fire, then tears the
/// controller down so no timer outlives the test.
Future<void> _settleTimers(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  Get.delete<ExitSettingsController>(force: true);
  await tester.pump();
}

Future<void> _openHost(
  WidgetTester tester, {
  required Map<String, Map<String, dynamic>> translations,
  required String language,
  double textScale = 1,
}) async {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh'), Locale('en')],
      startLocale: Locale(language),
      saveLocale: false,
      path: 'assets/translations',
      assetLoader: _LoadedTranslations(translations),
      child: Builder(
        builder: (context) => MaterialApp(
          locale: context.locale,
          localizationsDelegates: context.localizationDelegates,
          supportedLocales: context.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  key: const ValueKey('open-app-exit-timer'),
                  onPressed: () => AppExitTimerDialog.show(context: context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _pumpFrames(tester);
}

Future<void> _showDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('open-app-exit-timer')));
  await _pumpFrames(tester);
}

class _LoadedTranslations extends AssetLoader {
  const _LoadedTranslations(this.translations);
  final Map<String, Map<String, dynamic>> translations;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async => translations[locale.languageCode]!;
}

class _ExitSettingsService extends SettingsService {
  _ExitSettingsService(this._exit);

  final ExitSettingsController _exit;

  @override
  ExitSettingsController get exit => _exit;

  @override
  // Test fixture intentionally skips production service registrations.
  // ignore: must_call_super
  void onInit() {}
}
