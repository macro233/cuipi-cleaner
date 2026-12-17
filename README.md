# 脆皮清理 (CuipiCleaner)

一款原生 macOS 清理工具（SwiftUI）：看清系统数据占了多少、哪些能安全清理，空间不够时自动守护腾挪。

## 功能

- **系统数据扫描与三档分类**：扫描系统数据占用，按安全程度分三档（可安全清理 / 需确认 / 不建议动）列出，逐项勾选后移入废纸篓。
- **应用卸载残留扫描**：扫描已安装应用及其残留文件，辅助彻底卸载。
- **启动项管理**：扫描用户/系统启动代理、系统守护进程与登录项，显示加载/停用/失效状态，可直接启停（系统项需一次管理员授权），失效项可一键清理。
- **媒体扫描**：扫描大体积媒体文件，快速定位占空间的大文件。
- **自动守护**：可设置剩余空间阈值（如低于 20/50/100 GB），空间不足时自动触发清理。
- **AI 删除判断（可选）**：对「需确认」项，可调用你自己配置的 AI 接口（DeepSeek / OpenAI / Anthropic / 本地 Ollama 等）逐项判断能不能删；不配置则完全离线使用。
- **GitHub 更新检测**：为已安装的开源软件检测 GitHub Releases 新版本。

## 系统要求

- macOS 14.0+
- 构建需要 Xcode / Swift 工具链

## 构建

```bash
git clone https://github.com/macro233/cuipi-cleaner.git
cd cuipi-cleaner
swift build
```

打包为 .app：

```bash
./scripts/build_app.sh
```

## 隐私说明

- 本项目不收集、不上传任何用户数据，没有自有服务器。
- AI 删除判断为可选功能：启用后，待判断项的 `~/` 相对路径与一级子目录名会发送给你自己配置的 AI 接口（子目录名可能包含个人信息，请自行斟酌）；API Key 由你输入并保存在 macOS 钥匙串中，不会写入仓库或配置文件明文。
- 清理操作默认移入废纸篓，可恢复；请在确认清单后再执行。

## 致谢与说明

本项目为纯 Swift 原创实现，无第三方代码依赖，仅使用 Apple 系统框架与 SF Symbols。

功能思路上参考了 [Pearcleaner](https://github.com/alienator88/Pearcleaner)、[Mole](https://github.com/tw93/Mole) 与 [MacAutorunsLite](https://github.com/ugotmessage/MacAutorunsLite)（MIT，启动项管理与 launchctl 状态判定思路）等优秀的 macOS 工具，在此致谢；本项目未使用上述项目的任何代码。更新检测功能中出现的第三方软件名称与仓库地址仅用于为已安装软件查询新版本，相关商标归其各自所有者。

## 商标保留

「脆皮清理」名称与 Logo 为作者的商标/标识，不随下述许可证授权；fork 或再分发时请使用自己的名称与图标，不得暗示与作者有关联或获得背书。

## 开源协议

Copyright 2026 macro233 (脆皮233)

本项目基于 [GNU Affero General Public License v3.0](LICENSE)（AGPL-3.0）开源。
