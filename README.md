<p align="center"><img src="App/Resources/AppIcon-1024.png" width="96" alt="Freshen"></p>

<h1 align="center">Freshen</h1>

<p align="center"><b>Keep every Mac app up to date, with 3-day rollback and a checked app catalog. Free and open source.</b></p>

<p align="center">English · <a href="README.zh-CN.md">中文</a> · <a href="https://freshen.gatheon.com/en/?ct=github-freshen">Website</a> · <a href="https://github.com/depthsky2016/freshen/releases/latest">Download</a></p>

<p align="center">
  <a href="https://freshen.gatheon.com/en/?ct=github-freshen-badge"><img src="https://img.shields.io/badge/Website-freshen.gatheon.com-2F8F5B?style=for-the-badge&logo=safari&logoColor=white" height="40" alt="Website: freshen.gatheon.com"></a>
  &nbsp;
  <a href="https://github.com/depthsky2016/freshen/releases/latest"><img src="https://img.shields.io/badge/Download-Free%20%C2%B7%20Mac-1F1A13?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="Download"></a>
</p>

Freshen is an app updater for the Mac. It scans the apps in your Applications folder, finds the ones with a newer version, installs them in one click, and can roll back to the previous version if something goes wrong. It also ships a command-line tool, `upk`, which can double as an MCP server for AI assistants.

