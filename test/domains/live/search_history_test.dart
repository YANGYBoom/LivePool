import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/search/search_controller.dart' show updateRecentSearchHistory;
import 'package:livepool/domains/live/presentation/search/search_page.dart' show resolveSearchEmptyStatusType;
import 'package:livepool/core/widgets/app_status_view.dart' show AppStatusType;

void main() {
  test('recent searches move the latest keyword to the front and deduplicate case-insensitively', () {
    expect(updateRecentSearchHistory(['Games', 'Music'], ' games '), ['games', 'Music']);
  });

  test('recent searches keep at most twelve non-empty keywords', () {
    final current = List<String>.generate(12, (index) => 'query-$index');
    expect(updateRecentSearchHistory(current, 'new-query'), ['new-query', ...current.take(11)]);
    expect(updateRecentSearchHistory(current, '  '), current);
  });

  test('search status distinguishes request failures from empty and filtered results', () {
    expect(
      resolveSearchEmptyStatusType(loading: false, searched: true, hasError: true, filteredOffline: false),
      AppStatusType.error,
    );
    expect(
      resolveSearchEmptyStatusType(loading: false, searched: true, hasError: false, filteredOffline: false),
      AppStatusType.empty,
    );
    expect(
      resolveSearchEmptyStatusType(loading: false, searched: true, hasError: true, filteredOffline: true),
      AppStatusType.empty,
    );
  });
}
