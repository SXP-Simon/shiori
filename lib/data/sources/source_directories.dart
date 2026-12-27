const kazumiDirectory =
    'https://raw.githubusercontent.com/Predidit/KazumiRules/main/index.json';
const kazumiCdnDirectory =
    'https://cdn.jsdelivr.net/gh/Predidit/KazumiRules@main/index.json';
const kazumiFastlyDirectory =
    'https://fastly.jsdelivr.net/gh/Predidit/KazumiRules@main/index.json';
const animekoSubsDirectory = 'https://sub.creamycake.org/v1/css1.json';

final sourceFileName = RegExp(
  r'^[\w\-\u3400-\u9fff][\w\u3400-\u9fff.-]{0,68}$',
);

/// Only the built-in JSON directories and the individual rule files they
/// reference. Never grant this policy to a whole GitHub or jsDelivr origin.
bool isBuiltInSourceFile(Uri uri) {
  if (uri.host != 'sub.creamycake.org' &&
      uri.host != 'raw.githubusercontent.com' &&
      uri.host != 'cdn.jsdelivr.net' &&
      uri.host != 'fastly.jsdelivr.net') {
    return false;
  }
  final url = uri.toString();
  if (url == animekoSubsDirectory) return true;
  for (final index in const [
    kazumiDirectory,
    kazumiCdnDirectory,
    kazumiFastlyDirectory,
  ]) {
    final root = index.substring(0, index.length - 'index.json'.length);
    if (!url.startsWith(root) || !url.endsWith('.json')) continue;
    final file = url.substring(root.length, url.length - '.json'.length);
    try {
      final name = Uri.decodeComponent(file);
      return sourceFileName.hasMatch(name) && Uri.encodeComponent(name) == file;
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }
  return false;
}
