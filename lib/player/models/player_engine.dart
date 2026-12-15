/// Playback engines shipped in the app.
///
/// Media3 (Android PlatformView + SurfaceView) is the default; media_kit
/// (libmpv) is the format-ceiling fallback. The legacy ijk/fvp/exo engines
/// were removed: ijk is unmaintained, fvp's SurfaceTexture path caused the
/// black-screen bug, and exo duplicated Media3.
enum PlayerEngine { media3, mediaKit }
