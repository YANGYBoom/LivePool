import 'dart:io';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 界面刷新率设置（Android / 鸿蒙 / Windows）。
///
/// 原先混在「通用设置」里，现在独立成页，挂在「我的 · 外观与布局」下。
class RefreshRateSettingsPage extends StatelessWidget {
  const RefreshRateSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final bool supportsMode = Platform.isAndroid || Platform.isWindows || PlatformUtils.isOhos;
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('refresh_rate_mode'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          context.buildGroupTitle(i18nOr('my_category_appearance', '外观与布局')),
          context.buildModernCard([
            if (supportsMode)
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
}
