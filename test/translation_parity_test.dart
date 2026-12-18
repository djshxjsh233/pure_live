import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late Map<String, dynamic> english;
  late Map<String, dynamic> chinese;

  setUpAll(() async {
    english = jsonDecode(await File('assets/translations/en.json').readAsString()) as Map<String, dynamic>;
    chinese = jsonDecode(await File('assets/translations/zh.json').readAsString()) as Map<String, dynamic>;
  });

  test('english and chinese translations expose the same keys', () {
    expect(english.keys.toSet(), chinese.keys.toSet());
  });

  test('every site id and the unknown fallback resolve in both locales', () {
    // The play header and room-switch cards render i18n('site_<platform>')
    // and i18n('unknown') for an empty nickname; a missing key renders the
    // raw key to the user (site_langlive and unknown were missing).
    for (final site in ['bilibili', 'douyin', 'douyu', 'huya', 'kuaishou', 'langlive', 'zhanqi']) {
      expect(english['site_$site'], isA<String>(), reason: 'en site_$site');
      expect(chinese['site_$site'], isA<String>(), reason: 'zh site_$site');
    }
    expect(english['unknown'], 'Unknown');
    expect(chinese['unknown'], '未知');
  });

  test('no translation value is empty', () {
    for (final entry in [...english.entries, ...chinese.entries]) {
      expect(entry.value, isA<String>(), reason: entry.key);
      expect((entry.value as String).trim(), isNotEmpty, reason: entry.key);
    }
  });
}
