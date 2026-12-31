import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/player/core/live_audio_service.dart';

typedef SleepTimerConfigurator = Future<void> Function({required bool enabled, required int minutes});
typedef SleepPermissionRequester = Future<bool> Function();

/// 自动助眠：进入新直播间自动切纯音频并按设定时长停止。
///
/// 原先埋在「视频设置」页的播放行为里，现在独立成页，从「我的 · 播放体验」
/// 可直接进入。
class AsmrSleepSettingsPage extends StatefulWidget {
  const AsmrSleepSettingsPage({super.key, this.sleepTimerConfiguratorOverride, this.sleepPermissionRequesterOverride});

  @visibleForTesting
  final SleepTimerConfigurator? sleepTimerConfiguratorOverride;

  @visibleForTesting
  final SleepPermissionRequester? sleepPermissionRequesterOverride;

  @override
  State<AsmrSleepSettingsPage> createState() => _AsmrSleepSettingsPageState();
}

class _AsmrSleepSettingsPageState extends State<AsmrSleepSettingsPage> {
  bool _asmrDialogBusy = false;
  bool _asmrModeBusy = false;
  String? _asmrModeErrorText;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18nOr('my_entry_asmr_sleep', '自动助眠'))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          context.buildGroupTitle(i18nOr('my_entry_asmr_sleep', '自动助眠')),
          context.buildModernCard([
            context.buildSwitchTile(
              icon: Remix.moon_clear_line,
              title: i18n('asmr_sleep_mode'),
              subtitle: _asmrModeErrorText ?? i18n('asmr_sleep_mode_desc'),
              subtitleColor: _asmrModeErrorText == null ? null : theme.colorScheme.error,
              isLong: true,
              value: SettingsService.to.app.enableAsmrSleepMode,
              enabled: !_asmrModeBusy,
              autoCommit: false,
              onChanged: _changeAsmrSleepMode,
            ),
            Obx(
              () => context.buildTile(
                icon: Remix.timer_2_line,
                title: i18n('asmr_sleep_timer'),
                subtitle: i18n('asmr_sleep_timer_desc'),
                trailing: Text(
                  _formatAsmrDuration(SettingsService.to.app.asmrSleepMinutes.v),
                  style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
                ),
                onTap: _asmrDialogBusy ? null : _showAsmrSleepTimerDialog,
              ),
            ),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Future<void> _showAsmrSleepTimerDialog() async {
    if (_asmrDialogBusy || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final app = SettingsService.to.app;
    final configureSleepTimer = widget.sleepTimerConfiguratorOverride ?? LiveAudioService.configureSleepTimer;
    setState(() => _asmrDialogBusy = true);
    try {
      await showDialog<void>(
        context: context,
        useRootNavigator: true,
        builder: (_) => _AsmrSleepTimerDialog(
          initialMinutes: app.asmrSleepMinutes.v,
          onSave: (minutes) async {
            if (!mounted || app.isClosed || ModalRoute.of(context)?.isActive != true) return false;
            await configureSleepTimer(enabled: LiveAudioService.isSleepSessionActive, minutes: minutes);
            if (!mounted || app.isClosed || ModalRoute.of(context)?.isActive != true) return false;
            app.asmrSleepMinutes.v = minutes;
            return true;
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _asmrDialogBusy = false);
    }
  }

  Future<void> _changeAsmrSleepMode(bool enabled) async {
    if (_asmrModeBusy || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final app = SettingsService.to.app;
    if (app.isClosed || app.enableAsmrSleepMode.v == enabled) return;
    final requestPermission = widget.sleepPermissionRequesterOverride ?? LiveAudioService.requestPlatformPermissions;
    final configureSleepTimer = widget.sleepTimerConfiguratorOverride ?? LiveAudioService.configureSleepTimer;
    setState(() {
      _asmrModeBusy = true;
      _asmrModeErrorText = null;
    });
    try {
      if (enabled) {
        final granted = await requestPermission();
        if (!_canCommitAsmrMode(app) || !granted) return;
      } else {
        await configureSleepTimer(enabled: false, minutes: app.asmrSleepMinutes.v);
        if (!_canCommitAsmrMode(app)) return;
      }
      app.enableAsmrSleepMode.v = enabled;
    } catch (_) {
      if (_canCommitAsmrMode(app)) {
        setState(() => _asmrModeErrorText = i18n('asmr_sleep_mode_apply_failed'));
      }
    } finally {
      if (mounted) setState(() => _asmrModeBusy = false);
    }
  }

  bool _canCommitAsmrMode(AppSettingsController app) {
    return mounted && !app.isClosed && ModalRoute.of(context)?.isActive == true;
  }
}

class _AsmrSleepTimerDialog extends StatefulWidget {
  const _AsmrSleepTimerDialog({required this.initialMinutes, required this.onSave});

  final int initialMinutes;
  final Future<bool> Function(int minutes) onSave;

  @override
  State<_AsmrSleepTimerDialog> createState() => _AsmrSleepTimerDialogState();
}

class _AsmrSleepTimerDialogState extends State<_AsmrSleepTimerDialog> {
  static const _options = [15, 30, 45, 60, 90, 120, 240, 480, 720, 1440];

  late final TextEditingController _customController;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _customController = TextEditingController(text: widget.initialMinutes.toString());
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final minutes = int.tryParse(_customController.text.trim());
    if (minutes == null || minutes < 1 || minutes > AppSettingsController.maxSleepMinutes) {
      setState(() => _errorText = i18n('custom_sleep_minutes_range'));
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });
    try {
      final saved = await widget.onSave(minutes);
      if (!mounted) return;
      if (!saved) {
        setState(() {
          _saving = false;
          _errorText = i18n('asmr_sleep_timer_save_failed');
        });
        return;
      }
      setState(() => _saving = false);
      Navigator.of(context, rootNavigator: true).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = i18n('asmr_sleep_timer_save_failed');
      });
    }
  }

  void _setMinutes(int minutes) {
    if (_saving) return;
    setState(() {
      _customController.text = minutes.toString();
      _errorText = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        key: const ValueKey('asmr-sleep-timer-dialog'),
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        title: Text(i18n('asmr_sleep_timer'), style: AppTextStyles.t16Bold),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(i18n('asmr_sleep_timer_explain'), style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _options
                    .map(
                      (minutes) => ActionChip(
                        label: Text(_formatAsmrDuration(minutes)),
                        onPressed: _saving ? null : () => _setMinutes(minutes),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _customController,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
                decoration: InputDecoration(
                  labelText: i18n('custom_sleep_minutes'),
                  helperText: _errorText == null ? i18n('custom_sleep_minutes_range') : null,
                  errorText: _errorText,
                  suffixText: i18n('minutes'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actionsOverflowButtonSpacing: 8,
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _saving ? null : () => Navigator.of(context, rootNavigator: true).pop(),
            child: Text(i18n('cancel'), style: AppTextStyles.t14Muted),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(i18n('save')),
          ),
        ],
      ),
    );
  }
}

String _formatAsmrDuration(int minutes) {
  if (minutes % 1440 == 0) return '${minutes ~/ 1440} ${i18n('day')}';
  if (minutes % 60 == 0) return '${minutes ~/ 60} ${i18n('hour')}';
  return '$minutes ${i18n('minute')}';
}
