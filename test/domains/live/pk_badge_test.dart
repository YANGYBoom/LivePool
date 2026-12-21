import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/widgets/pk_badge.dart';

LiveRoom room({bool? isPk, LiveStatus status = LiveStatus.live, bool? isRecord}) => LiveRoom(
  roomId: '1',
  platform: 'bilibili',
  title: 't',
  isPk: isPk,
  liveStatus: status,
  isRecord: isRecord,
);

void main() {
  group('shouldShowPkBadge', () {
    test('明确在 PK 且正在直播时显示', () {
      expect(shouldShowPkBadge(room(isPk: true)), isTrue);
    });

    // 这是整套改动的核心约束：19 个平台里只有 B 站会下发 PK 状态，
    // 其余平台拿到的是 null。null 绝不能当成 false 之外的东西去显示标签，
    // 否则每一张卡片都会挂上 PK。
    test('isPk 为 null（平台没说）时不显示', () {
      expect(shouldShowPkBadge(room(isPk: null)), isFalse);
    });

    test('isPk 明确为 false 时不显示', () {
      expect(shouldShowPkBadge(room(isPk: false)), isFalse);
    });

    test('PK 已结束但状态还留在对象上、房间已下播 → 不显示', () {
      expect(shouldShowPkBadge(room(isPk: true, status: LiveStatus.offline)), isFalse);
    });

    test('回放房间不显示 PK', () {
      expect(shouldShowPkBadge(room(isPk: true, isRecord: true)), isFalse);
    });

    test('状态 pending（unknown）不显示，避免开播瞬间闪一个标签', () {
      expect(shouldShowPkBadge(room(isPk: true, status: LiveStatus.unknown)), isFalse);
    });
  });

  group('LiveRoom.isPk 生命周期', () {
    test('默认是 null，不是 false', () {
      // 这个断言看着琐碎，但它挡住的是最危险的一种实现：把 isPk 写成
      // `bool isPk = false`，那样「不知道」和「没在 PK」就永远分不开了。
      expect(LiveRoom(roomId: '1', platform: 'bilibili').isPk, isNull);
    });

    test('PK 结束后能被新快照覆盖成 false', () {
      // mergeFrom 用 copyWith，而 copyWith 的语义是「null 就保留旧值」。
      // 如果只写 isPk: incoming.isPk，false 能覆盖 true，但一旦哪天有人
      // 改成 `incoming.isPk ?? isPk` 之外的形式就会退化成标签赖着不走。
      final LiveRoom during = room(isPk: true);
      final LiveRoom after = room(isPk: false);
      expect(during.mergeFrom(after).isPk, isFalse);
    });

    test('新快照没提这件事时保留旧值', () {
      final LiveRoom during = room(isPk: true);
      final LiveRoom sparse = room(isPk: null);
      expect(during.mergeFrom(sparse).isPk, isTrue);
    });

    test('JSON 往返保留 true / false / null 三种状态', () {
      for (final bool? value in <bool?>[true, false, null]) {
        final LiveRoom round = LiveRoom.fromJson(room(isPk: value).toJson());
        expect(round.isPk, value, reason: 'isPk=$value');
      }
    });
  });

  group('翻译键', () {
    test('PK 标签的文案键在 zh/en 里都存在', () {
      for (final String lang in <String>['zh', 'en']) {
        final Map<String, dynamic> dict =
            json.decode(File('assets/translations/$lang.json').readAsStringSync()) as Map<String, dynamic>;
        for (final String key in <String>['room_badge_pk', 'room_badge_pk_semantic']) {
          expect(dict.containsKey(key), isTrue, reason: '$lang 缺少 $key');
        }
      }
    });
  });
}