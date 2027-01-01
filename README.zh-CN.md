<p align="center"><img src="App/Resources/AppIcon-1024.png" width="96" alt="常新 Freshen"></p>

<h1 align="center">常新 Freshen</h1>

<p align="center"><b>Mac 上的 App 一键更新，旧版留 3 天可还原，另有核对过的 App 清单。免费，开源。</b></p>

<p align="center"><a href="README.md">English</a> · 中文 · <a href="https://freshen.gatheon.com/?ct=github-freshen">官网</a> · <a href="https://github.com/depthsky2016/freshen/releases/latest">下载</a></p>

<p align="center">
  <a href="https://freshen.gatheon.com/?ct=github-freshen-badge"><img src="https://img.shields.io/badge/%E5%AE%98%E7%BD%91-freshen.gatheon.com-2F8F5B?style=for-the-badge&logo=safari&logoColor=white" height="40" alt="官网：freshen.gatheon.com"></a>
  &nbsp;
  <a href="https://github.com/depthsky2016/freshen/releases/latest"><img src="https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-%E5%85%8D%E8%B4%B9%20%C2%B7%20Mac-1F1A13?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="下载"></a>
</p>

常新是一个 Mac 应用更新管家：扫描「应用程序」里装的 App，查出哪些有新版本，一键装好；装错了可以还原到上一版。除了图形界面，还带一个命令行工具 `upk`，也能当 MCP 服务给 AI 助手用。

![常新的「这台 Mac」页：正中是你自己的 Mac，左边一栏写着每一项现在怎么样](assets/shot-mac.webp)

![常新的「严选」页：核对过开发者签名的 App，按用途分组，点「获取」就装](assets/shot-picks.webp)

## 它做什么

- 「这台 Mac」页：正中是你自己的 Mac，左边一栏写着每一项现在怎么样。按一下，换上能直接装的新版本，关掉可以关的开机启动，清掉会自己再生成的缓存。
- 「磁盘空间」页：清了没坏处的缓存、删掉的 App 留下的东西、旧安装包、大文件和重复文件，由你挑。
- 「运行速度」页：看清哪个 App 占着处理器；「一键加速」退出没在用的 App，让忙着的后台 App 让路。
- 菜单栏「常用工具」：麦克风静音、保持唤醒、全部退出再开回、测网速、IP 地址、断网自查、推出磁盘、擦屏幕、电池、声音输出、藏桌面图标、关屏幕、谁在用网、二维码、取色、翻译、倒计时、图片压小和取字、生成密码、固定输入法、视频和 PDF 压小、合成 PDF、换算、几个城市的时间、算日子、整理文字、修小毛病、AI 服务能不能用、IP 纯净度；另列出装得最多的 Mac 小工具，点一下装好。
- 读取每个 App 的名称、版本和开发者签名，在本机比较新旧。
- 查新版本时，直接问各 App 自己的更新地址（Sparkle、Electron）、Homebrew 公开目录、GitHub 和 App Store；每次请求只带要查的那个 App 的标识，不带你的 App 列表。
- 安装前核对下载校验值和开发者签名；换了签名的更新会先问你。
- 每次安装都留记录和旧版本、数据备份，可以还原。
- 卸载：App 连同它的设置和缓存一起移进备份，3 天内可以撤销。
- 「隐私权限」页：列出哪些 App 能看屏幕、控制电脑、读所有文件、记录键盘，超过 1 个月没打开的排在最上面，可以收回；卸载 App 时它的系统权限一并收回。要先在系统设置的「完全磁盘访问权限」里把常新打开一次。
- 「系统插件」页：列出 App 往 macOS 里装的网络过滤、虚拟声卡、后台助手和驱动，按原来的 App 归好；App 已经删掉的可以一次拿掉，3 天内能放回。只能由你亲手关的，常新打开系统设置里的那一页，旁边用小窗写明点哪几个。
- 「开机启动」页：列出哪些 App 开机会自己启动，可以关的和关掉会影响使用的分开列，能一次关掉，也能开回来；卸载 App 时它的启动文件一起移走。
- 「严选」页：200 个逐个核对过开发者的 App，加上软件库里 1500 个 Homebrew 上常用的 Mac App。按 12 个分类翻，或两边一起搜，每个 App 旁边列出同类的，在常新里直接获取。软件库的 App 要有开发者签名、通过苹果公证、文件和 Homebrew 公布的校验值一致才装；「开源」只在核对过 GitHub 上的许可证后才标。

## 下载

