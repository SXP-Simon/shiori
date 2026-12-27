# Shiori v0.0.6 正式版交接

2026-12-27 UTC。此文档只存放在 `handoff/v0.0.6`，后续操作请以两个仓库的 `main` 和实际 GitHub Release 状态为准。不要从交接分支或测试分支打正式标签。

## 当前提交与范围

- [Shiori main · 9c7e542](https://github.com/SXP-Simon/shiori/commit/9c7e542d5892ad1bc0501c3bb70b650f3ef9d93b) 已从 `40061bf` 直接推送。`c39eeee` 合并 `feat/bangumi-aggregation`，完整保留 `8fe163e` 及此前的提交和主线 README 展示图。未走 PR，未 squash。
- [Shiori UI main · 7724aed](https://github.com/SXP-Simon/shiori-ui/commit/7724aedb0f35397e2bb56e3fcfa5400cf82839f4) 已直接推送。应用依赖及锁文件指向该提交。两个仓库都更新了中英文 README 和更新日志。
- **[v0.0.6 正式版](https://github.com/SXP-Simon/shiori/releases/tag/v0.0.6) 已于 2026-12-27 17:25 UTC 公开，标记为 Latest。** [正式版发布 CI 52141905494](https://github.com/SXP-Simon/shiori/actions/runs/52141905494) 成功，标签 `v0.0.6` 指向 `9c7e542`，版本 `0.0.6+12`。无需重复发版。首轮 Android 下载 Kotlin 依赖时遇到 Maven Central 429，按同一标签重试失败任务后通过。
- [ARM64 正式 APK](https://github.com/SXP-Simon/shiori/releases/download/v0.0.6/Shiori-v0.0.6-arm64-v8a.apk) 为 52,120,143 B，SHA-256 为 `379fec5a1c076a61cb82e264e965c27d3ee10446f29b624b6f6100106df40f0c`。[公开校验表](https://github.com/SXP-Simon/shiori/releases/download/v0.0.6/SHA256SUMS.txt)之外的 14 个附件均已从公开页下载并逐一通过 SHA-256 校验。手动安装 Android 版请选择 APK，勿选更新器用的 .gz。

## 本轮变更

1. **内置播放器**。`86e8d66`、`14974cb` 与 UI 库 `9f717a1`。参考 [Animeko](https://github.com/open-ani/animeko/commit/4b2573c57182185b0a89b5a30a79febbbce7ec4b) 和 [Kazumi](https://github.com/Predidit/Kazumi/commit/ef847f18bcba33d2612cb1d61c19d389906d74d0)。横滑按按下位置和播放器宽度计算，短滑细调，最长 90 秒。显示方向、实际偏移和目标时间，预览单位 0.1 秒。抬手才定位，上滑取消，暂停时避开片尾自动连播。例如宽 800 的播放器横滑 100，24 分钟片原先偏移 144 秒，现为 4.7 秒。解码落点精度依设备和视频而异。
2. **Bangumi 全局连接**。用户直连截图中 `api.bgm.tv` 和 `next.bgm.tv` 均在 8001 ms 超时。`1741841`、`d799e70`、`0eecae3` 与 UI 库 `7724aed` 覆盖两种模式的资料、搜索、推荐、收藏、同步及 `lain.bgm.tv` 图片。首页日历、热门、缓存独立显示。自动模式下可重试的读取约 1.8 秒无进展会尝试 ECH，记住有效线路约 10 分钟。账号写入不重放，显式代理优先，保留证书校验，令牌限官方 API。可在「设置 → 播放与连接 → 连接与诊断」测试或切换。Kazumi [默认设置](https://github.com/Predidit/Kazumi/blob/ef847f18bcba33d2612cb1d61c19d389906d74d0/lib/services/storage/settings_keys.dart#L274-L289)和[请求路由](https://github.com/Predidit/Kazumi/blob/ef847f18bcba33d2612cb1d61c19d389906d74d0/lib/request/clients/bangumi_client.dart#L58-L112)包含公共资料镜像。Shiori 使用官方服务，未借用其镜像或签名。公开 ECH 配置来自 AliDNS，Cloudflare 地址提示可能随服务调整而变化。
3. **订阅误报**。用户开 VPN 后两个目录检测均返回 200，确认播放源却显示“访问受限或地址不安全”。`e885bad` 复现了旧版在 HTTP 发出前拒绝虚拟 DNS 地址并缓存失败 20 秒。现仅对两个内置目录、指定 jsDelivr 路径与同目录规则 JSON 使用标准匿名 HTTPS，禁止跳转，失败后立即可重试。应用内代理可单独勾选「内置订阅目录与规则文件」。自定义源、媒体地址仍检查非公网地址。TLS 错误独立显示，未关闭证书校验。真实手机是否使用 Fake-IP 仍待确认。
4. **跨平台构建**。`ca6def5` 引入网络库检查，`6bd7df0`、`8e3a832` 用项目私有构建副本解决 MSVC 长字符串限制和 Flutter 固定 macOS 13 的问题。`tool/prepare_ech.dart` 保留原始 CA 字节和 Pub 缓存。macOS 最低版本仍为 Intel 10.15、Apple 芯片 11.0。`3f9f17e` 固定 Flutter 原生钩子的 NDK 28.2.13676358 和 CMake 3.22.1。不要绕过签名、ELF 摘要或系统版本检查。
5. **包大小**。预览版 ARM64 为 49,469,849 B，上一稳定版为 47,247,443 B。ECH 引入额外原生库，整体有增量。本地 ARM64 库经 APS2 从 2,476,680 B 降至 2,361,992 B，省 114,688 B。正式版 ARM64 实测 52,120,143 B，比 pre.3 增加 2,650,294 B（5.36%）。其中网络库增加 2,361,992 B，Dart AOT 增加 262,144 B，字体、引擎和播放器均无变化。正式 APK 的每个归档条目解压后均与已测候选包一致，整体摘要以本页顶部的正式版为准。四个 APK 均已独立复核签名、最低版本、16 KiB 对齐，网络库的必需符号均能在 API 24 找到。
6. **文档**。`2031b8f`、`bbd7ab8`、`9c7e542`。双语六条更新摘要，每条均低于旧版 140 字符限额。双语安装表分别有九个文件直链，英文 README 指向英文 iOS 文档，中文指向中文。详见 [Bangumi 中文说明](https://github.com/SXP-Simon/shiori/blob/main/docs/bangumi.zh-CN.md)。

## 验证结果

**[正式版设备复验 52144774152](https://github.com/SXP-Simon/shiori/actions/runs/52144774152) 首轮全部通过。** 这次使用正式标签构建的原始 APK，逐一核对了三个架构的实测 SHA-256，均与公开下载文件相符。以下结论来自云端模拟器。

- 两台 Android 15 和一台 Android 11 模拟器上，四种编码、离线 HLS、Bangumi 续播、截图、菜单文字与画中画检查通过。三个架构的 `bgm/result.json` 与 `subscriptions/result.json` 均为 `verified`。强制 ECH 时，API、推荐、图片分别为 HTTP 200，首页均有 20 条热门和 114 条放送。两个订阅目录均能预览、勾选并在返回后保持未安装。
- x86_64 暂停时横滑，提示 +4.9 秒和 −3.4 秒，实际画面分别移动 +4.915 秒和 −3.366 秒，定位后仍为暂停。该项仅在 x86_64 模拟器执行。
- 临时分支 `ci/bgm-connectivity-006`、`ci/swipe-006`、`ci/verify-stable-006` 已清理。正式标签和主线未改动。

### 发版前检查

- UI 包静态分析、102 个组件测试与 2 个示例测试通过。应用分析、格式检查、12 个 Android JVM 测试和 153 个订阅及 Bangumi 定向测试通过。包含订阅修复的完整 Flutter 测试 1,143 项全部通过，随后仅合并了更新日志中的两条摘要。
- [官方接口 ECH 实测 12 项](https://github.com/SXP-Simon/shiori/actions/runs/52136158702)通过，含搜索、详情、分集、角色、制作人员、评论、推荐、图片。模拟 Fake-IP 后三个真实目录可访问。规则快照中 Kazumi 两个入口各 14/14，Animeko 23/25，另两条要求 Cookie 或明文 HTTP，继续跳过。匿名 CONNECT 对照通过。最新代码另用三个公网目录直接测试导入及序列化，结果同上。FFmpeg 离线 HLS 和 Bangumi 公开读取扩展套件 53 项全部通过。未验证大陆运营商真机、用户的 VPN 或真实账号写入。
- [Linux、macOS、iOS 检查](https://github.com/SXP-Simon/shiori/actions/runs/52137894196)通过。桌面测试含 H.264、两种截图、续播和定位。iPhone 模拟器检查冷暖路由、视频与双语字幕截图。未用签名 iPhone 或旧 Mac 实机验证。
- [签名 APK、Windows 与三架构 Android 对比](https://github.com/SXP-Simon/shiori/actions/runs/52138478571)针对 `bbd7ab8`，和 `9c7e542` 只差更新日志。Windows 33 个文件校验、播放和两种截图通过。Android 四个包通过签名、ABI、对齐和预期原生库摘要检查。[签名候选包附件](https://github.com/SXP-Simon/shiori/actions/runs/52138478571/artifacts/17987547920)需登录 GitHub，仅在附件保留期内有效。首轮 [52136676877](https://github.com/SXP-Simon/shiori/actions/runs/52136676877) 失败于 Windows C2026 和 ARM64 网络库摘要不符，已修正构建配置。新版签名和三种架构的对比测试已全部通过。[main 的 AniList 检查](https://github.com/SXP-Simon/shiori/actions/runs/52139264813)通过。
- [额外 AVD 任务 52139785431](https://github.com/SXP-Simon/shiori/actions/runs/52139785431) 已通过，使用上述签名候选包。复核时从该工作流下载测量附件，检查 `measurements/bgm/result.json` 和 `measurements/subscriptions/result.json` 的 `outcome` 是否为 `verified`。若为 `partial` 或 `unavailable` 不能视作通过。x86_64 还要查看 `measurements/swipe/H264/swipe.json` 和正反向截图。模拟器是机房出口，ARM 是 x86_64 上的二进制转译。
- Android 15 的 ARM64 与 x86_64 实测，三个 Bangumi 接口 ECH 均为 HTTP 200，首页取得 20 条热门和 114 条放送，两个订阅目录都通过诊断、预览、勾选与不安装返回检查。x86_64 上暂停横滑提示 +4.9 / −3.4 秒，彩条画面测得 +4.915 / −3.419 秒，松手后保持暂停。Android 11 的 32 位 ARM 首次已通过离线播放和续播，重新联网启动时 `am start -W` 未返回成功，仍显示启动图。已在相同签名包上重跑该项，第二次的三个 ECH 检测、两个目录勾选和未安装返回均验证通过。

### 签名候选包冷启动

同一台临时模拟器先安装 pre.3 通用包，再按架构覆盖安装 pre.3 和 v0.0.6。每个版本先预热一轮，以下为其后七轮的中位数。ARM 经过转译。时间来自 `am start -W`，内存为启动后 PSS。结果包含虚拟机与宿主负载差异，不能当作手机性能承诺。

| 架构 | pre.3 → v0.0.6 耗时 | pre.3 → v0.0.6 内存 | pre.3 → v0.0.6 安装占用 |
| --- | --- | --- | --- |
| arm64-v8a | 2,590 → 2,636 ms | 233,619 → 234,621 KiB | 49,432 → 51,964 KiB |
| armeabi-v7a | 3,714 → 3,557 ms | 156,043 → 156,214 KiB | 47,724 → 49,596 KiB |
| x86_64 | 1,606 → 1,796 ms | 118,004 → 118,221 KiB | 54,384 → 57,124 KiB |

三种架构均已验证 H.264、HEVC、AV1、VP9 画面推进、离线 HLS、字幕与无字幕截图、画中画和 Bangumi 离线续播。

## 接手命令

使用 Flutter 3.44.8，Linux 桌面发行构建用 3.47.9。若有外部依赖暂时失败，先检查日志，修正原因后只重试失败作业。不要移动已推送标签或覆盖已公开的附件。

```sh
git fetch origin main --tags
git rev-parse 'v0.0.6^{}'
gh run view 52141905494
gh release view v0.0.6
gh api repos/SXP-Simon/shiori/releases/latest --jq .tag_name
flutter pub get --enforce-lockfile
dart --disable-dart-dev tool/prepare_ech.dart
flutter analyze --no-pub
flutter test --no-pub --concurrency=3 -r expanded
python3 tool/release/notes.py v0.0.6
```

Android 包名 `io.shiori.nouveau.shiori`，最低 API 24，ARM64 版本号 122000，签名证书 SHA-256 为 `15466f89659c25263e9d0d4cc8e2a6e6c694ab84fa9aa564b7d702825d9c8903`。通过[安装页](https://github.com/SXP-Simon/shiori/releases/tag/v0.0.6)和 [ARM64 安装包](https://github.com/SXP-Simon/shiori/releases/download/v0.0.6/Shiori-v0.0.6-arm64-v8a.apk)交付。

在 Actions 附件保留期内，如有复测需要，可执行 `gh workflow run release.yml --ref main -f candidate_run=52141905494`，复用标签任务的 APK 检查启动和离线播放。额外的横滑和联网探针见[临时测试提交](https://github.com/SXP-Simon/shiori/tree/5e86b7f91af70baac6a60bdcb18e0d2637f4ad61/tool/android)，未合入 main。不要将安装包或签名密钥提交进仓库。

## 后续优先验证

- 使用大陆运营商移动数据及 Wi-Fi 各测一次，记录系统、运营商和版本。保持自动模式，冷启动后检查放送、热门、搜索、详情、推荐、图片与收藏。对比官方直连与 ECH 的连接诊断结果，区分无响应、证书错误、HTTP 状态和内容解析错误。不要仅凭首页缓存或接口返回 200 判断整条路径可用。
- 在同一台设备分别关闭和开启 VPN，分别走 Animeko 和 Kazumi 的目录预览、选择、确认和刷新。如果诊断正常而导入仍失败，核对失败阶段是目录还是具体规则，记录脱敏域名、错误类别、代理类型及是否使用 Fake-IP。不要收集 token、Cookie、私有订阅地址或代理密码。不要跳过证书校验。
- 真实账号的收藏写入和同步需用授权测试账号验证，特别关注在响应超时的情况下写入只发生一次。未在用户账号上执行写入。
