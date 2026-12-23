import AppKit
import SwiftUI

/// One visible line of the tree.
private struct TreeRow: Identifiable {
    var id: [Int] { path }
    let path: [Int]
    let name: String
    let hasKey: Bool
    let value: JSONValue
    let open: Bool
}

private enum TreeAction {
    case toggle, expandBelow, collapseBelow, add, duplicate, remove, copyValue, copyPath
    case rename(String)
    case set(JSONValue)
}

/// JSON as Charles shows it: a Name and a Value column, objects and arrays that open and close, and
/// every key and value in its own box to edit.
struct JSONTreeView: View {
    @Binding var text: String
    var editable = true
    var query = ""

    @State private var doc: JSONValue?
    @State private var shownText: String?
    @State private var open: Set<[Int]> = []
    /// Bumped when rows move, so a box never keeps what was typed for the row that was there before.
    @State private var generation = 0

    private let limit = 4000

    var body: some View {
        Group {
            if let doc {
                content(doc)
            } else {
                Text(shownText == nil ? "" : "Not valid JSON. Fix it in the Text view.")
                    .font(.system(size: 12)).foregroundStyle(Theme.s5xx)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.lightLine))
        .onAppear(perform: load)
        .onChange(of: text) { load() }
    }

    private func load() {
        guard text != shownText else { return }
        let first = doc == nil
        doc = JSONValue.parse(text)
        shownText = text
        generation &+= 1
        if first, let doc {
            // A small body opens fully, a large one only at the top.
            var all: Set<[Int]> = []
            var count = 0
            Self.containers(doc, [], into: &all, count: &count, max: 300)
            open = count < 300 ? all : [[]]
        }
    }

    private static func containers(_ v: JSONValue, _ path: [Int], into set: inout Set<[Int]>, count: inout Int, max: Int) {
        count += 1
        guard v.isContainer, count < max else { return }
        set.insert(path)
        for (i, c) in v.children.enumerated() {
            if count >= max { return }
            containers(c.value, path + [i], into: &set, count: &count, max: max)
        }
    }

    private func rows(_ doc: JSONValue) -> [TreeRow] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var out: [TreeRow] = []
        /// Adds the row and what is under it; returns whether the search matched any of it.
        @discardableResult
        func walk(_ v: JSONValue, _ path: [Int], _ name: String, _ hasKey: Bool, _ inside: Bool) -> Bool {
            guard out.count < limit else { return false }
            let own = !q.isEmpty && (hasKey && name.lowercased().contains(q) || !v.isContainer && v.display.lowercased().contains(q))
            let isOpen = v.isContainer && (!q.isEmpty || open.contains(path))
            let at = out.count
            out.append(TreeRow(path: path, name: name, hasKey: hasKey, value: v, open: isOpen))
            var found = own
            if isOpen {
                let keys: Bool = { if case .object = v { return true } else { return false } }()
                for (i, c) in v.children.enumerated() where walk(c.value, path + [i], c.name, keys, inside || own) { found = true }
            }
            if !q.isEmpty, !found, !inside, !path.isEmpty { out.removeSubrange(at...) }
            return found
        }
        walk(doc, [], "JSON", false, false)
        return out
    }

    private func content(_ doc: JSONValue) -> some View {
        let shown = rows(doc)
        return GeometryReader { geo in
            let nameWidth = max(130, min(360, geo.size.width * 0.42))
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Name").frame(width: nameWidth, alignment: .leading)
                    Text("Value")
                    Spacer(minLength: 0)
                    Button { expand([]) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("Expand all")
                    Button { open = [[]] } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }.help("Collapse all")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                .padding(.horizontal, 10).frame(height: 26)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line2).frame(height: 1) }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { row in
                            TreeRowView(row: row, editable: editable, nameWidth: nameWidth) { perform($0, row) }
                                .id("\(generation)|\(row.path)")
                        }
                        if shown.count >= limit {
                            Text("Showing the first \(limit) lines. Collapse something, search, or use the Text view.")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.faint).padding(10)
                        }
                    }
                }
            }
        }
    }

    private func expand(_ path: [Int]) {
        guard let node = doc?[path[...]] else { return }
        var set: Set<[Int]> = []
        var count = 0
        Self.containers(node, path, into: &set, count: &count, max: limit)
        open.formUnion(set)
    }

    private func perform(_ action: TreeAction, _ row: TreeRow) {
        switch action {
        case .toggle:
            if open.remove(row.path) == nil { open.insert(row.path) }
        case .expandBelow: expand(row.path)
        case .collapseBelow: open = open.filter { !$0.starts(with: row.path) }
        case .copyValue: copy(row.value.isContainer ? row.value.pretty : row.value.display)
        case .copyPath: copy(doc?.pathString(row.path) ?? "$")
        case .add:
            open.insert(row.path)
            change(moves: true) { $0.append(to: row.path) }
        case .duplicate:
            shift(at: row.path, by: 1)
            change(moves: true) { $0.duplicate(row.path) }
        case .remove:
            shift(at: row.path, by: -1)
            change(moves: true) { $0.remove(row.path) }
        case .rename(let key): change(moves: false) { $0.rename(row.path, to: key) }
        case .set(let value): change(moves: false) { $0.update(row.path[...]) { $0 = value } }
        }
    }

    /// Rows after a removed or duplicated one move up or down; what was open stays open.
    private func shift(at path: [Int], by step: Int) {
        guard let at = path.last else { return }
        let level = path.count - 1
        open = Set(open.compactMap { p -> [Int]? in
            guard p.count > level, p.starts(with: path.dropLast()) else { return p }
            if step < 0, p[level] == at { return nil }
            guard p[level] > at else { return p }
            var moved = p
            moved[level] += step
            return moved
        })
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func change(moves: Bool, _ edit: (inout JSONValue) -> Void) {
        guard editable, var d = doc else { return }
        edit(&d)
        doc = d
        if moves { generation &+= 1 }
        let out = d.pretty
        shownText = out
        text = out
    }
}

