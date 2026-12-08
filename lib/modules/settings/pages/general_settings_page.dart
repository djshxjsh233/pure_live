import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:remixicon/remixicon.dart';
import 'package:pure_live/common/index.dart';
import 'package:pure_live/common/services/settings/window_size_controller.dart';

class GeneralSettingsPage extends GetView<SettingsService> {
  const GeneralSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(i18n("general"))),
      body: ListView(
        physics: const PureLiveScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          context.buildGroupTitle(i18n("general")),
          context.buildModernCard([
            if (Platform.isAndroid || Platform.isWindows)
              Obx(() {
                final info = DisplayModeService.info.value;
                final mode = SettingsService.to.app.refreshRateMode;
                final suffix = info == null
                    ? ''
                    : ' · ${info.currentRefreshRate.toStringAsFixed(0)} / ${info.maxRefreshRate.toStringAsFixed(0)} Hz';
                return context.buildTile(
                  title: i18n('refresh_rate_mode'),
                  subtitle: '${_refreshRateModeLabel(mode)} · ${_refreshRateModeDescription(mode)}$suffix',
                  icon: Remix.speed_up_line,
                  isLong: true,
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showRefreshRateModeDialog(context),
                );
              }),
            if (Platform.isWindows)
              Obx(() {
                final info = DisplayModeService.info.value;
                final mode = info == null
                    ? i18n('display_mode_detecting')
                    : '${info.width} × ${info.height} · '
                          '${info.currentRefreshRate.toStringAsFixed(0)} Hz '
                          '(${i18n('display_mode_max')} ${info.maxRefreshRate.toStringAsFixed(0)} Hz)';
                return context.buildTile(
                  title: i18n('windows_dynamic_refresh_rate'),
                  subtitle: '${i18n('windows_dynamic_refresh_rate_subtitle')}\n$mode',
                  icon: Remix.speed_up_line,
                  isLong: true,
                  trailing: const Icon(Icons.refresh_rounded),
                  onTap: () => DisplayModeService.refreshInfo(),
                );
              }),
            if (Platform.isWindows)
              context.buildSwitchTile(
                title: i18n('open_new_window'),
                subtitle: i18n("open_new_window_subtitle"),
                value: SettingsService.to.app.enableNewWindowPlay,
                icon: Icons.add_to_photos_outlined,
              ),
            context.buildSwitchTile(
              title: i18n('enable_auto_check_update'),
              subtitle: "",
              value: SettingsService.to.app.enableAutoCheckUpdate,
              icon: Remix.refresh_line,
            ),
            context.buildSwitchTile(
              title: i18n('use_github_origin_for_updates'),
              subtitle: i18n('use_github_origin_for_updates_desc'),
              value: SettingsService.to.app.useGitHubOriginForUpdates,
              icon: Remix.github_line,
              isLong: true,
            ),
            if (Platform.isWindows) ...[
              Obx(() {
                final startup = SettingsService.to.startup;
                final applying = startup.isApplyingStartup.v;
                final statusKey = startup.startupStatusKey.v;
                final subtitleKey = applying
                    ? 'startup_applying'
                    : statusKey.isNotEmpty
                    ? statusKey
                    : 'startup_subtitle';
                return SwitchListTile(
                  key: const ValueKey('windows-startup-switch'),
                  secondary: Icon(Remix.windows_line, color: Theme.of(context).colorScheme.primary, size: 22),
                  title: Text(i18n('startup'), style: AppTextStyles.t15.copyWith(fontWeight: FontWeight.w600)),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      i18n(subtitleKey),
                      style: AppTextStyles.t12.copyWith(
                        color: statusKey.isNotEmpty && !applying
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).hintColor.withValues(alpha: 0.75),
                      ),
                    ),
                  ),
                  value: startup.enableStartUp.v,
                  onChanged: applying ? null : (value) => unawaited(startup.setStartupEnabled(value)),
                  contentPadding: const EdgeInsets.only(left: 16, top: 2, bottom: 2, right: 8),
                );
              }),
              context.buildTile(
                icon: Remix.aspect_ratio_line,
                title: i18n("window_size"),
                subtitle:
                    "${SettingsService.to.window.resolvedStoredWidth.toInt()} × ${SettingsService.to.window.resolvedStoredHeight.toInt()}",
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _showWindowSizeDialog(context),
              ),
              context.buildSwitchTile(
                title: i18n("no_exit_confirm"),
                subtitle: "",
                value: SettingsService.to.exit.dontAskExit,
                icon: Remix.error_warning_line,
              ),
            ],
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  String _refreshRateModeLabel(AppRefreshRateMode mode) {
    return switch (mode) {
      AppRefreshRateMode.powerSaving => i18n('refresh_rate_power_saving'),
      AppRefreshRateMode.balanced => i18n('refresh_rate_balanced'),
      AppRefreshRateMode.performance => i18n('refresh_rate_performance'),
    };
  }

  String _refreshRateModeDescription(AppRefreshRateMode mode) {
    return switch (mode) {
      AppRefreshRateMode.powerSaving => i18n('refresh_rate_power_saving_desc'),
      AppRefreshRateMode.balanced => i18n('refresh_rate_balanced_desc'),
      AppRefreshRateMode.performance => i18n('refresh_rate_performance_desc'),
    };
  }

  String _refreshRateEnergyLabel(AppRefreshRateMode mode) {
    return switch (mode) {
      AppRefreshRateMode.powerSaving => i18n('refresh_rate_energy_low'),
      AppRefreshRateMode.balanced => i18n('refresh_rate_energy_medium'),
      AppRefreshRateMode.performance => i18n('refresh_rate_energy_high'),
    };
  }

  void _showRefreshRateModeDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(i18n('refresh_rate_mode')),
        contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                child: Text(i18n('refresh_rate_mode_hint'), style: Theme.of(dialogContext).textTheme.bodySmall),
              ),
              Obx(
                () => RadioGroup<AppRefreshRateMode>(
                  groupValue: SettingsService.to.app.refreshRateMode,
                  onChanged: (mode) {
                    if (mode == null) return;
                    SettingsService.to.app.setRefreshRateMode(mode);
                    Navigator.pop(dialogContext);
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: AppRefreshRateMode.values
                        .map(
                          (mode) => RadioListTile<AppRefreshRateMode>(
                            value: mode,
                            title: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Text(_refreshRateModeLabel(mode)),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Theme.of(dialogContext).colorScheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _refreshRateEnergyLabel(mode),
                                    style: Theme.of(dialogContext).textTheme.labelSmall,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(_refreshRateModeDescription(mode)),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showWindowSizeDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => _WindowSizeDialog(initialSize: SettingsService.to.window.storedSize),
    );
  }

}

class _WindowSizeDialog extends StatefulWidget {
  const _WindowSizeDialog({required this.initialSize});

  final Size initialSize;

  @override
  State<_WindowSizeDialog> createState() => _WindowSizeDialogState();
}

class _WindowSizeDialogState extends State<_WindowSizeDialog> {
  late final TextEditingController _widthController;
  late final TextEditingController _heightController;
  String? _errorText;
  bool _isApplying = false;

  @override
  void initState() {
    super.initState();
    _widthController = TextEditingController(text: widget.initialSize.width.toInt().toString());
    _heightController = TextEditingController(text: widget.initialSize.height.toInt().toString());
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_errorText != null) setState(() => _errorText = null);
  }

  Future<void> _apply() async {
    final size = WindowSizeController.tryParseWindowSize(_widthController.text, _heightController.text);
    if (size == null) {
      setState(() => _errorText = i18n('window_size_out_of_range'));
      return;
    }
    setState(() {
      _errorText = null;
      _isApplying = true;
    });
    try {
      await windowManager.setSize(size, animate: true);
      await windowManager.center();
      SettingsService.to.window.saveWindowSize(size);
      SettingsService.to.window.setTracking(true);
      if (!mounted) return;
      Navigator.of(context).pop();
      ToastUtil.show(i18n('save_success'));
    } catch (error) {
      debugPrint('Failed to apply startup window size: $error');
      if (!mounted) return;
      setState(() {
        _errorText = i18n('window_size_apply_failed');
        _isApplying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final presets = [
      ('1080 × 720 (${i18n("default_option")})', const Size(1080, 720)),
      ('1280 × 720 (720P)', const Size(1280, 720)),
      ('1600 × 900', const Size(1600, 900)),
      ('1920 × 1080 (1080P)', const Size(1920, 1080)),
      ('2560 × 1440 (2K)', const Size(2560, 1440)),
    ];
    return AlertDialog(
      scrollable: true,
      title: Text(i18n('window_size')),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(i18n('preset_options'), style: AppTextStyles.t13.copyWith(color: theme.hintColor)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: presets.map((preset) {
                return ActionChip(
                  label: Text(preset.$1),
                  onPressed: _isApplying
                      ? null
                      : () {
                          _widthController.text = preset.$2.width.toInt().toString();
                          _heightController.text = preset.$2.height.toInt().toString();
                          _clearError();
                        },
                );
              }).toList(),
            ),
            const SizedBox(height: 20),
            Text(i18n('custom_input'), style: AppTextStyles.t13.copyWith(color: theme.hintColor)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildDimensionField(_widthController, i18n('width'), '1080')),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text('×', style: AppTextStyles.t18),
                ),
                Expanded(child: _buildDimensionField(_heightController, i18n('height'), '720')),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _errorText ?? i18n('window_size_range_hint'),
              key: const ValueKey('window-size-feedback'),
              style: AppTextStyles.t12.copyWith(color: _errorText == null ? theme.hintColor : theme.colorScheme.error),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _isApplying ? null : () => Navigator.of(context).pop(), child: Text(i18n('cancel'))),
        TextButton(
          onPressed: _isApplying ? null : _apply,
          child: _isApplying
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(
                  i18n('confirm'),
                  style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold),
                ),
        ),
      ],
    );
  }

  Widget _buildDimensionField(TextEditingController controller, String label, String hint) {
    return TextField(
      controller: controller,
      enabled: !_isApplying,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
      onChanged: (_) => _clearError(),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
    );
  }
}
