# 离线番库索引维护指南

本目录负责构建、校验和定期维护 Shiori 内置的离线番剧索引 [`assets/catalog/bangumi.tsv.gz`](../../assets/catalog/bangumi.tsv.gz)。

- **主数据源**：[bangumi-data](https://github.com/bangumi-data/bangumi-data)（CC BY 4.0，从 npm 锁定版本与 SHA-256 摘要，仅读取 `package/dist/data.json`）。
- **英文 / 罗马音补全缓存**：[`anilist_titles.tsv`](anilist_titles.tsv)（按数字 `aniListId` 排序，可 diff 审查），由 CI 增量查询 AniList 公开 GraphQL API 补全缺失英文名与近两年新番译名；发版空窗期的新番则由客户端 `DiscoverScreen` 在运行时按精确 `aniListId` 兜底查询一次。
- **同步受控文件**：每次更新会原子同步以下 5 个文件：
  1. `assets/catalog/bangumi.tsv.gz`（按列存储的 Zopfli/gzip 压缩 TSV）
  2. `tool/bangumi/anilist_titles.tsv`（增量英文/罗马音缓存，含负缓存 `-`）
  3. `tool/bangumi/build_index.py`（锁定 `VERSION`、`DIGEST`、`BROADCAST_SINCE`）
  4. `lib/data/title_index.dart`（锁定版本常量与注释）
  5. `NOTICES`（CC BY 4.0 版本与署名信息）

## 日常维护（全自动）

[`.github/workflows/update-bangumi-index.yml`](../../.github/workflows/update-bangumi-index.yml) 已在 `main` 生效，**每月 1 日和 15 日 UTC 04:00（北京时间 12:00）** 自动运行：

1. 自动从尚未合并的 `bot/bangumi-data-update` 分支（若存在）继承已拉取的 `anilist_titles.tsv`，避免重复查询。
2. 检查 npm 上 `bangumi-data` 是否有新版本，或是否有尚未缓存 / 近两年待刷新的 AniList 条目。
3. 有更新时自动安装 `zopfli`、运行 `--update --zopfli --sync-anilist`、执行 `--verify` 复现校验、运行 Python 单测和 Flutter 索引相关测试。
4. 全部通过后自动创建或原地更新 `bot/bangumi-data-update` 的 PR（使用 `--force-with-lease` + `gh pr edit`，不会产生多个重复 PR）。

**维护者日常只需**：

1. 打开自动生成的 PR，核对摘要中的条目数变化、英文覆盖率、压缩包体积增量和 `BROADCAST_SINCE`。
2. 确认所有 CI 检查绿灯。
3. 点击 **Squash and merge**（或 **Merge**）即可，无需本地拉代码或跑脚本。

## 发版前或新季开播时手动触发

如需在定时周期之外立即刷新（例如准备发布新版本前或新番开播当周）：

1. 进入仓库 **Actions → Update offline bangumi-data index → Run workflow**。
2. 常用输入参数：
   - `version`：目标 `bangumi-data` npm 版本，默认 `latest`，也可填具体版本号（如 `0.3.243`）。
   - `force`：即使上游无新版本且无待补全条目也强制重建，默认 `false`。
   - `sync_anilist`：是否同步增量查询 AniList 英文/罗马音，默认 `true`。
   - `anilist_max_batches`：单次运行最多请求的 AniList 批次数（每批 50 个 ID），默认 `60`。
3. 等待 PR 生成并检查通过后合并，再按发布流程打 tag 发版。

## 本地常用命令

需要 Python 3.11 或更新版本；仅在需要复现仓库内最小体积压缩包时才需安装 `zopfli`（验证与应用构建均不需要 `zopfli`）。以下命令均在仓库根目录执行：

```bash
# 1. 仅检查上游是否有新版本及待补全 AniList 数量（不改文件）
python3 tool/bangumi/build_index.py --check --sync-anilist

# 2. 更新到最新 bangumi-data，增量同步 AniList 并用 Zopfli 生成紧凑索引
python3 tool/bangumi/build_index.py --update --zopfli --sync-anilist

# 3. 确定性校验（对照锁定 tarball 与仓库内 anilist_titles.tsv，不访问 AniList）
python3 tool/bangumi/build_index.py --verify
# 若本地已有对应版本的 npm tarball，可离线校验：
python3 tool/bangumi/build_index.py --verify --archive /path/to/bangumi-data.tgz

# 4. 运行构建脚本单元测试（零外部依赖）
python3 -m unittest discover -s tool/bangumi -p 'test_*.py' -v

# 5. 运行 Flutter 侧索引、Bangumi 与英配搜索桥接测试
flutter test --no-pub \
  test/bgm_bridge_test.dart \
  test/bgm_airtime_test.dart \
  test/bgm_up_next_test.dart \
  test/bangumi_home_test.dart \
  test/bangumi_playback_and_settings_test.dart \
  test/bgm_views_test.dart \
  test/scene_search_screen_test.dart \
  test/schedule_and_ecosystem_ui_test.dart \
  test/audit_perf_mainland_english_test.dart
```

## 内置防护与缓存机制

- **包完整性校验**：下载 npm tarball 时强制校验 `dist.integrity`（支持多哈希 SRI）和包体上限，仅解析 `package/dist/data.json`，不执行任何 npm 脚本。
- **防误删保护**：若新索引条目数相比旧快照骤降超过 **20%** 或为空，脚本直接报错中止；确需大幅缩减时才显式传入 `--allow-shrink`。
- **原子写入**：所有受控文件的正则替换先在内存中全部校验通过，再用临时文件 + `os.replace` 落盘，避免半写状态。
- **排期窗口自动滚动**：`BROADCAST_SINCE` 自动保持近 2 年排期窗口且上限不超过 `当前年份 + 1`，不会因上游异常未来日期或手工降级而倒退。
- **增量缓存与负缓存**：`anilist_titles.tsv` 每行格式为 `<aniListId>\t<title_or_->`。单连字符 `-` 表示已查询但 AniList 无可用拉丁标题（负缓存），避免每次重复请求；`当前年份 - 1` 及之后的新番会定期重刷以补齐滞后公布的官方英译。
- **限流与故障软降级**：遇到 AniList HTTP `429` / `5xx`、网络异常或超出 `--anilist-max-seconds`（默认 600 秒）时间预算时，自动保留已成功拉取的批次并记录警告，不阻断 `bangumi-data` 主更新，剩余条目会在下一次运行自动续传。

## 长期运维注意事项

- **GitHub Actions 权限**：自动创建和更新 PR 依赖仓库设置 **Settings → Actions → General → Workflow permissions → Allow GitHub Actions to create and approve pull requests**（已为本仓库开启）。
- **60 天静默停用**：若仓库连续 60 天没有任何 commit，GitHub 会自动暂停 `schedule` 定时工作流；前往 Actions 页面点击 **Enable workflow**（或推送任意 commit）即可恢复。
- **Flutter 版本自动对齐**：`update-bangumi-index.yml` 会自动从 [`.github/workflows/release.yml`](../../.github/workflows/release.yml) 解析 Flutter 版本号，升级主仓库 Flutter 时无需单独修改本工作流。

## 下游分发与 API 条款说明

Shiori 官方仅通过 GitHub Releases 直接分发，不计划上架商业应用商店。若下游分支计划提交至 F-Droid 或商业应用商店、需要严格遵守 AniList API 条款中关于批量持久化缓存的限制，可按以下步骤切换为纯 `bangumi-data`（CC BY 4.0）模式：

1. 清空 `tool/bangumi/anilist_titles.tsv`（或仅保留文件头注释）。
2. 在构建与工作流中去掉 `--sync-anilist`（手动触发时将 `sync_anilist` 设为 `false`，定时任务中移除 `--sync-anilist`）。
3. 运行 `python3 tool/bangumi/build_index.py --zopfli` 重建 `assets/catalog/bangumi.tsv.gz`，客户端仍会通过运行时的单条按需 `AniList.fetchMedia(id:)` 兜底维持中文搜英配番能力。