官方构建（Developer ID 签名、已公证、能自己更新）：[freshen.gatheon.com](https://freshen.gatheon.com)，或本仓库的 [Releases](https://github.com/depthsky2016/freshen/releases)。需要 macOS 14 或更新。

## 构建

需要 macOS 14 或更新、Xcode 或 Command Line Tools（Swift 5.9 以上）。没有第三方依赖，不用联网拉包。

```
git clone https://github.com/depthsky2016/freshen.git
cd freshen
./build.sh
open dist/Freshen.app
```

`./build.sh` 会编译、组装 `dist/Freshen.app`，用 ad-hoc 签名，并用 `codesign --verify` 校验。Bundle ID 是 `dev.local.freshen`。因为没有 Apple 开发者签名，第一次打开可能被系统拦住：右键 → 打开，或运行 `xattr -dr com.apple.quarantine dist/Freshen.app`。

跑测试：

```
cd App && swift test
```

## 命令行 upk

构建后在 `dist/Freshen.app/Contents/Resources/upk`。

```
upk status [--json]                       列出有更新的 App 及结论（可直接装 / 大版本 / 新发布）
upk update --safe | <App>… [--confirmed]  安装；--safe 只装修复版和小版本
upk rollback <App|记录 id>                还原到上一版本
upk log [--json] [--limit N]              安装记录
upk ignore <App> [--version|--major|--app]  忽略：跳过这个版本 / 停在当前大版本 / 不更新
upk unignore <App>                        取消忽略
upk ignored [--json]                      忽略列表
upk probe [<App>…] [--json]               试装（下载、核对、解包、验签，不替换）
upk mcp                                   以 MCP（stdio）方式给 AI 用
upk guide                                 给 AI 读的说明
```

## 隐私

- 这份源码构建出来的版本**不发送任何统计**：统计地址和 key 只会从 Info.plist 读，`./build.sh` 默认不写，设置里的「匿名使用统计」开关因此不显示，而是写明「这个版本没有配置统计地址」。
- 联网的只有：查更新（见上）、打开「严选」时从 `freshen.gatheon.com/picks/` 取严选和软件库目录（一天最多一次，不带本机信息，两份目录都有签名，公钥在源码里），翻到软件库的 App 时从同一地址取它的图标；打开「常用工具」页时访问一次苹果的网页看网络通不通，不通时再试路由器和 Apple、Cloudflare、阿里的公共服务；下面这些只在你点的时候联网：测网速（Apple）、查公网地址（常新官网）、IP 纯净度（把要查的 IP 发给 proxycheck.io）、AI 服务（各家网站和公开状态页）、查网站（你填的那个网站）、换算里的汇率（api.frankfurter.dev）。翻译用系统自带的，在本机翻，第一次用某种语言时由 macOS 下载语言包；文件、文字和密码都只在本机处理。另外，打开常新或回到它时，会从 `gatheon.com/family/` 取一张公开的产品表和图标（用来显示作者的其他作品和活动，请求里不带任何标识）。
- 安装记录、旧版本和数据备份只存在你的 Mac 上。
- 「隐私权限」页读的是 macOS 记下的权限清单，只在本机读，不上传；你的邮件、照片、信息和浏览记录，常新都不读。

## 和官方构建的区别

| | 官方发行版 | 自行构建 |
|---|---|---|
| 签名 | Developer ID 签名、公证 | ad-hoc 签名，首次打开要手动放行 |
| Bundle ID | 官方的 | `dev.local.freshen`（偏好、记录目录与官方版分开） |
| 匿名使用统计 | 默认开，可关 | 没有，不显示开关 |
| 自动更新 | 官方渠道推送 | 没有，自己 `git pull` 后重新构建 |
| 免密更新 | 有：在系统设置里允许一次，替换管理员装的 App 不再问密码（小助手 `FreshenHelper`，只认官方签名） | 没有，每次输密码 |
| 名称与图标 | 官方 | 不随代码授权，见 `TRADEMARK.md` |

## 作者和其他工具

我白天社畜，晚上和 AI 一起做产品，留给产品的只有晚上两个小时。这一路怎么做的，我都记录在[业余巨头](https://sidegiants.com/?ct=github-freshen)；其他工具和最近在写的东西，在[我的 GitHub 主页](https://github.com/depthsky2016)。

加作者[微信](https://sidegiants.com/wx?p=upkeep&s=github) sidegiants，送一款 App 的永久版，有问题也直接找我。

- [Filewise](https://github.com/depthsky2016/filewise)：在本机读懂文件内容，把「下载 (3).pdf」改成看得懂的名字，不用写规则。
- [Shotbox](https://github.com/depthsky2016/shotbox)：截图后在本机识别图里的字，记得一个词就能搜回原图。
- [Zapthen](https://github.com/depthsky2016/zapthen)：按住右键 0.3 秒叫出面板，搜 App、算算式、翻剪贴板。

## 许可

代码 MIT（`LICENSE`）。名称和图标见 `TRADEMARK.md`，第三方声明见 `THIRD-PARTY-NOTICES.md`。
