# 第三方声明 / Third-party notices

## 一、代码

常新没有引入任何第三方代码库，`swift build` 不需要联网拉依赖。

| 名称 | 许可 | 说明 |
|---|---|---|
| GatheonFamily（`App/Sources/GatheonFamily/`） | MIT（本仓库同一许可） | 作者自己的家族导流小包，无第三方依赖，按原样拷入 |

## 二、运行时读取的数据来源

这些数据在你使用时由你的 Mac 直接向对方查询，不随源码分发。

| 名称 | 用途 | 许可或条款 |
|---|---|---|
| Homebrew cask 公开目录（formulae.brew.sh API） | 查 App 的最新版本、下载地址、校验值 | BSD 2-Clause |
| 各 App 自己发布的 Sparkle appcast、Electron 更新文件 | 查版本与下载地址 | 各开发者公开发布，只读取 |
| GitHub Releases API | 查版本与下载地址 | GitHub API 使用条款，只读取 |
| iTunes Search API | 查 App Store 上的版本 | Apple 条款，只读取 |

## 三、素材

- 字体：无，使用系统字体与 SF Symbols。
- `App/Resources/Picks/icons/`、`App/Resources/Family/family-icons/`：各 App 自己的图标，权利归各自开发者，仅用于标明是哪个 App，见 `TRADEMARK.md`。

## 四、随源码分发的目录数据（2026-12-05 起）

| 文件 | 内容 | 来源与许可 |
|---|---|---|
| `App/Resources/Picks/library.json` | 软件库 1500 款：名称、一句说明、分类、主页、Homebrew 安装量 | App 清单、英文说明的底稿、主页地址和安装量整理自 Homebrew cask 目录与 Homebrew 公开安装统计（BSD 2-Clause，见下）；中文说明和分类由作者撰写 |
| `App/Resources/Picks/library.json` 里的 `repo`、`license` | 开源仓库和许可证 | 逐个读 GitHub 仓库的公开信息（GitHub API），只读取 |
| `App/Resources/Picks/picks.json` | 严选：介绍、用途、注意事项 | 作者撰写 |

软件库的图标不在本仓库里，放在官网，取自各开发者官网公开的图标，只用来指认是哪个 App；开发者要求撤下就撤（freshen@gatheon.com）。

Homebrew 的许可原文：

```
BSD 2-Clause License

Copyright (c) 2009-present, Homebrew contributors
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

* Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer.

* Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## Third-party notices (English)

Freshen includes no third-party code libraries; `swift build` fetches no dependencies. `GatheonFamily` is the author's own small package, copied in unchanged and covered by the same MIT license. At run time your Mac queries the Homebrew cask API (BSD 2-Clause), each app's own Sparkle/Electron update feed, the GitHub Releases API and the iTunes Search API directly; none of that data ships with the source. App icons under `App/Resources/Picks/icons/` and `App/Resources/Family/family-icons/` belong to their developers and are used only to identify those apps.

The Library catalog (`App/Resources/Picks/library.json`) is compiled from the Homebrew cask catalog and Homebrew's public install analytics (BSD 2-Clause, Copyright (c) 2009-present, Homebrew contributors; full text above). The Chinese descriptions and categories are written by the author. Open-source repositories and licenses are read from GitHub's public API. Library icons are not in this repository; they are taken from each developer's own website, used only to identify the app, and removed on request (freshen@gatheon.com).
