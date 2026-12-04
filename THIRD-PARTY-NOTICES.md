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

## Third-party notices (English)

Freshen includes no third-party code libraries; `swift build` fetches no dependencies. `GatheonFamily` is the author's own small package, copied in unchanged and covered by the same MIT license. At run time your Mac queries the Homebrew cask API (BSD 2-Clause), each app's own Sparkle/Electron update feed, the GitHub Releases API and the iTunes Search API directly; none of that data ships with the source. App icons under `App/Resources/Picks/icons/` and `App/Resources/Family/family-icons/` belong to their developers and are used only to identify those apps.
