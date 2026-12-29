import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/services/updates/update_controller.dart';
import 'package:shiori/services/updates/update_model.dart';
import 'package:shiori/services/updates/update_notes.dart';
import 'package:shiori/services/updates/update_prompt_coordinator.dart';
import 'package:shiori/services/updates/update_repository.dart';
import 'package:shiori/ui/widgets/app_update_card.dart';
import 'package:shiori/ui/widgets/app_update_sheet.dart';

class _FakeHost implements UpdateHost {
  _FakeHost(this.app);

  final InstalledApp app;
  String? openedPath;
  String? openedSha;
  bool shouldCancel = false;

  @override
  Future<InstalledApp> installed() async => app;

  @override
  Future<String> download(
    VerifiedPackage package,
    DownloadCancellation cancellation,
    void Function(int received, int total) onProgress,
  ) async {
    onProgress(50, 100);
    if (shouldCancel) {
      cancellation.cancel();
      cancellation.check();
    }
    onProgress(100, 100);
    return '/tmp/${package.asset.name}';
  }

  @override
  Future<void> open(String path, {String? sha256}) async {
    openedPath = path;
    openedSha = sha256;
  }
}

class _FakeRepository extends UpdateRepository {
  _FakeRepository({this.nextRelease, this.sha256});

  AppRelease? nextRelease;
  UpdateException? error;
  String? sha256;

  @override
  Future<AppRelease> latest({bool includePrerelease = false}) async {
    if (error != null) throw error!;
    return nextRelease!;
  }

  @override
  Future<VerifiedPackage> verifiedPackage(
    AppRelease release,
    UpdateTarget target,
  ) async {
    final asset = release.packageFor(target);
    if (asset == null) {
      throw const UpdateException(UpdateProblem.missingAsset);
    }
    return VerifiedPackage(asset, sha256: sha256);
  }
}

AppRelease _sampleRelease({String version = '0.0.4'}) {
  final tag = 'v$version';
  return AppRelease(
    version: version,
    tagName: tag,
    title: 'Shiori $tag',
    notes:
        '''
## 更新亮点

- **离线缓存**：支持 HLS 剧集本地缓存与离线字幕播放
- **AniList 同步**：支持公开动态发布与追番进度同步
- 修复 Android WebView 切全屏时偶发视频卡帧的问题

## 选择安装包

- Shiori-$tag-arm64-v8a.apk
''',
    publishedAt: DateTime.utc(2026, 12, 26),
    assets: [
      ReleaseAsset(
        'Shiori-$tag-arm64-v8a.apk',
        Uri.parse(
          'https://github.com/SXP-Simon/shiori/releases/download/$tag/Shiori-$tag-arm64-v8a.apk',
        ),
        48 * 1024 * 1024,
      ),
      ReleaseAsset(
        'Shiori-$tag-universal.apk',
        Uri.parse(
          'https://github.com/SXP-Simon/shiori/releases/download/$tag/Shiori-$tag-universal.apk',
        ),
        109 * 1024 * 1024,
      ),
      ReleaseAsset(
        'Shiori-$tag-windows-x64.zip',
        Uri.parse(
          'https://github.com/SXP-Simon/shiori/releases/download/$tag/Shiori-$tag-windows-x64.zip',
        ),
        49 * 1024 * 1024,
      ),
    ],
  );
}

AppRelease _releaseWithFiles(
  String tag,
  List<String> names,
) => parseReleaseJson({
  'tag_name': tag,
  'assets': [
    for (final name in names)
      {
        'name': name,
        'browser_download_url':
            'https://github.com/$shioriReleaseRepository/releases/download/$tag/$name',
        'size': 100,
      },
  ],
}, allowPrerelease: false)!;

