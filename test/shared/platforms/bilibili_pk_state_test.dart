import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/shared/platforms/bilibili/bilibili_site.dart';

/// B 站 `room_info` → `isPk` 的判定规则。
///
/// 这一组测试挡的是「标签要么永不上线、要么永不消失」两种灾难：
/// 前者是把 null 当 false 用，后者是漏判 pk_id 或把字符串 '0' 当成真值。
void main() {
  group('pkState（非 0 即有 PK）', () {
    test('正常单播房间：两个字段都是 0 → false，不是 null', () {
      // 实测 12 个在线单播房间全是这个形状。这里必须得到 false 而不是 null，
      // 否则「确定没在 PK」就永远无法把已结束的标签摘下来。
      expect(
        BiliBiliSite.pkStateForTest(<String, dynamic>{'pk_status': 0, 'pk_id': 0}),
        isFalse,
      );
    });

    test('pk_status 非 0 → true', () {
      expect(
        BiliBiliSite.pkStateForTest(<String, dynamic>{'pk_status': 1, 'pk_id': 0}),
        isTrue,
      );
    });

    test('只有 pk_id 非 0 也判为 PK（两个字段任一命中即可）', () {
      // 平台不一定同时写两个字段，漏判 pk_id 会漏掉整整一类正在打的房间。
      expect(
        BiliBiliSite.pkStateForTest(<String, dynamic>{'pk_status': 0, 'pk_id': 12345}),
        isTrue,
      );
    });

    test('响应里压根没有这两个键 → null（平台没说，别猜）', () {
      expect(
        BiliBiliSite.pkStateForTest(<String, dynamic>{'room_id': 1, 'live_status': 1}),
        isNull,
      );
      expect(BiliBiliSite.pkStateForTest(null), isNull);
      expect(BiliBiliSite.pkStateForTest('not a map'), isNull);
    });

    test("字符串 '0' 是 false，不能被当成非空真值", () {
      // 最容易写错的边界：Dart 里 '0' 是非空字符串，若写成
      // `value.toString().isNotEmpty` 就会把每个房间都标成 PK。
      expect(
        BiliBiliSite.pkStateForTest(<String, dynamic>{'pk_status': '0', 'pk_id': '0'}),
        isFalse,
      );
    });

    test('只有 pk_id=0 且 pk_status 缺失 → false 而不是 null', () {
      expect(BiliBiliSite.pkStateForTest(<String, dynamic>{'pk_id': 0}), isFalse);
    });

    test('值无法解析成数字 → null，交给上层沿用旧值', () {
      expect(
        BiliBiliSite.pkStateForTest(<String, dynamic>{'pk_status': '--', 'pk_id': 'n/a'}),
        isNull,
      );
    });
  });
}