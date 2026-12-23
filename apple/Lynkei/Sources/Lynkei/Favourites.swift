import LynkeiKit
import SwiftUI

/// A named set of favourites ("Checkout", "Login"). Focusing a group lists only its calls.
struct FavGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// `FavItem.key` values.
    var items: [String] = []

    static func load() -> [FavGroup] {
        guard let data = UserDefaults.standard.data(forKey: "favGroups") else { return [] }
        return (try? JSONDecoder().decode([FavGroup].self, from: data)) ?? []
    }

    static func save(_ groups: [FavGroup]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(groups), forKey: "favGroups")
    }
}

/// One thing that can be a favourite.
enum FavItem: Hashable {
    case app(String), host(String), endpoint(String)

    var key: String {
        switch self {
        case .app(let v): return "app:" + v
        case .host(let v): return "host:" + v
        case .endpoint(let v): return "ep:" + v
        }
    }
}

extension TrafficStore {
    var activeGroup: FavGroup? { focusedGroup.flatMap { id in favGroups.first { $0.id == id } } }

    func isIn(_ group: FavGroup, _ t: FfiTransaction) -> Bool {
        let items = Set(group.items)
        return items.contains(FavItem.app(Analytics.appName(t)).key) || items.contains(FavItem.host(t.host).key)
            || items.contains(FavItem.endpoint(Analytics.endpointKey(t)).key)
    }

    /// Choosing something outside the focused group (from the sidebar) leaves the group.
    func leaveGroupUnlessItContains(_ match: (FfiTransaction) -> Bool) {
        if let g = activeGroup, !transactions.contains(where: { match($0) && isIn(g, $0) }) { focusedGroup = nil }
    }

    func newGroup(named name: String, with item: FavItem? = nil) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        favGroups.append(FavGroup(name: name, items: item.map { [$0.key] } ?? []))
    }

    func renameGroup(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = favGroups.firstIndex(where: { $0.id == id }) else { return }
        favGroups[i].name = name
    }

    func deleteGroup(_ id: UUID) {
        favGroups.removeAll { $0.id == id }
        if focusedGroup == id { focusedGroup = nil }
    }

    /// Puts a favourite in a group, or takes it out if it is already there.
    func toggle(_ item: FavItem, in id: UUID) {
        guard let i = favGroups.firstIndex(where: { $0.id == id }) else { return }
        if let at = favGroups[i].items.firstIndex(of: item.key) { favGroups[i].items.remove(at: at) } else { favGroups[i].items.append(item.key) }
    }

    /// Something that is no longer a favourite leaves its groups too.
    func forgetFromGroups(_ item: FavItem) {
        for i in favGroups.indices { favGroups[i].items.removeAll { $0 == item.key } }
    }
}

/// The sidebar's favourites: the groups first, then everything not in one.
struct FavouritesSection: View {
    @Environment(TrafficStore.self) private var store
    @State private var closed: Set<UUID> = []
    @State private var naming = false
    @State private var name = ""
    @State private var renaming: UUID?
    @State private var pending: FavItem?

    private var all: [FavItem] {
        store.favApps.sorted().map(FavItem.app) + store.favHosts.sorted().map(FavItem.host) + store.favEndpoints.sorted().map(FavItem.endpoint)
    }

