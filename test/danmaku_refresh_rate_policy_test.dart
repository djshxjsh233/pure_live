import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/services/display_mode_service.dart';
import 'package:pure_live/common/services/settings/danmaku_settings_controller.dart';

void main() {
  const display120 = DisplayModeInfo(
    enabled: false,
    currentRefreshRate: 120,
    maxRefreshRate: 120,
    preferredRefreshRate: 120,
    supportedRefreshRates: [60, 90, 120],
  );

  test('automatic danmaku FPS follows the system display maximum', () {
    expect(DanmakuSettingsController.resolveAdaptiveDanmakuFps(display120), 120);
    expect(DanmakuSettingsController.resolveAdaptiveDanmakuFps(display120, pip: true), 120);
  });

  test('detected non-standard maximum is preserved instead of hardcoded to 60', () {
    const display144 = DisplayModeInfo(
      enabled: false,
      currentRefreshRate: 60,
      maxRefreshRate: 144,
      preferredRefreshRate: 144,
      supportedRefreshRates: [60, 144],
    );
    expect(DanmakuSettingsController.resolveAdaptiveDanmakuFps(display144), 144);
  });
}
