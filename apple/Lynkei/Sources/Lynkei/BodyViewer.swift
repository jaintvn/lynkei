import AppKit
import LynkeiKit
import SwiftUI

private let truncationMarker = "\n…[truncated]"

/// What the inspector knows about one side's body: its text (as large as Lynkei captured), whether
/// that is everything, and whether it is JSON.
@MainActor struct CapturedBody {
    let text: String?
    let size: UInt64
    let truncated: Bool

    init(tx: FfiTransaction, isRequest: Bool) {
        let raw = isRequest ? tx.requestBodyPreview : tx.responseBodyPreview
        size = isRequest ? tx.requestBodySize : tx.responseBodySize
        if let raw, raw.hasSuffix(truncationMarker) {
            text = String(raw.dropLast(truncationMarker.count))
            truncated = true
        } else {
            text = raw
            truncated = false
        }
    }

    /// The text to show: pretty-printed when it is JSON. Parsing a multi-megabyte body is slow, so
    /// the last result is kept and reused while the same body stays on screen.
    var display: String? { parsed?.text }
    var isJSON: Bool { parsed?.json ?? false }

    @MainActor private static var memo: (source: String, text: String, json: Bool)?

    @MainActor private var parsed: (text: String, json: Bool)? {
        guard let text else { return nil }
        if let m = Self.memo, m.source.utf8.count == text.utf8.count, m.source == text { return (m.text, m.json) }
        let doc = JSONDoc(text: text)
        let shown = doc != nil ? JSONFormat.pretty(text) : text
        Self.memo = (text, shown, doc != nil)
        return (shown, doc != nil)
    }
}

/// A picture found in a response: PNG, JPEG, GIF, WebP and the like from the captured bytes, SVG from
/// its text. Decoded once and kept while the same call stays on screen.
@MainActor enum ResponseImage {
    struct Picture {
        let image: NSImage
        let format: String
        let pixels: CGSize
        let bytes: Int
        let isSVG: Bool
    }

    private static var memo: (key: String, picture: Picture?)?

    static func of(_ tx: FfiTransaction) -> Picture? {
        let key = "\(tx.id)|\(tx.responseBodySize)|\(tx.responseImage?.utf8.count ?? 0)|\(tx.responseBodyPreview?.utf8.count ?? 0)"
        if let m = memo, m.key == key { return m.picture }
        let p = load(tx)
        memo = (key, p)
        return p
    }

    private static func mime(_ tx: FfiTransaction) -> String {
        (tx.responseHeaders.first { $0.name.lowercased() == "content-type" }?.value ?? "")
            .split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    private static func load(_ tx: FfiTransaction) -> Picture? {
        let type = mime(tx)
        if let b64 = tx.responseImage, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
            return Picture(image: img, format: format(of: data, mime: type), pixels: pixels(img), bytes: data.count, isSVG: false)
        }
        if type.contains("svg"), let text = tx.responseBodyPreview, !text.hasSuffix(truncationMarker),
           let data = text.data(using: .utf8), let img = NSImage(data: data) {
            return Picture(image: img, format: "SVG", pixels: img.size, bytes: data.count, isSVG: true)
        }
        return nil
    }

    private static func pixels(_ img: NSImage) -> CGSize {
        if let rep = img.representations.compactMap({ $0 as? NSBitmapImageRep }).max(by: { $0.pixelsWide < $1.pixelsWide }) {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return img.size
    }

    private static func format(of data: Data, mime: String) -> String {
        let b = [UInt8](data.prefix(12))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "PNG" }
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "JPEG" }
        if b.starts(with: [0x47, 0x49, 0x46]) { return "GIF" }
        if b.count >= 12, b[0...3] == [0x52, 0x49, 0x46, 0x46], b[8...11] == [0x57, 0x45, 0x42, 0x50] { return "WebP" }
        if b.starts(with: [0x42, 0x4D]) { return "BMP" }
        if b.starts(with: [0, 0, 1, 0]) { return "ICO" }
        if b.count >= 12, b[4...7] == [0x66, 0x74, 0x79, 0x70] { return "HEIC/AVIF" }
        let sub = mime.split(separator: "/").last.map(String.init) ?? ""
        return sub.isEmpty ? "Image" : sub.uppercased()
    }
}

