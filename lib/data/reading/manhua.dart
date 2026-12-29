/// Link only to a series. Rebuild the public URL from its decimal ID.
({String name, String url})? manhuaPage(Object? link) {
  if (link is! String || link.length > 80) return null;
  const number = r'([1-9][0-9]{0,8})';
  final topic = RegExp(
    r'^https://www\.kuaikanmanhua\.com/web/topic/'
    '$number/?\$',
  ).firstMatch(link);
  if (topic != null) {
    return (
      name: '快看漫画',
      url: 'https://www.kuaikanmanhua.com/web/topic/${topic[1]}/',
    );
  }
  final comic = RegExp(
    r'^https://manga\.bilibili\.com/(?:m/)?detail/mc'
    '$number\$',
  ).firstMatch(link);
  if (comic == null) return null;
  return (
    name: '哔哩哔哩漫画',
    url: 'https://manga.bilibili.com/m/detail/mc${comic[1]}',
  );
}
