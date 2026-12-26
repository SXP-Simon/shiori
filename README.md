# Shiori（栞）

Shiori 是一款支持 Android 和 Windows 的英文番剧客户端，可以按日期追番、搜索片名并从上次停下的位置继续播放。

## 下载

[下载最新版](https://github.com/SXP-Simon/shiori/releases/latest) · [v0.0.3 发行说明](https://github.com/SXP-Simon/shiori/releases/tag/v0.0.3) · [SHA-256 校验文件](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3/SHA256SUMS.txt)

| 平台 | 安装包 | 适用设备与安装方式 |
| --- | --- | --- |
| Android ARM64 | [arm64-v8a.apk](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3/Shiori-v0.0.3-arm64-v8a.apk) | 适合大多数近年的安卓手机 |
| Android 通用版 | [universal.apk](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3/Shiori-v0.0.3-universal.apk) | 支持 ARM64、ARMv7 和 x86_64，不确定设备架构时选用 |
| Windows x64 | [windows-x64.zip](https://github.com/SXP-Simon/shiori/releases/download/v0.0.3/Shiori-v0.0.3-windows-x64.zip) | 完整解压后运行 `shiori.exe` |

## 界面截图

![宽屏首页，左侧为导航栏，右侧为推荐、续播和更新列表](docs/preview/desktop.png)

| 手机首页 | 深色筛选面板 | 偏好设置 |
| :---: | :---: | :---: |
| ![青瓷森林主题的首页和续播进度](docs/preview/home.png) | ![紫藤鸢尾主题的筛选面板](docs/preview/discover.png) | ![外观、语言和规则源设置](docs/preview/settings.png) |

截图由 Flutter 界面测试渲染，续播记录为示例数据。手机首页可直接打开搜索和历史。桌面上可用鼠标拖动横向列表，聚焦推荐区后可用方向键翻页。

## 功能

- **发现番剧**　浏览首页推荐、最新更新和热度榜单，按片名搜索或按题材、类型和音轨筛选。也可以点击骰子随机选片。
- **每日放送表**　按日期查看播出安排，在东京时间（JST）与本地时间之间切换。
- **播放与续播**　使用 `media_kit` 原生播放，自动保存播放进度，支持倍速、字幕和跳过片头。桌面端可单击暂停、双击全屏，手机上可横屏播放并使用手势调节。
- **播放线路**　每部番剧分别记住手动选择的线路。Android 端的 Web 播放菜单适配竖屏小窗。
- **追番与历史**　在本地收藏番剧、查看观看历史，也可以单独移除某条记录。
- **外观与语言**　四套配色均支持浅色、深色和跟随系统。标题可切换英文名与日文罗马音，内置霞鹜文楷与 Playfair Display 字体。
- **自定义规则**　支持导入和测试兼容 `KazumiRules` 格式的 XPath 规则。

## 本地构建

项目使用 Flutter `3.44.8`，并在锁文件中固定了 [shiori_ui 的提交](https://github.com/SXP-Simon/shiori-ui/commit/b262cdf71504653012d2116483aeb8a181d51d2e)。请在 Windows 上构建桌面端。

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
