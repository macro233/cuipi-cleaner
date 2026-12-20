import Foundation

// MARK: - 模型

struct IPhoneDevice: Identifiable, Hashable {
    let udid: String
    let name: String
    let productType: String
    let osVersion: String
    let connectionType: String

    var id: String { udid }
    var isWireless: Bool { connectionType == "Network" }
    var displayName: String {
        "\(name) · \(productType) · iOS \(osVersion)\(isWireless ? " · Wi-Fi" : " · 数据线")"
    }
}

struct SigningAccount: Identifiable, Hashable {
    let identityHash: String
    let commonName: String
    let teamID: String

    var id: String { identityHash }
    var accountLabel: String {
        var body = commonName.replacingOccurrences(of: "Apple Development: ", with: "")
        if let r = body.range(of: " (", options: .backwards) {
            body = String(body[..<r.lowerBound])
        }
        return body
    }
    var displayName: String { "\(accountLabel) · 团队 \(teamID)" }
}

struct IpaInspection {
    let url: URL
    let appPath: URL
    let bundleID: String
    let displayName: String
    let version: String
    let sigTeamID: String?
    let profileExpiry: Date?
    let provisionedDevices: [String]

    var isSigned: Bool { sigTeamID != nil }
}

struct PushedApp: Codable, Identifiable, Hashable {
    var id: String
    var displayName: String
    var originalBundleID: String
    var bundleID: String
    var teamID: String
    var identityName: String
    var deviceUDID: String
    var sourcePath: String
    var version: String
    var lastInstalledAt: Date?
    var profileExpiry: Date?
    var autoRefresh: Bool
    var appDirPath: String
}

// MARK: - 服务

@MainActor
final class IPAPushService: ObservableObject {
    static let shared = IPAPushService()

    @Published var devices: [IPhoneDevice] = []
    @Published var accounts: [SigningAccount] = []
    @Published var entries: [PushedApp] = []
    @Published var discoveryHint: String? = nil
    @Published var selectedUDID: String = UserDefaults.standard.string(forKey: "cuipi.ipapush.device") ?? ""
    @Published var selectedIdentity: String = UserDefaults.standard.string(forKey: "cuipi.ipapush.identity") ?? ""
    @Published var isBusy = false
    @Published var busyTitle = ""
    @Published var logLines: [String] = []
    @Published var inspected: IpaInspection? = nil
    @Published var inspectionError: String? = nil

    // MARK: 路径

