## Shiori 追番与阅读 · 续轮审阅索引

在[上一轮的 42 个草稿](https://github.com/SXP-Simon/shiori/pull/7#issuecomment-8159529610)之后，这里累计新增 **94 个提案、121 笔提交（含同步）、582 张去重截图**。主仓和组件库分别编号。表里的父层是直接依赖，点提交可读问题、复现、处理与证据，点对照图可看真实 Flutter 渲染。

**先按主线版本筛选。** 当前对照基线为 [`b9ae01f`](https://github.com/SXP-Simon/shiori/commit/b9ae01f)，组件锁定 [`628bd87`](https://github.com/SXP-Simon/shiori-ui/commit/628bd87)。13 个新版草稿见下表。先前的方案保留当时的父层、截图和测量数据。

- 更新到 v0.0.9-pre.3 时，12 个提案已由 GitHub 记为合入，另有 10 个提案的提交已随其他分支进入主线。无需再合并这批提交。
- 「主线有改编」可点进维护者落地的提交查看范围，部分功能仅采纳了动画路径。例如 [保存前检查](https://github.com/SXP-Simon/shiori/commit/cb30e0c) 和 [检查保存结果](https://github.com/SXP-Simon/shiori/commit/2b85927) 保护了集数，卷数仍需单独核对。
- 旧版组合测出的包体积只适用于表中写明的版本。截图从 assets 分支引用，应用包内没有这些截图。

### 在当前主线上试用

- 先审 [#131](https://github.com/SXP-Simon/shiori/pull/131) 的公开想看，以及 [#108](https://github.com/SXP-Simon/shiori/pull/108) 和 [#111](https://github.com/SXP-Simon/shiori/pull/111) 的已读卷数。[#130](https://github.com/SXP-Simon/shiori/pull/130) 和 [#139](https://github.com/SXP-Simon/shiori/pull/139) 与主线已有实现重叠，请按 [d7e7ed1](https://github.com/SXP-Simon/shiori/commit/d7e7ed1) 及 [bb1c1a4](https://github.com/SXP-Simon/shiori/commit/bb1c1a4) 核对，只移植缺失的行为。
- 从 [#132](https://github.com/SXP-Simon/shiori/pull/132) 的「找书」开始。若希望只用书目已有链接，接 [#133](https://github.com/SXP-Simon/shiori/pull/133)。想在应用内查简中分卷，选 [#134](https://github.com/SXP-Simon/shiori/pull/134)，再看 [#135](https://github.com/SXP-Simon/shiori/pull/135) 的空结果提示。出版社具体卷次见 [#137](https://github.com/SXP-Simon/shiori/pull/137)。按语言与译组找漫画可从入口直接接 [#138](https://github.com/SXP-Simon/shiori/pull/138)。同名站点见 [#136](https://github.com/SXP-Simon/shiori/pull/136)，关联作品列表见 [#140](https://github.com/SXP-Simon/shiori/pull/140)。
- 这一组直接基于新组件库，使用主线已经锁定的字体与图标。对照图用本地数据或公开书目回放，外部启动由测试拦截，未对真实账号执行写操作。

### 先前提案按问题查阅
- 已用两端记录阅读进度的用户，建议先看 [#108](https://github.com/SXP-Simon/shiori/pull/108) 的保存前核对。短番片尾写入差异见 [#109](https://github.com/SXP-Simon/shiori/pull/109)。
- 避免写错进度，先查 [#60](https://github.com/SXP-Simon/shiori/pull/60) 和 [#64](https://github.com/SXP-Simon/shiori/pull/64)，再核对独立的暂停边界 [#79](https://github.com/SXP-Simon/shiori/pull/79)。
- 想先体验书源，从 [#7](https://github.com/SXP-Simon/shiori/pull/7)、[#14](https://github.com/SXP-Simon/shiori/pull/14) 打开入口。漫画看 [#17](https://github.com/SXP-Simon/shiori/pull/17)、[#35](https://github.com/SXP-Simon/shiori/pull/35) 和 [#89](https://github.com/SXP-Simon/shiori/pull/89)，日文及英文缺话见 [#117](https://github.com/SXP-Simon/shiori/pull/117)、[#123](https://github.com/SXP-Simon/shiori/pull/123)。轻小说看 [#18](https://github.com/SXP-Simon/shiori/pull/18)、[#53](https://github.com/SXP-Simon/shiori/pull/53)、[#96](https://github.com/SXP-Simon/shiori/pull/96) 和 [#127](https://github.com/SXP-Simon/shiori/pull/127)，自建书库看 [#39](https://github.com/SXP-Simon/shiori/pull/39) 与 [#45](https://github.com/SXP-Simon/shiori/pull/45)。完整依赖在各表的父层列。
- 涉及账号写入时，点赞重试见 [#122](https://github.com/SXP-Simon/shiori/pull/122)，书籍冲突里的合并预览见 [#119](https://github.com/SXP-Simon/shiori/pull/119)。
- 想先挑改动小的体验修复，首页缓存见 [#98](https://github.com/SXP-Simon/shiori/pull/98)，大收藏列表见 [#84](https://github.com/SXP-Simon/shiori/pull/84)、[#102](https://github.com/SXP-Simon/shiori/pull/102) 与 [#110](https://github.com/SXP-Simon/shiori/pull/110)。阅读提示见 [#114](https://github.com/SXP-Simon/shiori/pull/114)，导入内存见 [#56](https://github.com/SXP-Simon/shiori/pull/56)、[#81](https://github.com/SXP-Simon/shiori/pull/81) 与 [#91](https://github.com/SXP-Simon/shiori/pull/91)。

- 关心体积可先看 [#105](https://github.com/SXP-Simon/shiori/pull/105) 的 APK 实测和 [#106](https://github.com/SXP-Simon/shiori/pull/106) 的升级下载量。后者不改变 APK 内容，两者不能直接相加。

### 合并时留意
- [#100](https://github.com/SXP-Simon/shiori/pull/100) 与 [#101](https://github.com/SXP-Simon/shiori/pull/101) 可以各自独立验证，两者合用只保留一个上半段列表组件。
- [#57](https://github.com/SXP-Simon/shiori/pull/57) 带有 [#51](https://github.com/SXP-Simon/shiori/pull/51) 中相同的三个公共文件，叠加后仍是一份字表。自动关联规则保持原样。
- UI 组件用精确提交锁定。若组件库以 squash 方式合入，请同步调整应用的依赖与锁文件。
- 目录、收藏和播放场景使用公开元数据与本地模拟。样本匹配不保证作品版本、分级或试读范围。截图仅存放在 [assets 分支](https://github.com/SXP-Simon/shiori/tree/assets/reviews)，不会随应用打包。

[本轮讨论入口](https://github.com/SXP-Simon/shiori/pull/49#issuecomment-8172754294)

### v0.0.9 主线上的提案

以新版 Shiori UI 重新验证。相同父层的草稿可以分别选择，优先核对账号写入与菜单入口。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#108](https://github.com/SXP-Simon/shiori/pull/108) 新版草稿 | main | 保存卷数前核对远端记录，防止覆盖其他设备的新进度 | [8270279](https://github.com/SXP-Simon/shiori/pull/108#issuecomment-8175737946) [bbc3f15](https://github.com/SXP-Simon/shiori/pull/108#issuecomment-8177772412) · [对照图](https://github.com/SXP-Simon/shiori/pull/108#issuecomment-8177775368) |
| [#111](https://github.com/SXP-Simon/shiori/pull/111) 新版草稿 | [#108](https://github.com/SXP-Simon/shiori/pull/108) | 回执缺少卷数时保留已确认的进度和编辑草稿 | [4df2705](https://github.com/SXP-Simon/shiori/pull/111#issuecomment-8175869270) [fd4b34c](https://github.com/SXP-Simon/shiori/pull/111#issuecomment-8177779254) · [对照图](https://github.com/SXP-Simon/shiori/pull/111#issuecomment-8177782079) |
| [#130](https://github.com/SXP-Simon/shiori/pull/130) 主线有改编，待拆分 | main | 防止社区推荐的旧投票按钮撤票或替新账号投票 | [73a98b6](https://github.com/SXP-Simon/shiori/pull/130#issuecomment-8176959502) [c04497c](https://github.com/SXP-Simon/shiori/pull/130#issuecomment-8177650393) · [对照图](https://github.com/SXP-Simon/shiori/pull/130#issuecomment-8177653120) |
| [#131](https://github.com/SXP-Simon/shiori/pull/131) 新版草稿 | main | 连点移除书签时避免意外添加公开想看 | [2be3115](https://github.com/SXP-Simon/shiori/pull/131#issuecomment-8177805374) · [对照图](https://github.com/SXP-Simon/shiori/pull/131#issuecomment-8177808177) |
| [#132](https://github.com/SXP-Simon/shiori/pull/132) 新版草稿 | main | 从 Bangumi 和 AniList 书籍详情按原名或别名找书 | [0b8dd0a](https://github.com/SXP-Simon/shiori/pull/132#issuecomment-8177844527) [e2c2fc5](https://github.com/SXP-Simon/shiori/pull/132#issuecomment-8177844923) · [对照图](https://github.com/SXP-Simon/shiori/pull/132#issuecomment-8177847809) |
| [#133](https://github.com/SXP-Simon/shiori/pull/133) 新版草稿 | [#132](https://github.com/SXP-Simon/shiori/pull/132) | 从 Bangumi 书目直达日文连载和中文漫画作品页 | [af6cf5b](https://github.com/SXP-Simon/shiori/pull/133#issuecomment-8177879953) [56dd4eb](https://github.com/SXP-Simon/shiori/pull/133#issuecomment-8177880248) · [对照图](https://github.com/SXP-Simon/shiori/pull/133#issuecomment-8177883003) |
| [#134](https://github.com/SXP-Simon/shiori/pull/134) 新版草稿 | [#132](https://github.com/SXP-Simon/shiori/pull/132) | 在 lnovel 本地查找简中书目，返回上次打开的分卷 | [1e9b747](https://github.com/SXP-Simon/shiori/pull/134#issuecomment-8177905962) · [对照图](https://github.com/SXP-Simon/shiori/pull/134#issuecomment-8177908528) |
| [#135](https://github.com/SXP-Simon/shiori/pull/135) 新版草稿 | [#134](https://github.com/SXP-Simon/shiori/pull/134) | lnovel 无结果时提示可核对的轻小说系列名 | [3dd5ed6](https://github.com/SXP-Simon/shiori/pull/135#issuecomment-8177920320) · [对照图](https://github.com/SXP-Simon/shiori/pull/135#issuecomment-8177922741) |
| [#136](https://github.com/SXP-Simon/shiori/pull/136) 新版草稿 | main | 在漫画和小说详情分清同名站点，复用动画页处理 | [da41f27](https://github.com/SXP-Simon/shiori/pull/136#issuecomment-8178007494) · [对照图](https://github.com/SXP-Simon/shiori/pull/136#issuecomment-8178010086) |
| [#137](https://github.com/SXP-Simon/shiori/pull/137) 新版草稿 | [#133](https://github.com/SXP-Simon/shiori/pull/133) | 用 Bangumi 的 ISBN 核对小学馆与 SB Creative 原版卷次 | [bd75227](https://github.com/SXP-Simon/shiori/pull/137#issuecomment-8178202214) [600e716](https://github.com/SXP-Simon/shiori/pull/137#issuecomment-8178202642) [994cb40](https://github.com/SXP-Simon/shiori/pull/137#issuecomment-8178325811) · [对照图](https://github.com/SXP-Simon/shiori/pull/137#issuecomment-8178205355) |
| [#138](https://github.com/SXP-Simon/shiori/pull/138) 新版草稿 | [#132](https://github.com/SXP-Simon/shiori/pull/132) | 在 MangaDex 按版本、语言和译组挑选章节 | [2c4b036](https://github.com/SXP-Simon/shiori/pull/138#issuecomment-8178269745) [f33b323](https://github.com/SXP-Simon/shiori/pull/138#issuecomment-8178270069) · [对照图](https://github.com/SXP-Simon/shiori/pull/138#issuecomment-8178273469) |
| [#139](https://github.com/SXP-Simon/shiori/pull/139) 主线有改编，待拆分 | main | 保留进度和日期原文，等待回执时暂停表单编辑 | [fa54cdf](https://github.com/SXP-Simon/shiori/pull/139#issuecomment-8178288355) [7f424d2](https://github.com/SXP-Simon/shiori/pull/139#issuecomment-8178288677) · [对照图](https://github.com/SXP-Simon/shiori/pull/139#issuecomment-8178291365) |
| [#140](https://github.com/SXP-Simon/shiori/pull/140) 新版草稿 | main | 在关联系列中按类型、年份和编号分清同名原作与改编 | [ce07261](https://github.com/SXP-Simon/shiori/pull/140#issuecomment-8178316803) · [对照图](https://github.com/SXP-Simon/shiori/pull/140#issuecomment-8178320040) |

### 账号写入

涉及覆盖风险的改动先核对请求次数和未更改的计数。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#113](https://github.com/SXP-Simon/shiori/pull/113) [主线有改编](https://github.com/SXP-Simon/shiori/commit/e0eea7d) | [#44](https://github.com/SXP-Simon/shiori/pull/44) | 防止旧画面的「喜欢」按钮反向切换或写到新账号 | [836417b](https://github.com/SXP-Simon/shiori/pull/113#issuecomment-8176052590) · [对照图](https://github.com/SXP-Simon/shiori/pull/113#issuecomment-8176055074) |
| [#118](https://github.com/SXP-Simon/shiori/pull/118) [主线有改编](https://github.com/SXP-Simon/shiori/commit/d9ada7a) | [#113](https://github.com/SXP-Simon/shiori/pull/113) | 动态和论坛点赞忽略画面更新前的旧点击 | [242b4f7](https://github.com/SXP-Simon/shiori/pull/118#issuecomment-8176231761) · [对照图](https://github.com/SXP-Simon/shiori/pull/118#issuecomment-8176234060) |
| [#122](https://github.com/SXP-Simon/shiori/pull/122) 先前提案 | [#118](https://github.com/SXP-Simon/shiori/pull/118) | 点赞结果不明时再次点击先核对，窄屏也能读完提示 | [1c0af90](https://github.com/SXP-Simon/shiori/pull/122#issuecomment-8176602976) [b11eb3c](https://github.com/SXP-Simon/shiori/pull/122#issuecomment-8176603921) · [对照图](https://github.com/SXP-Simon/shiori/pull/122#issuecomment-8176606083) |
| [#125](https://github.com/SXP-Simon/shiori/pull/125) [主线有改编](https://github.com/SXP-Simon/shiori/commit/dbb7da8) | main | 连点旧的关注按钮不再撤销关注或绕过确认 | [ce2e7d9](https://github.com/SXP-Simon/shiori/pull/125#issuecomment-8176755707) · [对照图](https://github.com/SXP-Simon/shiori/pull/125#issuecomment-8176758105) |
| [#126](https://github.com/SXP-Simon/shiori/pull/126) [主线有改编](https://github.com/SXP-Simon/shiori/commit/bb1c1a4) | [#68](https://github.com/SXP-Simon/shiori/pull/68) | 保存进度前保留小数与分隔符供读者纠正 | [40987bf](https://github.com/SXP-Simon/shiori/pull/126#issuecomment-8176803435) · [对照图](https://github.com/SXP-Simon/shiori/pull/126#issuecomment-8176806212) |
| [#116](https://github.com/SXP-Simon/shiori/pull/116) 先前提案 | [#21](https://github.com/SXP-Simon/shiori/pull/21) | 书籍进度缺话数或卷数时保留待同步修改 | [92d8765](https://github.com/SXP-Simon/shiori/pull/116#issuecomment-8176147059) · [对照图](https://github.com/SXP-Simon/shiori/pull/116#issuecomment-8176192887) |
| [#119](https://github.com/SXP-Simon/shiori/pull/119) 先前提案 | [#116](https://github.com/SXP-Simon/shiori/pull/116) | 选择「保留本机」前显示合并后的阅读进度 | [2c662c5](https://github.com/SXP-Simon/shiori/pull/119#issuecomment-8176254332) · [对照图](https://github.com/SXP-Simon/shiori/pull/119#issuecomment-8176256856) |
| [#128](https://github.com/SXP-Simon/shiori/pull/128) 先前提案 | [#119](https://github.com/SXP-Simon/shiori/pull/119) + [#126](https://github.com/SXP-Simon/shiori/pull/126) | 阅读进度保留换行，避免把两行话数合成一个数 | [d4b7867](https://github.com/SXP-Simon/shiori/pull/128#issuecomment-8176891219) · [对照图](https://github.com/SXP-Simon/shiori/pull/128#issuecomment-8176893438) |

### 追番同步

先检查误标与跨集重试，再看账号和逐条更新。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#60](https://github.com/SXP-Simon/shiori/pull/60) 已合入 | main | 防止暂停拖动或恢复进度时误把动画标为看过 | [b94630b](https://github.com/SXP-Simon/shiori/pull/60#issuecomment-8172460329) [e8fdc00](https://github.com/SXP-Simon/shiori/pull/60#issuecomment-8174965475) · [对照图](https://github.com/SXP-Simon/shiori/pull/60#issuecomment-8172461945) |
| [#64](https://github.com/SXP-Simon/shiori/pull/64) 主线已含提交 | [#60](https://github.com/SXP-Simon/shiori/pull/60) | 隔离不同集数、站点和账号的追番重试 | [84ee862](https://github.com/SXP-Simon/shiori/pull/64#issuecomment-8172648987) [8fa3ebc](https://github.com/SXP-Simon/shiori/pull/64#issuecomment-8173294755) [2bd4f2e](https://github.com/SXP-Simon/shiori/pull/64#issuecomment-8175018615) · [对照图](https://github.com/SXP-Simon/shiori/pull/64#issuecomment-8172650706) |
| [#79](https://github.com/SXP-Simon/shiori/pull/79) 已合入 | main | 暂停快进、按方向键或跳片尾后留在当前集 | [c08a5ed](https://github.com/SXP-Simon/shiori/pull/79#issuecomment-8173770593) [bf02fc8](https://github.com/SXP-Simon/shiori/pull/79#issuecomment-8175079777) · [对照图](https://github.com/SXP-Simon/shiori/pull/79#issuecomment-8173772526) |
| [#109](https://github.com/SXP-Simon/shiori/pull/109) [主线有改编](https://github.com/SXP-Simon/shiori/commit/28691a2) | [#60](https://github.com/SXP-Simon/shiori/pull/60) | 跳过直达结尾的片尾时，按跳转前位置核对追番进度 | [e7699dd](https://github.com/SXP-Simon/shiori/pull/109#issuecomment-8175756164) · [对照图](https://github.com/SXP-Simon/shiori/pull/109#issuecomment-8175758398) |
| [#58](https://github.com/SXP-Simon/shiori/pull/58) 已合入 | main | 角色或制作名单已完整时，点「全部」直接展开 | [cd03702](https://github.com/SXP-Simon/shiori/pull/58#issuecomment-8172322911) [c0991e3](https://github.com/SXP-Simon/shiori/pull/58#issuecomment-8174912439) · [对照图](https://github.com/SXP-Simon/shiori/pull/58#issuecomment-8172324484) |
| [#74](https://github.com/SXP-Simon/shiori/pull/74) 主线已含提交 | [#58](https://github.com/SXP-Simon/shiori/pull/58) | 从详情搜源后保留已核对的角色与声优 | [c2eeee4](https://github.com/SXP-Simon/shiori/pull/74#issuecomment-8173320917) [c8166d7](https://github.com/SXP-Simon/shiori/pull/74#issuecomment-8173621903) [9ae0c44](https://github.com/SXP-Simon/shiori/pull/74#issuecomment-8174914290) · [对照图](https://github.com/SXP-Simon/shiori/pull/74#issuecomment-8173623569) |
| [#68](https://github.com/SXP-Simon/shiori/pull/68) [主线有改编](https://github.com/SXP-Simon/shiori/commit/fd98282) | [#42](https://github.com/SXP-Simon/shiori/pull/42) | 进度 +1 成功后不再重读整份收藏 | [2ffd4b7](https://github.com/SXP-Simon/shiori/pull/68#issuecomment-8172881202) [b518583](https://github.com/SXP-Simon/shiori/pull/68#issuecomment-8174796686) · [对照图](https://github.com/SXP-Simon/shiori/pull/68#issuecomment-8172883006) |

### 手动找集

按卡片上的集号查找，保留裸数字输入和原有标题搜索。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#73](https://github.com/SXP-Simon/shiori/pull/73) 已合入 | main | 按分集页显示的集号识别「第十二话」和 EP12 | [38c24d8](https://github.com/SXP-Simon/shiori/pull/73#issuecomment-8173285810) · [对照图](https://github.com/SXP-Simon/shiori/pull/73#issuecomment-8173287876) |
| [#77](https://github.com/SXP-Simon/shiori/pull/77) 主线已含提交 | [#73](https://github.com/SXP-Simon/shiori/pull/73) | 在分集页连续查找时复用整季播放详情 | [b68aff4](https://github.com/SXP-Simon/shiori/pull/77#issuecomment-8173602724) · [对照图](https://github.com/SXP-Simon/shiori/pull/77#issuecomment-8173604194) |

### 收藏查找

按收藏里已有的动画 ID 查译名，保留不同版本与进度。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#49](https://github.com/SXP-Simon/shiori/pull/49) 先前提案 | [#43](https://github.com/SXP-Simon/shiori/pull/43) | 只记卷数时按卷显示书架进度 | [39087ed](https://github.com/SXP-Simon/shiori/pull/49#issuecomment-8171827191) · [对照图](https://github.com/SXP-Simon/shiori/pull/49#issuecomment-8171836889) |
| [#86](https://github.com/SXP-Simon/shiori/pull/86) [主线有改编](https://github.com/SXP-Simon/shiori/commit/471e21c) | [#49](https://github.com/SXP-Simon/shiori/pull/49) | 只标「看过」时展示正片总数并收起空进度条 | [d5fddd0](https://github.com/SXP-Simon/shiori/pull/86#issuecomment-8174101412) · [对照图](https://github.com/SXP-Simon/shiori/pull/86#issuecomment-8174103240) |
| [#69](https://github.com/SXP-Simon/shiori/pull/69) 先前提案 | [#42](https://github.com/SXP-Simon/shiori/pull/42) | 总话数未知时按已知卷数显示阅读进度 | [e34956a](https://github.com/SXP-Simon/shiori/pull/69#issuecomment-8172915730) [9816e72](https://github.com/SXP-Simon/shiori/pull/69#issuecomment-8174798081) · [对照图](https://github.com/SXP-Simon/shiori/pull/69#issuecomment-8172917292) |
| [#57](https://github.com/SXP-Simon/shiori/pull/57) 先前提案 | [#16](https://github.com/SXP-Simon/shiori/pull/16) | 用地区译名的繁简写法筛选已收藏动画 | [3263559](https://github.com/SXP-Simon/shiori/pull/57#issuecomment-8172295240) [3a0823c](https://github.com/SXP-Simon/shiori/pull/57#issuecomment-8172295511) · [对照图](https://github.com/SXP-Simon/shiori/pull/57#issuecomment-8172297078) |
| [#62](https://github.com/SXP-Simon/shiori/pull/62) 先前提案 | [#57](https://github.com/SXP-Simon/shiori/pull/57) | 在已载入的动画收藏中补查本机地区译名 | [d1db8c7](https://github.com/SXP-Simon/shiori/pull/62#issuecomment-8172499497) · [对照图](https://github.com/SXP-Simon/shiori/pull/62#issuecomment-8172501411) |
| [#65](https://github.com/SXP-Simon/shiori/pull/65) 先前提案 | [#62](https://github.com/SXP-Simon/shiori/pull/62) | 收藏筛选同名时显示原题里的分部或篇章 | [8ef77cb](https://github.com/SXP-Simon/shiori/pull/65#issuecomment-8172676469) · [对照图](https://github.com/SXP-Simon/shiori/pull/65#issuecomment-8172678632) |
| [#67](https://github.com/SXP-Simon/shiori/pull/67) 先前提案 | [#62](https://github.com/SXP-Simon/shiori/pull/62) | 直接搜 Frieren 也能找到两季收藏 | [f2951cc](https://github.com/SXP-Simon/shiori/pull/67#issuecomment-8172805209) · [对照图](https://github.com/SXP-Simon/shiori/pull/67#issuecomment-8172806868) |
| [#72](https://github.com/SXP-Simon/shiori/pull/72) 先前提案 | [#67](https://github.com/SXP-Simon/shiori/pull/67) | 为我推荐的选片器也能用地区译名和英文名查找 | [bdd109c](https://github.com/SXP-Simon/shiori/pull/72#issuecomment-8173077410) · [对照图](https://github.com/SXP-Simon/shiori/pull/72#issuecomment-8173078946) |
| [#78](https://github.com/SXP-Simon/shiori/pull/78) 已合入 | main | 搜索推荐候选时复用本页已有的收藏排序 | [10454db](https://github.com/SXP-Simon/shiori/pull/78#issuecomment-8173717159) · [对照图](https://github.com/SXP-Simon/shiori/pull/78#issuecomment-8173719094) |
| [#84](https://github.com/SXP-Simon/shiori/pull/84) 已合入 | main | 搜索收藏时复用未变的列表顺序 | [4d64333](https://github.com/SXP-Simon/shiori/pull/84#issuecomment-8174055985) · [对照图](https://github.com/SXP-Simon/shiori/pull/84#issuecomment-8174057673) |
| [#88](https://github.com/SXP-Simon/shiori/pull/88) 先前提案 | [#62](https://github.com/SXP-Simon/shiori/pull/62) | 离线番库按完整地区译名补回漏掉的正篇 | [ea72a46](https://github.com/SXP-Simon/shiori/pull/88#issuecomment-8174364955) · [对照图](https://github.com/SXP-Simon/shiori/pull/88#issuecomment-8174367011) |
| [#90](https://github.com/SXP-Simon/shiori/pull/90) 先前提案 | [#88](https://github.com/SXP-Simon/shiori/pull/88) | 大字号下给离线番库首条结果留出可点击的空间 | [52de2de](https://github.com/SXP-Simon/shiori/pull/90#issuecomment-8174596074) · [对照图](https://github.com/SXP-Simon/shiori/pull/90#issuecomment-8174598125) |
| [#92](https://github.com/SXP-Simon/shiori/pull/92) 已合入 | main | 英文名首次使用时再按目录行缓存 | [5c62f76](https://github.com/SXP-Simon/shiori/pull/92#issuecomment-8174819589) · [对照图](https://github.com/SXP-Simon/shiori/pull/92#issuecomment-8174821537) |
| [#97](https://github.com/SXP-Simon/shiori/pull/97) 主线已含提交 | [#84](https://github.com/SXP-Simon/shiori/pull/84) | 新增想看或加载下一页时保持同秒收藏的相对顺序 | [ea6f52c](https://github.com/SXP-Simon/shiori/pull/97#issuecomment-8175029531) · [对照图](https://github.com/SXP-Simon/shiori/pull/97#issuecomment-8175031632) |
| [#99](https://github.com/SXP-Simon/shiori/pull/99) 主线已含提交 | [#97](https://github.com/SXP-Simon/shiori/pull/97) | 按我的评分排序时保持同分收藏的先后 | [3ac18cc](https://github.com/SXP-Simon/shiori/pull/99#issuecomment-8175124376) · [对照图](https://github.com/SXP-Simon/shiori/pull/99#issuecomment-8175126196) |
| [#102](https://github.com/SXP-Simon/shiori/pull/102) 主线已含提交 | [#99](https://github.com/SXP-Simon/shiori/pull/99) | 查看待同步修改时只排序需要显示的记录 | [af71681](https://github.com/SXP-Simon/shiori/pull/102#issuecomment-8175306986) · [对照图](https://github.com/SXP-Simon/shiori/pull/102#issuecomment-8175309511) |
| [#110](https://github.com/SXP-Simon/shiori/pull/110) 主线已含提交 | [#102](https://github.com/SXP-Simon/shiori/pull/102) | 离开统计页后暂缓计算，返回时只遍历一次收藏 | [2e8ad46](https://github.com/SXP-Simon/shiori/pull/110#issuecomment-8175790524) [d796e6d](https://github.com/SXP-Simon/shiori/pull/110#issuecomment-8175790835) · [对照图](https://github.com/SXP-Simon/shiori/pull/110#issuecomment-8175792916) |

### 首页推荐

先看缺失片名和音轨的更新，再验证推荐是否只受本模式的记录影响。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#82](https://github.com/SXP-Simon/shiori/pull/82) 已合入 | main | 英源推荐图缺少标题时，保留同一作品已有的名字 | [d165b62](https://github.com/SXP-Simon/shiori/pull/82#issuecomment-8173891530) · [对照图](https://github.com/SXP-Simon/shiori/pull/82#issuecomment-8173893421) |
| [#85](https://github.com/SXP-Simon/shiori/pull/85) 主线已含提交 | [#82](https://github.com/SXP-Simon/shiori/pull/82) | 最新更新筛选保留精选卡片缺少的字幕和配音 | [8b9280d](https://github.com/SXP-Simon/shiori/pull/85#issuecomment-8174084223) · [对照图](https://github.com/SXP-Simon/shiori/pull/85#issuecomment-8174086254) |
| [#87](https://github.com/SXP-Simon/shiori/pull/87) 已合入 | main | 收藏书籍或增加私密记录后，首页仍能按动画偏好推荐 | [07c6ab8](https://github.com/SXP-Simon/shiori/pull/87#issuecomment-8174227972) · [对照图](https://github.com/SXP-Simon/shiori/pull/87#issuecomment-8174229726) |
| [#94](https://github.com/SXP-Simon/shiori/pull/94) 主线已含提交 | [#85](https://github.com/SXP-Simon/shiori/pull/85) | 按原榜单顺序找回缺名的第一名，去掉重复卡片 | [6ef7fe7](https://github.com/SXP-Simon/shiori/pull/94#issuecomment-8174854198) · [对照图](https://github.com/SXP-Simon/shiori/pull/94#issuecomment-8174856466) |
| [#93](https://github.com/SXP-Simon/shiori/pull/93) 已合入 | main | 英文首页只有三个分类时让最后一项可直接点开 | [ea75c3b](https://github.com/SXP-Simon/shiori/pull/93#issuecomment-8174841636) [e419f14](https://github.com/SXP-Simon/shiori/pull/93#issuecomment-8175490709) · [对照图](https://github.com/SXP-Simon/shiori/pull/93#issuecomment-8174843689) |
| [#98](https://github.com/SXP-Simon/shiori/pull/98) 主线已含提交 | [#94](https://github.com/SXP-Simon/shiori/pull/94) | 英源刷新只剩空标题时保留上次可用的首页 | [5882822](https://github.com/SXP-Simon/shiori/pull/98#issuecomment-8175098015) · [对照图](https://github.com/SXP-Simon/shiori/pull/98#issuecomment-8175099840) |
| [#103](https://github.com/SXP-Simon/shiori/pull/103) 已合入 | main | 窄屏下读全缓存提示，点击或读屏重试只刷新一次 | [2492e2a](https://github.com/SXP-Simon/shiori/pull/103#issuecomment-8175436356) · [对照图](https://github.com/SXP-Simon/shiori/pull/103#issuecomment-8175438815) |

### 书籍分享

核对漫画和小说的用词、公开卷数及已知话数。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#80](https://github.com/SXP-Simon/shiori/pull/80) 先前提案 | main | 分享小说时标对类型，让预览和复制文本带上总卷数 | [7735724](https://github.com/SXP-Simon/shiori/pull/80#issuecomment-8173843645) [69b0b93](https://github.com/SXP-Simon/shiori/pull/80#issuecomment-8174576041) · [对照图](https://github.com/SXP-Simon/shiori/pull/80#issuecomment-8174578303) |
| [#83](https://github.com/SXP-Simon/shiori/pull/83) 先前提案 | [#80](https://github.com/SXP-Simon/shiori/pull/80) | 详情与分享统一显示已知卷数，隐藏无效总数 | [f22f69c](https://github.com/SXP-Simon/shiori/pull/83#issuecomment-8174032215) [415cdf6](https://github.com/SXP-Simon/shiori/pull/83#issuecomment-8174580191) · [对照图](https://github.com/SXP-Simon/shiori/pull/83#issuecomment-8174581863) |

### 原作与选源

从作品详情选择名字，再决定要查看的来源与版本。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#51](https://github.com/SXP-Simon/shiori/pull/51) 先前提案 | [#37](https://github.com/SXP-Simon/shiori/pull/37) | 复用全角转换，把 437 对繁简字收进同一份表 | [dcc46f9](https://github.com/SXP-Simon/shiori/pull/51#issuecomment-8171959481) · 无界面改动 |
| [#53](https://github.com/SXP-Simon/shiori/pull/53) 先前提案 | [#51](https://github.com/SXP-Simon/shiori/pull/51) | 用繁简书名和作者找书，原名无结果时提示可选的地区译名 | [36d542e](https://github.com/SXP-Simon/shiori/pull/53#issuecomment-8172055530) [6638f6e](https://github.com/SXP-Simon/shiori/pull/53#issuecomment-8172055774) · [对照图](https://github.com/SXP-Simon/shiori/pull/53#issuecomment-8172057421) |
| [#71](https://github.com/SXP-Simon/shiori/pull/71) 先前提案 | [#18](https://github.com/SXP-Simon/shiori/pull/18) | 目录未变化时跳过重复下载和解析 | [ddcc4f1](https://github.com/SXP-Simon/shiori/pull/71#issuecomment-8173057979) · 无界面改动 |
| [#54](https://github.com/SXP-Simon/shiori/pull/54) 先前提案 | [#35](https://github.com/SXP-Simon/shiori/pull/35) | 限流时显示可重试时间，保留已加载的版本和章节 | [b062c97](https://github.com/SXP-Simon/shiori/pull/54#issuecomment-8172111738) [d853238](https://github.com/SXP-Simon/shiori/pull/54#issuecomment-8172111998) · [对照图](https://github.com/SXP-Simon/shiori/pull/54#issuecomment-8172113433) |
| [#61](https://github.com/SXP-Simon/shiori/pull/61) 先前提案 | [#54](https://github.com/SXP-Simon/shiori/pull/54) | 章节查空时直达同系列的 BOOK☆WALKER 日本店分卷 | [c363cc2](https://github.com/SXP-Simon/shiori/pull/61#issuecomment-8172481213) [6245878](https://github.com/SXP-Simon/shiori/pull/61#issuecomment-8172481496) · [对照图](https://github.com/SXP-Simon/shiori/pull/61#issuecomment-8172483243) |
| [#75](https://github.com/SXP-Simon/shiori/pull/75) 先前提案 | [#61](https://github.com/SXP-Simon/shiori/pull/61) | 英文目录或指定话数查空时，提供对应的英文出版方入口 | [7c5388c](https://github.com/SXP-Simon/shiori/pull/75#issuecomment-8173452773) · [对照图](https://github.com/SXP-Simon/shiori/pull/75#issuecomment-8173454627) |
| [#89](https://github.com/SXP-Simon/shiori/pull/89) 先前提案 | [#75](https://github.com/SXP-Simon/shiori/pull/75) | 英文查空时直达同一版漫画的出版社分卷页 | [1089c2b](https://github.com/SXP-Simon/shiori/pull/89#issuecomment-8174415396) · [对照图](https://github.com/SXP-Simon/shiori/pull/89#issuecomment-8174418371) |
| [#104](https://github.com/SXP-Simon/shiori/pull/104) 先前提案 | [#89](https://github.com/SXP-Simon/shiori/pull/89) + [#51](https://github.com/SXP-Simon/shiori/pull/51) | 按目录写法查话数，兼容中英文单位和全角数字 | [d8bf161](https://github.com/SXP-Simon/shiori/pull/104#issuecomment-8175584648) · [对照图](https://github.com/SXP-Simon/shiori/pull/104#issuecomment-8175586942) |
| [#112](https://github.com/SXP-Simon/shiori/pull/112) 先前提案 | [#104](https://github.com/SXP-Simon/shiori/pull/104) | 从浏览器回来时标出上次打开的译组 | [1921395](https://github.com/SXP-Simon/shiori/pull/112#issuecomment-8176011029) · [对照图](https://github.com/SXP-Simon/shiori/pull/112#issuecomment-8176013939) |
| [#117](https://github.com/SXP-Simon/shiori/pull/117) 先前提案 | [#112](https://github.com/SXP-Simon/shiori/pull/112) | 日文查空时提供 ComicWalker 和日版 Manga UP! 作品页 | [c2d5062](https://github.com/SXP-Simon/shiori/pull/117#issuecomment-8176210867) · [对照图](https://github.com/SXP-Simon/shiori/pull/117#issuecomment-8176212992) |
| [#123](https://github.com/SXP-Simon/shiori/pull/123) 先前提案 | [#117](https://github.com/SXP-Simon/shiori/pull/117) | 英文缺话时按韩漫书目打开 Tapas 和 WEBTOON 作品页 | [723f05a](https://github.com/SXP-Simon/shiori/pull/123#issuecomment-8176627885) · [对照图](https://github.com/SXP-Simon/shiori/pull/123#issuecomment-8176630390) |
| [#124](https://github.com/SXP-Simon/shiori/pull/124) [主线有改编](https://github.com/SXP-Simon/shiori/commit/2651ba1) | [#55](https://github.com/SXP-Simon/shiori/pull/55) | 在同名相关链接下显示目的站点，保留独立入口 | [9cbbfd4](https://github.com/SXP-Simon/shiori/pull/124#issuecomment-8176686159) · [对照图](https://github.com/SXP-Simon/shiori/pull/124#issuecomment-8176688657) |
| [#127](https://github.com/SXP-Simon/shiori/pull/127) 先前提案 | [#55](https://github.com/SXP-Simon/shiori/pull/55) | 从找书直达书目列出的日文网络小说原站 | [14619b6](https://github.com/SXP-Simon/shiori/pull/127#issuecomment-8176850598) · [对照图](https://github.com/SXP-Simon/shiori/pull/127#issuecomment-8176853166) |
| [#95](https://github.com/SXP-Simon/shiori/pull/95) 先前提案 | [#45](https://github.com/SXP-Simon/shiori/pull/45) | 在选册和下载确认时显示书库提供的编号 | [8a57147](https://github.com/SXP-Simon/shiori/pull/95#issuecomment-8174898020) · [对照图](https://github.com/SXP-Simon/shiori/pull/95#issuecomment-8174900071) |
| [#96](https://github.com/SXP-Simon/shiori/pull/96) 先前提案 | [#53](https://github.com/SXP-Simon/shiori/pull/53) | 书目和分卷限流时显示可重试时间，保留本地搜索 | [f8fd208](https://github.com/SXP-Simon/shiori/pull/96#issuecomment-8174976833) · [对照图](https://github.com/SXP-Simon/shiori/pull/96#issuecomment-8174978678) |

### 阅读与续读

短目录定位和长目录检索依次评审。解析与漫画定位可独立看。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#56](https://github.com/SXP-Simon/shiori/pull/56) 先前提案 | [#46](https://github.com/SXP-Simon/shiori/pull/46) | 直接读取校验后的 XML 事件，降低长章节导入峰值 | [69f4f08](https://github.com/SXP-Simon/shiori/pull/56#issuecomment-8172273337) · 无界面改动 |
| [#59](https://github.com/SXP-Simon/shiori/pull/59) 先前提案 | [#41](https://github.com/SXP-Simon/shiori/pull/41) | 横屏或大字号打开短目录时，直接看到当前篇目 | [6e89440](https://github.com/SXP-Simon/shiori/pull/59#issuecomment-8172364988) · [对照图](https://github.com/SXP-Simon/shiori/pull/59#issuecomment-8172366646) |
| [#63](https://github.com/SXP-Simon/shiori/pull/63) 先前提案 | [#59](https://github.com/SXP-Simon/shiori/pull/59) | 在长目录按篇名找章节，清空后回到正在读的位置 | [acd43f5](https://github.com/SXP-Simon/shiori/pull/63#issuecomment-8172544178) · [对照图](https://github.com/SXP-Simon/shiori/pull/63#issuecomment-8172545941) |
| [#66](https://github.com/SXP-Simon/shiori/pull/66) 先前提案 | [#41](https://github.com/SXP-Simon/shiori/pull/41) | 重开长段时回到上次读到的那一行 | [9d1b63a](https://github.com/SXP-Simon/shiori/pull/66#issuecomment-8172778360) · [对照图](https://github.com/SXP-Simon/shiori/pull/66#issuecomment-8172780447) |
| [#50](https://github.com/SXP-Simon/shiori/pull/50) 先前提案 | [#30](https://github.com/SXP-Simon/shiori/pull/30) | 适合宽度阅读长条漫画时，重开回到上次那一格 | [520fe33](https://github.com/SXP-Simon/shiori/pull/50#issuecomment-8171834594) · [对照图](https://github.com/SXP-Simon/shiori/pull/50#issuecomment-8171837142) |
| [#70](https://github.com/SXP-Simon/shiori/pull/70) 先前提案 | [#50](https://github.com/SXP-Simon/shiori/pull/50) | 下一页加载失败时保留上一个读到的分镜 | [e78e09f](https://github.com/SXP-Simon/shiori/pull/70#issuecomment-8173030733) · [对照图](https://github.com/SXP-Simon/shiori/pull/70#issuecomment-8173032461) |
| [#76](https://github.com/SXP-Simon/shiori/pull/76) 先前提案 | [#70](https://github.com/SXP-Simon/shiori/pull/70) | 适宽阅读旋转回横屏后仍留在原来的那一格 | [987c4e2](https://github.com/SXP-Simon/shiori/pull/76#issuecomment-8173548143) · [对照图](https://github.com/SXP-Simon/shiori/pull/76#issuecomment-8173550002) |
| [#81](https://github.com/SXP-Simon/shiori/pull/81) 先前提案 | [#45](https://github.com/SXP-Simon/shiori/pull/45) | 打开插图较多的书时，只把原文件传到后台一次 | [c5fe0df](https://github.com/SXP-Simon/shiori/pull/81#issuecomment-8173864645) · 无界面改动 |
| [#91](https://github.com/SXP-Simon/shiori/pull/91) 先前提案 | [#81](https://github.com/SXP-Simon/shiori/pull/81) + [#76](https://github.com/SXP-Simon/shiori/pull/76) | 打开漫画时只把整册交给一个后台任务 | [8c6cdc7](https://github.com/SXP-Simon/shiori/pull/91#issuecomment-8174649972) · [对照图](https://github.com/SXP-Simon/shiori/pull/91#issuecomment-8174651765) |
| [#100](https://github.com/SXP-Simon/shiori/pull/100) 先前提案 | [#63](https://github.com/SXP-Simon/shiori/pull/63) | 让读屏软件拿到连续的正文和目录位置 | [5676b34](https://github.com/SXP-Simon/shiori/pull/100#issuecomment-8175146392) · [对照图](https://github.com/SXP-Simon/shiori/pull/100#issuecomment-8175148995) |
| [#101](https://github.com/SXP-Simon/shiori/pull/101) 先前提案 | [#96](https://github.com/SXP-Simon/shiori/pull/96) | 向前翻卷时让读屏软件先定位到屏幕上方 | [4226cdf](https://github.com/SXP-Simon/shiori/pull/101#issuecomment-8175237885) · [对照图](https://github.com/SXP-Simon/shiori/pull/101#issuecomment-8175240044) |
| [#107](https://github.com/SXP-Simon/shiori/pull/107) 先前提案 | [#100](https://github.com/SXP-Simon/shiori/pull/100) | 让翻页键滚动当前正文或目录，保留书架位置 | [1022657](https://github.com/SXP-Simon/shiori/pull/107#issuecomment-8175711870) · [对照图](https://github.com/SXP-Simon/shiori/pull/107#issuecomment-8175713889) |
| [#114](https://github.com/SXP-Simon/shiori/pull/114) 先前提案 | [#91](https://github.com/SXP-Simon/shiori/pull/91) + [#101](https://github.com/SXP-Simon/shiori/pull/101) + [#100](https://github.com/SXP-Simon/shiori/pull/100) + main 091097c | 及时显示最后一次操作的结果，复用 Shiori 阅读提示 | [b477327](https://github.com/SXP-Simon/shiori/pull/114#issuecomment-8176090801) · [对照图](https://github.com/SXP-Simon/shiori/pull/114#issuecomment-8176093719) |
| [#115](https://github.com/SXP-Simon/shiori/pull/115) 先前提案 | [#107](https://github.com/SXP-Simon/shiori/pull/107) | 滚动中切章后从章首续读，避免短章越界 | [595fe70](https://github.com/SXP-Simon/shiori/pull/115#issuecomment-8176123390) · [对照图](https://github.com/SXP-Simon/shiori/pull/115#issuecomment-8176125461) |
| [#120](https://github.com/SXP-Simon/shiori/pull/120) 先前提案 | [#115](https://github.com/SXP-Simon/shiori/pull/115) | 切到首末章再切回窗口后，翻页键仍能滚动正文 | [16208d0](https://github.com/SXP-Simon/shiori/pull/120#issuecomment-8176357347) · [对照图](https://github.com/SXP-Simon/shiori/pull/120#issuecomment-8176359832) |
| [#121](https://github.com/SXP-Simon/shiori/pull/121) 先前提案 | [#120](https://github.com/SXP-Simon/shiori/pull/120) | 防止翻章按钮连点越过正文或进入负数章节 | [e1bfbc9](https://github.com/SXP-Simon/shiori/pull/121#issuecomment-8176518183) · [对照图](https://github.com/SXP-Simon/shiori/pull/121#issuecomment-8176520172) |
| [#129](https://github.com/SXP-Simon/shiori/pull/129) 先前提案 | [#95](https://github.com/SXP-Simon/shiori/pull/95) | 搜索和选册后让翻页键滚动当前书库 | [9c446a5](https://github.com/SXP-Simon/shiori/pull/129#issuecomment-8176946626) · [对照图](https://github.com/SXP-Simon/shiori/pull/129#issuecomment-8176948772) |

### 窄屏与大字

先审组件库的可选能力，再核对应用的引用与具体入口。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [UI #2](https://github.com/SXP-Simon/shiori-ui/pull/2) 先前提案 | [UI #1](https://github.com/SXP-Simon/shiori-ui/pull/1) | 横屏大字号下仍能滚到标题下面的选项 | [ff8430e](https://github.com/SXP-Simon/shiori-ui/pull/2#issuecomment-8171991344) · [对照图](https://github.com/SXP-Simon/shiori-ui/pull/2#issuecomment-8172032876) |
| [#52](https://github.com/SXP-Simon/shiori/pull/52) [主线有改编](https://github.com/SXP-Simon/shiori/commit/ebe3508) | [#14](https://github.com/SXP-Simon/shiori/pull/14) + [UI #2](https://github.com/SXP-Simon/shiori-ui/pull/2) | 让横屏下的配音语言和阅读单位选择器仍可操作 | [fc52126](https://github.com/SXP-Simon/shiori/pull/52#issuecomment-8172031137) · [对照图](https://github.com/SXP-Simon/shiori/pull/52#issuecomment-8172032623) |
| [UI #3](https://github.com/SXP-Simon/shiori-ui/pull/3) 先前提案 | [UI #2](https://github.com/SXP-Simon/shiori-ui/pull/2) | 允许滚动菜单完整显示来源名和说明 | [4168987](https://github.com/SXP-Simon/shiori-ui/pull/3#issuecomment-8172253490) · [对照图](https://github.com/SXP-Simon/shiori-ui/pull/3#issuecomment-8172264153) |
| [#55](https://github.com/SXP-Simon/shiori/pull/55) 先前提案 | [#52](https://github.com/SXP-Simon/shiori/pull/52) + [UI #3](https://github.com/SXP-Simon/shiori-ui/pull/3) | 大字号找书时看清选中的译名、书店和试读地区 | [3c30239](https://github.com/SXP-Simon/shiori/pull/55#issuecomment-8172262068) · [对照图](https://github.com/SXP-Simon/shiori/pull/55#issuecomment-8172263886) |

### 安装包与发布

逐架构对比同一份代码。保留外部调试符号。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#105](https://github.com/SXP-Simon/shiori/pull/105) 先前提案 | main | 缩短发布包中的 Dart 符号，按架构核对留存的调试文件 | [1e54a4d](https://github.com/SXP-Simon/shiori/pull/105#issuecomment-8175679300) · [对照图](https://github.com/SXP-Simon/shiori/pull/105#issuecomment-8175681611) |
| [#106](https://github.com/SXP-Simon/shiori/pull/106) 先前提案 | [#105](https://github.com/SXP-Simon/shiori/pull/105) | 为 Android 分包选择更小且可逐字节还原的 gzip | [8017a5b](https://github.com/SXP-Simon/shiori/pull/106#issuecomment-8175696534) · 无界面改动 |

### 共同基础

先看书签按正确类型恢复，再看窄屏。组件库与应用分开审。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#7](https://github.com/SXP-Simon/shiori/pull/7) [主线有改编](https://github.com/SXP-Simon/shiori/commit/0c9e7a6) | main | 从本机书签打开书籍时保留条目类型 | [8c2d4c6](https://github.com/SXP-Simon/shiori/pull/7#issuecomment-8157025725) [afb8f77](https://github.com/SXP-Simon/shiori/pull/7#issuecomment-8174504645) · [对照图](https://github.com/SXP-Simon/shiori/pull/7#issuecomment-8159529610) |
| [UI #1](https://github.com/SXP-Simon/shiori-ui/pull/1) 已合入 | main | 窄屏下让分段工具栏换行，保留紧凑操作的对齐 | [11ede54](https://github.com/SXP-Simon/shiori-ui/pull/1#issuecomment-8157125853) · [对照图](https://github.com/SXP-Simon/shiori-ui/pull/1#issuecomment-8157719573) |
| [#8](https://github.com/SXP-Simon/shiori/pull/8) [主线有改编](https://github.com/SXP-Simon/shiori/commit/ebe3508) | [#7](https://github.com/SXP-Simon/shiori/pull/7) + [UI #1](https://github.com/SXP-Simon/shiori-ui/pull/1) | 避免窄屏设置页和放送表标题被操作按钮挤断 | [b612bb5](https://github.com/SXP-Simon/shiori/pull/8#issuecomment-8157194693) [7b1d517](https://github.com/SXP-Simon/shiori/pull/8#issuecomment-8174506223) · [对照图](https://github.com/SXP-Simon/shiori/pull/8#issuecomment-8174507954) |

### 追番与日常使用

从续看、千条长列表到漫画筛选与别名，另有日期、更新日志和小屏登录修正。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#9](https://github.com/SXP-Simon/shiori/pull/9) 先前提案 | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 让 Bangumi 续看按钮和实际播放的集数一致 | [91b5e7d](https://github.com/SXP-Simon/shiori/pull/9#issuecomment-8157299263) · [对照图](https://github.com/SXP-Simon/shiori/pull/9#issuecomment-8157689023) |
| [#11](https://github.com/SXP-Simon/shiori/pull/11) 先前提案 | [#9](https://github.com/SXP-Simon/shiori/pull/9) | 桌面双列追番按行加载，降低长列表首屏开销 | [1bd2b7b](https://github.com/SXP-Simon/shiori/pull/11#issuecomment-8157322826) · [对照图](https://github.com/SXP-Simon/shiori/pull/11#issuecomment-8157720895) |
| [#12](https://github.com/SXP-Simon/shiori/pull/12) 先前提案 | [#11](https://github.com/SXP-Simon/shiori/pull/11) | 从本机书签返回时保留 AniList 漫画列表和筛选 | [0ac34c7](https://github.com/SXP-Simon/shiori/pull/12#issuecomment-8157359784) · [对照图](https://github.com/SXP-Simon/shiori/pull/12#issuecomment-8157722311) |
| [#16](https://github.com/SXP-Simon/shiori/pull/16) 先前提案 | [#12](https://github.com/SXP-Simon/shiori/pull/12) | 收藏列表支持原名、英文名、罗马字和本地动画译名 | [c095e40](https://github.com/SXP-Simon/shiori/pull/16#issuecomment-8157440512) · [对照图](https://github.com/SXP-Simon/shiori/pull/16#issuecomment-8157749828) |
| [#10](https://github.com/SXP-Simon/shiori/pull/10) 先前提案 | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 保留真实的生态图标资源，验证折行后的加载状态 | [a6d0e26](https://github.com/SXP-Simon/shiori/pull/10#issuecomment-8157308263) [37bd3f5](https://github.com/SXP-Simon/shiori/pull/10#issuecomment-8174639649) · 无界面改动 |
| [#15](https://github.com/SXP-Simon/shiori/pull/15) 先前提案 | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 昨天的观看记录按设备本地日期分组 | [3af9adc](https://github.com/SXP-Simon/shiori/pull/15#issuecomment-8157426483) · [对照图](https://github.com/SXP-Simon/shiori/pull/15#issuecomment-8157748405) |
| [#13](https://github.com/SXP-Simon/shiori/pull/13) [主线有改编](https://github.com/SXP-Simon/shiori/commit/ebe3508) | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 大字号窄屏下读全更新日志的展开和收起按钮 | [09a7369](https://github.com/SXP-Simon/shiori/pull/13#issuecomment-8157365101) [464f459](https://github.com/SXP-Simon/shiori/pull/13#issuecomment-8174509277) [479fc7a](https://github.com/SXP-Simon/shiori/pull/13#issuecomment-8174555807) · [对照图](https://github.com/SXP-Simon/shiori/pull/13#issuecomment-8174557586) |
| [#28](https://github.com/SXP-Simon/shiori/pull/28) [主线有改编](https://github.com/SXP-Simon/shiori/commit/ebe3508) | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 大字号下读全书签匣的追番、历史与离线页签 | [e80531f](https://github.com/SXP-Simon/shiori/pull/28#issuecomment-8158293266) [db663da](https://github.com/SXP-Simon/shiori/pull/28#issuecomment-8174707313) · [对照图](https://github.com/SXP-Simon/shiori/pull/28#issuecomment-8158296443) |
| [#31](https://github.com/SXP-Simon/shiori/pull/31) 先前提案 | [#28](https://github.com/SXP-Simon/shiori/pull/28) | 小屏保留本机收藏空间，显示完整的 AniList Client ID | [ef21189](https://github.com/SXP-Simon/shiori/pull/31#issuecomment-8158463087) [cf1923b](https://github.com/SXP-Simon/shiori/pull/31#issuecomment-8158464590) [1f8120c](https://github.com/SXP-Simon/shiori/pull/31#issuecomment-8174710112) · [对照图](https://github.com/SXP-Simon/shiori/pull/31#issuecomment-8158467439) |

### Bangumi 书架与进度

话与卷分开记录，核对冲突。独立书架和同步中换分类接在后面。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#19](https://github.com/SXP-Simon/shiori/pull/19) 先前提案 | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 收藏、个人主页和冲突预览分别显示书籍话数与卷数 | [7b3e48b](https://github.com/SXP-Simon/shiori/pull/19#issuecomment-8157745552) · [对照图](https://github.com/SXP-Simon/shiori/pull/19#issuecomment-8157751129) |
| [#21](https://github.com/SXP-Simon/shiori/pull/21) 先前提案 | [#19](https://github.com/SXP-Simon/shiori/pull/19) | 在书籍收藏面板分开记录已读话数与卷数 | [2544428](https://github.com/SXP-Simon/shiori/pull/21#issuecomment-8157934771) [03b7d77](https://github.com/SXP-Simon/shiori/pull/21#issuecomment-8157936168) · [对照图](https://github.com/SXP-Simon/shiori/pull/21#issuecomment-8157959924) |
| [#36](https://github.com/SXP-Simon/shiori/pull/36) 先前提案 | [#21](https://github.com/SXP-Simon/shiori/pull/21) | 从书签匣直达在读书架，保持原来的追番位置 | [ece2963](https://github.com/SXP-Simon/shiori/pull/36#issuecomment-8158745259) [314e5b1](https://github.com/SXP-Simon/shiori/pull/36#issuecomment-8158747284) [4e572f9](https://github.com/SXP-Simon/shiori/pull/36#issuecomment-8158748918) · [对照图](https://github.com/SXP-Simon/shiori/pull/36#issuecomment-8158751908) |
| [#43](https://github.com/SXP-Simon/shiori/pull/43) [主线有改编](https://github.com/SXP-Simon/shiori/commit/471e21c) | [#36](https://github.com/SXP-Simon/shiori/pull/36) | 同步结束后补载最后选中的收藏分类 | [9e96591](https://github.com/SXP-Simon/shiori/pull/43#issuecomment-8159356290) · [对照图](https://github.com/SXP-Simon/shiori/pull/43#issuecomment-8159359166) |

### 找书与作品关系

共同入口连接两边的书目。角色、制作名单和原作关系可以单独取舍。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#14](https://github.com/SXP-Simon/shiori/pull/14) 先前提案 | [#8](https://github.com/SXP-Simon/shiori/pull/8) | 在 Bangumi 与 AniList 书籍详情按原名或译名找书 | [e60880a](https://github.com/SXP-Simon/shiori/pull/14#issuecomment-8157404664) [5e7d5eb](https://github.com/SXP-Simon/shiori/pull/14#issuecomment-8157539632) [4c8b7ec](https://github.com/SXP-Simon/shiori/pull/14#issuecomment-8174559098) · [对照图](https://github.com/SXP-Simon/shiori/pull/14#issuecomment-8157691082) |
| [#40](https://github.com/SXP-Simon/shiori/pull/40) 先前提案 | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 从动画详情找关联书籍，从书籍返回关联动画 | [fe84e8f](https://github.com/SXP-Simon/shiori/pull/40#issuecomment-8159062746) [0e24b9c](https://github.com/SXP-Simon/shiori/pull/40#issuecomment-8159063972) · [对照图](https://github.com/SXP-Simon/shiori/pull/40#issuecomment-8159066413) |
| [#20](https://github.com/SXP-Simon/shiori/pull/20) 先前提案 | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 按原作、职务或声优在完整名单里找人 | [4d99ce5](https://github.com/SXP-Simon/shiori/pull/20#issuecomment-8157785091) · [对照图](https://github.com/SXP-Simon/shiori/pull/20#issuecomment-8157787617) |
| [#22](https://github.com/SXP-Simon/shiori/pull/22) 先前提案 | [#20](https://github.com/SXP-Simon/shiori/pull/20) | 直达分享的角色和制作人员名单，支持原地重试 | [fe1f680](https://github.com/SXP-Simon/shiori/pull/22#issuecomment-8157943876) [649f329](https://github.com/SXP-Simon/shiori/pull/22#issuecomment-8157945802) · [对照图](https://github.com/SXP-Simon/shiori/pull/22#issuecomment-8157961589) |
| [#23](https://github.com/SXP-Simon/shiori/pull/23) [主线有改编](https://github.com/SXP-Simon/shiori/commit/518f182) | [#22](https://github.com/SXP-Simon/shiori/pull/22) | 从人物和角色页分清同名书籍、动画与游戏 | [5706f73](https://github.com/SXP-Simon/shiori/pull/23#issuecomment-8158003387) · [对照图](https://github.com/SXP-Simon/shiori/pull/23#issuecomment-8158006071) |
| [#26](https://github.com/SXP-Simon/shiori/pull/26) [主线有改编](https://github.com/SXP-Simon/shiori/commit/518f182) | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 从动画详情直达原作小说、改编漫画和前后作 | [ef132af](https://github.com/SXP-Simon/shiori/pull/26#issuecomment-8158211997) · [对照图](https://github.com/SXP-Simon/shiori/pull/26#issuecomment-8158215112) |
| [#34](https://github.com/SXP-Simon/shiori/pull/34) 先前提案 | [#26](https://github.com/SXP-Simon/shiori/pull/26) | 从角色与制作人员档案直达漫画和小说 | [2597b7a](https://github.com/SXP-Simon/shiori/pull/34#issuecomment-8158673475) · [对照图](https://github.com/SXP-Simon/shiori/pull/34#issuecomment-8158675812) |

### AniList 进度与喜欢

保护重读记录，分开加话数和卷数，支持本地排序。喜欢重试独立成层。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#38](https://github.com/SXP-Simon/shiori/pull/38) [主线有改编](https://github.com/SXP-Simon/shiori/commit/fd98282) | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 防止重复选择重读或调整旧进度时意外丢失话数和卷数 | [8365d49](https://github.com/SXP-Simon/shiori/pull/38#issuecomment-8158930867) [be3ebdd](https://github.com/SXP-Simon/shiori/pull/38#issuecomment-8158932531) [dc61935](https://github.com/SXP-Simon/shiori/pull/38#issuecomment-8174732834) · [对照图](https://github.com/SXP-Simon/shiori/pull/38#issuecomment-8158936167) |
| [#42](https://github.com/SXP-Simon/shiori/pull/42) 先前提案 | [#38](https://github.com/SXP-Simon/shiori/pull/38) | 书单和详情显示卷进度，更新前选择加一话或加一卷 | [24542ec](https://github.com/SXP-Simon/shiori/pull/42#issuecomment-8159191877) [cfbf4bb](https://github.com/SXP-Simon/shiori/pull/42#issuecomment-8159193126) [19467a5](https://github.com/SXP-Simon/shiori/pull/42#issuecomment-8174791255) · [对照图](https://github.com/SXP-Simon/shiori/pull/42#issuecomment-8174793169) |
| [#47](https://github.com/SXP-Simon/shiori/pull/47) 先前提案 | [#42](https://github.com/SXP-Simon/shiori/pull/42) | 书单分别按已读话数或卷数排序 | [1a820f2](https://github.com/SXP-Simon/shiori/pull/47#issuecomment-8159493640) [be32b99](https://github.com/SXP-Simon/shiori/pull/47#issuecomment-8174795057) · [对照图](https://github.com/SXP-Simon/shiori/pull/47#issuecomment-8159496276) |
| [#44](https://github.com/SXP-Simon/shiori/pull/44) 先前提案 | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 喜欢操作回执丢失时，重试前先核对状态 | [0c21846](https://github.com/SXP-Simon/shiori/pull/44#issuecomment-8159406560) [e921439](https://github.com/SXP-Simon/shiori/pull/44#issuecomment-8174560480) [dce1233](https://github.com/SXP-Simon/shiori/pull/44#issuecomment-8174561439) · [对照图](https://github.com/SXP-Simon/shiori/pull/44#issuecomment-8174563121) |

### 漫画与轻小说目录

漫画选语言、译组和话号，轻小说核对译名和分卷。两路都由用户选择后打开外部页面。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#17](https://github.com/SXP-Simon/shiori/pull/17) 先前提案 | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 从漫画条目检索 MangaDex，按版本、语言和译组打开章节 | [1773739](https://github.com/SXP-Simon/shiori/pull/17#issuecomment-8157563628) [01455a5](https://github.com/SXP-Simon/shiori/pull/17#issuecomment-8157565153) · [对照图](https://github.com/SXP-Simon/shiori/pull/17#issuecomment-8157613943) |
| [#33](https://github.com/SXP-Simon/shiori/pull/33) 先前提案 | [#17](https://github.com/SXP-Simon/shiori/pull/17) | 在同一目录里看简中和繁中更新，标出每一话的译版 | [da159ac](https://github.com/SXP-Simon/shiori/pull/33#issuecomment-8158625334) · [对照图](https://github.com/SXP-Simon/shiori/pull/33#issuecomment-8158634912) |
| [#35](https://github.com/SXP-Simon/shiori/pull/35) 先前提案 | [#33](https://github.com/SXP-Simon/shiori/pull/33) | 按话号直达译本，返回后保留已翻开的目录 | [360465a](https://github.com/SXP-Simon/shiori/pull/35#issuecomment-8158693052) · [对照图](https://github.com/SXP-Simon/shiori/pull/35#issuecomment-8158695428) |
| [#18](https://github.com/SXP-Simon/shiori/pull/18) 先前提案 | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 用 lnovel 简中书目本地找书，核对版本后按卷打开 | [7cd80a5](https://github.com/SXP-Simon/shiori/pull/18#issuecomment-8157573651) [5dc343b](https://github.com/SXP-Simon/shiori/pull/18#issuecomment-8157575038) · [对照图](https://github.com/SXP-Simon/shiori/pull/18#issuecomment-8157615290) |
| [#32](https://github.com/SXP-Simon/shiori/pull/32) 先前提案 | [#18](https://github.com/SXP-Simon/shiori/pull/18) | 日文原名无结果时，用同名关联动画的中文译名再找一次 | [1b7581b](https://github.com/SXP-Simon/shiori/pull/32#issuecomment-8158526627) · [对照图](https://github.com/SXP-Simon/shiori/pull/32#issuecomment-8158529298) |
| [#37](https://github.com/SXP-Simon/shiori/pull/37) 先前提案 | [#32](https://github.com/SXP-Simon/shiori/pull/32) | 重开分卷目录时定位到上次交给浏览器的那一卷 | [c4d3c58](https://github.com/SXP-Simon/shiori/pull/37#issuecomment-8158900215) [74eb26d](https://github.com/SXP-Simon/shiori/pull/37#issuecomment-8158901503) [0c78820](https://github.com/SXP-Simon/shiori/pull/37#issuecomment-8158902804) · [对照图](https://github.com/SXP-Simon/shiori/pull/37#issuecomment-8158905880) |

### 本地阅读与自建书库

从文件选择到 EPUB、CBZ，再接个人 Komga。阅读位置只保留在设备上。

| 草稿 | 父层 | 解决的问题 | 证据 |
| --- | --- | --- | --- |
| [#24](https://github.com/SXP-Simon/shiori/pull/24) 先前提案 | [#14](https://github.com/SXP-Simon/shiori/pull/14) | 为本地电子书提供受限文件选择、归档读取和续读位置 | [9f75694](https://github.com/SXP-Simon/shiori/pull/24#issuecomment-8158149745) [5549b7f](https://github.com/SXP-Simon/shiori/pull/24#issuecomment-8158151154) [852206d](https://github.com/SXP-Simon/shiori/pull/24#issuecomment-8158152769) · 无界面改动 |
| [#25](https://github.com/SXP-Simon/shiori/pull/25) 先前提案 | [#24](https://github.com/SXP-Simon/shiori/pull/24) | 解析轻小说的阅读顺序、中文目录、锚点与番外 | [deee586](https://github.com/SXP-Simon/shiori/pull/25#issuecomment-8158160267) [55f4b36](https://github.com/SXP-Simon/shiori/pull/25#issuecomment-8158161607) [ba6d007](https://github.com/SXP-Simon/shiori/pull/25#issuecomment-8158162925) [59ad9e1](https://github.com/SXP-Simon/shiori/pull/25#issuecomment-8158164290) · 无界面改动 |
| [#27](https://github.com/SXP-Simon/shiori/pull/27) 先前提案 | [#25](https://github.com/SXP-Simon/shiori/pull/25) | 从找书和离线缓存打开本地轻小说，按段落续读 | [a8bb490](https://github.com/SXP-Simon/shiori/pull/27#issuecomment-8158264877) [366b242](https://github.com/SXP-Simon/shiori/pull/27#issuecomment-8158266479) [e989c43](https://github.com/SXP-Simon/shiori/pull/27#issuecomment-8158267893) [609973e](https://github.com/SXP-Simon/shiori/pull/27#issuecomment-8158269843) · [对照图](https://github.com/SXP-Simon/shiori/pull/27#issuecomment-8158272803) |
| [#41](https://github.com/SXP-Simon/shiori/pull/41) 先前提案 | [#27](https://github.com/SXP-Simon/shiori/pull/27) | 滑动中退出、转屏或调整系统字号后回到眼前的段落 | [46ce9a5](https://github.com/SXP-Simon/shiori/pull/41#issuecomment-8159138906) [00926dd](https://github.com/SXP-Simon/shiori/pull/41#issuecomment-8159140141) · [对照图](https://github.com/SXP-Simon/shiori/pull/41#issuecomment-8159143293) |
| [#46](https://github.com/SXP-Simon/shiori/pull/46) 先前提案 | [#27](https://github.com/SXP-Simon/shiori/pull/27) | 保留引子顺序、日文注音基字和短诗换行 | [915db3a](https://github.com/SXP-Simon/shiori/pull/46#issuecomment-8159457413) [f5eb1bd](https://github.com/SXP-Simon/shiori/pull/46#issuecomment-8159459076) [a1f303a](https://github.com/SXP-Simon/shiori/pull/46#issuecomment-8159460294) · [对照图](https://github.com/SXP-Simon/shiori/pull/46#issuecomment-8159464803) |
| [#29](https://github.com/SXP-Simon/shiori/pull/29) 先前提案 | [#27](https://github.com/SXP-Simon/shiori/pull/27) | 从本地阅读打开漫画短卷，按自然页码翻页与续读 | [a56b93b](https://github.com/SXP-Simon/shiori/pull/29#issuecomment-8158364918) [3533358](https://github.com/SXP-Simon/shiori/pull/29#issuecomment-8158366388) [746f7da](https://github.com/SXP-Simon/shiori/pull/29#issuecomment-8158367665) [d9e996e](https://github.com/SXP-Simon/shiori/pull/29#issuecomment-8158369130) · [对照图](https://github.com/SXP-Simon/shiori/pull/29#issuecomment-8158372390) |
| [#30](https://github.com/SXP-Simon/shiori/pull/30) 先前提案 | [#29](https://github.com/SXP-Simon/shiori/pull/29) | 长条漫画可切换适合宽度，沿本页滚动 | [2978b8c](https://github.com/SXP-Simon/shiori/pull/30#issuecomment-8158389684) · [对照图](https://github.com/SXP-Simon/shiori/pull/30#issuecomment-8158392791) |
| [#39](https://github.com/SXP-Simon/shiori/pull/39) 先前提案 | [#30](https://github.com/SXP-Simon/shiori/pull/30) | 按自建书库的下载权限读取系列、单册和原文件 | [bf16bab](https://github.com/SXP-Simon/shiori/pull/39#issuecomment-8159023407) · 无界面改动 |
| [#45](https://github.com/SXP-Simon/shiori/pull/45) 先前提案 | [#39](https://github.com/SXP-Simon/shiori/pull/39) | 从作品详情手动查找 Komga 藏书并在本机续读 | [b6d9d76](https://github.com/SXP-Simon/shiori/pull/45#issuecomment-8159446811) · [对照图](https://github.com/SXP-Simon/shiori/pull/45#issuecomment-8159463563) |

### 截至 #114，Android 包增加多少

把前 110 个草稿合到本地测试树，含组件库 3 个，和同期主线 `091097c` 比较。下表为 Android release 签名 APK 的字节数。第三列与第四列使用完全相同的源码，只切换 `--obfuscate`，都把调试符号单独保存。

| 架构 | 主线 | 110 个草稿合在一起 | 缩短 Dart 符号后 | 精简后相对主线 |
| --- | ---: | ---: | ---: | ---: |
| arm64-v8a | 53,151,449 | 53,742,813 | 53,546,205 | +394,756 · 0.74% |
| armeabi-v7a | 50,824,379 | 51,514,047 | 51,317,439 | +493,060 · 0.97% |
| x86_64 | 58,465,860 | 59,122,760 | 58,926,152 | +460,292 · 0.79% |
| 通用 | 66,666,296 | 67,507,928 | 67,299,152 | +632,856 · 0.95% |

- 同一份代码下，三个分包各减少 196,608 字节，通用包减少 208,776 字节。逐个比较 ZIP 条目，开关前后变化只在 `libapp.so`。相对主线的总增量还包括图标、DEX 和基线配置的变化。
- 两种配置下的 8 个 APK 都通过签名和 16 KiB 对齐校验。每种架构的 7 个原生库与相应通用包一致。用各自的符号还原了 18 个模拟栈帧，含找书、MangaDex 请求和轻小说检索。发布时需保留同次构建的符号文件。
- 环境为 Flutter 3.44.8、本地测试签名和常规播放器库，正式发布另有播放器补丁。未使用正式密钥或触发发布。数字不含 #115 之后的草稿，不能把各层测得的节省量直接相加。
- 另在截至 #118 的合并树上通过静态分析与 1,746 项 Flutter 测试。目录、登录、同步的回放使用公开书目或模拟服务，外部站点的可读范围仍由原站决定。
