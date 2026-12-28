import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/multiview/multiview_error_reason.dart';

void main() {
  group('multiviewErrorReasonKey', () {
    test('无可用线路', () {
      expect(
        multiviewErrorReasonKey('multiview: no play qualities for angel_xiaoxinxin/xxx_567379979543277569'),
        'multiview_reason_no_source',
      );
      expect(multiviewErrorReasonKey('Bad state: no qualities available'), 'multiview_reason_no_source');
    });

    test('起播超时', () {
      expect(multiviewErrorReasonKey('No progress for 15s'), 'multiview_reason_timeout');
      expect(multiviewErrorReasonKey('Stalled; the restart attempt failed'), 'multiview_reason_timeout');
    });

    test('播放器异常', () {
      expect(multiviewErrorReasonKey('Bad state: AVPlayer entered the error state'), 'multiview_reason_player');
      expect(multiviewErrorReasonKey('prepare failed: codec unsupported'), 'multiview_reason_player');
    });

    test('已下播', () {
      expect(multiviewErrorReasonKey('room offline'), 'multiview_reason_offline');
    });

    test('未知与空值兜底', () {
      expect(multiviewErrorReasonKey(null), 'multiview_reason_unknown');
      expect(multiviewErrorReasonKey('   '), 'multiview_reason_unknown');
      expect(multiviewErrorReasonKey('unexpected failure 0x8000'), 'multiview_reason_unknown');
    });

    test('内部标识符不会漏成原因文案', () {
      const raw = 'Bad state: multiview: no play qualities for angel_xiaoxinxin/xxx_1';
      final key = multiviewErrorReasonKey(raw);
      expect(key, isNot(contains('angel')));
      expect(key, startsWith('multiview_reason_'));
    });
  });
}