# Shiori v0.0.6 正式版交接

2026-12-27 UTC。此文档只存放在 `handoff/v0.0.6`，后续操作请以两个仓库的 `main` 和实际 GitHub Release 状态为准。不要从交接分支或测试分支打正式标签。

## 当前提交与范围

- [Shiori main · 9c7e542](https://github.com/SXP-Simon/shiori/commit/9c7e542d5892ad1bc0501c3bb70b650f3ef9d93b) 已从 `40061bf` 直接推送。`c39eeee` 合并 `feat/bangumi-aggregation`，完整保留 `8fe163e` 及此前的提交和主线 README 展示图。未走 PR，未 squash。
- [Shiori UI main · 7724aed](https://github.com/SXP-Simon/shiori-ui/commit/7724aedb0f35397e2bb56e3fcfa5400cf82839f4) 已直接推送。应用依赖及锁文件指向该提交。两个仓库都更新了中英文 README 和更新日志。
- 用户已授权验证后通过 CI 发正式版。应用版本 `0.0.6+12`，目标标签 `v0.0.6`。交接初稿时最新稳定版是 v0.0.5，最新预览版是 v0.0.6-pre.3。**仅推送 main 不会发正式版**。先查[版本列表](https://github.com/SXP-Simon/shiori/releases)和[发布工作流](https://github.com/SXP-Simon/shiori/actions/workflows/release.yml)，避免重复发版。

## 本轮变更

1. **内置播放器**。`86e8d66`、`14974cb` 与 UI 库 `9f717a1`。参考 [Animeko](https://github.com/open-ani/animeko/commit/4b2573c57182185b0a89b5a30a79febbbce7ec4b) 和 [Kazumi](https://github.com/Predidit/Kazumi/commit/ef847f18bcba33d2612cb1d61c19d389906d74d0)。横滑按按下位置和播放器宽度计算，短滑细调，最长 90 秒。显示方向、实际偏移和目标时间，预览单位 0.1 秒。抬手才定位，上滑取消，暂停时避开片尾自动连播。物理解码落点精度需靠设备验证。
2. **Bangumi 全局连接**。用户直连截图中 `api.bgm.tv` 和 `next.bgm.tv` 均在 8001 ms 超时。`1741841`、`d799e70`、`0eecae3` 与 UI 库 `7724aed` 覆盖两种模式的资料、搜索、推荐、收藏、同步及 `lain.bgm.tv` 图片。首页日历、热门、缓存独立显示。自动模式下可重试的读取约 1.8 秒无进展会尝试 ECH，记住有效线路约 10 分钟。账号写入不重放，显式代理优先，保留证书校验，令牌限官方 API。可在「设置 → 播放与连接 → 连接与诊断」测试或切换。Kazumi [默认设置](https://github.com/Predidit/Kazumi/blob/ef847f18bcba33d2612cb1d61c19d389906d74d0/lib/services/storage/settings_keys.dart#L274-L289)和[请求路由](https://github.com/Predidit/Kazumi/blob/ef847f18bcba33d2612cb1d61c19d389906d74d0/lib/request/clients/bangumi_client.dart#L58-L112)包含公共资料镜像。Shiori 使用官方服务，未借用其镜像或签名。公开 ECH 配置来自 AliDNS，Cloudflare 地址提示可能随服务调整而变化。
3. **订阅误报**。用户开 VPN 后两个目录检测均返回 200，确认播放源却显示“访问受限或地址不安全”。`e885bad` 复现了旧版在 HTTP 发出前拒绝虚拟 DNS 地址并缓存失败 20 秒。现仅对两个内置目录、指定 jsDelivr 路径与同目录规则 JSON 使用标准匿名 HTTPS，禁止跳转，失败后立即可重试。应用内代理可单独勾选「内置订阅目录与规则文件」。自定义源、媒体地址仍检查非公网地址。TLS 错误独立显示，未关闭证书校验。真实手机是否使用 Fake-IP 仍待确认。
4. **跨平台构建**。`ca6def5` 引入网络库检查，`6bd7df0`、`8e3a832` 用项目私有构建副本解决 MSVC 长字符串限制和 Flutter 固定 macOS 13 的问题。`tool/prepare_ech.dart` 保留原始 CA 字节和 Pub 缓存。macOS 最低版本仍为 Intel 10.15、Apple 芯片 11.0。`3f9f17e` 固定 Flutter 原生钩子的 NDK 28.2.13676358 和 CMake 3.22.1。不要绕过签名、ELF 摘要或系统版本检查。
5. **包大小**。预览版 ARM64 为 49,469,849 B，上一稳定版为 47,247,443 B。ECH 引入额外原生库，整体有增量。本地 ARM64 库经 APS2 从 2,476,680 B 降至 2,361,992 B，省 114,688 B。签名候选包 ARM64 实测 52,120,143 B，比 pre.3 增加 2,650,294 B（5.36%）。其中网络库增加 2,361,992 B，Dart AOT 增加 262,144 B，字体、引擎和播放器均无变化。APK 的 SHA-256 是 `a572b4c18d9179ff78fa7ba01b25076538dbb51df132cda8fd8f8d0a11ea97da`。四个 APK 均已独立复核签名、最低版本、16 KiB 对齐，网络库的必需符号均能在 API 24 找到。正式发布需按实际公开 APK 字节数复核。
6. **文档**。`2031b8f`、`bbd7ab8`、`9c7e542`。双语六条更新摘要，每条均低于旧版 140 字符限额。双语安装表分别有九个文件直链，英文 README 指向英文 iOS 文档，中文指向中文。详见 [Bangumi 中文说明](https://github.com/SXP-Simon/shiori/blob/main/docs/bangumi.zh-CN.md)。

## 验证与待跟进

- UI 包静态分析、102 个组件测试与 2 个示例测试通过。应用分析、格式检查、12 个 Android JVM 测试和 153 个订阅及 Bangumi 定向测试通过。包含订阅修复的完整 Flutter 测试 1,143 项全部通过，随后仅合并了更新日志中的两条摘要。
- [官方接口 ECH 实测 12 项](https://github.com/SXP-Simon/shiori/actions/runs/52136158702)通过，含搜索、详情、分集、角色、制作人员、评论、推荐、图片。模拟 Fake-IP 后三个真实目录可访问。规则快照中 Kazumi 两个入口各 14/14，Animeko 23/25，另两条要求 Cookie 或明文 HTTP，继续跳过。匿名 CONNECT 对照通过。最新代码另用三个公网目录直接测试导入及序列化，结果同上。FFmpeg 离线 HLS 和 Bangumi 公开读取扩展套件 53 项全部通过。未验证大陆运营商真机、用户的 VPN 或真实账号写入。
- [Linux、macOS、iOS 检查](https://github.com/SXP-Simon/shiori/actions/runs/52137894196)通过。桌面测试含 H.264、两种截图、续播和定位。iPhone 模拟器检查冷暖路由、视频与双语字幕截图。未用签名 iPhone 或旧 Mac 实机验证。
- [签名 APK、Windows 与三架构 Android 对比](https://github.com/SXP-Simon/shiori/actions/runs/52138478571)针对 `bbd7ab8`，和 `9c7e542` 只差更新日志。Windows 33 个文件校验、播放和两种截图通过。Android 四个包通过签名、ABI、对齐和预期原生库摘要检查。[签名候选包附件](https://github.com/SXP-Simon/shiori/actions/runs/52138478571/artifacts/17987547920)需登录 GitHub，仅在附件保留期内有效。首轮 [52136676877](https://github.com/SXP-Simon/shiori/actions/runs/52136676877) 失败于 Windows C2026 和 ARM64 网络库摘要不符，已修正构建配置。请以新任务和实际产物为准。[main 的 AniList 检查](https://github.com/SXP-Simon/shiori/actions/runs/52139264813)通过。
- [额外 AVD 任务 52139785431](https://github.com/SXP-Simon/shiori/actions/runs/52139785431) 已启动，使用上述签名候选包，探针只存于 `ci/swipe-006`。读取同一工作流的测量附件，检查 `measurements/bgm/result.json` 和 `measurements/subscriptions/result.json` 的 `outcome` 是否为 `verified`。若为 `partial` 或 `unavailable` 不能视作通过。x86_64 还要查看 `measurements/swipe/H264/swipe.json` 和正反向截图。模拟器是机房出口，ARM 是 x86_64 上的二进制转译。
- Android 15 的 ARM64 与 x86_64 实测，三个 Bangumi 接口 ECH 均为 HTTP 200，首页取得 20 条热门和 114 条放送，两个订阅目录都通过诊断、预览、勾选与不安装返回检查。x86_64 上暂停横滑提示 +4.9 / −3.4 秒，彩条画面测得 +4.915 / −3.419 秒，松手后保持暂停。Android 11 的 32 位 ARM 首次已通过离线播放和续播，重新联网启动时 `am start -W` 未返回成功，仍显示启动图。已在相同构建上重新运行该项，须查看最新一次尝试。

## 接手命令

安装环境见 README。Flutter 3.44.8，Linux 桌面发行构建用 3.47.9。先查看已有任务，避免重复触发。

```sh
git fetch origin main --tags
git switch main
git merge --ff-only origin/main
git log -1 --oneline
gh run view 52138478571
gh run list -w release.yml -L 8
gh release view v0.0.6
git ls-remote origin refs/tags/v0.0.6
flutter pub get --enforce-lockfile
dart --disable-dart-dev tool/prepare_ech.dart
flutter analyze --no-pub
flutter test --no-pub --concurrency=3 -r expanded
python3 tool/release/notes.py v0.0.6
```

已启动过一次额外 AVD 验证。仅需重试或验证新构建时用下面命令。若修过代码，请将 ID 换成新构建。

```sh
gh workflow run release.yml --ref ci/swipe-006 -f candidate_run=52138478571
```

若需重新构建用于比较的签名包，运行 `gh workflow run release.yml --ref main -f compare_run=52129802920`。对照包为 pre.3。**只有在验证完成、main 指向确认过的发布提交、远端没有同名标签且未发布时**才执行以下操作。已有标签时检查相应 CI，按需重跑失败作业，不移动标签。

```sh
git tag -a v0.0.6 "$(git rev-parse origin/main)" -m "Shiori v0.0.6"
git push origin refs/tags/v0.0.6
gh run list -w release.yml --event push -L 3
```

正式版由 tag 触发。检查最新稳定版、15 个附件、SHA256SUMS.txt、APK 签名和升级版本。Android 包名 `io.shiori.nouveau.shiori`，最低 API 24，ARM64 版本号 122000，签名证书 SHA-256 为 `15466f89659c25263e9d0d4cc8e2a6e6c694ab84fa9aa564b7d702825d9c8903`。正式版成功后向用户提供[安装页](https://github.com/SXP-Simon/shiori/releases/tag/v0.0.6)和 [ARM64 安装包](https://github.com/SXP-Simon/shiori/releases/download/v0.0.6/Shiori-v0.0.6-arm64-v8a.apk)链接。

临时分支 `ci/bgm-connectivity-006`、`ci/swipe-006`、`ci/verify-stable-006` 不合入主线。完成验证后确认没有他人追加提交再清理。勿将安装包、密钥或探针脚本提交到 main。
