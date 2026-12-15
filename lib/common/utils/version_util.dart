import 'package:package_info_plus/package_info_plus.dart';

/// Local package identity only. Upstream update checking/push was removed:
/// this fork is maintained independently and no longer polls upstream
/// releases.
class VersionUtil {
  static PackageInfo? _packageInfo;

  static const String projectUrl = 'https://github.com/djshxjsh233/pure_live';

  static const String issuesUrl = '$projectUrl/issues';

  static Future<void> initPackageInfo() async {
    _packageInfo ??= await PackageInfo.fromPlatform();
  }

  static String get version => _packageInfo?.version ?? '0.0.0';

  static int get buildNumber => int.tryParse(_packageInfo?.buildNumber ?? '') ?? 0;
}
