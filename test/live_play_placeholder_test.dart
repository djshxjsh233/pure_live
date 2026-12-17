import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/modules/live_play/states/room_state.dart';
import 'package:pure_live/modules/live_play/widgets/layout/live_play_video.dart';
import 'package:pure_live/player/core/portrait_stream_support.dart';

void main() {
  test('a failed room load shows the retry placeholder instead of spinning forever', () {
    // isLiving defaults to true; before, this state kept the loading spinner.
    expect(livePlayPlaceholderFor(const RoomState(loadError: 'Kick access')), LivePlayPlaceholder.loadFailed);
    expect(livePlayPlaceholderFor(const RoomState(isLoading: true, loadError: 'old')), LivePlayPlaceholder.loading);
    expect(livePlayPlaceholderFor(const RoomState()), LivePlayPlaceholder.loading);
    expect(livePlayPlaceholderFor(const RoomState(isLiving: false)), LivePlayPlaceholder.notLiving);
  });

  test('portrait sheet inset only applies to tall portrait frames', () {
    expect(portraitSheetPlaceholderBottomInset(360, 800), closeTo(352, 0.001));
    expect(portraitSheetPlaceholderBottomInset(640, 360), 0);
    expect(portraitSheetPlaceholderBottomInset(360, 360), 0);
    expect(portraitSheetPlaceholderBottomInset(double.infinity, 800), 0);
  });

  testWidgets('retry button stays above the portrait sheet overlay', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomLoadFailedWidget(onRetry: () async => null, message: '网络连接失败，请检查网络后重试'),
        ),
      ),
    );
    final retry = find.byKey(const ValueKey('room-load-retry'));
    expect(retry, findsOneWidget);
    // The adaptive portrait sheet initially covers the lower 44% of the
    // frame, so the whole button must end above 56% of the height.
    expect(tester.getBottomRight(retry).dy, lessThan(800 * 0.56));
    expect(tester.getTopLeft(retry).dy, greaterThan(0));
  });

  testWidgets('retry button stays centered in a landscape frame', (tester) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomLoadFailedWidget(onRetry: () async => null, message: '网络连接失败，请检查网络后重试'),
        ),
      ),
    );
    final retry = find.byKey(const ValueKey('room-load-retry'));
    expect(retry, findsOneWidget);
    expect(tester.getBottomRight(retry).dy, lessThan(360));
    expect(tester.getCenter(retry).dy, greaterThan(360 * 0.4));
  });

  test('leaving a failed or empty room does not float a black player window', () {
    expect(shouldFloatAfterLivePlayExit(const RoomState(), hasVideo: true), isTrue);
    expect(shouldFloatAfterLivePlayExit(const RoomState(), hasVideo: false), isFalse);
    expect(shouldFloatAfterLivePlayExit(const RoomState(loadError: 'Access restricted'), hasVideo: true), isFalse);
  });
}