void main() {
  test('each platform selects only usable app assets for its own CPU', () {
    const tag = 'v0.0.5';
    final release = _releaseWithFiles(tag, [
      for (final suffix in [
        'macos-universal.zip',
        'linux-x64.deb',
        'macos-x64.zip',
        'macos-arm64.zip',
        'ios-unsigned.ipa',
        'apple-player-sources.zip',
        'windows-x64.zip',
      ])
        'Shiori-$tag-$suffix',
    ]);
    for (final (os, arch, suffix) in [
      ('macos', 'arm64', 'macos-arm64.zip'),
      ('macos', 'x64', 'macos-x64.zip'),
      ('linux', 'x64', 'linux-x64.deb'),
      ('ios', 'arm64', 'ios-unsigned.ipa'),
      ('windows', 'x64', 'windows-x64.zip'),
    ]) {
      final target = UpdateTarget(os, arch);
      final package = release.packageFor(target)!;
      expect(package.name, 'Shiori-$tag-$suffix');
      expect(release.gzipFor(target, package), isNull);
    }
    for (final target in const [
      UpdateTarget('linux', 'arm64'),
      UpdateTarget('ios', 'x64'),
      UpdateTarget('macos', 'unknown'),
      UpdateTarget('android', 'arm64-v8a'),
    ]) {
      expect(release.packageFor(target), isNull, reason: target.platform);
    }
    final fallback = _releaseWithFiles(tag, [
      'Shiori-$tag-macos-universal.zip',
    ]);
    expect(
      fallback.packageFor(const UpdateTarget('macos', 'arm64'))!.name,
      'Shiori-$tag-macos-universal.zip',
    );
  });

  test(
    'release notes parser extracts concise highlights and skips install tables',
    () {
      final release = _sampleRelease();
      final highlights = summarizeReleaseNotes(release.notes);
      expect(highlights.length, 3);
      expect(highlights.first, contains('离线缓存'));
      expect(highlights.any((h) => h.contains('.apk')), isFalse);

      final full = formatFullReleaseNotes(release.notes);
      expect(full, contains('更新亮点'));
      expect(full, isNot(contains('选择安装包')));
      expect(highlights.first, startsWith('离线缓存：'));
      expect(
        summarizeReleaseNotes(
          '- **Offline**: Keep episodes\n- **New** details\n## Downloads\n- app.apk',
        ),
        ['Offline: Keep episodes', 'New details'],
      );
    },
  );

  test(
    'parseSha256Sums and packageFor match Android arm64, universal fallback, and Windows',
    () {
      final sums = parseSha256Sums(
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  Shiori-v0.0.4-arm64-v8a.apk\n'
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb *Shiori-v0.0.4-windows-x64.zip\n',
      );
      expect(
        sums['Shiori-v0.0.4-arm64-v8a.apk'],
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      expect(
        sums['Shiori-v0.0.4-windows-x64.zip'],
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );

      final release = _sampleRelease();
      expect(
        release.packageFor(androidUpdateTarget(const ['arm64-v8a']))?.name,
        'Shiori-v0.0.4-arm64-v8a.apk',
      );
      expect(
        release.packageFor(androidUpdateTarget(const ['armeabi-v7a']))?.name,
        'Shiori-v0.0.4-universal.apk',
      );
      expect(
        release.packageFor(const UpdateTarget('windows', 'x64'))?.name,
        'Shiori-v0.0.4-windows-x64.zip',
      );
    },
  );

  test(
    'Android prefers the first supported ABI regardless of release asset order',
    () {
      const tag = 'v0.0.5';
      final release = _releaseWithFiles(tag, [
        'Shiori-$tag-universal.apk',
        'Shiori-$tag-arm64-v8a.apk',
        'Shiori-$tag-armeabi-v7a.apk',
        'Shiori-$tag-x86_64.apk',
        'Shiori-$tag-windows-x64.zip',
      ]);
      for (final (abis, expected) in const [
        (['x86_64', 'x86', 'arm64-v8a', 'armeabi-v7a'], 'x86_64'),
        (['arm64-v8a', 'armeabi-v7a'], 'arm64-v8a'),
        (['armeabi-v7a', 'arm64-v8a'], 'armeabi-v7a'),
        (['x86', 'armeabi-v7a'], 'armeabi-v7a'),
        (['x86', 'riscv64'], 'universal'),
        (<String>[], 'universal'),
      ]) {
        final target = androidUpdateTarget(abis);
        expect(
          release.packageFor(target)?.name,
          'Shiori-$tag-$expected.apk',
          reason: 'Reported ABIs $abis',
        );
      }
      expect(
        release.packageFor(const UpdateTarget('windows', 'x64'))?.name,
        'Shiori-$tag-windows-x64.zip',
      );
      expect(
        release.packageFor(const UpdateTarget('windows', 'arm64')),
        isNull,
      );
    },
  );

  test(
    'Old releases and missing native APKs use universal before a secondary ABI',
    () {
      final old = _sampleRelease();
      final target = androidUpdateTarget(['x86_64', 'arm64-v8a']);
      expect(old.packageFor(target)?.name, 'Shiori-v0.0.4-universal.apk');

      final release = _releaseWithFiles('0.0.5', [
        'Shiori-v0.0.4-x86_64.apk',
        'Shiori-0.0.5-universal.apk',
        'Shiori-v0.0.5-x86_64.apk',
        'Shiori-0.0.5-armeabi-v7a.apk',
      ]);
      expect(
        release.packageFor(target)?.url.path,
        '/$shioriReleaseRepository/releases/download/0.0.5/Shiori-v0.0.5-x86_64.apk',
      );
      expect(
        release.packageFor(androidUpdateTarget(['armeabi-v7a']))?.name,
        'Shiori-0.0.5-armeabi-v7a.apk',
      );
      expect(
        release
            .packageFor(androidUpdateTarget(['arm64-v8a', 'armeabi-v7a']))
            ?.name,
        'Shiori-0.0.5-universal.apk',
      );
    },
  );

  test('Ambiguous APKs are skipped and other versions never match', () {
    const native = 'Shiori-v0.0.5-x86_64.apk';
    const universal = 'Shiori-v0.0.5-universal.apk';
    final target = androidUpdateTarget(['x86_64']);
    final release = _releaseWithFiles('v0.0.5', [native, native, universal]);
    expect(release.asset(native), isNull);
    expect(release.packageFor(target)?.name, universal);

    final missing = _releaseWithFiles('v0.0.5', [
      'Shiori-v0.0.4-x86_64.apk',
      'Shiori-v0.0.5-arm64-v8a.apk',
      universal,
      universal,
    ]);
    expect(missing.packageFor(target), isNull);
    expect(missing.packageFor(androidUpdateTarget([])), isNull);
  });

  test(
    'UpdateController handles auto-check dedup, ignore, silent error, and verified download',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final host = _FakeHost(
        const InstalledApp('0.0.3', UpdateTarget('android', 'arm64-v8a')),
      );
      final repo = _FakeRepository(
        nextRelease: _sampleRelease(version: '0.0.4'),
        sha256: 'c' * 64,
      );
      final controller = UpdateController(host: host, repository: repo);
      addTearDown(controller.dispose);

      await controller.initialize(runAutoCheck: true);
      expect(controller.phase, UpdatePhase.available);
      expect(controller.notice, isNotNull);

      final firstNotice = controller.notice!;
      expect(controller.claimNotice(firstNotice), isTrue);
      expect(controller.claimNotice(firstNotice), isFalse);

      // Download and verify open() handoff
      await controller.downloadAndOpen();
      expect(controller.phase, UpdatePhase.ready);
      expect(host.openedPath, '/tmp/Shiori-v0.0.4-arm64-v8a.apk');
      expect(host.openedSha, 'c' * 64);

      // Ignoring version prevents automatic prompt on next check
      await controller.ignoreCurrentRelease();
      await controller.check(automatic: true);
      expect(controller.notice, isNull);

      // Automatic check fails silently; manual check exposes error
      repo.error = const UpdateException(UpdateProblem.network);
      await controller.check(automatic: true);
      expect(controller.phase, UpdatePhase.idle);
      await controller.check(automatic: false);
      expect(controller.phase, UpdatePhase.failed);
      expect(controller.problem, UpdateProblem.network);
    },
  );

  test(
    'UpdatePromptCoordinator waits until route is ready before claiming notice',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final host = _FakeHost(
        const InstalledApp('0.0.3', UpdateTarget('android', 'arm64-v8a')),
      );
      final repo = _FakeRepository(
        nextRelease: _sampleRelease(version: '0.0.4'),
      );
      final controller = UpdateController(host: host, repository: repo);
      addTearDown(controller.dispose);

      var isReady = false;
      final presented = <String>[];
      final coordinator = UpdatePromptCoordinator(
        controller: controller,
        ready: () => isReady,
        retryDelay: const Duration(milliseconds: 25),
        present: (notice) async => presented.add(notice.version),
      );
      addTearDown(coordinator.dispose);

      await controller.initialize(runAutoCheck: true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(presented, isEmpty);

      isReady = true;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(presented, const ['0.0.4']);
    },
  );

  testWidgets(
    'desktop users can select the verified path if the installer is unavailable',
    (tester) async {
      const saved =
          '/home/user/.local/share/shiori/updates/download-test/Shiori-v0.0.5-linux-x64.deb';
      final update = UpdateController()
        ..installed = const InstalledApp('0.0.4', UpdateTarget('linux', 'x64'))
        ..phase = UpdatePhase.ready
        ..downloadedPath = saved
        ..problem = UpdateProblem.openFailed
        ..release = _releaseWithFiles('v0.0.5', [
          'Shiori-v0.0.5-linux-x64.deb',
        ]);
      addTearDown(update.dispose);
      Widget page() => MaterialApp(
        theme: buildNouveauTheme(BotanicalPalette.celadon, Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(child: AppUpdateCard(controller: update)),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.textContaining('sudo apt install'), findsOneWidget);
      expect(find.text(saved), findsOneWidget);
      expect(find.textContaining('Android'), findsNothing);
      update.installed = const InstalledApp(
        '0.0.4',
        UpdateTarget('ios', 'arm64'),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text(saved), findsNothing);
      expect(find.textContaining('export the IPA'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in AppLanguage.values) {
    final tr = language.tr;
    testWidgets(
      'AppUpdateCard and showAppUpdateSheet render changelog and actions cleanly (${language.name})',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final host = _FakeHost(
          const InstalledApp('0.0.3', UpdateTarget('android', 'arm64-v8a')),
        );
        final repo = _FakeRepository(
          nextRelease: _sampleRelease(version: '0.0.4'),
        );
        final controller = UpdateController(host: host, repository: repo);
        await tester.runAsync(() => controller.initialize(runAutoCheck: true));
        addTearDown(controller.dispose);

        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            locale: language.locale,
            localizationsDelegates: AppLanguage.localizationsDelegates,
            supportedLocales: AppLanguage.supportedLocales,
            theme: buildNouveauTheme(
              BotanicalPalette.celadon,
              Brightness.light,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: AppUpdateCard(controller: controller),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text(tr('版本与更新', 'App updates')), findsOneWidget);
        expect(
          find.text(tr('发现新版本 v0.0.4', 'v0.0.4 is available')),
          findsOneWidget,
        );
        expect(find.textContaining('离线缓存'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('download-update-button')),
          findsOneWidget,
        );

        // Open update sheet and verify version transition + ignore button
        final ctx = tester.element(find.byType(AppUpdateCard));
        showAppUpdateSheet(ctx, controller);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(
          find.byKey(const ValueKey('shiori-update-sheet')),
          findsOneWidget,
        );
        expect(find.text('v0.0.3 → v0.0.4'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('update-sheet-ignore')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(280, 540);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(
          find.text(tr('查看完整更新日志', 'Show full release notes')),
        );
        await tester.tap(find.text(tr('查看完整更新日志', 'Show full release notes')));
        await tester.pumpAndSettle();
        expect(find.text(tr('查看精简亮点', 'Show highlights')), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(220, 540);
        await tester.pumpAndSettle();
        final heading = find.text(
          tr('更新日志 · v0.0.4', 'Release notes · v0.0.4'),
        );
        final expand = find.text(tr('完整日志', 'Full notes'));
        final collapse = find.text(tr('收起详情', 'Show less'));
        await tester.ensureVisible(expand);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(expand).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(heading).dy),
        );
        expect(tester.getRect(expand).right, lessThanOrEqualTo(220));
        expect(
          tester.renderObject<RenderParagraph>(expand).didExceedMaxLines,
          isFalse,
        );
        await tester.tap(expand);
        await tester.pumpAndSettle();
        expect(collapse, findsOneWidget);
        await tester.ensureVisible(collapse);
        await tester.pumpAndSettle();
        expect(
          tester.renderObject<RenderParagraph>(collapse).didExceedMaxLines,
          isFalse,
        );
        await tester.tap(collapse);
        await tester.pumpAndSettle();
        expect(expand, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
