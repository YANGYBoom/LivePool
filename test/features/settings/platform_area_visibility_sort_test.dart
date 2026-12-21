import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/features/settings/pages/platform_area_visibility_page.dart';

LiveArea _area(String id) => LiveArea(platform: 'douyu', areaId: id, areaName: id, areaType: 'group');

void main() {
  test('打开的分区排在关闭的分区上面，组内保持原顺序', () {
    final List<LiveArea> areas = <LiveArea>[_area('a'), _area('b'), _area('c'), _area('d')];
    final Set<String> hidden = <String>{_area('b').identityKey!, _area('d').identityKey!};

    final List<LiveArea> sorted = sortAreasVisibleFirst(areas, hidden);

    expect(sorted.map((LiveArea area) => area.areaId).toList(), <String>['a', 'c', 'b', 'd']);
  });

  test('全部打开或全部关闭时顺序不变', () {
    final List<LiveArea> areas = <LiveArea>[_area('a'), _area('b'), _area('c')];

    expect(
      sortAreasVisibleFirst(areas, <String>{}).map((LiveArea area) => area.areaId).toList(),
      <String>['a', 'b', 'c'],
    );
    expect(
      sortAreasVisibleFirst(areas, areas.map((LiveArea area) => area.identityKey!).toSet())
          .map((LiveArea area) => area.areaId)
          .toList(),
      <String>['a', 'b', 'c'],
    );
  });
}
