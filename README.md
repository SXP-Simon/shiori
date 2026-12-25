# Shiori（栞）

一个自用的跨平台英文番剧客户端，支持 Android 与 Windows。

## 界面预览

![首页](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/win-home-light.png)

| 每日放送表 | 探索与发现 |
| :---: | :---: |
| ![每日放送表](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/win-schedule.png) | ![探索与发现](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/win-discover.png) |

## 功能

- **番剧浏览与搜索**：支持首页推荐、最新更新、热度榜单、按关键词搜索、条件筛选与随机漫游。
- **每日放送表**：按日期查看播出时间表，支持东京时间（JST）与本地时间切换。
- **播放与续播**：基于 `media_kit` 原生播放，支持桌面端单击暂停、双击全屏、移动端横屏全屏与手势调节、倍速/字幕选择菜单、跳过片头及本地观看进度自动保存。
- **追番与历史**：本地收藏追番、记录观看历史，支持单条移除。
- **多主题与字体**：内置浅色/深色/跟随系统与四套配色切换，支持英文名/日文罗马音标题切换，内置霞鹜文楷与 Playfair Display 字体。
- **自定义规则**：内置兼容 `KazumiRules` 格式的 XPath 规则解析器，可在应用内导入与测试自定义规则。

## 下载

前往 [Releases](https://github.com/SXP-Simon/shiori/releases) 下载对应平台版本：

- **Android（arm64-v8a，推荐）**：`Shiori-v0.0.1-arm64-v8a.apk`
- **Android（通用全架构）**：`Shiori-v0.0.1-universal.apk`
- **Windows x64**：`Shiori-v0.0.1-windows-x64.zip`（解压后运行 `shiori.exe`）

## 本地构建

环境要求：Flutter `>= 3.44.0`、Dart `>= 3.10.0`。

```powershell
flutter pub get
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
