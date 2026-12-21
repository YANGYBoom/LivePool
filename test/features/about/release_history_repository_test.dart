import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/about/widgets/release_history_repository.dart';

void main() {
  group('parseReleaseNotesMarkdown', () {
    test('parses every second-level version heading into release history', () {
      const markdown = '''
# LivePool 鸿蒙版更新说明

前言忽略。

## v1.2.0（2026-11-30）

### 新增

- 设置页签

## v1.0.0 (2026-11-21)

首个可安装版本。
''';

      final releases = parseReleaseNotesMarkdown(markdown);

      expect(releases.map((e) => e.version).toList(), ['1.2.0', '1.0.0']);
      expect(releases.first.date, '2026-11-30');
      expect(releases.first.changelog, contains('设置页签'));
      expect(releases.first.github, contains('YANGYBoom/LivePool/blob/main/RELEASE_NOTES_OHOS.md'));
      expect(releases.last.version, '1.0.0');
      expect(releases.last.date, '2026-11-21');
      expect(releases.last.changelog, '首个可安装版本。');
    });
  });

  group('parseGitHubReleases', () {
    test('converts GitHub Releases payload and skips drafts', () {
      final payload = [
        {
          'tag_name': 'v1.2.0',
          'name': 'LivePool 1.2.0',
          'draft': false,
          'published_at': '2026-11-30T08:00:00Z',
          'html_url': 'https://github.com/YANGYBoom/LivePool/releases/tag/v1.2.0',
          'body': '更新说明',
          'author': {
            'login': 'YANGYBoom',
            'avatar_url': 'https://avatars.githubusercontent.com/u/1',
            'html_url': 'https://github.com/YANGYBoom',
          },
          'assets': [
            {
              'name': 'LivePool-1.2.0-ohos.hap',
              'size': 1048576,
              'download_count': 3,
              'browser_download_url':
                  'https://github.com/YANGYBoom/LivePool/releases/download/v1.2.0/LivePool-1.2.0-ohos.hap',
            },
          ],
        },
        {'tag_name': 'v9.9.9', 'draft': true, 'published_at': '2026-12-01T00:00:00Z'},
      ];

      final releases = parseGitHubReleases(payload);

      expect(releases, hasLength(1));
      expect(releases.single.version, '1.2.0');
      expect(releases.single.title, 'LivePool 1.2.0');
      expect(releases.single.date, '2026-11-30');
      expect(releases.single.author.name, 'YANGYBoom');
      expect(releases.single.files.single.name, 'LivePool-1.2.0-ohos.hap');
      expect(releases.single.files.single.size, '1.00mb');
      expect(releases.single.files.single.downloads, 3);
    });
  });
}
