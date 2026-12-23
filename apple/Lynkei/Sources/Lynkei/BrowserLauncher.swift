import AppKit
import SwiftUI

/// A Chromium browser installed on this Mac (Chrome, Brave, Edge, Chromium, Vivaldi).
struct LynkeiBrowser: Identifiable, Hashable {
    let id: String   // bundle id
    let name: String
    let appURL: URL
}

/// Opens a browser in its own profile that sends everything through Lynkei and trusts Lynkei's
/// certificate. Nothing else changes: not the Mac's proxy, not the keychain, not the person's usual
/// browser profile. Only Chromium browsers take these settings at launch; Safari always follows the
/// Mac's proxy, and Firefox needs its own certificate store.
@MainActor enum BrowserLauncher {
    private static let known: [(id: String, name: String)] = [
        ("com.google.Chrome", "Chrome"),
        ("com.brave.Browser", "Brave"),
        ("com.microsoft.edgemac", "Edge"),
        ("org.chromium.Chromium", "Chromium"),
        ("com.vivaldi.Vivaldi", "Vivaldi"),
        ("com.google.Chrome.canary", "Chrome Canary"),
    ]

    /// Looked up once per launch, for menus that redraw often.
    static let cachedInstalled: [LynkeiBrowser] = installed()

    static func installed() -> [LynkeiBrowser] {
        known.compactMap { b in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.id).map { LynkeiBrowser(id: b.id, name: b.name, appURL: $0) }
        }
    }

    /// Where the browser keeps this profile's logins, cookies and history between launches.
    static func profileDirectory(_ b: LynkeiBrowser) -> URL {
        TrafficStore.dataDirectory.appendingPathComponent("Browsers", isDirectory: true).appendingPathComponent(b.id, isDirectory: true)
    }

    static func hasProfile(_ b: LynkeiBrowser) -> Bool {
        FileManager.default.fileExists(atPath: profileDirectory(b).path)
    }

    /// The launch settings. Exposed for tests and for the help text.
    static func arguments(profile: URL, port: UInt16, spki: String, url: String?) -> [String] {
        var args = [
            "--user-data-dir=\(profile.path)",
            "--proxy-server=http://127.0.0.1:\(port)",
            // Chrome skips the proxy for localhost by default; web developers want those calls too.
            "--proxy-bypass-list=<-loopback>",
            // Trust Lynkei's certificate in this profile only, by the hash of its public key.
            "--ignore-certificate-errors-spki-list=\(spki)",
            // HTTP/3 goes around an HTTP proxy, so keep the browser on HTTP/1.1 and HTTP/2.
            "--disable-quic",
            "--no-first-run",
            "--no-default-browser-check",
            // Less of the browser's own background chatter in the list.
            "--disable-background-networking",
            "--disable-component-update",
            "--disable-sync",
        ]
        if let target = normalized(url) { args.append(target) }
        return args
    }

    /// `localhost:3000` → `http://localhost:3000`, `example.com` → `https://example.com`.
    static func normalized(_ raw: String?) -> String? {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.contains("://") || s.hasPrefix("about:") { return s }
        let host = s.split(separator: "/").first.map(String.init) ?? s
        let local = host.hasPrefix("localhost") || host.hasPrefix("127.") || host.hasPrefix("0.0.0.0") || host.hasPrefix("[::1]")
            || host.hasSuffix(".local") || host.hasSuffix(".test") || host.hasSuffix(".localhost")
        return (local ? "http://" : "https://") + s
    }

    static func open(_ b: LynkeiBrowser, url: String?, port: UInt16, spki: String) async throws {
        let profile = profileDirectory(b)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let config = NSWorkspace.OpenConfiguration()
        // A separate copy of the browser for this profile, beside the person's usual one.
        config.createsNewApplicationInstance = true
        config.arguments = arguments(profile: profile, port: port, spki: spki, url: url)
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: b.appURL, configuration: config)
    }

    /// Clears the profile's logins, cookies and cache. Refused while that browser window is open.
    static func resetProfile(_ b: LynkeiBrowser) throws {
        guard !isRunning(b) else { throw ResetError.open(b.name) }
        let dir = profileDirectory(b)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }

    enum ResetError: LocalizedError {
        case open(String)
        var errorDescription: String? {
            switch self { case .open(let name): return "Close the \(name) window Lynkei opened first." }
        }
    }

    /// Whether the browser Lynkei opened is still running (its profile is in a process's arguments).
    static func isRunning(_ b: LynkeiBrowser) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axww", "-o", "command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).contains("--user-data-dir=\(profileDirectory(b).path)")
    }
}

/// The Connect screen's card for web work: pick a browser, optionally a start page, and open it.
struct BrowserCard: View {
    @Environment(TrafficStore.self) private var traffic
    @State private var browsers: [LynkeiBrowser] = BrowserLauncher.installed()
    @AppStorage("browserChoice") private var choice = ""
    @AppStorage("browserStartURL") private var startURL = ""
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false

    private var selected: LynkeiBrowser? { browsers.first { $0.id == choice } ?? browsers.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 18))
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.tile))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                VStack(alignment: .leading, spacing: 2) {
                    Text("WEB BROWSER").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                    Text("A browser just for Lynkei").font(.system(size: 15, weight: .semibold))
                    Text("Its own window and profile").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            if browsers.isEmpty {
                Text("Install Chrome, Brave or Edge to use this. Safari always follows the Mac's proxy, so it cannot be given its own.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                Text("Everything it loads shows here, decrypted, localhost included. Your usual browser, the Mac's proxy and the keychain are not touched.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if browsers.count > 1 {
                        Picker("", selection: Binding(get: { selected?.id ?? "" }, set: { choice = $0 })) {
                            ForEach(browsers) { Text($0.name).tag($0.id) }
                        }
                        .labelsHidden().frame(width: 110)
                    }
                    TextField("Start page (optional), e.g. localhost:3000", text: $startURL)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12))
                        .onSubmit { launch() }
                }
                HStack(spacing: 8) {
                    Button(busy ? "Opening…" : "Open \(selected?.name ?? "browser")") { launch() }
                        .buttonStyle(.borderedProminent).tint(Theme.control).disabled(busy || selected == nil)
                    if let b = selected, BrowserLauncher.hasProfile(b) {
                        Button("Reset profile") { reset(b) }
                            .buttonStyle(PillButtonStyle())
                            .help("Signs out everywhere in this browser profile and clears its cookies and cache")
                    }
                }
                if let message {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(failed ? Theme.s5xx : Theme.s2xx)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.raised).cardShadow())
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }

    private func launch() {
        guard let b = selected else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await traffic.openBrowser(b, url: startURL)
                failed = false
                message = "\(b.name) is open. Its calls appear in the list as \(b.name == "Chrome" ? "Google Chrome" : b.name)."
            } catch {
                failed = true
                message = error.localizedDescription
            }
        }
    }

    private func reset(_ b: LynkeiBrowser) {
        do {
            try BrowserLauncher.resetProfile(b)
            failed = false
            message = "\(b.name) profile cleared."
        } catch {
            failed = true
            message = error.localizedDescription
        }
    }
}
