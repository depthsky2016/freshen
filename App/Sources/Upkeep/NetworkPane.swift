import SwiftUI
import AppKit
import UpkeepCore

// 网络设置：代理（GitHub issue #2「有些应用使用代理才能升级或者加速升级，如果使用系统代理并不方便」）。
// 填一个代理，选全部 App 走，或只让勾选的 App 走；勾选在 App 的右键菜单「下载走代理」。不填就照旧跟系统网络设置走。

struct NetworkPane: View {
    @EnvironmentObject var model: Model
    @State private var kind: ProxyConfig.Kind? = Settings.shared.proxyKind
    @State private var host = Settings.shared.proxyHost.isEmpty ? "127.0.0.1" : Settings.shared.proxyHost
    @State private var port = Settings.shared.proxyPort == 0 ? "" : String(Settings.shared.proxyPort)
    @State private var allApps = Settings.shared.proxyAllApps
    @State private var ipKey = ""
    @State private var testing = false
    @State private var testResult: (ok: Bool, text: String)?

    var body: some View {
        Pane {
            FormGroup(title: L10n.t("代理", "Proxy"), note: note) {
                SettingRow(label: L10n.t("下载和检查更新时用代理", "Use a proxy for checks and downloads"), first: true) {
                    Picker("", selection: Binding(get: { kind }, set: { kind = $0; save(); track("proxy_\($0?.rawValue ?? "off")", $0 != nil) })) {
                        Text(L10n.t("不用（跟系统设置）", "Off (system settings)")).tag(ProxyConfig.Kind?.none)
                        Text("HTTP").tag(ProxyConfig.Kind?.some(.http))
                        Text("SOCKS5").tag(ProxyConfig.Kind?.some(.socks5))
                    }
                    .labelsHidden().fixedSize()
                }
                if kind != nil {
                    SettingRow(label: L10n.t("地址", "Address")) {
                        HStack(spacing: 4) {
                            TextField("127.0.0.1", text: $host).frame(width: 150)
                            Text(":").foregroundStyle(.secondary)
                            TextField("7890", text: $port).frame(width: 64)
                        }
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                        .onChange(of: host) { _, _ in save() }
                        .onChange(of: port) { _, _ in save() }
                    }
                    SettingRow(label: L10n.t("哪些 App 走代理", "Which apps use it")) {
                        Picker("", selection: Binding(get: { allApps }, set: { allApps = $0; save(); track("proxy_all_apps", $0) })) {
                            Text(L10n.t("全部 App", "All apps")).tag(true)
                            Text(L10n.t("只有勾选的 App", "Only apps you tick")).tag(false)
                        }
                        .labelsHidden().fixedSize()
                    }
                    SettingRow(label: L10n.t("试一下", "Test"), detail: testResult?.text) {
                        HStack(spacing: 8) {
                            if testing { ProgressView().controlSize(.small) }
                            else if let r = testResult { Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(r.ok ? UP.accent : .red) }
                            Button(L10n.t("连一下 GitHub", "Reach GitHub")) { test() }.disabled(testing || Settings.shared.proxyConfig == nil)
                        }
                    }
                }
            }
            if kind != nil && !allApps {
                FormGroup(title: L10n.t("走代理的 App", "Apps using the proxy"),
                          note: L10n.t("在「我的 App」或「更新」里右键一个 App，勾「下载走代理」就加进来。", "Right-click an app in My Apps or Updates and tick \"Download Through Proxy\" to add it.")) {
                    let ids = model.proxyApps
                    if ids.isEmpty {
                        Text(L10n.t("还没有勾选的 App。", "No apps ticked yet."))
                            .font(UP.small).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                        VStack(spacing: 0) {
                            if i > 0 { RowDivider(inset: 44) }
                            HStack(spacing: 10) {
                                if let p = model.appPath(bundleID: id) { AppIcon(path: p, size: 22) }
                                else { Image(systemName: "app.dashed").font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 22) }
                                Text(model.appName(bundleID: id)).font(UP.body).lineLimit(1)
                                Spacer(minLength: 12)
                                Button(L10n.t("移除", "Remove")) { model.setProxy(id, false) }
                            }
                            .padding(.horizontal, 14).frame(height: 40)
                        }
                    }
                }
            }
            FormGroup(title: L10n.t("IP 纯净度", "IP Reputation"),
                      note: L10n.t("常用工具里的 IP 纯净度查的是 proxycheck.io 的记录，不填也能用。查得多、次数用完时，可以到它的网站免费申请一个密钥填在这里。密钥存在这台 Mac 的钥匙串里，只发给 proxycheck.io。",
                                   "IP Reputation in Quick Tools uses records from proxycheck.io and works without a key. If you run out of lookups, get a free key on their site and enter it here. It’s kept in this Mac’s keychain and sent only to proxycheck.io.")) {
                SettingRow(label: L10n.t("proxycheck.io 密钥", "proxycheck.io key"), first: true) {
                    HStack(spacing: 8) {
                        SecureField(L10n.t("可不填", "Optional"), text: $ipKey).textFieldStyle(.roundedBorder).frame(width: 160).onSubmit { saveKey() }
                        Button(L10n.t("免费申请…", "Get a Key…")) { NSWorkspace.shared.open(URL(string: "https://proxycheck.io/dashboard/")!) }.fixedSize()
                    }
                }
            }
        }
        .onAppear { if !Env.snapshot { ipKey = Secret.get(.proxycheck) ?? "" } }
        .onDisappear { saveKey() }
    }
    func saveKey() {
        guard !Env.snapshot, ipKey.trimmingCharacters(in: .whitespacesAndNewlines) != Secret.get(.proxycheck) ?? "" else { return }
        Secret.set(.proxycheck, ipKey)
    }

    var note: String {
        guard kind != nil else {
            return L10n.t("有些 App 的更新包放在 GitHub 等海外地址，直连慢或连不上；又不想开系统代理时，在这里填你的代理（例如 Clash、Surge 本机端口）。只影响常新自己的请求，不改系统设置。",
                          "Some apps host updates on servers that are slow or unreachable from your network. Enter a proxy here (for example a local Clash or Surge port) without turning on a system proxy. Only Freshen's own requests use it.")
        }
        if Settings.shared.proxyConfig == nil { return L10n.t("填好地址和端口后生效。", "Takes effect once the address and port are filled in.") }
        return allApps
            ? L10n.t("所有 App 的检查和下载、以及常新自己的查询（Homebrew 目录、严选目录）都走这个代理。", "Every app's checks and downloads, plus Freshen's own lookups, go through this proxy.")
            : L10n.t("只有勾选的 App 检查和下载时走代理，其余照旧跟系统网络设置走。", "Only ticked apps go through the proxy; everything else follows your system network settings.")
    }

    func save() {
        let s = Settings.shared
        s.proxyKind = kind
        s.proxyHost = host.trimmingCharacters(in: .whitespaces)
        s.proxyPort = Int(port.trimmingCharacters(in: .whitespaces)) ?? 0
        s.proxyAllApps = allApps
        testResult = nil
        model.objectWillChange.send()
    }

    func track(_ key: String, _ on: Bool) { Telemetry.shared.track(.settingChanged(key: key, on: on)) }

    func test() {
        guard let p = Settings.shared.proxyConfig else { return }
        testing = true; testResult = nil
        Task {
            let r = await HTTP.testProxy(p)
            await MainActor.run {
                testing = false
                switch r {
                case .success(let t): testResult = (true, L10n.t("通了，\(String(format: "%.1f", t)) 秒", "Connected in \(String(format: "%.1f", t))s"))
                case .failure(let e): testResult = (false, L10n.t("连不上：\(e.localizedDescription)", "Failed: \(e.localizedDescription)"))
                }
                track("proxy_test", { if case .success = r { return true }; return false }())
            }
        }
    }
}

