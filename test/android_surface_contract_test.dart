import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('media_kit_video patch is the dependency that is compiled', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final lock = File('pubspec.lock').readAsStringSync();
    final note = File('third_party/media_kit_video/PURELIVE_PATCH.md').readAsStringSync();

    // The replaceable-Surface assertions below are only meaningful while this
    // directory is the resolved dependency. Between the e828a14c merge and
    // 2026-09-29 it was not, which silently turned them into a green light for a
    // file that nothing compiled; assert the wiring so that cannot recur.
    expect(pubspec, contains('path: ./third_party/media_kit_video'));
    expect(pubspec, isNot(contains('path: ./media_kit_video')));
    expect(lock, contains('path: "third_party/media_kit_video"'));
    expect(note, contains('WIRED INTO THE BUILD'));
    expect(note, isNot(contains('NOT WIRED')));
  });

  test('media_kit_video patch snapshot keeps the replaceable Surface contract', () {
    final source = File(
      'third_party/media_kit_video/android/src/main/java/com/alexmercerind/media_kit_video/VideoOutput.java',
    ).readAsStringSync();

    expect(source, contains('final Surface currentSurface = surfaceProducer.getSurface()'));
    expect(source, contains('currentSurface != referencedSurface'));
    expect(source, contains('surfaceProducer.setCallback(null)'));
    expect(source, isNot(contains('surfaceProducer.getSurface().release()')));
    expect(source, isNot(contains('deletedGlobalObjectRefs')));
  });

  test('media3 renders through a native SurfaceView PlatformView', () {
    final plugin = File(
      'android/app/src/main/kotlin/com/mystyle/purelive/NativeMedia3PlayerPlugin.kt',
    ).readAsStringSync();
    final adapter = File('lib/player/adapters/media3_adapter.dart').readAsStringSync();

    // Media3 replaced the removed fvp engine precisely because its picture
    // goes through a real SurfaceView instead of a Flutter texture: a
    // background/foreground cycle or partial occlusion cannot strand it on
    // an abandoned buffer queue. Assert that wiring stays in place.
    expect(plugin, contains('PlayerView'));
    expect(plugin, contains('SurfaceView'));
    expect(adapter, contains('AndroidView'));
  });
}
