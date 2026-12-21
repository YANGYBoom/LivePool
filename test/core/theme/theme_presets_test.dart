import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/theme/theme.dart';

/// Data-level contract for the preset list.
///
/// A palette is 12 colours x 2 brightnesses. Nobody notices when one of them
/// drifts into unreadable territory because the app still renders - it just
/// looks muddy. These checks are the cheap guard: coverage, uniqueness, and
/// WCAG contrast on every pair that carries text.

/// WCAG 2.x relative luminance for an sRGB colour.
double _luminance(Color color) {
  double linear(double channel) {
    final double s = channel;
    return s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b);
}

double _contrast(Color a, Color b) {
  final double la = _luminance(a);
  final double lb = _luminance(b);
  final double hi = la > lb ? la : lb;
  final double lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  const List<String> expectedIds = <String>[
    'aurora',
    'amber',
    'indigo',
    'forest',
    'rose',
    'mono',
    'crimson',
    'violet',
    'cobalt',
    'mint',
    'mocha',
    'olive',
  ];

  test('预设列表包含全部 12 套，且顺序与设计稿一致', () {
    expect(AppThemePresets.all.map((AppThemePreset p) => p.id).toList(), expectedIds);
  });

  test('每套预设的 id 与 labelKey 都不重复', () {
    final Set<String> ids = AppThemePresets.all.map((AppThemePreset p) => p.id).toSet();
    final Set<String> keys = AppThemePresets.all.map((AppThemePreset p) => p.labelKey).toSet();
    expect(ids.length, AppThemePresets.all.length, reason: 'id 重复会让 byId 永远命中第一个');
    expect(keys.length, AppThemePresets.all.length, reason: 'labelKey 重复会让两套配色显示同名');
  });

  test('每套预设深浅两档画布必须不同', () {
    for (final AppThemePreset preset in AppThemePresets.all) {
      expect(
        preset.light.surface,
        isNot(preset.dark.surface),
        reason: '${preset.id} 的深浅画布同色，切模式等于没切',
      );
    }
  });

  test('每套预设都通过 WCAG 对比度门槛', () {
    final List<String> failures = <String>[];

    void check(String id, String brightness, String pair, Color fg, Color bg, double min) {
      final double ratio = _contrast(fg, bg);
      if (ratio < min) {
        failures.add('$id/$brightness $pair = ${ratio.toStringAsFixed(2)} < ${min.toStringAsFixed(1)}');
      }
    }

    for (final AppThemePreset preset in AppThemePresets.all) {
      for (final MapEntry<String, AppThemeColors> entry in <String, AppThemeColors>{
        'light': preset.light,
        'dark': preset.dark,
      }.entries) {
        final String id = preset.id;
        final String mode = entry.key;
        final AppThemeColors c = entry.value;

        // Body text on the canvas and on the card surface: WCAG AAA for body.
        check(id, mode, 'onSurface/surface', c.onSurface, c.surface, 7.0);
        check(id, mode, 'onSurface/surfaceContainer', c.onSurface, c.surfaceContainer, 7.0);
        // Secondary labels: AA for normal text.
        check(id, mode, 'onSurfaceVariant/surface', c.onSurfaceVariant, c.surface, 4.5);
        check(id, mode, 'onSurfaceVariant/surfaceContainer', c.onSurfaceVariant, c.surfaceContainer, 4.5);
        // Button labels.
        check(id, mode, 'onPrimary/primary', c.onPrimary, c.primary, 4.5);
        // Chips and banners.
        check(id, mode, 'onPrimaryContainer/primaryContainer', c.onPrimaryContainer, c.primaryContainer, 4.5);
      }
    }

    expect(failures, isEmpty, reason: '对比度不达标的组合：\n${failures.join('\n')}');
  });

  test('任意两套预设的画布色不能撞车', () {
    final Map<Color, String> seen = <Color, String>{};
    for (final AppThemePreset preset in AppThemePresets.all) {
      for (final String mode in <String>['light', 'dark']) {
        final Color s = preset.of(mode == 'dark' ? Brightness.dark : Brightness.light).surface;
        final String key = '${preset.id}/$mode';
        expect(seen.containsKey(s), isFalse, reason: '$key 与 ${seen[s]} 画布同色，网格里会看成同一套');
        seen[s] = key;
      }
    }
  });

  test('byId 大小写归一，未知 id 退化为 fallback', () {
    expect(AppThemePresets.byId('CRIMSON'), AppThemePresets.crimson);
    expect(AppThemePresets.byId('  mint  '), AppThemePresets.mint);
    expect(AppThemePresets.byId('nope'), AppThemePresets.fallback);
    expect(AppThemePresets.exists('olive'), isTrue);
    expect(AppThemePresets.exists('nope'), isFalse);
  });
}