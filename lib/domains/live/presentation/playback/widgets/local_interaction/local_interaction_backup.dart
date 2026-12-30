import 'dart:async';

import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/local_interaction/local_interaction_controller.dart';
import 'package:livepool/get/get.dart';

/// 本地互动（模拟直播互动）设置的备份：用户偏好、余额、历史与弹幕样式。
abstract final class LocalInteractionBackup {
  static const String _prefix = 'localInteraction.';

  static const Set<String> sectionKeys = <String>{
    'enabled',
    'userName',
    'selectedTitle',
    'showAsDanmaku',
    'showPlatformBadge',
    'showLevelBadge',
    'enableGiftEffects',
    'previewPlatform',
    'coins',
    'experience',
    'history',
    'danmakuPreset',
    'danmakuColor',
    'danmakuFontSize',
    'danmakuSpeed',
    'danmakuFontWeight',
    'danmakuShowStroke',
    'danmakuStrokeWidth',
    'danmakuPlacement',
    'danmakuFontFamily',
    'danmakuItalic',
    'danmakuOpacity',
    'danmakuLetterSpacing',
    'danmakuStrokeColor',
    'danmakuShowShadow',
    'danmakuShadowColor',
    'danmakuShadowBlur',
    'danmakuShadowOffset',
    'danmakuFixedDurationMs',
  };

  static Map<String, dynamic> exportState() {
    final LocalInteractionController? controller = Get.isRegistered<LocalInteractionController>()
        ? Get.find<LocalInteractionController>()
        : null;
    if (controller != null) {
      return <String, dynamic>{
        'enabled': controller.enabled.v,
        'userName': controller.userName.v,
        'selectedTitle': controller.selectedTitle.v,
        'showAsDanmaku': controller.showAsDanmaku.v,
        'showPlatformBadge': controller.showPlatformBadge.v,
        'showLevelBadge': controller.showLevelBadge.v,
        'enableGiftEffects': controller.enableGiftEffects.v,
        'previewPlatform': controller.previewPlatform.v,
        'coins': controller.coins.v,
        'experience': controller.experience.v,
        'history': List<String>.from(controller.history),
        'danmakuPreset': controller.danmakuPreset.v,
        'danmakuColor': controller.danmakuColor.v,
        'danmakuFontSize': controller.danmakuFontSize.v,
        'danmakuSpeed': controller.danmakuSpeed.v,
        'danmakuFontWeight': controller.danmakuFontWeight.v,
        'danmakuShowStroke': controller.danmakuShowStroke.v,
        'danmakuStrokeWidth': controller.danmakuStrokeWidth.v,
        'danmakuPlacement': controller.danmakuPlacement.v,
        'danmakuFontFamily': controller.danmakuFontFamily.v,
        'danmakuItalic': controller.danmakuItalic.v,
        'danmakuOpacity': controller.danmakuOpacity.v,
        'danmakuLetterSpacing': controller.danmakuLetterSpacing.v,
        'danmakuStrokeColor': controller.danmakuStrokeColor.v,
        'danmakuShowShadow': controller.danmakuShowShadow.v,
        'danmakuShadowColor': controller.danmakuShadowColor.v,
        'danmakuShadowBlur': controller.danmakuShadowBlur.v,
        'danmakuShadowOffset': controller.danmakuShadowOffset.v,
        'danmakuFixedDurationMs': controller.danmakuFixedDurationMs.v,
      };
    }

    bool readBool(String key, bool fallback) => HivePrefUtil.getBool('$_prefix$key') ?? fallback;
    String readString(String key, String fallback) => HivePrefUtil.getString('$_prefix$key') ?? fallback;
    int readInt(String key, int fallback) => HivePrefUtil.getInt('$_prefix$key') ?? fallback;
    double readDouble(String key, double fallback) => HivePrefUtil.getDouble('$_prefix$key') ?? fallback;
    final List<String> history = HivePrefUtil.getStringList('${_prefix}history') ?? const <String>[];

    return <String, dynamic>{
      'enabled': readBool('enabled', true),
      'userName': readString('userName', 'LivePool'),
      'selectedTitle': readString('title', 'listener'),
      'showAsDanmaku': readBool('showAsDanmaku', true),
      'showPlatformBadge': readBool('showPlatformBadge', true),
      'showLevelBadge': readBool('showLevelBadge', true),
      'enableGiftEffects': readBool('enableGiftEffects', true),
      'previewPlatform': readString('previewPlatform', Sites.bilibiliSite),
      'coins': readInt('coins', 1000),
      'experience': readInt('experience', 0),
      'history': List<String>.from(history),
      'danmakuPreset': readString('danmakuPreset', 'clean'),
      'danmakuColor': readInt('danmakuColor', 0xFFFFFFFF),
      'danmakuFontSize': readDouble('danmakuFontSize', 19.0),
      'danmakuSpeed': readDouble('danmakuSpeed', 130.0),
      'danmakuFontWeight': readInt('danmakuFontWeight', 600),
      'danmakuShowStroke': readBool('danmakuShowStroke', true),
      'danmakuStrokeWidth': readDouble('danmakuStrokeWidth', 1.5),
      'danmakuPlacement': readString('danmakuPlacement', 'scroll'),
      'danmakuFontFamily': readString('danmakuFontFamily', 'system'),
      'danmakuItalic': readBool('danmakuItalic', false),
      'danmakuOpacity': readDouble('danmakuOpacity', 1.0),
      'danmakuLetterSpacing': readDouble('danmakuLetterSpacing', 0.0).clamp(-0.5, 3.0).toDouble(),
      'danmakuStrokeColor': readInt('danmakuStrokeColor', 0xFF000000),
      'danmakuShowShadow': readBool('danmakuShowShadow', false),
      'danmakuShadowColor': readInt('danmakuShadowColor', 0xFF000000),
      'danmakuShadowBlur': readDouble('danmakuShadowBlur', 2.0).clamp(0.0, 6.0).toDouble(),
      'danmakuShadowOffset': readDouble('danmakuShadowOffset', 1.0).clamp(0.0, 4.0).toDouble(),
      'danmakuFixedDurationMs': readInt('danmakuFixedDurationMs', 4000).clamp(2000, 10000).toInt(),
    };
  }

  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    bool readBool(String key, bool fallback) {
      final Object? value = json[key];
      if (value == null) return fallback;
      if (value is! bool) throw FormatException('Invalid backup field: localInteraction.$key');
      return value;
    }

