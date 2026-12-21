import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/favorite_area_order.dart';

LiveArea _area(String platform, String id) =>
    LiveArea(platform: platform, areaId: id, areaName: id);

/// Renders the list as `platform:areaId` pairs so assertions read as the
/// storage order rather than as model objects.
String describeAreas(List<LiveArea> areas) =>
    areas.map((area) => '${area.platform}:${area.areaId}').join(',');

void main() {
  group('applyAreaReorder', () {
    test('reorders one platform without disturbing another', () {
      final current = <LiveArea>[
        _area('douyu', 'a'),
        _area('huya', 'x'),
        _area('douyu', 'b'),
        _area('huya', 'y'),
        _area('douyu', 'c'),
      ];
      final slice = <LiveArea>[
        _area('douyu', 'c'),
        _area('douyu', 'a'),
        _area('douyu', 'b'),
      ];

      final result = applyAreaReorder(current, slice);

      // Douyu's slots carry the new order; Huya's entries keep their slots.
      expect(describeAreas(result), 'douyu:c,huya:x,douyu:a,huya:y,douyu:b');
    });

    test('a reorder that lands in place reports no change', () {
      final current = <LiveArea>[_area('douyu', 'a'), _area('douyu', 'b')];
      final result = applyAreaReorder(current, <LiveArea>[
        _area('douyu', 'a'),
        _area('douyu', 'b'),
      ]);
      expect(describeAreas(result), describeAreas(current));
    });

    test('a stale slice is rejected instead of dropping entries', () {
      final current = <LiveArea>[
        _area('douyu', 'a'),
        _area('douyu', 'b'),
        _area('douyu', 'c'),
      ];
      // The UI reordered an older snapshot missing 'c'.
      final stale = <LiveArea>[_area('douyu', 'b'), _area('douyu', 'a')];

      final result = applyAreaReorder(current, stale);

      expect(describeAreas(result), describeAreas(current));
    });

    test('an empty slice is a no-op', () {
      final current = <LiveArea>[_area('douyu', 'a')];
      expect(applyAreaReorder(current, const <LiveArea>[]), same(current));
    });

    test('entries without a stable identity are ignored', () {
      final current = <LiveArea>[
        _area('douyu', 'a'),
        LiveArea(platform: 'douyu', areaName: 'no id'),
      ];
      final result = applyAreaReorder(current, <LiveArea>[_area('douyu', 'a')]);
      expect(result.length, 2);
      expect(result[1].areaName, 'no id');
    });

    test('a slice naming an entry the store never had is rejected', () {
      final current = <LiveArea>[_area('douyu', 'a')];
      final result = applyAreaReorder(current, <LiveArea>[
        _area('douyu', 'a'),
        _area('douyu', 'ghost'),
      ]);
      expect(describeAreas(result), describeAreas(current));
    });

    test('a single-area platform survives a reorder of itself', () {
      final current = <LiveArea>[_area('douyu', 'a'), _area('huya', 'x')];
      final result = applyAreaReorder(current, <LiveArea>[_area('douyu', 'a')]);
      expect(describeAreas(result), 'douyu:a,huya:x');
    });
  });

  group('areaCountForPlatform', () {
    test('counts only the requested platform', () {
      final areas = <LiveArea>[
        _area('douyu', 'a'),
        _area('huya', 'b'),
        _area('douyu', 'c'),
      ];
      expect(areaCountForPlatform(areas, 'douyu'), 2);
      expect(areaCountForPlatform(areas, 'huya'), 1);
      expect(areaCountForPlatform(areas, 'bilibili'), 0);
    });
  });
}