    var body: some View {
        if store.hasFavourites || !store.favGroups.isEmpty {
            let items = all
            let grouped = Set(store.favGroups.flatMap(\.items))
            SidebarSection(title: "Favourites") {
                ForEach(store.favGroups) { g in
                    header(g)
                    if !closed.contains(g.id) {
                        let members = items.filter { g.items.contains($0.key) }
                        if members.isEmpty {
                            Text("Right-click a favourite to add it").font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.leading, 30)
                        }
                        ForEach(members, id: \.self) { row($0, in: g).padding(.leading, 14) }
                    }
                }
                ForEach(items.filter { !grouped.contains($0.key) }, id: \.self) { row($0, in: nil) }
            } accessory: {
                Button { start(renaming: nil, adding: nil, name: "") } label: {
                    Image(systemName: "folder.badge.plus").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain).help("New group")
            }
            .alert(renaming == nil ? "New group" : "Rename group", isPresented: $naming) {
                TextField("Name", text: $name)
                Button(renaming == nil ? "Create" : "Rename") {
                    if let id = renaming { store.renameGroup(id, to: name) } else { store.newGroup(named: name, with: pending) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func start(renaming id: UUID?, adding item: FavItem?, name: String) {
        renaming = id
        pending = item
        self.name = name
        naming = true
    }

    private func header(_ g: FavGroup) -> some View {
        let on = store.focusedGroup == g.id
        return HStack(spacing: 6) {
            Image(systemName: closed.contains(g.id) ? "chevron.right" : "chevron.down")
                .font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 14, height: 18)
                .contentShape(Rectangle())
                .onTapGesture { if closed.remove(g.id) == nil { closed.insert(g.id) } }
            Image(systemName: on ? "folder.fill" : "folder").font(.system(size: 11)).foregroundStyle(on ? Theme.link : Theme.muted)
            Text(g.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            Text(on ? "focused" : "\(g.items.count)")
                .font(.system(size: on ? 10.5 : 11, design: on ? .default : .monospaced)).foregroundStyle(on ? Theme.link : Theme.muted)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.selection : .clear))
        .contentShape(Rectangle())
        .onTapGesture { focus(on ? nil : g.id) }
        .help(on ? "Showing only this group's calls. Click to show everything." : "Click to show only this group's calls")
        .contextMenu {
            Button(on ? "Show everything" : "Show only this group") { focus(on ? nil : g.id) }
            Button("Rename…") { start(renaming: g.id, adding: nil, name: g.name) }
            Button("Delete group") { store.deleteGroup(g.id) }
        }
    }

    private func focus(_ id: UUID?) {
        store.endpointFilter = nil
        store.search = ""
        store.focusedGroup = id
    }

    @ViewBuilder private func row(_ item: FavItem, in group: FavGroup?) -> some View {
        Group {
            switch item {
            case .app(let app):
                line(selected: store.appFilter == app) {
                    Image(systemName: "app.dashed").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(width: 14)
                    Text(app).font(.system(size: 12.5)).lineLimit(1)
                } star: { store.toggleFavApp(app) } tap: { store.appFilter = store.appFilter == app ? nil : app }
            case .host(let host):
                line(selected: store.search == "host:\(host)") {
                    Image(systemName: "globe").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(width: 14)
                    Text(host).font(.system(size: 12.5)).lineLimit(1)
                } star: { store.toggleFavHost(host) } tap: { store.showHost(host) }
            case .endpoint(let key):
                let parts = key.split(separator: " ", maxSplits: 1).map(String.init)
                line(selected: store.endpointFilter == key) {
                    Text(parts.first ?? "").font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(methodColor(parts.first ?? ""))
                    Text(parts.count > 1 ? parts[1] : key).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.middle)
                } star: { store.toggleFavEndpoint(key) } tap: { store.showEndpoint(key) }
            }
        }
        .contextMenu {
            ForEach(store.favGroups) { g in
                Button("\(g.items.contains(item.key) ? "✓ " : "")\(g.name)") { store.toggle(item, in: g.id) }
            }
            if !store.favGroups.isEmpty { Divider() }
            Button("New group with this…") { start(renaming: nil, adding: item, name: "") }
            if let group { Button("Remove from “\(group.name)”") { store.toggle(item, in: group.id) } }
        }
    }

    private func line<C: View>(selected: Bool, @ViewBuilder label: () -> C, star: @escaping () -> Void, tap: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            label()
            Spacer(minLength: 0)
            StarButton(on: true, action: star)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Theme.selection : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
    }
}
