# Shiori 交接手册

更新于 2026-12-29 UTC。按委托人要求已收尾。本文单独放在交接分支，**请勿把交接分支合入 main**。

## 接手先看

- [应用仓库](https://github.com/SXP-Simon/shiori) 和 [组件库](https://github.com/SXP-Simon/shiori-ui) 分开维护。以应用 [b9ae01f](https://github.com/SXP-Simon/shiori/commit/b9ae01f) 和依赖锁 [628bd87](https://github.com/SXP-Simon/shiori-ui/commit/628bd87) 为本次交接基准。接手时先重新拉取两个仓库的 main。
- 从[新版讨论索引](https://github.com/SXP-Simon/shiori/pull/49#issuecomment-8172754294)按父层审核。[完整审阅表](https://github.com/SXP-Simon/shiori/blob/codex/shiori-handoff-20261229/review.md)列出历史方案、每笔提交的说明和界面对照。主仓和组件库使用各自的 PR 编号。累计审阅表收录 136 个提案、203 笔提交和 756 张去重截图，包含历史及已合入工作。
- 最先审查用户可能遭受实际损失的操作，包括意外创建公开想看、错写卷数、将 `12.5` 写成 `125`。书源分支可分别选择。所有新增 PR 保持 Draft，未代维护者合并、发布或操作真实用户账号。
- 旧版提案中有些已经被维护者按场景采纳。主线在这次工作期间经历了 UI 重构。**不要顺着旧版编号批量合并**，尤其避免同时叠入旧 #14、#17、#18 和本表的新版入口及目录。查看旧讨论时注意对应提交和测试基线。

## 新版审阅顺序

表中每个短哈希链接到该轮提交的说明。截图链接指向讨论区，图片固定在 [assets 分支](https://github.com/SXP-Simon/shiori/tree/assets/reviews) 的提交上，不随应用安装。以 PR 页为准确认最新 SHA 和 CI。

| Draft | 直接父层 | 审阅重点 | 最新提交说明与界面 |
| --- | --- | --- | --- |
| [#108](https://github.com/SXP-Simon/shiori/pull/108) | main | 提交前发现远端卷数缺失时，保留编辑草稿 | [bbc3f15](https://github.com/SXP-Simon/shiori/pull/108#issuecomment-8177772412) · [截图](https://github.com/SXP-Simon/shiori/pull/108#issuecomment-8177775368) |
| [#111](https://github.com/SXP-Simon/shiori/pull/111) | #108 | 保存回执缺卷数时，避免误显示为 0 | [fd4b34c](https://github.com/SXP-Simon/shiori/pull/111#issuecomment-8177779254) · [截图](https://github.com/SXP-Simon/shiori/pull/111#issuecomment-8177782079) |
| [#131](https://github.com/SXP-Simon/shiori/pull/131) | main | 连点移除书签，避免意外增加公开想看 | [2be3115](https://github.com/SXP-Simon/shiori/pull/131#issuecomment-8177805374) · [截图](https://github.com/SXP-Simon/shiori/pull/131#issuecomment-8177808177) |
| [#136](https://github.com/SXP-Simon/shiori/pull/136) | main | 在漫画和小说详情区分同名站点 | [da41f27](https://github.com/SXP-Simon/shiori/pull/136#issuecomment-8178007494) · [截图](https://github.com/SXP-Simon/shiori/pull/136#issuecomment-8178010086) |
| [#140](https://github.com/SXP-Simon/shiori/pull/140) | main | 按类型、年份和编号查看同名关联作品 | [ce07261](https://github.com/SXP-Simon/shiori/pull/140#issuecomment-8178316803) · [截图](https://github.com/SXP-Simon/shiori/pull/140#issuecomment-8178320040) |
| [#132](https://github.com/SXP-Simon/shiori/pull/132) | main | 两端跨站找书、切换别名和原版书店 | [e2c2fc5](https://github.com/SXP-Simon/shiori/pull/132#issuecomment-8177844923) · [截图](https://github.com/SXP-Simon/shiori/pull/132#issuecomment-8177847809) |
| [#133](https://github.com/SXP-Simon/shiori/pull/133) | #132 | 按 Bangumi 已列编号直达小说连载和中文漫画 | [56dd4eb](https://github.com/SXP-Simon/shiori/pull/133#issuecomment-8177880248) · [截图](https://github.com/SXP-Simon/shiori/pull/133#issuecomment-8177883003) |
| [#137](https://github.com/SXP-Simon/shiori/pull/137) | #133 | 核对小学馆和 SB Creative 的具体版次 | [994cb40](https://github.com/SXP-Simon/shiori/pull/137#issuecomment-8178325811) · [截图](https://github.com/SXP-Simon/shiori/pull/137#issuecomment-8178205355) |
| [#134](https://github.com/SXP-Simon/shiori/pull/134) | #132 | 本机检索简中书目，按卷 ID 恢复位置 | [1e9b747](https://github.com/SXP-Simon/shiori/pull/134#issuecomment-8177905962) · [截图](https://github.com/SXP-Simon/shiori/pull/134#issuecomment-8177908528) |
| [#135](https://github.com/SXP-Simon/shiori/pull/135) | #134 | 仅在初次无结果时确认是否改搜系列名 | [3dd5ed6](https://github.com/SXP-Simon/shiori/pull/135#issuecomment-8177920320) · [截图](https://github.com/SXP-Simon/shiori/pull/135#issuecomment-8177922741) |
| [#138](https://github.com/SXP-Simon/shiori/pull/138) | #132 | MangaDex 版本、语言、译组和章节目录 | [f33b323](https://github.com/SXP-Simon/shiori/pull/138#issuecomment-8178270069) · [截图](https://github.com/SXP-Simon/shiori/pull/138#issuecomment-8178273469) |
| [#130](https://github.com/SXP-Simon/shiori/pull/130) | main | 与主线有冲突，投票保护已被改编 | [c04497c](https://github.com/SXP-Simon/shiori/pull/130#issuecomment-8177650393) · [截图](https://github.com/SXP-Simon/shiori/pull/130#issuecomment-8177653120) |
| [#139](https://github.com/SXP-Simon/shiori/pull/139) | main | 与主线有冲突，优先移植等待回执期间的键盘保护 | [7f424d2](https://github.com/SXP-Simon/shiori/pull/139#issuecomment-8178288677) · [截图](https://github.com/SXP-Simon/shiori/pull/139#issuecomment-8178291365) |

**实际检查结果**　上表前 11 项的头提交均在 GitHub 保持开放草稿。以 `b9ae01f` 为起点，按下方清单做了本地合并检查，`git diff --check` 通过。合成树的 30 个变更文件里 19 个位于 lib，应用依赖、依赖锁、assets 和 Android 原生目录均无差异。仍需测量 Dart 编译产物和图标变化。

**两项需要拆分**　主线在收尾期间前进了 5 笔提交。最后两项同样保持草稿，不能直接与交接基线自动合并。

- [#130 的交接评论](https://github.com/SXP-Simon/shiori/pull/130#issuecomment-8178327448)对应主线 [d7e7ed1](https://github.com/SXP-Simon/shiori/commit/d7e7ed1)。保留主线可见账号和投票状态的检查。冲突集中在 `lib/ui/anilist/catalog.dart` 及 `test/anilist_community_test.dart`。优先比较覆盖范围，避免重复移植。
- [#139 的交接评论](https://github.com/SXP-Simon/shiori/pull/139#issuecomment-8178327721)对应主线 [bb1c1a4](https://github.com/SXP-Simon/shiori/commit/bb1c1a4)。保留 `entry_number_input.dart` 里的公共解析器。对照 `anilist_sheets.dart` 和 `anilist_tracking.dart`，只提取第二笔 [7f424d2](https://github.com/SXP-Simon/shiori/commit/7f424d2) 中未被主线覆盖的焦点与禁用行为。重放慢回执、失败后继续编辑和漫画卷数。

## 回归与体积结论

| 验证对象 | 已确认的结果 | 边界 |
| --- | --- | --- |
| 主线 `c11c62d` | 1,522 项 Flutter 测试通过 | 较早基准，不能代表当前 main |
| #108 加 #111 | 129 项通过。异常核对触发的写入由 5 次降到 0 次，缺卷数回执导致的误清零由 6 次降到 0 次 | 模拟 AniList，回执不完整时可能已经写入，不应自动重发 |
| #131 | 24 组连点样本，公开想看由 6 次降到 2 次，剩下的两次均由主动添加触发 | 不覆盖按住不放跨帧换作品，详见组件候选 |
| #134 和 #135 | 首层 38 项仓内测试和 8 次回放，系列建议层 41 项仓内测试和 18 次回放通过 | 两层有重复用例，不相加 |
| #136 和 #137 | 同名链接 35 项通过。日本出版社两笔各 22 项通过，末笔修正测试插值 | 网站可用性随时间变化 |
| #138 | 从入口到目录 56 项通过，公开样本和交互另作核对。100 个作品快照有 83 个日文系列号、47 个已核对英文发行链接。UI 边界和应用分析通过 | 旧样本脚本仍预期 3 家英文发行方，按原始链接逐条复核后已调整为 9 家 |
| #139 | 相对原基准，24 个不合规输入里截取后误提交由 22 次降到 0 次，14 个合规输入全部正确。两层共 102 项定向通过 | 当前主线已调整表单，须在迁移后重新验证 |
| #140 | 8 项仓库回归和 6 项回放通过。取消操作零新增查询，选定作品才请求目标 | 在旧基准验证，当前主线只检查了 Git 合并 |

另有早期找书原型组合通过了 1,534 项测试，其代码与最后的送审树有差异。旧组合 `1e87481` 在窄屏漫画别名用例中使用 Flutter 默认测试字体，点击位置落到了视口之外。#138 已按项目习惯加载实际字体，320 × 480、1.8 倍字的点按与入口复测通过。旧组合在用户要求收尾后被停止，出现的测试流关闭错误来自中断。**最终组合还没有全量绿灯，也没有最终 APK 体积读数。**

### Android 签名包实测

`dbb7da8` 同一份代码、Flutter 3.44.8、常规播放器库和本地测试签名。两组都用 `--split-debug-info`，精简组增加 #105 的 `--obfuscate`。[原始差值](https://github.com/SXP-Simon/shiori/blob/codex/shiori-handoff-20261229/apk-comparison.json)可供核对。8 个包均通过签名和 16 KiB 对齐校验。只有不同架构的 `libapp.so` 内容变化。单位为字节。

| APK | 常规 | 开启混淆 | 减少 |
| --- | ---: | ---: | ---: |
| arm64-v8a | 53,282,565 | 53,085,957 | 196,608 |
| armeabi-v7a | 50,939,111 | 50,742,503 | 196,608 |
| x86_64 | 58,662,512 | 58,465,904 | 196,608 |
| 通用 | 66,774,904 | 66,581,972 | 192,932 |

以上只能说明基准上每个分包可节省 192 KiB。#105 必须验证保存的符号文件与每个架构的 Build ID 对应，防止崩溃堆栈无法还原。#106 只影响升级传输的 gzip 大小，不会进一步缩小安装包。早期 110 个提案的合并数据只供历史对照，不能外推到本轮。

## 复现同一组合

[清单](https://github.com/SXP-Simon/shiori/blob/codex/shiori-handoff-20261229/stack.json)按实际合并检查顺序记录 11 个 PR 的完整提交号。以下命令在单独的临时克隆里按交接快照合并，只用于验证，不推送。若作者已改写分支，脚本会停在 SHA 检查处。日常接手请用最新主线重新检查冲突。工具链为 Flutter 3.44.8 和 Dart 3.12，组件使用锁定的 Git 依赖。

```bash
set -e
work=$(mktemp -d)
git clone --quiet https://github.com/SXP-Simon/shiori.git "$work/shiori"
cd "$work/shiori"
git switch --detach b9ae01fbf4aafe9d941a5c29e18f1190eb243b8a
while read -r number sha; do
  git fetch --quiet origin "refs/pull/$number/head"
  test "$(git rev-parse FETCH_HEAD)" = "$sha"
  git -c user.name=LocalQA -c user.email=qa@example.invalid merge --no-edit --no-ff "$sha"
done <<'DRAFTS'
108 bbc3f15e7ba6e34e423f96ad3552702acef356b0
111 fd4b34c1227a519ac622cae2d7c1a53aee87045f
131 2be3115a88bca91bff1ba99a930db1665da54d30
132 e2c2fc5c2048d04747eaf85697dd78c93fb0ea97
133 56dd4ebdc487834ce01913e47b9ff0c5ef5d2413
134 1e9b747bb9d3f0cbe494ac74083ddd177da5ddcb
135 3dd5ed63b9dcd944fb09a749dc7567842c8f6ea2
136 da41f27c03a69578991cde8c5a7a72da94573877
137 994cb405871220ff3759b6c80fd7e101e860fef8
138 f33b323112e82de309d795137315448f6ef2f4b4
140 ce07261dd05faa7f6abe702f78adf677edcf4566
DRAFTS
test "$(git rev-parse HEAD^{tree})" = af323b2e91507894d28005de1087296206f7af35
git diff --check b9ae01f HEAD
(cd tool/ui && dart pub get --enforce-lockfile && dart analyze --fatal-infos && dart run check_test.dart && dart run check.dart)
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --dart-define=SHIORI_HLS_FFMPEG=true
```

在当前工作区可直接查看本地 `local/stack-handoff` 的树。这是本次 Git 合并检查的快照，没有发布为产品分支。环境迁移时，使用上面的 GitHub PR 引用和清单重新构造。Android 对比参考 [打包说明](https://github.com/SXP-Simon/shiori/blob/b9ae01f/tool/android/README.md)，AniList 接口检查参考[仓内工具](https://github.com/SXP-Simon/shiori/blob/b9ae01f/tool/anilist/README.md)。

## 接下来优先完成的验证

1. 在临时工作树重建选中的组合，先做 Git 冲突检查，再跑应用的 UI 边界、静态分析和全量测试。不要复用早期临时整合树。主线新增的测试需要保留。PR 合并后若采用 squash，需要把子 PR 变基到实际合入的父层，再复测和更新基线。
2. 核对三个最容易遗漏的场景。连续移除书签不应产生公开想看。把已读 6 话改成 7 话时，服务端回执缺少卷数应保留原有 2 卷和编辑草稿。选择同话的第二个译组再返回，应只标记实际打开的章节。
3. 比较**同一主线、同一编译选项**下的 APK。建议先测只有入口与直达的组合，再测加入两个完整目录后的组合。若目标是最少体积，可先审 #132、#133、#137，按需选 #134、#135 与 #138。两端仍可独立搜书，直达不需要引入章节目录。
4. 回归 UI 时先读 [AGENTS.md](https://github.com/SXP-Simon/shiori/blob/bf7ef7d/AGENTS.md) 和 [UI 规范](https://github.com/SXP-Simon/shiori/blob/bf7ef7d/docs/ui.zh-CN.md)。复用 `package:shiori_ui/shiori_ui.dart` 公开组件。若需改组件库，先验证并推送准确提交，再更新应用的 `pubspec.yaml` 与锁文件。不要提交本机路径覆盖。中英文、浅深色、窄屏大字、键盘、读屏、加载和失败都要检查。
5. 保持每次一个问题一笔提交。在所属 Draft 下说明“出现了什么问题、怎样复现、如何处理、对用户有什么收益、证据与限制”。界面变化由 Flutter 真正渲染，在 assets 分支放 PNG，讨论区使用提交固定链接。不放入应用资源目录。

## 外部来源判断

- [Mihon](https://github.com/mihonapp/mihon) 提供选版本、语言、译组的流程参考。[MangaDex](https://api.mangadex.org/docs/) 只查公开元数据，按用户确认打开原站，遵守限流。追踪编号只用于本机排序，不能证明不同版本进度相等。
- [lnovel](https://lnovel.animes.garden/) 由用户主动选源后请求公开书目，搜索词在本机处理。外跳只说明系统接受了链接，不能据此判断已读完。样本 878 条，7 条标记删除，870 条可搜索。系列建议的 11 个正例里有 10 个来自《文学少女》，不能外推命中率。
- 日本书页用来自 Bangumi 的出版社与书号核对。小学馆 11 个公开样本中 10 个 ISBN 吻合，1 个旧版 404。SB Creative 7 个样本吻合。都保留书店搜索。书页可能下架，试读和地区条件由出版社决定。
- 台湾角川主版 5 个带书号样本中 4 个吻合，1 个跳官网首页。日版条目的译本字段被当前解析器合并，无法可靠区分版本。没有接入。腾讯动漫与菠萝包的条款涉及链接授权，本轮未加入这些作品直达规则。可核对[腾讯动漫平台服务协议](https://m.ac.qq.com/event/appHtmlPage/platform-service-protocol.html?ac_hideShare=2)与[菠萝包版权说明](https://www.sfacg.com/Extending/CopyRight.html)。
- [Hikarinagi](https://github.com/Hikarinagi)、[Lunar](https://github.com/umbrae-lab/lunar)、Wenku Flutter 等保留为参考。当前交付没有打包第三方插件运行时、小说正文或漫画图片。公开样本测试没有验证所有来源的实时可读性。

## 未交付的组件候选

在按住「推荐」期间刷新，松手可能执行新出现的「取消投票」。首页轮播换作品时，原手势也可能落到新作品上。这与 #130、#131 针对的旧点击回调不同。组件候选保留焦点、按作品身份区分交互层，仍需完整验证。矩阵中前 80 项通过，随后 3 项因测试宿主缺中文 Cupertino 本地化失败，已停止。尚未接入应用或推送组件 PR。先补测试宿主本地化、复验滚动与焦点、跑完整组件与示例分析，再决定是否采用。请勿直接修改主线依赖锁。

## 交接材料

- [可复制的手册原文](https://raw.githubusercontent.com/SXP-Simon/shiori/codex/shiori-handoff-20261229/README.md)和[完整审阅表](https://github.com/SXP-Simon/shiori/blob/codex/shiori-handoff-20261229/review.md)均在独立交接分支上。756 张截图的远端内容已分批逐字节比对。
- 本地交接包另含可离线查看的 HTML 审阅表、六份自制阅读样书、复现说明、未发布的组件库补丁及其限制说明。样书只用于旧版对应阅读分支。组件补丁基于 `shiori-ui@628bd87`，已做 `git apply --check`，仍需验证后才能发布。

----
更新截止于本次交接。若主线或 PR 继续变化，以远端实时记录为准。
