# 开这儿 (OpenZher)

基于 Flutter 构建的「住这儿」第三方极简门禁客户端，采用 Material 3 Expressive 设计，只做开门一件事。

## 功能特性

- **通行码秒开**：本地缓存优先展示，后台自动刷新，点击可全屏放大。
- **双通道开门**：支持蓝牙 (BLE) 与远程网络并发开门，自动扫描并置顶附近门禁。
- **多门禁支持**：兼容睿开、万睿、云丁门禁设备，支持常用门禁收藏与搜索。
- **纯净无广告**：仅保留登录与开门核心功能，所有凭证仅保存在本地设备。

## 云同步 Worker

[![部署到 Cloudflare](https://img.shields.io/badge/Deploy%20to%20Cloudflare-2B2B2B?logo=cloudflare&logoColor=F38020)](https://deploy.workers.cloudflare.com/?url=https%3A%2F%2Fgithub.com%2Frealtvop%2FOpenZher%2Ftree%2Fmain%2Fworker)

[部署、配对与更新说明](worker/README.md)

## 运行与构建

```bash
flutter pub get
flutter run
```

构建安装包：

```bash
flutter build apk --release
```

## 免责声明

本项目为个人开源学习项目，与「住这儿」官方无关。所有账号数据仅保存在本地并直连官方接口，仅供个人合法通行使用。

## 许可协议

Copyright © 2026 realtvop.

本项目自身代码以 [GNU General Public License v3.0 only](LICENSE) 许可。分发本项目或其修改版本时，须依照 GPL-3.0-only 提供对应源码并保留相同许可；项目使用的第三方组件仍分别适用其各自的许可条款。