    int readInt(String key, int fallback) {
      final Object? value = json[key];
      if (value == null) return fallback;
      if (value is! num) throw FormatException('Invalid backup field: localInteraction.$key');
      return value.toInt();
    }

    double readDouble(String key, double fallback) {
      final Object? value = json[key];
      if (value == null) return fallback;
      if (value is! num || !value.toDouble().isFinite) {
        throw FormatException('Invalid backup field: localInteraction.$key');
      }
      return value.toDouble();
    }

    String readString(String key, String fallback) {
      final Object? value = json[key];
      if (value == null) return fallback;
      if (value is! String) throw FormatException('Invalid backup field: localInteraction.$key');
      return value;
    }

    final Object? historyRaw = json['history'];
    List<String> history = const <String>[];
    if (historyRaw != null) {
      if (historyRaw is! List || historyRaw.any((item) => item is! String)) {
        throw const FormatException('Invalid backup field: localInteraction.history');
      }
      history = List<String>.from(historyRaw.cast<String>());
    }

    return <String, dynamic>{
      'enabled': readBool('enabled', true),
      'userName': readString('userName', 'LivePool'),
      'selectedTitle': readString('selectedTitle', 'listener'),
      'showAsDanmaku': readBool('showAsDanmaku', true),
      'showPlatformBadge': readBool('showPlatformBadge', true),
      'showLevelBadge': readBool('showLevelBadge', true),
      'enableGiftEffects': readBool('enableGiftEffects', true),
      'previewPlatform': readString('previewPlatform', Sites.bilibiliSite),
      'coins': readInt('coins', 1000),
      'experience': readInt('experience', 0),
      'history': history,
      'danmakuPreset': readString('danmakuPreset', 'clean'),
      'danmakuColor': readInt('danmakuColor', 0xFFFFFFFF),
      'danmakuFontSize': readDouble('danmakuFontSize', 19.0).clamp(14.0, 32.0).toDouble(),
      'danmakuSpeed': readDouble('danmakuSpeed', 130.0).clamp(60.0, 260.0).toDouble(),
      'danmakuFontWeight': readInt('danmakuFontWeight', 600),
      'danmakuShowStroke': readBool('danmakuShowStroke', true),
      'danmakuStrokeWidth': readDouble('danmakuStrokeWidth', 1.5).clamp(0.5, 4.0).toDouble(),
      'danmakuPlacement': readString('danmakuPlacement', 'scroll'),
      'danmakuFontFamily': readString('danmakuFontFamily', 'system'),
      'danmakuItalic': readBool('danmakuItalic', false),
      'danmakuOpacity': readDouble('danmakuOpacity', 1.0).clamp(0.35, 1.0).toDouble(),
      'danmakuLetterSpacing': readDouble('danmakuLetterSpacing', 0.0).clamp(-0.5, 3.0).toDouble(),
      'danmakuStrokeColor': readInt('danmakuStrokeColor', 0xFF000000),
      'danmakuShowShadow': readBool('danmakuShowShadow', false),
      'danmakuShadowColor': readInt('danmakuShadowColor', 0xFF000000),
      'danmakuShadowBlur': readDouble('danmakuShadowBlur', 2.0).clamp(0.0, 6.0).toDouble(),
      'danmakuShadowOffset': readDouble('danmakuShadowOffset', 1.0).clamp(0.0, 4.0).toDouble(),
      'danmakuFixedDurationMs': readInt('danmakuFixedDurationMs', 4000).clamp(2000, 10000).toInt(),
    };
  }

  static void importState(Object? raw) {
    if (raw is! Map || raw.keys.any((Object? key) => key is! String)) {
      throw const FormatException('Invalid backup section: localInteraction');
    }
    final Map<String, dynamic> parsed = parseConfig(Map<String, dynamic>.from(raw));
    final Map<String, dynamic> updates = <String, dynamic>{
      '${_prefix}enabled': parsed['enabled'],
      '${_prefix}userName': parsed['userName'],
      '${_prefix}title': parsed['selectedTitle'],
      '${_prefix}showAsDanmaku': parsed['showAsDanmaku'],
      '${_prefix}showPlatformBadge': parsed['showPlatformBadge'],
      '${_prefix}showLevelBadge': parsed['showLevelBadge'],
      '${_prefix}enableGiftEffects': parsed['enableGiftEffects'],
      '${_prefix}previewPlatform': parsed['previewPlatform'],
      '${_prefix}coins': parsed['coins'],
      '${_prefix}experience': parsed['experience'],
      '${_prefix}history': parsed['history'],
      '${_prefix}danmakuPreset': parsed['danmakuPreset'],
      '${_prefix}danmakuColor': parsed['danmakuColor'],
      '${_prefix}danmakuFontSize': parsed['danmakuFontSize'],
      '${_prefix}danmakuSpeed': parsed['danmakuSpeed'],
      '${_prefix}danmakuFontWeight': parsed['danmakuFontWeight'],
      '${_prefix}danmakuShowStroke': parsed['danmakuShowStroke'],
      '${_prefix}danmakuStrokeWidth': parsed['danmakuStrokeWidth'],
      '${_prefix}danmakuPlacement': parsed['danmakuPlacement'],
      '${_prefix}danmakuFontFamily': parsed['danmakuFontFamily'],
      '${_prefix}danmakuItalic': parsed['danmakuItalic'],
      '${_prefix}danmakuOpacity': parsed['danmakuOpacity'],
      '${_prefix}danmakuLetterSpacing': parsed['danmakuLetterSpacing'],
      '${_prefix}danmakuStrokeColor': parsed['danmakuStrokeColor'],
      '${_prefix}danmakuShowShadow': parsed['danmakuShowShadow'],
      '${_prefix}danmakuShadowColor': parsed['danmakuShadowColor'],
      '${_prefix}danmakuShadowBlur': parsed['danmakuShadowBlur'],
      '${_prefix}danmakuShadowOffset': parsed['danmakuShadowOffset'],
      '${_prefix}danmakuFixedDurationMs': parsed['danmakuFixedDurationMs'],
    };
    unawaited(HivePrefUtil.setPrefs(updates));
    if (Get.isRegistered<LocalInteractionController>()) {
      final LocalInteractionController controller = Get.find<LocalInteractionController>();
      controller.enabled.value = parsed['enabled'];
      controller.userName.value = parsed['userName'];
      controller.selectedTitle.value = parsed['selectedTitle'];
      controller.showAsDanmaku.value = parsed['showAsDanmaku'];
      controller.showPlatformBadge.value = parsed['showPlatformBadge'];
      controller.showLevelBadge.value = parsed['showLevelBadge'];
      controller.enableGiftEffects.value = parsed['enableGiftEffects'];
      controller.previewPlatform.value = parsed['previewPlatform'];
      controller.coins.value = parsed['coins'];
      controller.experience.value = parsed['experience'];
      controller.history.assignAll(List<String>.from(parsed['history'] as List<String>));
      controller.danmakuPreset.value = parsed['danmakuPreset'];
      controller.danmakuColor.value = parsed['danmakuColor'];
      controller.danmakuFontSize.value = parsed['danmakuFontSize'];
      controller.danmakuSpeed.value = parsed['danmakuSpeed'];
      controller.danmakuFontWeight.value = parsed['danmakuFontWeight'];
      controller.danmakuShowStroke.value = parsed['danmakuShowStroke'];
      controller.danmakuStrokeWidth.value = parsed['danmakuStrokeWidth'];
      controller.danmakuPlacement.value = parsed['danmakuPlacement'];
      controller.danmakuFontFamily.value = parsed['danmakuFontFamily'];
      controller.danmakuItalic.value = parsed['danmakuItalic'];
      controller.danmakuOpacity.value = parsed['danmakuOpacity'];
      controller.danmakuLetterSpacing.value = parsed['danmakuLetterSpacing'];
      controller.danmakuStrokeColor.value = parsed['danmakuStrokeColor'];
      controller.danmakuShowShadow.value = parsed['danmakuShowShadow'];
      controller.danmakuShadowColor.value = parsed['danmakuShadowColor'];
      controller.danmakuShadowBlur.value = parsed['danmakuShadowBlur'];
      controller.danmakuShadowOffset.value = parsed['danmakuShadowOffset'];
      controller.danmakuFixedDurationMs.value = parsed['danmakuFixedDurationMs'];
    }
  }
}
