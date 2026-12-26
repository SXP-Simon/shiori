# Shiori（栞）

一个自用的跨平台英文番剧客户端，支持 Android 与 Windows。

## 下载

[下载最新正式版](https://github.com/SXP-Simon/shiori/releases/latest) · [试用 v0.0.3-pre.1](https://github.com/SXP-Simon/shiori/releases/tag/v0.0.3-pre.1)

> [!WARNING]
> **Android 预发布版需要重新安装。** 本次 APK 使用当前构建环境的调试签名，与 v0.0.2 不同。无法直接覆盖安装。卸载旧版会清除本机追番、观看记录、偏好和自定义规则，请先另行保存重要信息。需要保留这些数据时，请继续使用原版或在另一台设备上试用。

| 平台 | 预发布安装包 | 安装方式 |
| --- | --- | --- |
| Android ARM64 | [arm64-v8a.apk](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3-pre.1/Shiori-v0.0.3-pre.1-arm64-v8a.apk) | 适合大多数近年的安卓手机 |
| Android 通用版 | [universal.apk](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3-pre.1/Shiori-v0.0.3-pre.1-universal.apk) | 不确定设备架构时选用 |
| Windows x64 | [windows-x64.zip](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3-pre.1/Shiori-v0.0.3-pre.1-windows-x64.zip) | 完整解压后运行 `shiori.exe` |

## 界面预览

![宽屏首页，左侧为导航栏，右侧为推荐、续播和更新列表](docs/preview/desktop.png)

| 手机首页 | 深色筛选面板 | 偏好设置 |
| :---: | :---: | :---: |
| ![青瓷森林主题的首页和续播进度](docs/preview/home.png) | ![紫藤鸢尾主题的筛选面板](docs/preview/discover.png) | ![外观、语言和规则源设置](docs/preview/settings.png) |

截图由 Flutter 界面测试渲染，续播记录为示例数据。手机首页可直接打开搜索和历史。桌面上可用鼠标拖动横向列表，聚焦推荐区后可用方向键翻页。

## 功能

- **番剧浏览与搜索**：支持首页推荐、最新更新、热度榜单、按关键词搜索、条件筛选与随机漫游。
- **每日放送表**：按日期查看播出时间表，支持东京时间（JST）与本地时间切换。
- **播放与续播**：基于 `media_kit` 原生播放，支持桌面端单击暂停、双击全屏、移动端横屏全屏与手势调节、倍速/字幕选择菜单、跳过片头及本地观看进度自动保存。
- **追番与历史**：本地收藏追番、记录观看历史，支持单条移除。
- **多主题与字体**：内置浅色/深色/跟随系统与四套配色切换，支持英文名/日文罗马音标题切换，内置霞鹜文楷与 Playfair Display 字体。
- **自定义规则**：内置兼容 `KazumiRules` 格式的 XPath 规则解析器，可在应用内导入与测试自定义规则。

## 本地构建

此预览版使用 Flutter `3.44.8`，并在锁文件中固定了 [shiori_ui 的提交](https://github.com/SXP-Simon/shiori-ui/commit/b262cdf71504653012d2116483aeb8a181d51d2e)。请在 Windows 上构建桌面端。

```powershell
flutter pub get --enforce-lockfile
flutter analyze
flutter test

# Android
flutter build apk --release --split-per-abi
flutter build apk --release

# Windows
flutter build windows --release
```

## 声明

本项目仅用于个人学习与交流，不提供或托管任何受版权保护的音视频内容。
