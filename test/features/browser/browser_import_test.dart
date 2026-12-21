import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/features/browser/browser_credentials.dart';
import 'package:livepool/features/browser/web_bookmark.dart';
import 'package:livepool/features/browser/web_bookmark_import.dart';

void main() {
  group('书签导入', () {
    test('解析 Netscape HTML 并还原实体', () {
      const html = '''
<DT><A HREF="https://example.com/a" ADD_DATE="1">Example &amp; Co</A>
<DT><A HREF="https://example.com/b#top">B &lt;页&gt;</A>
''';

      final result = parseBookmarkImport(html);

      expect(result.entries, hasLength(2));
      expect(result.entries.first.title, 'Example & Co');
      expect(result.entries.first.url, 'https://example.com/a');
      expect(result.entries.last.title, 'B <页>');
    });

    test('HTML 文件夹层级保留为分组路径', () {
      const html = '''
<DL><p>
<DT><H3>工作</H3>
<DL><p>
<DT><A HREF="https://a.example.com">A</A>
<DT><H3>文档</H3>
<DL><p>
<DT><A HREF="https://b.example.com">B</A>
</DL><p>
</DL><p>
<DT><A HREF="https://c.example.com">C</A>
</DL><p>
''';

      final result = parseBookmarkImport(html);

      expect(result.entries.map((entry) => entry.group).toList(), ['工作', '工作/文档', '']);
      expect(result.entries.map((entry) => entry.title).toList(), ['A', 'B', 'C']);
    });

    test('解析 Chrome 书签 JSON 的 roots 结构', () {
      const json = '''
{"roots":{"bookmark_bar":{"children":[
{"type":"url","name":"谷歌","url":"https://www.google.com"},
{"type":"folder","name":"分组","children":[{"type":"url","name":"必应","url":"https://cn.bing.com"}]}
]}}}
''';

      final result = parseBookmarkImport(json);

      expect(result.entries.map((entry) => entry.title).toList(), ['谷歌', '必应']);
      expect(result.entries.map((entry) => entry.group).toList(), ['', '分组']);
    });

    test('解析每行一条的纯文本并跳过无效地址', () {
      const text = '''
示例站点 https://example.com/x
javascript:alert(1)
https://example.com/y
''';

      final result = parseBookmarkImport(text);

      expect(result.entries.map((entry) => entry.url).toList(), ['https://example.com/x', 'https://example.com/y']);
    });

    test('同一地址只保留一条并过滤重复', () {
      const html = '''
<A HREF="https://example.com">A</A>
<A HREF="https://example.com#part">B</A>
''';

      final result = parseBookmarkImport(html);

      expect(result.entries, hasLength(1));
    });

    test('合并时保留已有收藏并追加新书签', () {
      final existing = [WebBookmark(id: 'a', title: '已有', url: 'https://example.com', createdAt: DateTime(2026))];
      final imported = [
        WebBookmark(id: 'b', title: '新', url: 'https://new.com', createdAt: DateTime(2026)),
        WebBookmark(id: 'c', title: '重复', url: 'https://example.com', createdAt: DateTime(2026)),
      ];

      final merged = mergeImportedBookmarks(existing, imported);

      expect(merged.map((entry) => entry.url).toList(), ['https://example.com', 'https://new.com']);
      expect(merged.first.title, '已有');
    });
  });

  group('密码导入', () {
    test('解析带表头的 Chrome CSV', () {
      const csv = '''name,url,username,password,note
谷歌,https://accounts.google.com,me@example.com,"a,b",备注
必应,https://login.live.com,user2,pass2,
''';

      final entries = parseCredentialImport(csv);

      expect(entries, hasLength(2));
      expect(entries.first.name, '谷歌');
      expect(entries.first.username, 'me@example.com');
      expect(entries.first.password, 'a,b');
      expect(entries.first.host, 'accounts.google.com');
    });

    test('三列无表头时按网址、用户名、密码解析', () {
      const csv = '''
https://example.com,user,pass
example.org,user2,pass2
''';

      final entries = parseCredentialImport(csv);

      expect(entries, hasLength(2));
      expect(entries.first.url, 'https://example.com');
      expect(entries.last.url, 'https://example.org');
    });

    test('缺网址或缺密码的行会被跳过', () {
      const csv = '''name,url,username,password,note
无地址,,user,pass,
无密码,https://example.com,user,,
''';

      expect(parseCredentialImport(csv), isEmpty);
    });

    test('重复导入同站点同用户名时覆盖旧记录', () {
      const existing = [BrowserCredential(name: '旧', url: 'https://example.com', username: 'user', password: 'old')];
      const imported = [BrowserCredential(name: '新', url: 'https://example.com', username: 'user', password: 'new')];

      final merged = mergeCredentials(existing, imported);

      expect(merged, hasLength(1));
      expect(merged.first.password, 'new');
    });
  });
}