/// An image response drawn on a checkerboard (so transparency shows), fitted to the panel or at its
/// real size, with copy and save.
struct ImagePreview: View {
    let picture: ResponseImage.Picture
    let tx: FfiTransaction
    @State private var fit = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if fit {
                    Image(nsImage: picture.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: picture.image)
                            .interpolation(.high)
                            .frame(width: max(picture.pixels.width, 1), height: max(picture.pixels.height, 1))
                            .padding(10)
                    }
                }
            }
            .frame(height: 320)
            .background(Checkerboard())
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line2))
            HStack(spacing: 8) {
                Button(fit ? "Actual size" : "Fit") { fit.toggle() }
                Button("Copy image") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([picture.image])
                }
                Button("Save…") { save() }
                Text("\(picture.format) · \(Int(picture.pixels.width)) × \(Int(picture.pixels.height))\(picture.isSVG ? "" : " px") · \(formatBytes(UInt64(picture.bytes)))")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }
            .buttonStyle(PillButtonStyle())
        }
    }

    private func save() {
        let panel = NSSavePanel()
        let name = tx.path.split(separator: "?").first.flatMap { $0.split(separator: "/").last }.map(String.init) ?? "image"
        let ext = picture.format.lowercased() == "jpeg" ? "jpg" : picture.format.lowercased()
        panel.nameFieldStringValue = name.contains(".") ? name : "\(name.isEmpty ? "image" : name).\(ext)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let b64 = tx.responseImage, let data = Data(base64Encoded: b64) {
            try? data.write(to: url)
        } else if let text = tx.responseBodyPreview {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Light and dark squares behind a picture, the usual way to show transparency.
private struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 10
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.20)))
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : s
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(white: 0.26)))
                    x += 2 * s
                }
                y += s
                row += 1
            }
        }
    }
}

/// The body in the inspector: the whole text, scrollable and selectable, with a button for the
/// full search-and-edit view. An image response is drawn instead (SVG also keeps its source).
struct BodyView: View {
    @Environment(\.colorScheme) private var scheme
    let tx: FfiTransaction
    let isRequest: Bool
    @Environment(TrafficStore.self) private var traffic: TrafficStore?
    @State private var showSheet = false
    @State private var showSource = false
    /// What was changed here, and which body it belongs to.
    @State private var edit: (key: String, text: String)?
    @State private var ruleDraft: RewriteDraft?
    @State private var composing: ComposeDraft?

    private var key: String { "\(tx.id)|\(isRequest)" }

    var body: some View {
        if !isRequest, let picture = ResponseImage.of(tx) {
            VStack(alignment: .leading, spacing: 8) {
                if picture.isSVG {
                    PillGroup(items: [false, true], title: { $0 ? "Source" : "Preview" }, selection: $showSource, height: 24)
                }
                if picture.isSVG && showSource { textBody } else { ImagePreview(picture: picture, tx: tx) }
            }
        } else {
            textBody
        }
    }

    private var textBody: some View {
        let captured = CapturedBody(tx: tx, isRequest: isRequest)
        return VStack(alignment: .leading, spacing: 8) {
            if let shown = captured.display {
                let editable = !captured.truncated && !GRPC.isGRPC(tx)
                let current = edit?.key == key ? edit!.text : shown
                let text = Binding(get: { current }, set: { edit = (key, $0) })
                JSONEditor(text: text, editable: editable) {
                    CodeText(text: text, editable: editable && captured.isJSON)
                        .well(10)
                }
                .frame(height: 320)
                .id(key)
                if current != shown { changes(from: shown, to: current) }
                HStack(spacing: 8) {
                    if !GRPC.isGRPC(tx) {
                        Button { showSheet = true } label: { Label("Search & edit…", systemImage: "magnifyingglass") }
                    }
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(current, forType: .string)
                    }
                    Text("\(formatBytes(captured.size))\(GRPC.isGRPC(tx) ? " · decoded gRPC, read-only" : (captured.isJSON ? " · JSON" : ""))")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
                    if captured.truncated {
                        Label("only the first part was captured", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.link)
                    }
                }
                .buttonStyle(PillButtonStyle())
            } else if captured.size > 0, let traffic, traffic.isTrimmed(tx.id) {
                // Past the memory limit this call's body was dropped from memory; it is read back from disk.
                let missing = traffic.missingOnDisk.contains(tx.id)
                Label(missing ? "\(formatBytes(captured.size)) body was removed to save memory and isn't in the history on disk"
                              : "Loading \(formatBytes(captured.size)) body from disk…",
                      systemImage: missing ? "externaldrive.badge.xmark" : "externaldrive")
                    .foregroundStyle(Theme.faint)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .well(10)
            } else {
                Text(captured.size == 0 ? "Empty" : "\(formatBytes(captured.size)) binary or not captured")
                    .foregroundStyle(Theme.faint)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .well(10)
            }
        }
        .sheet(isPresented: $showSheet) { BodySheet(tx: tx, isRequest: isRequest, edited: edit?.key == key ? edit?.text : nil) }
        .sheet(item: $ruleDraft) { RewriteView(draft: $0) }
        .sheet(item: $composing) { ComposeView(draft: $0) }
    }

    /// Shown once something was edited: what to do with the change.
    private func changes(from original: String, to edited: String) -> some View {
        HStack(spacing: 8) {
            Label("Edited", systemImage: "pencil").font(.system(size: 12)).foregroundStyle(Theme.link)
            Spacer(minLength: 0)
            Button("Revert") { edit = nil }
            if isRequest {
                Button("Send edited…") {
                    var d = ComposeDraft(copying: tx)
                    d.body = edited
                    d.bodyWarning = nil
                    composing = d
                }
            }
            Button("Keep as a modify rule…") {
                ruleDraft = RewriteDraft(editing: isRequest, of: tx, from: original, to: edited)
            }
            .help("Opens the Modify editor with these changes, so they apply every time this call is made")
        }
        .buttonStyle(PillButtonStyle())
        .padding(scheme == .light ? EdgeInsets(top: 9, leading: 11, bottom: 9, trailing: 11) : EdgeInsets())
        .background { if scheme == .light { RoundedRectangle(cornerRadius: 9).fill(Theme.selection).strokeBorder(Theme.selectionLine) } }
    }
}