private struct TreeRowView: View {
    let row: TreeRow
    let editable: Bool
    let nameWidth: CGFloat
    let act: (TreeAction) -> Void

    @State private var keyDraft: String?
    @State private var valueDraft: String?
    @State private var startedAsString = false
    @State private var hovering = false
    @FocusState private var focus: Field?

    private enum Field { case key, value }
    private var indent: CGFloat { CGFloat(min(row.path.count, 14)) * 14 }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                Color.clear.frame(width: indent, height: 1)
                if row.value.isContainer {
                    Button { act(.toggle) } label: {
                        Image(systemName: row.open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.muted)
                            .frame(width: 14, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 14, height: 1)
                }
                if row.hasKey, editable {
                    box($keyDraft, shown: row.name, field: .key, color: Theme.treeKey) { act(.rename($0)) }
                } else {
                    Text(row.name).font(Theme.mono).foregroundStyle(row.hasKey ? Theme.treeKey : Theme.muted).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: nameWidth, alignment: .leading)

            if row.value.isContainer {
                Text(row.value.display).font(Theme.mono).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { act(.toggle) }
            } else if editable {
                box($valueDraft, shown: row.value.display, field: .value, color: color) {
                    act(.set(JSONValue.typed($0, wasString: startedAsString)))
                }
            } else {
                Text(row.value.display).font(Theme.mono).foregroundStyle(color).lineLimit(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if editable {
                HStack(spacing: 6) {
                    if row.value.isContainer {
                        Button { act(.add) } label: { Image(systemName: "plus.circle") }.help("Add a field or item")
                    }
                    if !row.path.isEmpty {
                        Button { act(.remove) } label: { Image(systemName: "minus.circle") }.help("Remove")
                    }
                }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.muted)
                .frame(width: 34, alignment: .trailing)
                .opacity(hovering || focus != nil ? 1 : 0.35)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 2)
        .background(hovering ? Theme.hoverRow : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onChange(of: focus) { if focus != .key { keyDraft = nil }; if focus != .value { valueDraft = nil } }
        .contextMenu {
            Button("Copy value") { act(.copyValue) }
            Button("Copy path") { act(.copyPath) }
            if row.value.isContainer {
                Divider()
                Button("Expand all below") { act(.expandBelow) }
                Button("Collapse all below") { act(.collapseBelow) }
            }
            if editable {
                Divider()
                if row.value.isContainer { Button("Add field or item") { act(.add) } }
                if !row.path.isEmpty {
                    Button("Duplicate") { act(.duplicate) }
                    Button("Delete") { act(.remove) }
                }
                Menu("Change type") {
                    Button("String") { act(.set(.string(row.value.isContainer ? "" : row.value.display))) }
                    Button("Number") { act(.set(.number(Double(row.value.display) != nil ? JSONValue.parse(row.value.display)?.display ?? "0" : "0"))) }
                    Button("Boolean") { act(.set(.bool(row.value.display == "true"))) }
                    Button("Null") { act(.set(.null)) }
                    Button("Object") { act(.set(.object([]))) }
                    Button("Array") { act(.set(.array([]))) }
                }
            }
        }
    }

    private var color: Color {
        switch row.value {
        case .string: return Theme.s2xx
        case .number: return Theme.treeNum
        case .bool: return Theme.treeBool
        default: return Theme.faint
        }
    }

    /// A text box that shows the value until it is typed in.
    private func box(_ draft: Binding<String?>, shown: String, field: Field, color: Color, commit: @escaping (String) -> Void) -> some View {
        TextField("", text: Binding(
            get: { draft.wrappedValue ?? shown },
            set: { new in
                guard new != (draft.wrappedValue ?? shown) else { return }
                if draft.wrappedValue == nil, field == .value { if case .string = row.value { startedAsString = true } else { startedAsString = false } }
                draft.wrappedValue = new
                commit(new)
            }))
        .textFieldStyle(.plain)
        .font(Theme.mono)
        .foregroundStyle(color)
        .focused($focus, equals: field)
        .padding(.horizontal, 6).frame(height: 21)
        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(focus == field ? Theme.accent : Theme.line2))
        .ring(Theme.focusRing, radius: 5, on: focus == field)
    }
}

/// A body editor with a Tree and a Text side when the body is JSON; just the text otherwise.
struct JSONEditor<TextSide: View>: View {
    @Binding var text: String
    var editable = true
    @ViewBuilder var textSide: TextSide

    @AppStorage("jsonView") private var mode = "Tree"
    @State private var isJSON = false
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isJSON {
                PillGroup(items: ["Tree", "Text"], title: { $0 }, selection: $mode, height: 22, fontSize: 11.5)
            }
            if isJSON && mode == "Tree" {
                JSONTreeView(text: $text, editable: editable)
            } else {
                textSide
            }
        }
        .onAppear { check() }
        .onChange(of: text) { check() }
    }

    private func check() {
        // While typing in the Text side the side stays put; only the switch comes and goes.
        let first = text.unicodeScalars.first { !CharacterSet.whitespacesAndNewlines.contains($0) }
        guard first == "{" || first == "[" else { isJSON = false; return }
        isJSON = JSONValue.parse(text) != nil
    }
}
