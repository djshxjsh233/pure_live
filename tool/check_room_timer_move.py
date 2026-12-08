#!/usr/bin/env python3
"""Static gate for the room-timer -> app-exit-timer move.

There is no Flutter SDK in this sandbox (no arm64 Linux archive exists and
qemu-x86_64 cannot map its address space under PRoot), so this script checks the
invariants of the move locally; CI runs analyze + tests afterwards.
"""
import json
import os
import re
import subprocess
import sys

ROOT = '/var/minis/workspace/pl_src'
fails = []
passes = []


def ok(cond, msg):
    (passes if cond else fails).append(msg)


def rg(pattern, *paths):
    cmd = ['rg', '-n', '--no-heading', '-e', pattern] + list(paths)
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    return [l for l in r.stdout.splitlines() if l.strip()]


# 1. old room-timer surface fully removed from lib/ and test/
for name in [
    'TimerController',
    'RoomTimerDialog',
    'room_timer_dialog',
    'applyRoomPlaybackTimer',
    'updateTimerFlag',
    'updateTimerTimes',
    'closeTimeFlag',
    'closeTimes',
]:
    hits = rg(name, 'lib', 'test')
    ok(not hits, 'removed symbol %s has no reference (%s)' % (name, hits[:2]))

# 2. files that only existed for the room timer are gone
for gone in [
    'lib/modules/live_play/controllers/timer_controller.dart',
    'lib/modules/live_play/dialogs/room_timer_dialog.dart',
    'test/room_timer_dialog_test.dart',
]:
    ok(not os.path.exists(os.path.join(ROOT, gone)), 'deleted ' + gone)

# 3. new dialog exists and drives ExitSettingsController
new_dialog = 'lib/modules/live_play/dialogs/app_exit_timer_dialog.dart'
src = open(os.path.join(ROOT, new_dialog)).read()
ok('ExitSettingsController' in src, 'dialog uses ExitSettingsController')
ok("changeShutDownConfig(" in src, 'dialog commits through changeShutDownConfig')
ok('FlutterExitApp' not in src, 'dialog does not exit the app itself')
ok("i18n('sleep_timer')" in src, 'dialog title reuses sleep_timer key')

# 4. room menu opens the app-exit timer, no room-pausing timer left
menu = open(os.path.join(ROOT, 'lib/modules/live_play/widgets/button/live_play_menu_button.dart')).read()
ok('AppExitTimerDialog.show(context: context)' in menu, 'menu opens AppExitTimerDialog')
ok('pause()' not in menu, 'menu no longer pauses playback')

# 5. general settings no longer carries the exit timer
gen = open(os.path.join(ROOT, 'lib/modules/settings/pages/general_settings_page.dart')).read()
for token in ['enable_countdown_close', 'countdown_duration', 'AnimatedTimerIcon', '_CountdownDurationDialog']:
    ok(token not in gen, 'general settings dropped ' + token)
ok('import' in gen and 'stop_watch_timer' not in gen, 'general settings no unused stop_watch_timer import')

# 6. LivePlayController no longer owns a timer
ctl = open(os.path.join(ROOT, 'lib/modules/live_play/controllers/live_play_controller.dart')).read()
ok('_onRoomPlaybackTimerEnded' not in ctl, 'controller dropped the room timer callback')
ok('void updateUI({VideoMode? screenMode, int? refreshKey, bool? isMenuOpen})' in ctl, 'updateUI signature trimmed')
ok('app_settings_controller' not in ctl, 'controller dropped unused app settings import')

# 7. translations: used keys exist, retired keys gone, zh/en key sets equal
zh = json.load(open(os.path.join(ROOT, 'assets/translations/zh.json')))
en = json.load(open(os.path.join(ROOT, 'assets/translations/en.json')))
# These four keys already differed between zh/en before this change; anything
# else appearing in the diff would mean the edit dropped a key on one side only.
known_locale_diff = {'count_wan', 'videofit_scaleDown', 'count_k', 'double_click_to_exit'}
diff = (set(zh) ^ set(en)) - known_locale_diff
ok(not diff, 'zh/en key sets match outside known locale gaps (%d keys, diff=%s)' % (len(zh), sorted(diff)))
for key in [
    'enable_countdown_close',
    'enable_countdown_close_subtitle',
    'countdown_duration',
    'remaining_time',
    'app_exit_timer_custom_hint',
    'sleep_timer',
    'minutes',
    'cancel',
    'confirm',
]:
    ok(key in zh and key in en, 'key kept: ' + key)
for key in ['room_playback_timer', 'room_playback_timer_finished', 'custom_duration', 'app_exit_timer_explain']:
    ok(key not in zh and key not in en, 'retired key: ' + key)

# 8. every i18n key referenced by the touched files resolves
for path in [new_dialog, 'lib/modules/live_play/widgets/button/live_play_menu_button.dart']:
    body = open(os.path.join(ROOT, path)).read()
    keys = set(re.findall(r"i18n\('([a-z0-9_]+)'\)", body))
    missing = sorted(k for k in keys if k not in en)
    ok(not missing, '%s i18n keys resolve (%s)' % (os.path.basename(path), missing))

# 8b. the exit controller must survive a debounce that fires after dispose
exitctl = open(os.path.join(ROOT, 'lib/common/services/settings/exit_settings_controller.dart')).read()
ok('bool _closed = false;' in exitctl, 'exit controller tracks its closed state')
ok(exitctl.count('if (_closed) return;') >= 2, 'restart/stop both short-circuit once closed')
ok('_closed = true;' in exitctl.split('void onClose()')[1][:200], 'onClose marks the controller closed first')

# 8c. Rx `.v` is a hive_rx extension; test files must use `.value`
for path in ['test/app_exit_timer_dialog_test.dart']:
    body = open(os.path.join(ROOT, path)).read()
    bad = re.findall(r'\.v\b(?!alue)', body)
    ok(not bad, '%s uses .value instead of the hive_rx .v extension' % os.path.basename(path))

# 9. balance check on edited Dart files
for path in [
    new_dialog,
    'lib/modules/live_play/controllers/live_play_controller.dart',
    'lib/modules/live_play/states/ui_state.dart',
    'lib/modules/settings/pages/general_settings_page.dart',
    'lib/common/services/settings/exit_settings_controller.dart',
    'lib/modules/live_play/widgets/button/live_play_menu_button.dart',
    'test/app_exit_timer_dialog_test.dart',
    'test/general_settings_refresh_rate_dialog_layout_test.dart',
    'test/play_quality_label_test.dart',
    'test/resolutions_row_layout_test.dart',
]:
    s = open(os.path.join(ROOT, path)).read()
    s = re.sub(r'//[^\n]*', '', s)
    s = re.sub(r'/\*.*?\*/', '', s, flags=re.S)
    s = re.sub(r"'(?:[^'\\\n]|\\.)*'", "''", s)
    s = re.sub(r'"(?:[^"\\\n]|\\.)*"', '""', s)
    ok(s.count('{') == s.count('}') and s.count('(') == s.count(')'), 'balanced ' + os.path.basename(path))

print('\n'.join(passes))
if fails:
    print('\n'.join(fails))
    print('\n%d PASS / %d FAIL' % (len(passes), len(fails)))
    sys.exit(1)
print('\n%d PASS / 0 FAIL' % len(passes))
