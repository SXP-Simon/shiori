import 'package:media_kit/media_kit.dart' as media;
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/episode_sections.dart';

final _id = RegExp(r'^[1-9][0-9]{0,8}$');
final _language = RegExp(r'^[a-z]{2,3}(?:[-_][a-z0-9]{2,8})*$');
final _image = RegExp(r'pgs|dvd_subtitle|dvb_subtitle|xsub|vobsub');
final _invisible = RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]+');

/// The player supplies 'auto', 'no' and sometimes external, URI-backed tracks.
/// Only actual demuxer track IDs are eligible for in-stream selection.
List<media.AudioTrack> mediaAudioTracks(media.Tracks tracks) {
  final ids = <String>{};
  return [
    for (final t in tracks.audio)
      if (!t.uri && _id.hasMatch(t.id) && ids.add(t.id)) t,
  ];
}

/// mpv exposes manually added WebVTT tracks again through track-list. Keep one
/// entry per sidecar in our menu and skip bitmap subtitles: the Shiori layer
/// renders text both on screen and on the captioned screenshot.
List<media.SubtitleTrack> mediaTextTracks(
  media.Tracks tracks,
  Iterable<SubtitleItem> sidecars,
) {
  final ids = <String>{};
  final external = {for (final item in sidecars) (item.label, item.lang)};
  return [
    for (final t in tracks.subtitle)
      if (!t.uri &&
          !t.data &&
          t.image != true &&
          !_image.hasMatch((t.codec ?? '').toLowerCase()) &&
          !external.contains((t.title, t.language)) &&
          _id.hasMatch(t.id) &&
          ids.add(t.id))
        t,
  ];
}

String mediaLanguage(String? code) {
  final raw = (code ?? '').trim().toLowerCase();
  return raw != 'und' && _language.hasMatch(raw) ? raw : '';
}

/// An explicit choice can survive a source change within the episode. Track
/// IDs, URLs and indices belong to one file, not to a language or edition.
typedef TrackHint = ({String? language, String? title});

int matchingTrack(Iterable<TrackHint> choices, TrackHint selected) {
  String title(String? value) => (value ?? '').trim().toLowerCase();
  String language(String? value) => switch (mediaLanguage(value)) {
    'jpn' => 'ja',
    'eng' => 'en',
    'chi' || 'zho' => 'zh',
    final code => code.replaceAll('_', '-'),
  };

  final code = language(selected.language);
  final name = title(selected.title);
  final matches = <int>[];
  for (final (i, choice) in choices.indexed) {
    if (code.isNotEmpty && language(choice.language) != code) continue;
    if (name.isNotEmpty && name == title(choice.title)) return i;
    if (code.isNotEmpty) matches.add(i);
  }
  // E.g. don't guess between commentary and original dialogue.
  return matches.length == 1 ? matches.single : -1;
}

String mediaTrackLabel(String id, String? title, String? language) {
  final text = (title ?? '').replaceAll(_invisible, ' ').trim();
  if (text.isNotEmpty &&
      !text.contains('://') &&
      !text.startsWith('/') &&
      !text.contains(r'\')) {
    return String.fromCharCodes(text.runes.take(80));
  }
  final code = mediaLanguage(language);
  return switch (code.split(RegExp('[-_]')).first) {
    'zh' || 'chi' || 'zho' || 'chs' || 'cht' => '中文',
    'ja' || 'jpn' => '日本語',
    'en' || 'eng' => 'English',
    _ => code.isNotEmpty ? code.toUpperCase() : '#$id',
  };
}

/// Keep English-first behavior for the English catalogue. In the Chinese
/// interface a subscription's Chinese captions take precedence when present.
int primaryCaption(List<SubtitleItem> tracks, {required bool chinese}) {
  int? english;
  for (var i = 0; i < tracks.length; i++) {
    final caption = tracks[i];
    final label = caption.label.toLowerCase();
    final language = mediaLanguage(caption.lang).split(RegExp('[-_]')).first;
    if (chinese &&
        (const {'zh', 'zho', 'chi', 'chs', 'cht'}.contains(language) ||
            RegExp('中文|简体|簡體|繁体|繁體|汉语|漢語|chinese').hasMatch(label))) {
      return i;
    }
    if (language == 'en' ||
        language == 'eng' ||
        label.contains('english') ||
        label == 'en') {
      english ??= i;
    }
  }
  return english ?? (tracks.isEmpty ? -1 : 0);
}

/// media_kit clears its cached text before changing sid. mpv does not emit a
/// new cue if the requested track was already selected by its language rules.
/// Skip that no-op so the current cue survives on screen and in screenshots.
Future<bool> alreadyShowingCaption(
  media.Player player,
  media.SubtitleTrack track,
) async {
  if (track.uri || track.data || !_id.hasMatch(track.id)) return false;
  final selected = player.state.track.subtitle;
  if (!selected.data && !selected.uri && selected.id == track.id) return true;
  final platform = player.platform;
  if (platform is! media.NativePlayer ||
      platform.disposed ||
      !player.state.subtitle.any((cue) => cue.isNotEmpty)) {
    return false;
  }
  try {
    return await platform.getProperty('sid') == track.id;
  } catch (_) {
    return false;
  }
}

Future<List<ChapterStart>> readChapters(
  media.PlatformPlayer? player,
  bool Function() current,
) async {
  if (player is! media.NativePlayer || !current()) return const [];
  try {
    final count = int.tryParse(await player.getProperty('chapters'));
    if (count == null || count < 1 || count > 64) return const [];
    final chapters = <ChapterStart>[];
    for (int i = 0; i < count; i++) {
      if (!current()) return const [];
      final path = 'chapter-list/$i';
      final time = mediaTime(
        double.tryParse(await player.getProperty('$path/time')),
      );
      if (time == null || !current()) return const [];
      final title = await player.getProperty('$path/title');
      chapters.add((time: time, title: title));
    }
    return chapters;
  } catch (_) {
    // Chapters are optional and may disappear on a media change.
    return const [];
  }
}
