import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/popular/popular_grid_view.dart'
    show resolvePopularEmptyStateBottomInset;

void main() {
  test('popular empty content reserves space only for the native overlay bar', () {
    expect(resolvePopularEmptyStateBottomInset(nativeOverlayVisible: true, contentInset: 102), 102);
    expect(resolvePopularEmptyStateBottomInset(nativeOverlayVisible: false, contentInset: 102), 0);
  });
}
