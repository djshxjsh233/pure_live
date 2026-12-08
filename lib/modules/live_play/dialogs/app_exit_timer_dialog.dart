import 'package:flutter/services.dart';
import 'package:pure_live/common/index.dart';
import 'package:pure_live/common/services/settings/exit_settings_controller.dart';
import 'package:stop_watch_timer/stop_watch_timer.dart';

/// Edits the app-wide exit timer from the room menu.
///
/// The countdown belongs to [ExitSettingsController], so it keeps running while
/// the user switches rooms and closes the whole app when it expires.
class AppExitTimerDialog {
  const AppExitTimerDialog._();

  static Future<void> show({required BuildContext context}) {
    return showDialog<void>(context: context, builder: (_) => const _AppExitTimerEditor());
  }
}

class _AppExitTimerEditor extends StatefulWidget {
  const _AppExitTimerEditor();

  @override
  State<_AppExitTimerEditor> createState() => _AppExitTimerEditorState();
}

class _AppExitTimerEditorState extends State<_AppExitTimerEditor> {
  static const _presets = <int>[15, 30, 45, 60, 90, 120, 180, 240, 480];

  late final ExitSettingsController _exit;
  late final TextEditingController _durationController;
  late final int _initialMinutes;
  late bool _enabled;
  String? _durationError;

  @override
  void initState() {
    super.initState();
    _exit = SettingsService.to.exit;
    _initialMinutes = _normalized(_exit.autoShutDownTime.v);
    _enabled = _exit.enableAutoShutDownTime.v;
    _durationController = TextEditingController(text: '$_initialMinutes');
  }

  @override
  void dispose() {
    // The editor owns its draft through the complete dialog exit animation.
    _durationController.dispose();
    super.dispose();
  }

  static int _normalized(int minutes) {
    return minutes
        .clamp(ExitSettingsController.minAutoShutdownMinutes, ExitSettingsController.maxAutoShutdownMinutes)
        .toInt();
  }

  void _selectPreset(int minutes) {
    _durationController.text = '$minutes';
    _durationController.selection = TextSelection.collapsed(offset: _durationController.text.length);
    if (_durationError != null) setState(() => _durationError = null);
  }

  void _submit() {
    final parsed = int.tryParse(_durationController.text.trim());
    final valid =
        parsed != null &&
        parsed >= ExitSettingsController.minAutoShutdownMinutes &&
        parsed <= ExitSettingsController.maxAutoShutdownMinutes;
    if (_enabled && !valid) {
      setState(() => _durationError = i18n('app_exit_timer_custom_hint'));
      return;
    }
    // Turning an active timer off must stay possible while the duration is an
    // unfinished draft; keep the last valid value for a later re-enable.
    final minutes = valid ? parsed : _initialMinutes;
    _exit.changeShutDownConfig(minutes, _enabled);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: height > 40 ? height - 40 : height),
        child: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  key: const ValueKey('app-exit-timer-scroll'),
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(i18n('sleep_timer'), style: Theme.of(context).textTheme.headlineSmall),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        key: const ValueKey('app-exit-timer-enabled'),
                        title: Text(i18n('enable_countdown_close')),
                        subtitle: Text(i18n('enable_countdown_close_subtitle')),
                        contentPadding: EdgeInsets.zero,
                        value: _enabled,
                        activeThumbColor: colorScheme.primary,
                        onChanged: (value) {
                          setState(() {
                            _enabled = value;
                            _durationError = null;
                          });
                        },
                      ),
                      if (_enabled) ...[const SizedBox(height: 8), _buildRemaining(context)],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final minutes in _presets)
                            ActionChip(
                              key: ValueKey('app-exit-timer-preset-$minutes'),
                              label: Text('$minutes ${i18n('minutes')}'),
                              onPressed: _enabled ? () => _selectPreset(minutes) : null,
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        key: const ValueKey('app-exit-timer-duration'),
                        controller: _durationController,
                        enabled: _enabled,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        onChanged: (_) {
                          if (_durationError != null) setState(() => _durationError = null);
                        },
                        onSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: i18n('countdown_duration'),
                          suffixText: i18n('minutes'),
                          helperText: i18n('app_exit_timer_custom_hint'),
                          errorText: _durationError,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(i18n('cancel'))),
                        FilledButton(
                          key: const ValueKey('app-exit-timer-confirm'),
                          onPressed: _submit,
                          child: Text(i18n('confirm')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRemaining(BuildContext context) {
    return StreamBuilder<int>(
      stream: _exit.stopWatchTimer.rawTime,
      builder: (context, snapshot) {
        final remainingMs = snapshot.data ?? 0;
        final totalMinutes = _normalized(_exit.autoShutDownTime.v);
        final text = remainingMs <= 0
            ? '$totalMinutes ${i18n('minutes')}'
            : StopWatchTimer.getDisplayTime(remainingMs, hours: true, milliSecond: false);
        return Row(
          children: [
            AnimatedTimerIcon(enabled: _enabled, remainingMs: remainingMs, totalMinutes: totalMinutes),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${i18n('remaining_time')}: $text',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Countdown dial that fills as the remaining time shrinks.
class AnimatedTimerIcon extends StatelessWidget {
  const AnimatedTimerIcon({super.key, required this.enabled, required this.remainingMs, required this.totalMinutes});

  final bool enabled;
  final int remainingMs;
  final int totalMinutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconColor = theme.colorScheme.primary;

    double turns = 0.0;
    if (enabled && totalMinutes > 0 && remainingMs > 0) {
      final double totalMs = totalMinutes * 60 * 1000;
      final double passedMs = totalMs - remainingMs;
      turns = (passedMs / (60 * 1000)) * 60.0;
    }

    return SizedBox(
      width: 22,
      height: 22,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: iconColor, width: 2),
            ),
          ),
          RotationTransition(
            turns: AlwaysStoppedAnimation(turns),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 2,
                  height: 7,
                  decoration: BoxDecoration(color: iconColor, borderRadius: BorderRadius.circular(1)),
                ),
                const SizedBox(height: 7),
              ],
            ),
          ),
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(color: iconColor, shape: BoxShape.circle),
          ),
        ],
      ),
    );
  }
}
