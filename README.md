# Shiori（栞）

> 一款融合新艺术运动风（Art Nouveau）与液态玻璃（Prism UI）美学的跨平台番剧阅读与播放客户端。

Shiori 基于 Flutter 与 `media_kit` 构建，支持 Android 与 Windows 桌面端。界面摒弃生硬直角，采用拱形画框、波浪分隔线与柔和植物色系，搭配霞鹜文楷与 Playfair Display 字体；内核提供兼容 `KazumiRules` 格式的声明式 XPath 规则引擎与原生硬解播放体验。

## 界面预览

| 首页 · 青瓷森林（浅色） | 首页 · 曜石透明黑（深色） |
| :---: | :---: |
| ![首页 浅色](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/ui-home-light.png) | ![首页 深色](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/ui-home-dark.png) |

| 偏好与规则 · 四色主题 | 详情页 · 穆夏拱门 |
| :---: | :---: |
| ![偏好与规则](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/ui-shelf-themes.png) | ![详情页](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/ui-detail-light.png) |

| 天青蓝 · 浅色 | 天青蓝 · 深色 |
| :---: | :---: |
| ![天青蓝 浅色](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/ui-theme-azure-light.png) | ![天青蓝 深色](https://raw.githubusercontent.com/SXP-Simon/shiori/assets/ui-theme-azure-dark.png) |

## 主要特性

- **四套植物色系主题**：内置 **青瓷森林**、**紫藤鸢尾**、**珊瑚玫瑰** 与 **天青蓝**，浅色采用柔和纸面色调，深色统一采用纯中性曜石底与透明黑玻璃层级，夜间观看更柔和。
- **精致中英排版**：拉丁标题使用 **Playfair Display** 衬线字体，中文正文与控件内置 **霞鹜文楷（LXGW WenKai Lite）**，兼顾阅读舒适度与装饰美感。
- **液态玻璃交互组件**：悬浮毛玻璃导航坞（`PrismGlassDock`）、自适应宽度滑动分段药丸（`PrismSegmentedPill`）、分组设置卡片（`PrismGroupedCard`）与动态音频波纹指示器。
- **双端自适应布局**：
  - 移动端：底部悬浮导航坞、竖屏详情/选集与横屏沉浸式全屏播放。
  - 桌面端：左侧垂直导航栏、居中响应式网格与可折叠选集侧栏的左右分栏剧场布局。
- **原生硬解播放器**：基于 `media_kit` / `media_kit_video`，支持桌面单击暂停/双击真全屏、移动端手势亮度/音量与长按 2× 倍速、倍速/字幕弹出菜单、跳过片头与本地进度续播。
- **声明式 XPath 规则引擎**：内置纯 Dart 3 XPath 解析器与规则工坊，支持导入、编辑与测试兼容 `KazumiRules` 规范的自定义规则 JSON。

## 下载与使用

前往 [Releases](https://github.com/SXP-Simon/shiori/releases) 下载对应平台的预编译版本：

- **Android（arm64-v8a，推荐）**：`Shiori-v0.0.1-arm64-v8a.apk`
- **Android（通用全架构）**：`Shiori-v0.0.1-universal.apk`
- **Windows x64 桌面端**：`Shiori-v0.0.1-windows-x64.zip`（解压后运行 `shiori.exe`）

## 本地开发与构建

环境要求：Flutter `>= 3.44.0`、Dart `>= 3.10.0`。

```powershell
# 获取依赖
flutter pub get

# 静态检查与测试
flutter analyze
flutter test

# 构建 Android Release APK
flutter build apk --release --split-per-abi
flutter build apk --release

# 构建 Windows Release 桌面端
flutter build windows --release
```

## 鸣谢与参考

- 规则规范参考：[Predidit/Kazumi](https://github.com/Predidit/Kazumi) 与 [Predidit/KazumiRules](https://github.com/Predidit/KazumiRules)
- 界面美学与组件参考：[chen08209/prism_ui](https://github.com/chen08209/prism_ui)、[SXP-Simon/Panache](https://github.com/SXP-Simon/Panache) 及新艺术运动风（Art Nouveau）设计规范
- 播放内核：[media_kit](https://github.com/media-kit/media-kit)
- 字体：[Playfair Display](https://fonts.google.com/specimen/Playfair+Display)、[霞鹜文楷 LXGW WenKai Lite](https://github.com/lxgw/LxgwWenKai-Lite)

## 声明

本项目仅用于 Flutter 跨平台界面设计、媒体播放器集成与规则引擎架构的学习与交流，不提供或托管任何受版权保护的音视频内容。