![Freshen's This Mac page: your own Mac in the middle, and a sidebar showing how each area stands](assets/shot-mac-en.webp)

![Freshen's Picks page: hand-checked apps grouped by use, each one a click to install](assets/shot-picks-en.webp)

## What it does

- This Mac: your own Mac, and a sidebar with a line on how each area stands. One click installs the waiting updates, turns off the startup apps that are fine to turn off and clears caches that rebuild themselves.
- Reads each app's name, version and developer signature and compares them on your Mac.
- To check for updates it asks each app's own update feed (Sparkle, Electron), the public Homebrew catalog, GitHub and the App Store directly. Each request carries only the identifier of the app being checked, never your list of apps.
- Verifies the download checksum and the developer signature before installing; an update signed by a different developer asks you first.
- Every install keeps a record plus the old version and a data backup, so it can be rolled back for 3 days (14 for a major version).
- Uninstall: an app and its settings and caches move into a backup, and can be undone within 3 days.
- Permissions: lists which apps can see the screen, control the Mac, read all files or record keystrokes, with apps not opened in over a month first, and lets you take those permissions back. Uninstalling an app takes back its system permissions too. You turn Freshen on once under Full Disk Access in System Settings first.
- Add-ons: lists the network filters, virtual sound devices, background helpers and drivers apps leave in macOS, sorted by the app they came from. Remove the ones left by deleted apps and put them back within 3 days. For switches only you can change, Freshen opens the right page of System Settings with a small guide beside it.
- Startup: lists which apps start by themselves, with the ones that are fine to turn off apart from those with side effects. Turn them off together, and back on any time. Uninstalling an app takes its startup files along.
- Storage: caches that are safe to clear, leftovers from deleted apps, old installers, large files and duplicates, sized and picked by you.
- Activity: which app keeps the processor busy, and Speed Up, which quits unused apps and slows down busy background ones.
- Quick Tools in the menu bar: mute the mic, stay awake, quit all and reopen, speed test, IP address, network check, eject disks, clean screen, battery, sound output, hide desktop icons, screen off, network use by app, QR code, color picker, translate, timer, shrink images and copy their text, password generator, keep your input source, shrink videos and PDFs, combine PDFs, converter, city times, date counter, text cleanup, quick fixes, AI service check, IP reputation. It also lists the most installed Mac utilities, ready to install.
- "Picks": 200 apps whose developers we checked by hand, plus a Library of 1,500 popular Mac apps from Homebrew. Browse 12 categories or search both, see similar apps next to each one, and install from inside Freshen. Library apps are installed only if they carry a developer signature, pass Apple notarization, and match the checksum Homebrew publishes. "Open source" is shown only when the project's license on GitHub was checked.

## Download

Official build (Developer ID signed, notarized, updates itself): [freshen.gatheon.com](https://freshen.gatheon.com/en/) or this repository's [Releases](https://github.com/depthsky2016/freshen/releases). Requires macOS 14 or later.

## Build

Requires macOS 14 or later and Xcode or the Command Line Tools (Swift 5.9+). No third-party dependencies, nothing to download.

```
git clone https://github.com/depthsky2016/freshen.git
cd freshen
./build.sh
open dist/Freshen.app
```

`./build.sh` compiles, assembles `dist/Freshen.app`, signs it ad-hoc and runs `codesign --verify`. The bundle ID is `dev.local.freshen`. Without an Apple developer signature, macOS may block the first launch: right-click → Open, or run `xattr -dr com.apple.quarantine dist/Freshen.app`.

Tests:

```
cd App && swift test
```

## Command line: upk

After building, it lives at `dist/Freshen.app/Contents/Resources/upk`.

```
upk status [--json]                       apps with updates and a verdict (safe / major / new release)
upk update --safe | <App>… [--confirmed]  install; --safe only installs fixes and minor versions
upk rollback <App|record id>              roll back to the previous version
upk log [--json] [--limit N]              install history
upk ignore <App> [--version|--major|--app]  skip this version / stay on this major / never update
upk unignore <App>                        remove an ignore rule
upk ignored [--json]                      list ignore rules
upk probe [<App>…] [--json]               dry run (download, verify, unpack, check signature; no replace)
upk mcp                                   serve MCP over stdio for AI tools
upk guide                                 instructions for AI tools
```

## Privacy

- A build from this source **sends no usage statistics.** The statistics host and key are read only from Info.plist, which `./build.sh` leaves empty by default. The "Anonymous usage statistics" switch in Settings is therefore hidden and replaced by a note saying no statistics address is configured.
- The only network traffic is the update checks above, and fetching the Picks and Library catalogs from `freshen.gatheon.com/picks/` when you open Picks (at most once a day, with no information about your Mac; both catalogs are signed and the public key is in the source), plus the icons of Library apps you scroll past, from the same address. Opening Quick Tools loads one Apple page to see if your network works; if it fails, your router and public services from Apple, Cloudflare and Alibaba are tried. These go online only when you click them: speed test (Apple), public IP (Freshen’s site), IP reputation (sends the IP to proxycheck.io), AI services (each service’s site and public status page), check a site (the site you enter) and exchange rates (api.frankfurter.dev). Translation uses the one built into macOS and runs on your Mac; macOS downloads a language the first time you need it. Files, text and passwords are handled on your Mac only. In addition, when you open or return to Freshen, a public product table and icons are fetched from `gatheon.com/family/`, to show the developer's other apps and offers; these requests carry no identifier.
- Install records, old versions and data backups stay on your Mac.
- The Permissions tab reads the permission list macOS keeps. It is read on your Mac and never uploaded, and Freshen does not read your mail, photos, messages or browsing history.

## Differences from the official build

| | Official release | Your own build |
|---|---|---|
| Signing | Developer ID, notarized | ad-hoc; allow it manually on first launch |
| Bundle ID | the official one | `dev.local.freshen` (separate preferences and records) |
| Anonymous statistics | on by default, can be turned off | none; no switch shown |
| Auto-update | delivered through the official channel | none; `git pull` and rebuild |
| Password-free updates | yes: allow once in System Settings and replacing admin-installed apps stops asking for a password (helper `FreshenHelper`, accepts only the official signature) | no; asks for the password each time |
| Name and icon | official | not licensed with the code, see `TRADEMARK.md` |

## About the developer

I have a day job and build products with AI in the two hours I get each evening. I write down how it all works at [Side Giants](https://sidegiants.com/en/?ct=github-freshen) and post shorter notes [on X](https://x.com/sidegiants). More tools and recent posts are on [my GitHub profile](https://github.com/depthsky2016).

- [Filewise](https://github.com/depthsky2016/filewise): renames files by what is inside them, on-device. An open-source Hazel alternative that needs no rules.
- [Shotbox](https://github.com/depthsky2016/shotbox): reads the text in every screenshot on-device, so you can find it later by any word.
- [Zapthen](https://github.com/depthsky2016/zapthen): hold the right mouse button to open a panel that searches apps, does quick math and browses the clipboard.

## License

Code: MIT (`LICENSE`). Name and icon: see `TRADEMARK.md`. Third-party notices: `THIRD-PARTY-NOTICES.md`.
