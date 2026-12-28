/// A file kept on a page in Notion. The comment it belongs to ends in a link to
/// it, so every device and Todoist itself can find it.
class NotionFile {
  const NotionFile({
    required this.name,
    required this.page,
    required this.block,
  });
  final String name;

  /// Both without dashes.
  final String page;
  final String block;

  static const _site = 'https://www.notion.so/';
  static final _link = RegExp(
    '\\s*\\[([^\\[\\]]+)\\]\\(${RegExp.escape(_site)}'
    r'([0-9a-f]{32})#([0-9a-f]{32})\)\s*$',
  );

  factory NotionFile.of({
    required String name,
    required String page,
    required String block,
  }) => NotionFile(
    // These would end the name of the link.
    name: name
        .replaceAll('[', '(')
        .replaceAll(']', ')')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim(),
    page: page.replaceAll('-', ''),
    block: block.replaceAll('-', ''),
  );

  Uri get address => Uri.parse('$_site$page#$block');

  /// [text] of a comment, followed by the file.
  String after(String text) => [
    if (text.trim().isNotEmpty) text.trim(),
    '[$name]($address)',
  ].join('\n\n');

  /// Splits a comment into what was typed and the file.
  static (String, NotionFile?) split(String content) {
    final m = _link.firstMatch(content);
    if (m == null) return (content, null);
    return (
      content.substring(0, m.start),
      NotionFile(name: m[1]!, page: m[2]!, block: m[3]!),
    );
  }
}
