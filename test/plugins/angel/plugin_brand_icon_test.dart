import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/plugins/angel/site/plugin_brand_icon.dart';
import 'package:livepool/plugins/angel/site/plugin_site_catalog.dart';

void main() {
  group('angelPluginBrandIcon', () {
    test('recognises plugin ids with or without the angel_ prefix', () {
      expect(angelPluginBrandIcon('xiaoxinxin'), 'assets/images/angel_xiaoxinxin.png');
      expect(angelPluginBrandIcon('angel_stripchat'), 'assets/images/angel_stripchat.png');
      expect(angelPluginBrandIcon('Angel_LiveAll'), 'assets/images/angel_liveall.png');
    });

    test('插件目录为空时 Angel 平台仍有可识别的品牌名和图标', () {
      AngelPluginCatalog.instance.clear();
      expect(Sites.logoForId('angel_xiaoxinxin'), 'assets/images/angel_xiaoxinxin.png');
      expect(platformDisplayName('angel_xiaoxinxin'), '小心心直播');
    });

    test('returns null for unknown or missing ids', () {
      expect(angelPluginBrandIcon('unknown_plugin'), isNull);
      expect(angelPluginBrandIcon(null), isNull);
      expect(angelPluginBrandIcon(''), isNull);
    });

    test('every brand icon points at a bundled image asset', () {
      for (final String asset in kAngelPluginBrandIcons.values) {
        expect(asset, startsWith('assets/images/'));
        expect(asset, endsWith('.png'));
      }
    });
  });

  group('angelPluginBrandIconForText', () {
    test('matches recommended source labels and urls', () {
      expect(
        angelPluginBrandIconForText('小平台合集 · liveall https://raw.githubusercontent.com/x/liveall-source-308.json'),
        'assets/images/angel_liveall.png',
      );
      expect(
        angelPluginBrandIconForText('小平台合集 · xiaoxinxin https://raw.githubusercontent.com/x/xiaoxinxin-source.json'),
        'assets/images/angel_xiaoxinxin.png',
      );
      expect(angelPluginBrandIconForText('Stripchat（shi113）'), 'assets/images/angel_stripchat.png');
    });

    test('组合平台源用自己的组合图标，不会被单个平台图标抢走', () {
      // 推荐源里「一个源带多个平台」的条目，图标是这几个平台拼出来的一张图：
      // 只认出其中一个平台会让整条源看起来像那个平台的插件。
      expect(
        angelPluginBrandIconForText('B站 · 虎牙 · 斗鱼 · 抖音（lger5933）'),
        'assets/images/angel_source_lger.png',
      );
      expect(
        angelPluginBrandIconForText('斗鱼 · 抖音（MoYuM）'),
        'assets/images/angel_source_douyu_douyin.png',
      );
      expect(
        angelPluginBrandIconForText(
          'Binance · OKX · YouTube · Twitch https://raw.githubusercontent.com/X1-1U/angellive-binance-okx/main/dist/source.json',
        ),
        'assets/images/angel_source_binance_okx.png',
      );
    });

    test('returns null when nothing matches', () {
      expect(angelPluginBrandIconForText('随便某个订阅源 https://example.com/index.json'), isNull);
    });
  });
}
