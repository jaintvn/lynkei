import AppKit
import LynkeiKit
import SwiftUI
import UniformTypeIdentifiers

/// What changed between two captures of the same flow (two app builds, or before and after a change).
/// The work is done by the engine; this screen picks the two sides and shows the report.
struct CompareReport: Decodable {
    struct Stats: Decodable {
        var calls: Int
        var statuses: [String: Int]
        var errors: Int
        var p50Ms: UInt64
        var avgResponseBytes: UInt64
    }
    struct Finding: Decodable, Identifiable {
        var severity: String
        var kind: String
        var message: String
        var id: String { kind + message }
    }
    struct Endpoint: Decodable, Identifiable {
        var key: String
        var method: String
        var host: String
        var path: String
        var change: String
        var a: Stats?
        var b: Stats?
        var findings: [Finding]
        var id: String { key }
        var worst: String? {
            if findings.contains(where: { $0.severity == "breaking" }) { return "breaking" }
            if findings.contains(where: { $0.severity == "warning" }) { return "warning" }
            return findings.isEmpty ? nil : "info"
        }
    }
    struct Summary: Decodable {
        var endpointsA: Int
        var endpointsB: Int
        var added: Int
        var removed: Int
        var changed: Int
        var same: Int
        var breaking: Int
        var warnings: Int
    }
    var aLabel: String
    var bLabel: String
    var aCalls: Int
    var bCalls: Int
    var summary: Summary
    var endpoints: [Endpoint]

    /// A plain-text copy of the findings, for a bug report or a chat message.
    func text() -> String {
        var out = "\(aLabel) → \(bLabel)\n\(summary.breaking) breaking · \(summary.warnings) warnings · \(summary.added) new · \(summary.removed) gone · \(summary.same) unchanged\n"
        for e in endpoints where !e.findings.isEmpty {
            out += "\n[\((e.worst ?? "info").uppercased())] \(e.key)\n"
            for f in e.findings { out += "  - \(f.message)\n" }
        }
        return out
    }
}

@MainActor
@Observable
final class CompareModel {
    enum Source: Equatable { case current, file(URL) }

    var before: Source = .current
    var after: Source = .current
    var beforeCalls: [FfiTransaction] = []
    var afterCalls: [FfiTransaction] = []
    var beforeError: String?
    var afterError: String?
    var ignoreHost = false
    var showUnchanged = false
    var working = false
    var report: CompareReport?
    var error: String?

    func choose(_ side: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [SessionIO.type, .json, UTType(filenameExtension: "har") ?? .json]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a .lynkei session (File → Share Session) or a HAR file"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, side: side)
    }

    var recents: [URL] = RecentSessions.list()

    func refreshRecents() { recents = RecentSessions.list() }

    func load(_ url: URL, side: Bool) {
        do {
            let calls = try loadCaptureFile(path: url.path)
            if side { before = .file(url); beforeCalls = calls; beforeError = nil } else { after = .file(url); afterCalls = calls; afterError = nil }
        } catch {
            let message = "\(error)"
            if side { beforeError = message } else { afterError = message }
        }
        report = nil
    }

    func useCurrent(_ side: Bool) {
        if side { before = .current; beforeCalls = []; beforeError = nil } else { after = .current; afterCalls = []; afterError = nil }
        report = nil
    }

    func label(_ s: Source) -> String {
        switch s {
        case .current: "Current traffic"
        case .file(let u): u.deletingPathExtension().lastPathComponent
        }
    }

    func calls(_ s: Source, current: [FfiTransaction], loaded: [FfiTransaction]) -> [FfiTransaction] {
        if case .current = s { return current }
        return loaded
    }

    func run(current: [FfiTransaction]) {
        let a = calls(before, current: current, loaded: beforeCalls), b = calls(after, current: current, loaded: afterCalls)
        let la = label(before), lb = label(after), ignore = ignoreHost
        working = true
        error = nil
        Task {
            let json = await Task.detached { compareCaptures(a: a, b: b, aLabel: la, bLabel: lb, ignoreHost: ignore) }.value
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            do { report = try decoder.decode(CompareReport.self, from: Data(json.utf8)) } catch { self.error = "Could not read the comparison: \(error)" }
            working = false
        }
    }
}