    let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("CuipiCleaner/IPAPush", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private var helperDir: URL { supportDir.appendingPathComponent("SignHelper", isDirectory: true) }
    private var helperProject: URL { helperDir.appendingPathComponent("SignHelper.xcodeproj") }
    private var helperOut: URL { supportDir.appendingPathComponent("helper-out", isDirectory: true) }
    private var workRoot: URL { supportDir.appendingPathComponent("work", isDirectory: true) }
    private var entriesFile: URL { supportDir.appendingPathComponent("entries.json") }
    private var stagingPath: String { supportDir.appendingPathComponent("staging", isDirectory: true).path }

    private var pymobiledevice3: String? {
        let candidates = [
            ("\(NSHomeDirectory())/Library/Python/3.9/bin/pymobiledevice3"),
            "/usr/local/bin/pymobiledevice3",
            "/opt/homebrew/bin/pymobiledevice3"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private let exportPath = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    private let noDeviceMessage = "✗ 未发现已连接/已配对的 iPhone（请插 USB 线解锁并信任；无线安装需先用 USB 配对并在 Finder 勾选「通过 Wi-Fi 与此 iPhone 同步」，且与 Mac 连同一 Wi-Fi）"

    init() {
        entries = loadEntries()
        syncAutoRefreshState()
    }

    // MARK: 状态选择

    var currentDevice: IPhoneDevice? {
        devices.first { $0.udid == selectedUDID } ?? devices.first
    }

    var currentAccount: SigningAccount? {
        accounts.first { $0.identityHash == selectedIdentity } ?? accounts.first
    }

    func selectDevice(_ udid: String) {
        selectedUDID = udid
        UserDefaults.standard.set(udid, forKey: "cuipi.ipapush.device")
    }

    func selectAccount(_ identityHash: String) {
        selectedIdentity = identityHash
        UserDefaults.standard.set(identityHash, forKey: "cuipi.ipapush.identity")
    }

    // MARK: 加载设备 / 账号

    func refreshDevices() async {
        syncAutoRefreshState()
        guard let pmd = pymobiledevice3 else {
            appendLog("✗ 未找到 pymobiledevice3（安装：python3 -m pip install --user pymobiledevice3）")
            return
        }
        let (code, out) = await run("\(pmd.shellQuoted) usbmux list 2>/dev/null")
        guard code == 0,
              let data = out.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            devices = []
            discoveryHint = nil
            appendLog(noDeviceMessage)
            return
        }
        devices = arr.compactMap { item in
            guard let udid = item["UniqueDeviceID"] as? String else { return nil }
            let cls = item["DeviceClass"] as? String ?? ""
            guard cls == "iPhone" || cls == "iPad" else { return nil }
            return IPhoneDevice(
                udid: udid,
                name: item["DeviceName"] as? String ?? "iPhone",
                productType: item["ProductType"] as? String ?? "",
                osVersion: item["ProductVersion"] as? String ?? "?",
                connectionType: item["ConnectionType"] as? String ?? ""
            )
        }
        if devices.isEmpty {
            discoveryHint = await probeBonjour(pmd: pmd)
            if let hint = discoveryHint {
                appendLog("› \(hint)")
            } else {
                appendLog(noDeviceMessage)
            }
            return
        }
        discoveryHint = nil
        if currentDevice == nil, let first = devices.first {
            selectDevice(first.udid)
        }
    }

    /// usbmux 登记不到设备时，再用 bonjour 看手机是否在局域网里，区分「没开机/不同网」与「无线通道未登记」
    private func probeBonjour(pmd: String) async -> String? {
        let (code, out) = await run("\(pmd.shellQuoted) bonjour mobdev2 2>/dev/null")
        guard code == 0,
              let data = out.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first else { return nil }
        let name = first["DeviceName"] as? String ?? "iPhone"
        let os = first["ProductVersion"] as? String
        let label = os.map { "「\(name)」（iOS \($0)）" } ?? "「\(name)」"
        return "局域网里看到 \(label)，但系统未登记为无线安装设备 · 请插 USB 线并解锁信任；无线安装需先用 USB 配对并在 Finder 勾选「通过 Wi-Fi 与此 iPhone 同步」，且手机与 Mac 连同一个普通 Wi-Fi（手机热点下无法无线安装）后刷新"
    }

    func refreshAccounts() async {
        let (_, out) = await run("security find-identity -v -p codesigning 2>/dev/null")
        let regex = try! NSRegularExpression(pattern: #"\d+\)\s+([0-9A-Fa-f]{40})\s+"(Apple Development: [^"]+)""#)
        var found: [SigningAccount] = []
        for line in out.split(separator: "\n") {
            let lineStr = String(line)
            guard let m = regex.firstMatch(in: lineStr, range: NSRange(lineStr.startIndex..., in: lineStr)),
                  let hRange = Range(m.range(at: 1), in: lineStr),
                  let nRange = Range(m.range(at: 2), in: lineStr) else { continue }
            let hash = String(lineStr[hRange])
            let cn = String(lineStr[nRange])
            let (_, subject) = await run("security find-certificate -c \(cn.shellQuoted) -p ~/Library/Keychains/login.keychain-db 2>/dev/null | openssl x509 -noout -subject 2>/dev/null")
            let team = subject.firstMatch(#"OU=([A-Z0-9]+)"#) ?? ""
            guard !team.isEmpty else { continue }
            found.append(SigningAccount(identityHash: hash, commonName: cn, teamID: team))
        }
        accounts = found.sorted { $0.commonName.localizedStandardCompare($1.commonName) == .orderedAscending }
        if currentAccount == nil, let first = accounts.first {
            selectAccount(first.identityHash)
        }
    }

    // MARK: 检查 IPA

    func inspect(url: URL) async {
        inspectionError = nil
        inspected = nil
        do {
            let info = try await inspectIPA(url: url)
            inspected = info
            appendLog("✓ 读取 \(info.displayName) v\(info.version)（\(info.bundleID)）\(info.isSigned ? "，已签名 · 团队 \(info.sigTeamID ?? "?")" : "，未签名")")
        } catch {
            inspectionError = error.localizedDescription
            appendLog("✗ \(error.localizedDescription)")
        }
    }

    private func inspectIPA(url: URL) async throws -> IpaInspection {
        guard url.pathExtension.lowercased() == "ipa" else {
            throw PushError.message("请选择 .ipa 文件")
        }
        try? FileManager.default.removeItem(atPath: stagingPath)
        try FileManager.default.createDirectory(atPath: stagingPath, withIntermediateDirectories: true)
        let (code, out) = await run("/usr/bin/unzip -q -o \(url.path.shellQuoted) -d \(stagingPath.shellQuoted)")
        guard code == 0 else { throw PushError.message("IPA 解包失败：\(out.suffix(200))") }
        let payload = URL(fileURLWithPath: stagingPath).appendingPathComponent("Payload")
        guard let app = try FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw PushError.message("IPA 内未找到 Payload/*.app")
        }
        let plist = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")) ?? [:]
        let bundleID = plist["CFBundleIdentifier"] as? String ?? ""
        guard !bundleID.isEmpty else { throw PushError.message("无法读取 Bundle Identifier") }
        let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? app.deletingPathExtension().lastPathComponent
        let version = (plist["CFBundleShortVersionString"] as? String) ?? "?"

        var team: String? = nil
        var expiry: Date? = nil
        var provisioned: [String] = []
        let profURL = app.appendingPathComponent("embedded.mobileprovision")
        if FileManager.default.fileExists(atPath: profURL.path), let prof = await decodeProfile(profURL) {
            team = (prof["TeamIdentifier"] as? [String])?.first
            expiry = prof["ExpirationDate"] as? Date
            provisioned = (prof["ProvisionedDevices"] as? [String]) ?? []
        }
        return IpaInspection(url: url, appPath: app, bundleID: bundleID, displayName: name, version: version,
                             sigTeamID: team, profileExpiry: expiry, provisionedDevices: provisioned)
    }

    private func decodeProfile(_ url: URL) async -> [String: Any]? {
        let tmp = supportDir.appendingPathComponent("profile-decoded.plist")
        _ = await run("security cms -D -i \(url.path.shellQuoted) > \(tmp.path.shellQuoted) 2>/dev/null")
        guard let data = try? Data(contentsOf: tmp) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    // MARK: 签名 + 安装

    func signAndPush(inspection: IpaInspection) async {
        guard let account = currentAccount, let device = currentDevice else {
            appendLog("✗ 请先选择 iPhone 和签名账号")
            return
        }
        guard let pmd = pymobiledevice3 else {
            appendLog("✗ 未找到 pymobiledevice3")
            return
        }
        isBusy = true
        busyTitle = "正在签名 \(inspection.displayName)…"
        defer { isBusy = false; busyTitle = "" }

        do {
            ensureHelperProject()

            var bundleID = inspection.bundleID
            var appPath = inspection.appPath
            var expiry: Date? = inspection.profileExpiry

            let alreadyUsable = inspection.sigTeamID == account.teamID
                && (inspection.profileExpiry ?? .distantPast) > Date().addingTimeInterval(3600)
                && inspection.provisionedDevices.contains(device.udid)
            if !alreadyUsable {
                appendLog("› 为 \(bundleID) 申请描述文件（团队 \(account.teamID)）")
                var (ok, log) = await buildHelperProfile(bundleID: bundleID, account: account)
                if !ok {
                    let fallback = "\(bundleID).\(account.teamID.lowercased())"
                    appendLog("› \(bundleID) 已被其他团队注册，改用 \(fallback)")
                    bundleID = fallback
                    (ok, log) = await buildHelperProfile(bundleID: bundleID, account: account)
                    guard ok else { throw PushError.message("申请描述文件失败：\(log.suffix(400))") }
                }
                // 用新描述文件重签
                let profURL = helperOut.appendingPathComponent("Release-iphoneos/SignHelper.app/embedded.mobileprovision")
                guard FileManager.default.fileExists(atPath: profURL.path) else {
                    throw PushError.message("未生成描述文件")
                }
                let prof = await decodeProfile(profURL) ?? [:]
                expiry = prof["ExpirationDate"] as? Date

                let slug = bundleID.replacingOccurrences(of: ".", with: "_")
                let entryDir = workRoot.appendingPathComponent(slug, isDirectory: true)
                try? FileManager.default.removeItem(at: entryDir)
                try FileManager.default.createDirectory(at: entryDir, withIntermediateDirectories: true)
                let target = entryDir.appendingPathComponent(inspection.appPath.lastPathComponent)
                try FileManager.default.copyItem(at: inspection.appPath, to: target)
                appPath = target

                _ = await run("/usr/libexec/PlistBuddy -c \"Set :CFBundleIdentifier \(bundleID)\" \(target.appendingPathComponent("Info.plist").path.shellQuoted) 2>/dev/null")
                appendLog("› 重签 \(inspection.displayName) → \(bundleID)")
                try await resign(app: target, profile: profURL, account: account)
            } else {
                appendLog("› 现有签名有效，直接安装")
            }

            busyTitle = "正在安装…"
            let (code, out) = await run("\(pmd.shellQuoted) apps install --udid \(device.udid.shellQuoted) \(appPath.path.shellQuoted)")
            guard code == 0 else { throw PushError.message(installFailureMessage(out)) }

            let isNew = !entries.contains { $0.bundleID == bundleID }
            saveEntry(inspection: inspection, bundleID: bundleID, account: account, device: device,
                      appPath: appPath, expiry: expiry)
            appendLog("✓ \(inspection.displayName) v\(inspection.version) 已安装到 \(device.name)")
            if isNew, let entry = entries.first(where: { $0.bundleID == bundleID }) {
                setAutoRefresh(entry, enabled: true)
            }
        } catch {
            appendLog("✗ \(error.localizedDescription)")
        }
    }

    private func resign(app: URL, profile: URL, account: SigningAccount) async throws {
        let entPath = app.deletingLastPathComponent().appendingPathComponent("entitlements.plist").path
        let (p0, _) = await run("""
        set -e
        PROF_DECODED="$(mktemp)"
        security cms -D -i \(profile.path.shellQuoted) > "$PROF_DECODED"
        plutil -extract Entitlements xml1 -o \(entPath.shellQuoted) "$PROF_DECODED"
        rm -f "$PROF_DECODED"
        """)
        guard p0 == 0 else { throw PushError.message("无法解析描述文件权限") }

        let plugins = app.appendingPathComponent("PlugIns")
        if let items = try? FileManager.default.contentsOfDirectory(atPath: plugins.path), !items.isEmpty {
            throw PushError.message("该 App 含扩展（PlugIns），暂不支持自动重签，请用 SideKite 处理")
        }

        let script = """
        set -e
        APP=\(app.path.shellQuoted)
        IDENT=\(account.commonName.shellQuoted)
        rm -rf "$APP/_CodeSignature" "$APP/embedded.mobileprovision"
        cp \(profile.path.shellQuoted) "$APP/embedded.mobileprovision"
        FW="$APP/Frameworks"
        if [ -d "$FW" ]; then
          find "$FW" -maxdepth 1 \\( -name '*.framework' -o -name '*.dylib' \\) -print0 | while IFS= read -r -d '' f; do
            codesign --force --sign "$IDENT" "$f" >/dev/null 2>&1 || codesign --force --deep --sign "$IDENT" "$f"
          done
        fi
        codesign --force --sign "$IDENT" --entitlements \(entPath.shellQuoted) "$APP"
        codesign -v "$APP"
        """
        let (code, out) = await run(script)
        guard code == 0 else { throw PushError.message("重签失败：\(out.suffix(400))") }
    }

    private func buildHelperProfile(bundleID: String, account: SigningAccount) async -> (Bool, String) {
        let cmd = """
        xcodebuild -project \(helperProject.path.shellQuoted) -target SignHelper -configuration Release \
        -sdk iphoneos -destination 'generic/platform=iOS' SYMROOT=\(helperOut.path.shellQuoted) \
        -allowProvisioningUpdates DEVELOPMENT_TEAM=\(account.teamID) CODE_SIGN_STYLE=Automatic \
        PRODUCT_BUNDLE_IDENTIFIER=\(bundleID.shellQuoted) build
        """
        let (code, out) = await run(cmd)
        return (code == 0, out)
    }

    private func saveEntry(inspection: IpaInspection, bundleID: String, account: SigningAccount,
                           device: IPhoneDevice, appPath: URL, expiry: Date?) {
        let slug = bundleID.replacingOccurrences(of: ".", with: "_")
        if let idx = entries.firstIndex(where: { $0.bundleID == bundleID }) {
            entries[idx].lastInstalledAt = Date()
            entries[idx].profileExpiry = expiry
            entries[idx].version = inspection.version
            entries[idx].appDirPath = appPath.path
            entries[idx].deviceUDID = device.udid
            entries[idx].teamID = account.teamID
            entries[idx].identityName = account.commonName
            entries[idx].sourcePath = inspection.url.path
            if entries[idx].id.isEmpty { entries[idx].id = slug }
        } else {
            entries.append(PushedApp(
                id: slug, displayName: inspection.displayName, originalBundleID: inspection.bundleID,
                bundleID: bundleID, teamID: account.teamID, identityName: account.commonName,
                deviceUDID: device.udid, sourcePath: inspection.url.path, version: inspection.version,
                lastInstalledAt: Date(), profileExpiry: expiry, autoRefresh: false, appDirPath: appPath.path
            ))
        }
        persist()
    }

    func repush(_ entry: PushedApp) async {
        guard let pmd = pymobiledevice3 else { appendLog("✗ 未找到 pymobiledevice3"); return }
        isBusy = true
        busyTitle = "正在重推 \(entry.displayName)…"
        defer { isBusy = false; busyTitle = "" }
        do {
            let appURL = URL(fileURLWithPath: entry.appDirPath)
            guard FileManager.default.fileExists(atPath: appURL.path) else {
                throw PushError.message("签名产物已被清理，请重新选择 IPA 推送")
            }
            let account = accounts.first { $0.commonName == entry.identityName }
                ?? accounts.first { $0.teamID == entry.teamID }
                ?? currentAccount
            guard let account else { throw PushError.message("找不到对应签名账号") }
            if !devices.contains(where: { $0.udid == entry.deviceUDID }) {
                await refreshDevices()
            }
            guard let device = devices.first(where: { $0.udid == entry.deviceUDID }) ?? currentDevice else {
                appendLog("✗ \(entry.displayName) 未重推：iPhone 当前未连接，请按提示连接后点「刷新设备」重试")
                return
            }
            ensureHelperProject()

            let profURL = helperOut.appendingPathComponent("Release-iphoneos/SignHelper.app/embedded.mobileprovision")
            appendLog("› 刷新描述文件 \(entry.bundleID)")
            let (ok, log) = await buildHelperProfile(bundleID: entry.bundleID, account: account)
            guard ok else { throw PushError.message("刷新描述文件失败：\(log.suffix(300))") }
            let prof = await decodeProfile(profURL) ?? [:]
            let expiry = prof["ExpirationDate"] as? Date

            try await resign(app: appURL, profile: profURL, account: account)

            let (code, out) = await run("\(pmd.shellQuoted) apps install --udid \(device.udid.shellQuoted) \(appURL.path.shellQuoted)")
            guard code == 0 else { throw PushError.message(installFailureMessage(out)) }

            if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
                entries[idx].lastInstalledAt = Date()
                entries[idx].profileExpiry = expiry
                entries[idx].deviceUDID = device.udid
                persist()
            }
            appendLog("✓ \(entry.displayName) 已重新推送到手机")
        } catch {
            appendLog("✗ \(error.localizedDescription)")
        }
    }

    func removeEntry(_ entry: PushedApp) {
        setAutoRefresh(entry, enabled: false)
        try? FileManager.default.removeItem(atPath: URL(fileURLWithPath: entry.appDirPath).deletingLastPathComponent().path)
        entries.removeAll { $0.id == entry.id }
        persist()
    }

    // MARK: 每 3 天自动续签（launchd）

    func setAutoRefresh(_ entry: PushedApp, enabled: Bool) {
        let label = "com.cuipi.cleaner.ipapush.\(entry.id)"
        let plistPath = "\(NSHomeDirectory())/Library/LaunchAgents/\(label).plist"
        _ = launchctl("bootout gui/\(getuid())/\(label)")
        if enabled {
            do {
                let scriptPath = try writeRefreshScript(entry)
                let plist = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0"><dict>
                <key>Label</key><string>\(label)</string>
                <key>ProgramArguments</key><array><string>/bin/zsh</string><string>\(scriptPath)</string></array>
                <key>StartInterval</key><integer>21600</integer>
                <key>RunAtLoad</key><false/>
                <key>StandardOutPath</key><string>\(supportDir.path)/work/\(entry.id)/launchd.out.log</string>
                <key>StandardErrorPath</key><string>\(supportDir.path)/work/\(entry.id)/launchd.err.log</string>
                </dict></plist>
                """
                try plist.write(toFile: plistPath, atomically: true, encoding: .utf8)
                let code = launchctl("bootstrap gui/\(getuid()) \(plistPath.shellQuoted)")
                appendLog(code == 0 ? "✓ 已开启 \(entry.displayName) 每 3 天自动续签" : "✗ 自动续签任务加载失败（\(code)）")
            } catch {
                appendLog("✗ 写入续签脚本失败：\(error.localizedDescription)")
                return
            }
        }
        if !enabled {
            try? FileManager.default.removeItem(atPath: plistPath)
        }
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx].autoRefresh = enabled
            persist()
        }
    }

    private func writeRefreshScript(_ entry: PushedApp) throws -> String {
        guard let pmd = pymobiledevice3 else { throw PushError.message("未找到 pymobiledevice3") }
        let dir = URL(fileURLWithPath: entry.appDirPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scriptPath = dir.appendingPathComponent("refresh.sh").path
        let statePath = dir.appendingPathComponent(".last_refresh").path
        let logPath = dir.appendingPathComponent("refresh.log").path
        let script = """
        #!/bin/zsh
        # 由脆皮清理生成：每 3 天自动重签并安装 \(entry.displayName)
        set -u
        PMD=\(pmd.shellQuoted)
        UDID=\(entry.deviceUDID.shellQuoted)
        TEAM=\(entry.teamID)
        BID=\(entry.bundleID.shellQuoted)
        IDENT=\(entry.identityName.shellQuoted)
        HELPER_PROJ=\(helperProject.path.shellQuoted)
        HELPER_OUT=\(helperOut.path.shellQuoted)
        APP=\(entry.appDirPath.shellQuoted)
        STATE=\(statePath.shellQuoted)
        LOG=\(logPath.shellQuoted)
        now=$(date +%s)
        log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
        if [ -f "$STATE" ] && [ $(( now - $(cat "$STATE") )) -lt $((3*24*3600)) ]; then exit 0; fi
        "$PMD" usbmux list 2>/dev/null | grep -q "$UDID" || { log "phone unreachable"; exit 3; }
        xcodebuild -project "$HELPER_PROJ" -target SignHelper -configuration Release -sdk iphoneos \\
          -destination 'generic/platform=iOS' SYMROOT="$HELPER_OUT" -allowProvisioningUpdates \\
          DEVELOPMENT_TEAM=$TEAM CODE_SIGN_STYLE=Automatic PRODUCT_BUNDLE_IDENTIFIER="$BID" build >> "$LOG" 2>&1 \\
          || { log "profile refresh failed"; exit 4; }
        PROF="$HELPER_OUT/Release-iphoneos/SignHelper.app/embedded.mobileprovision"
        ENT=$(mktemp); PROFPL=$(mktemp)
        security cms -D -i "$PROF" > "$PROFPL" || exit 5
        plutil -extract Entitlements xml1 -o "$ENT" "$PROFPL" || exit 5
        rm -rf "$APP/_CodeSignature" "$APP/embedded.mobileprovision"
        cp "$PROF" "$APP/embedded.mobileprovision"
        if [ -d "$APP/Frameworks" ]; then
          find "$APP/Frameworks" -maxdepth 1 \\( -name '*.framework' -o -name '*.dylib' \\) -print0 | while IFS= read -r -d '' f; do
            codesign --force --sign "$IDENT" "$f" >/dev/null 2>&1 || codesign --force --deep --sign "$IDENT" "$f"
          done
        fi
        codesign --force --sign "$IDENT" --entitlements "$ENT" "$APP" >> "$LOG" 2>&1 || { log "resign failed"; exit 5; }
        "$PMD" apps install --udid "$UDID" "$APP" >> "$LOG" 2>&1 || { log "install failed"; exit 6; }
        date +%s > "$STATE"
        log "refreshed $BID OK"
        """
        try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)
        return scriptPath
    }

    @discardableResult
    private func launchctl(_ args: String) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", "/bin/launchctl \(args) >/dev/null 2>&1"]
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    // MARK: 源码工程推送（.xcodeproj / .xcworkspace，由 Xcode 直接编译签名）

    func pushProject(url: URL) async {
        guard let account = currentAccount, let device = currentDevice else {
            appendLog("✗ 请先选择 iPhone 和签名账号")
            return
        }
        guard let pmd = pymobiledevice3 else { appendLog("✗ 未找到 pymobiledevice3"); return }
        isBusy = true
        busyTitle = "正在编译 \(url.deletingPathExtension().lastPathComponent)…"
        defer { isBusy = false; busyTitle = "" }
        do {
            let isWorkspace = url.pathExtension == "xcworkspace"
            let flag = isWorkspace ? "-workspace" : "-project"
            let (_, listOut) = await run("xcodebuild -list \(flag) \(url.path.shellQuoted) 2>/dev/null")
            var schemes: [String] = []
            var inSchemes = false
            for raw in listOut.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if raw.contains("Schemes:") { inSchemes = true; continue }
                if inSchemes {
                    if raw.isEmpty { break }
                    schemes.append(raw)
                }
            }
            guard let scheme = schemes.first else { throw PushError.message("工程里没有可用的 scheme") }

            let slug = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ", with: "_")
            let dd = workRoot.appendingPathComponent("proj_\(slug)", isDirectory: true)
            busyTitle = "正在编译 \(scheme)（团队 \(account.teamID)）…"
            func build(productBundleID: String? = nil) async -> (Int32, String) {
                var extra = ""
                if let productBundleID { extra = " PRODUCT_BUNDLE_IDENTIFIER=\(productBundleID.shellQuoted)" }
                return await run("""
                xcodebuild \(flag) \(url.path.shellQuoted) -scheme \(scheme.shellQuoted) -configuration Release \
                -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath \(dd.path.shellQuoted) \
                -allowProvisioningUpdates DEVELOPMENT_TEAM=\(account.teamID) CODE_SIGN_STYLE=Automatic\(extra) build
                """)
            }
            var (code, out) = await build()
            if code != 0, out.contains("not available") || out.contains("cannot be registered") {
                let (_, settings) = await run("xcodebuild \(flag) \(url.path.shellQuoted) -scheme \(scheme.shellQuoted) -showBuildSettings 2>/dev/null | awk -F' = ' '/PRODUCT_BUNDLE_IDENTIFIER/{print $2; exit}'")
                let base = settings.trimmingCharacters(in: .whitespacesAndNewlines)
                if !base.isEmpty {
                    let alt = "\(base).\(account.teamID.lowercased())"
                    appendLog("› \(base) 已被其他团队占用，改用 \(alt)")
                    (code, out) = await build(productBundleID: alt)
                }
            }
            guard code == 0 else { throw PushError.message("编译失败：\(out.suffix(400))") }

            let products = dd.appendingPathComponent("Build/Products/Release-iphoneos")
            guard let app = try FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
                throw PushError.message("编译产物中未找到 .app")
            }
            busyTitle = "正在安装…"
            let (ic, io) = await run("\(pmd.shellQuoted) apps install --udid \(device.udid.shellQuoted) \(app.path.shellQuoted)")
            guard ic == 0 else { throw PushError.message(installFailureMessage(io)) }
            let plist = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")) ?? [:]
            let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? slug
            appendLog("✓ \(name) 已编译并安装到 \(device.name)（源码工程）")
        } catch {
            appendLog("✗ \(error.localizedDescription)")
        }
    }

    // MARK: 持久化 / 日志 / 运行

    private func loadEntries() -> [PushedApp] {
        guard let data = try? Data(contentsOf: entriesFile),
              let list = try? JSONDecoder().decode([PushedApp].self, from: data) else { return [] }
        return list
    }

    /// launchd 自动续签只会写 .last_refresh，把成功时间同步回列表，避免界面一直显示旧的上次推送时间
    private func syncAutoRefreshState() {
        var changed = false
        for idx in entries.indices {
            let dir = URL(fileURLWithPath: entries[idx].appDirPath).deletingLastPathComponent()
            guard let text = try? String(contentsOf: dir.appendingPathComponent(".last_refresh"), encoding: .utf8),
                  let ts = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            let refreshedAt = Date(timeIntervalSince1970: ts)
            if refreshedAt > (entries[idx].lastInstalledAt ?? .distantPast) {
                entries[idx].lastInstalledAt = refreshedAt
                changed = true
            }
        }
        if changed { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: entriesFile)
        }
    }

    func appendLog(_ line: String) {
        if logLines.last == line { return }
        logLines.append(line)
        if logLines.count > 200 { logLines.removeFirst(logLines.count - 200) }
    }

    /// 把 pymobiledevice3 的安装报错转成中文；免费证书 3 个上限时列出占用名单
    private func installFailureMessage(_ raw: String) -> String {
        if raw.contains("Device not found") || raw.contains("usbmuxd device matching") {
            return "安装失败：手机未连接（Mac 当前未发现这台 iPhone）。请插 USB 线解锁并信任，或在 Finder 勾选「通过 Wi-Fi 与此 iPhone 同步」后点「刷新设备」重试。"
        }
        let cleaned = raw.split(separator: "\n").map(String.init).filter { line in
            !line.contains("NotOpenSSLWarning") && !line.contains("warnings.warn(")
                && !line.contains("urllib3 v2 only supports") && !line.contains("Run again with -v")
        }.joined(separator: "\n")
        guard cleaned.contains("maximum number of installed apps using a free developer profile") else {
            return "安装失败：\(cleaned.suffix(400))"
        }
        let known = ["com.kdt.livecontainer": "LiveContainer",
                     "com.zhosix.sidekite": "SideKite",
                     "com.cuipi.airbeep": "AirBeep"]
        var names: [String] = []
        let regex = try? NSRegularExpression(pattern: #""([^"]+)""#)
        for m in regex?.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) ?? [] {
            guard let r = Range(m.range(at: 1), in: cleaned) else { continue }
            var id = String(cleaned[r])
            id = id.replacingOccurrences(of: #"^[A-Z0-9]{10}\."#, with: "", options: .regularExpression)
            id = id.replacingOccurrences(of: #"\.[A-Z0-9]{10}$"#, with: "", options: .regularExpression)
            let name = entries.first { $0.bundleID == id || $0.originalBundleID == id }?.displayName
                ?? known[id] ?? id
            if !names.contains(name) { names.append(name) }
        }
        let list = names.isEmpty ? "3 个免费签名 App" : names.joined(separator: "、")
        return "免费证书一台 iPhone 最多同时装 3 个 App，现已占满：\(list)。注意该上限按设备计算，换签名账号不会释放名额。请在手机上长按删除其中一个（或把新 App 放进 LiveContainer 里运行，不占名额），再重试。"
    }

    private func run(_ cmd: String) async -> (Int32, String) {
        let pathPrefix = exportPath
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                p.arguments = ["-c", "export PATH=\(pathPrefix); \(cmd)"]
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch {
                    cont.resume(returning: (-1, error.localizedDescription))
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: (p.terminationStatus, String(data: data, encoding: .utf8) ?? ""))
            }
        }
    }

    private func ensureHelperProject() {
        let fm = FileManager.default
        try? fm.createDirectory(at: helperDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: helperProject, withIntermediateDirectories: true)
        try? fm.createDirectory(at: helperOut, withIntermediateDirectories: true)
        let main = helperDir.appendingPathComponent("Main.swift")
        if !fm.fileExists(atPath: main.path) {
            try? "import SwiftUI\n\n@main\nstruct SignHelperApp: App {\n    var body: some Scene {\n        WindowGroup { Text(\"SignHelper\") }\n    }\n}\n"
                .write(to: main, atomically: true, encoding: .utf8)
        }
        let pbx = helperProject.appendingPathComponent("project.pbxproj")
        if !fm.fileExists(atPath: pbx.path) {
            try? SignHelperTemplate.pbxproj.write(to: pbx, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 工具

    enum PushError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let m): return m }
        }
    }
}

// MARK: - String helpers

extension String {
    var shellQuoted: String { "'" + replacingOccurrences(of: "'", with: "'\\''") + "'" }
    func firstMatch(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: self) else { return nil }
        return String(self[r])
    }
}
