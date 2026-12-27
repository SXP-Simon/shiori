import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as media;
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/media_tracks.dart';

void main() {
  test('handoff maps track language and edition, never track ID', () {
    const commentary = (language: 'eng', title: 'Commentary');
    const japanese = (language: 'jpn', title: null);
    const alternate = (language: 'en', title: 'Alternate');
    const original = (language: 'en', title: 'English');
    expect(matchingTrack([japanese, commentary, original], original), 2);
    expect(matchingTrack([japanese, alternate], commentary), 1);
    expect(matchingTrack([alternate, original], commentary), -1);
    expect(matchingTrack([japanese], original), -1);
    expect(
      matchingTrack(
        [(language: 'zh-Hant', title: 'Chinese')],
        (language: 'zh-Hans', title: 'Chinese'),
      ),
      -1,
    );
  });

  test(
    'only numeric, unique and selectable demuxer tracks enter the player menu',
    () {
      const mediaTracks = media.Tracks(
        audio: [
          media.AudioTrack('auto', null, null),
          media.AudioTrack('no', null, null),
          media.AudioTrack('1', null, 'jpn'),
          media.AudioTrack('1', 'duplicate', 'jpn'),
          media.AudioTrack('2', 'external', 'eng', uri: true),
          media.AudioTrack('3', 'English', 'eng'),
          media.AudioTrack('https://media.example.org/track.mp3', null, 'fr'),
        ],
        subtitle: [
          media.SubtitleTrack('no', null, null),
          media.SubtitleTrack('1', 'English', 'en', codec: 'webvtt'),
          media.SubtitleTrack('2', 'text', 'zh', codec: 'mov_text'),
          media.SubtitleTrack('3', null, 'fr', codec: 'hdmv_pgs_subtitle'),
          media.SubtitleTrack('4', null, 'ja', image: true),
          media.SubtitleTrack('5', null, 'ja', data: true),
        ],
      );
      expect(mediaAudioTracks(mediaTracks).map((track) => track.id), [
        '1',
        '3',
      ]);
      expect(
        mediaTextTracks(mediaTracks, const [
          SubtitleItem(
            label: 'English',
            lang: 'en',
            url: 'https://example.org/en.vtt',
          ),
        ]).single.id,
        '2',
      );
    },
  );
  test(
    'caption language and display metadata do not leak URI or directional controls',
    () {
      const tracks = [
        SubtitleItem(label: '日本語', lang: 'ja', url: ''),
        SubtitleItem(label: 'Track', lang: 'eng', url: ''),
        SubtitleItem(label: '简体中文', lang: 'zh-Hans', url: ''),
      ];
      expect(primaryCaption(tracks, chinese: false), 1);
      expect(primaryCaption(tracks, chinese: true), 2);
      expect(primaryCaption(const [], chinese: true), -1);
      expect(
        mediaTrackLabel(
          '1',
          'https://media.example.org/private?token=abc',
          'jpn',
        ),
        '日本語',
      );
      expect(mediaTrackLabel('8', '/local/path', null), '#8');
      expect(mediaTrackLabel('2', '\u202Etest \n', 'zho'), 'test');
      expect(mediaLanguage('bad:login'), '');
    },
  );
}