/// App 右键菜单里的「下载走代理」：只在设了代理、且选了「只有勾选的 App」时出现。
struct ProxyMenuItem: View {
    @EnvironmentObject var model: Model
    @Environment(\.openSettings) private var openSettings
    let bundleID: String
    /// 没装上时：还没设代理的，给一个直达设置「网络」页的入口（下载失败的提示里写了「在「⋯」里设代理」）
    var offerSetup = false
    var body: some View {
        if Settings.shared.proxyConfig != nil && !Settings.shared.proxyAllApps {
            Toggle(L10n.t("下载走代理", "Download Through Proxy"), isOn: Binding(get: { model.usesProxy(bundleID) }, set: { model.setProxy(bundleID, $0) }))
        } else if offerSetup && Settings.shared.proxyConfig == nil {
            Button(L10n.t("设代理…", "Set Up a Proxy…")) { model.settingsTab = .network; openSettings(); model.ui(.open_settings) }
        }
    }
}

/// 没装上时的另一条路：在常新里打开开发者网站，点一下下载，常新接手（来源给的主页，没有就用下载地址的站点）
struct DeveloperPageItem: View {
    @EnvironmentObject var model: Model
    let u: Update
    var body: some View {
        if u.info.fallbackPage != nil {
            Button(L10n.t("从官网装…", "Install from Its Site…")) { model.openSite([(u.result, u.info)]) }
        }
    }
}