extension RewriteDraft {
    /// A modify rule that makes the same changes to this call's body every time.
    init(editing isRequest: Bool, of tx: FfiTransaction, from original: String, to edited: String) {
        self.init(copying: tx)
        let i = isRequest ? 0 : 1
        sides[i].steps = bodyChangeSteps(original: original, edited: edited)
        startTab = i
        name = "Edit \(isRequest ? "request" : "response") of \(tx.host)\(path)"
    }
}

/// The whole body in a large window: search with highlights, edit by hand or field by field, and
/// keep the edit as a rewrite rule.
struct BodySheet: View {
    @Environment(\.dismiss) private var dismiss
    let tx: FfiTransaction
    let isRequest: Bool

    private let captured: CapturedBody
    private let original: String
    @State private var text: String
    @State private var mode: String
    @State private var query = ""
    @State private var matches = 0
    @State private var current = 0
    @State private var editing = false
    @State private var ruleDraft: RewriteDraft?

    init(tx: FfiTransaction, isRequest: Bool, edited: String? = nil) {
        self.tx = tx
        self.isRequest = isRequest
        let c = CapturedBody(tx: tx, isRequest: isRequest)
        captured = c
        original = c.display ?? ""
        _text = State(initialValue: edited ?? c.display ?? "")
        _mode = State(initialValue: c.isJSON ? "Tree" : "Text")
    }

    private var changed: Bool {
        guard text != original else { return false }
        if let a = JSONValue.parse(original), let b = JSONValue.parse(text) { return a != b }
        return true
    }
    private var canEdit: Bool { !captured.truncated }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(isRequest ? "Request" : "Response") body").font(.system(size: 16, weight: .semibold))
                Text("\(tx.method) \(tx.host)\(tx.path.split(separator: "?").first.map { String($0) } ?? "")")
                    .font(Theme.mono).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            toolbar
            if captured.truncated {
                Label("Lynkei kept only the first part of this body, so editing is off.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Theme.link)
            }
            Group {
                if mode == "Tree" { JSONTreeView(text: $text, editable: canEdit, query: query) } else {
                    CodeText(text: $text, editable: editing && canEdit, query: query, current: current) { matches = $0 }
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised).cardShadow())
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(editing ? Theme.accent.opacity(0.6) : Theme.line2))
                }
            }
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(18)
        .frame(width: 920, height: 700)
        .background(Theme.panel)
        .sheet(item: $ruleDraft) { RewriteView(draft: $0) }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            if captured.isJSON {
                Picker("", selection: $mode) {
                    Text("Tree").tag("Tree")
                    Text("Text").tag("Text")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 140)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField(mode == "Tree" ? "Filter by name or value" : "Search in the body", text: $query)
                    .textFieldStyle(.plain).font(Theme.mono)
                    .onSubmit { current += 1 }
                    .onChange(of: query) { current = 0 }
                if mode == "Text", !query.isEmpty {
                    Text(matches == 0 ? "no matches" : "\((current % max(matches, 1) + max(matches, 1)) % max(matches, 1) + 1) of \(matches)")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                    Button { current -= 1 } label: { Image(systemName: "chevron.up") }.disabled(matches == 0)
                    Button { current += 1 } label: { Image(systemName: "chevron.down") }.disabled(matches == 0)
                }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised).cardShadow())
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line2))
            Spacer(minLength: 4)
            if mode == "Text" {
                Toggle("Edit", isOn: $editing).toggleStyle(.switch).tint(Theme.control).controlSize(.small).disabled(!canEdit)
                Button("Format") { format() }.disabled(!canEdit || !editing)
            }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .buttonStyle(PillButtonStyle())
    }

    private func format() {
        if JSONValue.parse(text) != nil { text = JSONFormat.pretty(text) }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if changed {
                let steps = bodyChangeSteps(original: original, edited: text)
                Label("\(steps.count == 1 && steps[0].kind == "set_body" ? "Whole body replaced" : "\(steps.count) field\(steps.count == 1 ? "" : "s") changed")", systemImage: "pencil")
                    .font(.system(size: 12)).foregroundStyle(Theme.link)
            } else {
                Text(editing || mode == "Tree" ? "Nothing changed yet." : "Turn on Edit to change the text by hand, or use Tree to change keys and values one by one.")
                    .font(.system(size: 12)).foregroundStyle(Theme.faint)
            }
            Spacer()
            Button("Revert") { text = original }.disabled(!changed)
            Button("Keep as a modify rule…") { startRule() }
                .buttonStyle(.borderedProminent).tint(Theme.control).disabled(!changed)
                .help("Opens the Modify editor with these changes, so they apply every time this call is made")
        }
    }

    private func startRule() {
        ruleDraft = RewriteDraft(editing: isRequest, of: tx, from: original, to: text)
    }
}