struct CompareView: View {
    @Environment(TrafficStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var model = CompareModel()

    private func recentRow(_ url: URL) -> some View {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return HStack(spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(Theme.faint)
            Text(url.deletingPathExtension().lastPathComponent).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            if let modified { Text(modified, style: .relative).font(.system(size: 11.5)).foregroundStyle(Theme.faint).lineLimit(1) }
            Spacer()
            Button("Use as Before") { model.load(url, side: true) }.buttonStyle(PillButtonStyle())
            Button("Use as After") { model.load(url, side: false) }.buttonStyle(PillButtonStyle())
        }
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("RECENT SESSIONS").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
            ForEach(model.recents.prefix(6), id: \.path) { recentRow($0) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel).cardShadow())
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Compare two builds").font(.system(size: 18, weight: .semibold))
                    Text("Record the same flow on the old and the new build, then see what changed: calls that now fail, fields that disappeared, slower or bigger responses. Values are not compared, only what the server does.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
            }
            .padding(20)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 12) {
                        side("Before (old build)", source: model.before, error: model.beforeError, count: model.beforeCalls.count, isBefore: true)
                        Image(systemName: "arrow.right").foregroundStyle(Theme.faint).padding(.top, 34)
                        side("After (new build)", source: model.after, error: model.afterError, count: model.afterCalls.count, isBefore: false)
                    }
                    if !model.recents.isEmpty { recents }
                    HStack(spacing: 14) {
                        Toggle("Match by path only (staging vs production)", isOn: $model.ignoreHost).toggleStyle(.switch).tint(Theme.control).controlSize(.small).font(.system(size: 12))
                        Spacer()
                        Button(model.working ? "Comparing…" : "Compare") { model.run(current: store.transactions) }
                            .buttonStyle(PillButtonStyle()).disabled(model.working || !ready)
                    }
                    if let e = model.error { Text(e).font(.system(size: 12)).foregroundStyle(Theme.s5xx) }
                    if let r = model.report { results(r) } else { tip }
                }
                .padding(20)
            }
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 560, idealHeight: 680)
        .background(Theme.bg)
        .onAppear { model.refreshRecents() }
    }

    private var ready: Bool {
        func has(_ s: CompareModel.Source, _ loaded: [FfiTransaction]) -> Bool {
            if case .current = s { return !store.transactions.isEmpty }
            return !loaded.isEmpty
        }
        return has(model.before, model.beforeCalls) && has(model.after, model.afterCalls)
    }

    private var tip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How to use it").font(.system(size: 12.5, weight: .semibold))
            Text("1. With the old build running, use the flow, then File → Share Session… to save it.\n2. Clear the list, install the new build and use the same flow.\n3. Choose the saved file as Before, keep Current traffic as After, and press Compare.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel).cardShadow())
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    private func side(_ title: String, source: CompareModel.Source, error: String?, count: Int, isBefore: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
            Text(model.label(source)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Text({ if case .current = source { return "\(store.transactions.count) calls in the list now" }; return "\(count) calls" }())
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
            if let error { Text(error).font(.system(size: 11.5)).foregroundStyle(Theme.s5xx) }
            HStack(spacing: 8) {
                Button("Choose file…") { model.choose(isBefore) }.buttonStyle(PillButtonStyle())
                if case .file = source { Button("Use current traffic") { model.useCurrent(isBefore) }.buttonStyle(PillButtonStyle()) }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel).cardShadow())
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }

    // MARK: Results

    @ViewBuilder
    private func results(_ r: CompareReport) -> some View {
        let s = r.summary
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                chip("\(s.breaking) breaking", Theme.s5xx, on: s.breaking > 0)
                chip("\(s.warnings) warnings", Theme.s4xx, on: s.warnings > 0)
                chip("\(s.added) new", Theme.s2xx, on: s.added > 0)
                chip("\(s.removed) gone", Theme.s3xx, on: s.removed > 0)
                chip("\(s.same) unchanged", Theme.faint, on: true)
                Spacer()
                Toggle("Show unchanged", isOn: $model.showUnchanged).toggleStyle(.switch).tint(Theme.control).controlSize(.small).font(.system(size: 12))
                Button("Copy report") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(r.text(), forType: .string)
                }.buttonStyle(PillButtonStyle())
            }
            Text("\(r.aLabel): \(r.aCalls) calls in \(s.endpointsA) endpoints  →  \(r.bLabel): \(r.bCalls) calls in \(s.endpointsB) endpoints")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
            let shown = r.endpoints.filter { model.showUnchanged || !$0.findings.isEmpty }
            if shown.isEmpty {
                Text("No differences found. The two captures behave the same.").font(.system(size: 13)).foregroundStyle(Theme.s2xx)
            }
            VStack(spacing: 8) { ForEach(shown) { endpointRow($0) } }
        }
    }

    private func chip(_ text: String, _ color: Color, on: Bool) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(on ? color : Theme.faint)
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(on ? color.tint : Theme.s3xx.tint))
    }

    private func endpointRow(_ e: CompareReport.Endpoint) -> some View {
        let color = severityColor(e.worst)
        return HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(color.solid).frame(width: 3)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(e.method).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Theme.link)
                    Text(e.path).font(.system(size: 12.5, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if !e.host.isEmpty { Text(e.host).font(.system(size: 11.5)).foregroundStyle(Theme.faint).lineLimit(1) }
                }
                if e.findings.isEmpty {
                    Text("Same").font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                }
                ForEach(e.findings) { f in
                    HStack(alignment: .top, spacing: 7) {
                        Text(f.severity == "breaking" ? "✗" : (f.severity == "warning" ? "!" : "·")).fontWeight(.bold)
                            .foregroundStyle(severityColor(f.severity)).frame(width: 10)
                        Text(f.message).foregroundStyle(Theme.fg).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel).cardShadow())
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
    }

    private func severityColor(_ s: String?) -> Color {
        switch s {
        case "breaking": Theme.s5xx
        case "warning": Theme.s4xx
        case "info": Theme.accent
        default: Theme.line2
        }
    }
}
