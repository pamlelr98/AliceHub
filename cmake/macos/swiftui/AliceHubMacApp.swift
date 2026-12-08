// iPad-inspired adaptation of ios/App/LauncherView.swift, GameDetailView.swift
// and HubTheme.swift. The existing C backend handles game and save operations.
import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard MacLibrary.activeSession else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "AliceHub is busy"
        alert.informativeText = "Finish the current game or close the classic management window before quitting."
        alert.addButton(withTitle: "OK")
        alert.runModal()
        return .terminateCancel
    }
}
@main @MainActor
struct AliceHubMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    @StateObject private var library = MacLibrary()
    var body: some Scene {
        WindowGroup("AliceHub") {
            MacLauncher(library: library).frame(minWidth: 760, minHeight: 480)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import game…") { library.chooseImport() }
                    .keyboardShortcut("o", modifiers: [.command]).disabled(library.busy)
            }
            CommandGroup(after: .sidebar) {
                Button("Refresh Library") { library.refresh() }
                    .keyboardShortcut("r", modifiers: [.command]).disabled(library.busy)
            }
        }
    }
}
private enum LibraryFilter: String, CaseIterable {
    case all, favorites, system3, xsystem35, xsystem4
    var title: String {
        switch self {
        case .all: return "All games"
        case .favorites: return "Favorites"
        case .system3: return "System 1–3"
        case .xsystem35: return "System 3.5–3.9"
        case .xsystem4: return "System 4"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .favorites: return "star"
        default: return "gamecontroller"
        }
    }
}
private struct MacTheme {
    let background, surface, variant, primary, onPrimary: Color
    static let names = ["Indigo", "Sakura", "Ocean", "Forest", "Amber", "Violet", "Custom"]
    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static func make(_ name: String, dark: Bool, custom: String) -> MacTheme {
        let values: [UInt32]
        switch (name, dark) {
        case ("Sakura", true): values = [0x140F12, 0x1F181C, 0x2D2228, 0xFFAFD0, 0x5E0D34]
        case ("Sakura", false): values = [0xFAF2F5, 0xFFFFFF, 0xF4E6EC, 0xC43E78, 0xFFFFFF]
        case ("Ocean", true): values = [0x0D1318, 0x161F27, 0x212E3A, 0x8AD0FF, 0x00344F]
        case ("Ocean", false): values = [0xF0F6FA, 0xFFFFFF, 0xE3EEF5, 0x0277BD, 0xFFFFFF]
        case ("Forest", true): values = [0x0E1411, 0x17201B, 0x223029, 0x8EDDB5, 0x003822]
        case ("Forest", false): values = [0xF1F7F4, 0xFFFFFF, 0xE3EFE9, 0x287A56, 0xFFFFFF]
        case ("Amber", true): values = [0x15120D, 0x201B14, 0x30271C, 0xFFB95C, 0x482900]
        case ("Amber", false): values = [0xFAF5EE, 0xFFFFFF, 0xF3E9DC, 0xA66000, 0xFFFFFF]
        case ("Violet", true): values = [0x120F17, 0x1C1824, 0x292336, 0xD2BCFF, 0x3A1970]
        case ("Violet", false): values = [0xF5F2FA, 0xFFFFFF, 0xECE5F6, 0x6E46B8, 0xFFFFFF]
        case (_, true): values = [0x0E1014, 0x181B21, 0x242832, 0xA9B6FF, 0x0F1A5C]
        default: values = [0xF3F4F8, 0xFFFFFF, 0xECEEF5, 0x3F51B5, 0xFFFFFF]
        }
        let cleaned = custom.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        let accent = name == "Custom" && cleaned.count == 6 ? UInt32(cleaned, radix: 16) : nil
        return MacTheme(background: color(values[0]), surface: color(values[1]), variant: color(values[2]),
                        primary: color(accent ?? values[3]), onPrimary: color(values[4]))
    }
}
private struct MacArtwork: View {
    let game: MacGame
    let theme: MacTheme
    var size: CGFloat = 64
    private static let cache = NSCache<NSString, NSImage>()
    private var image: NSImage? {
        guard let path = game.artworkPath else { return nil }
        if let cached = Self.cache.object(forKey: path as NSString) { return cached }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        Self.cache.countLimit = 128
        Self.cache.setObject(image, forKey: path as NSString)
        return image
    }
    var body: some View {
        ZStack {
            theme.variant
            if let image = image { Image(nsImage: image).resizable().scaledToFit().padding(3) }
            else { Image(systemName: "gamecontroller.fill").font(.system(size: size * 0.38)).foregroundColor(theme.primary) }
        }.frame(width: size, height: size)
         .clipShape(RoundedRectangle(cornerRadius: size * 0.24)).accessibilityHidden(true)
    }
}
@MainActor
private struct MacLauncher: View {
    @ObservedObject var library: MacLibrary
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("macos.palette") private var palette = "Indigo"
    @AppStorage("macos.appearance") private var appearance = "System"
    @AppStorage("macos.customAccent") private var customAccent = "#D84374"
    @AppStorage("macos.favoriteIDs") private var favoritesJSON = "[]"
    @AppStorage("macos.sort") private var sort = "Name"
    @State private var filter = LibraryFilter.all
    @State private var query = ""
    @State private var selectedID: String?
    @State private var settingsPresented = false
    @State private var management: NativeManagement?
    @State private var dropTarget = false
    @State private var dropURL: URL?
    private var theme: MacTheme { MacTheme.make(palette, dark: colorScheme == .dark, custom: customAccent) }
    private var favorites: Set<String> {
        Set((try? JSONDecoder().decode([String].self, from: Data(favoritesJSON.utf8))) ?? [])
    }
    private var selected: MacGame? { library.games.first { $0.id == selectedID } }
    private var visibleGames: [MacGame] {
        library.games.filter { game in
            let match = filter == .all || (filter == .favorites ? favorites.contains(game.id) : game.engine == filter.rawValue)
            return match && (query.isEmpty || game.name.localizedCaseInsensitiveContains(query))
        }.sorted { a, b in
            if sort == "Engine", a.engine != b.engine { return a.engine < b.engine }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    private func toggleFavorite(_ game: MacGame) {
        var next = favorites
        if next.contains(game.id) { next.remove(game.id) } else { next.insert(game.id) }
        if let encoded = try? JSONEncoder().encode(next.sorted()), let value = String(data: encoded, encoding: .utf8) {
            favoritesJSON = value
        }
    }
    var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 175, idealWidth: 210, maxWidth: 270)
            VStack(spacing: 0) {
                if let game = selected { detail(game) } else { home }
                Divider()
                HStack(spacing: 10) {
                    if library.busy {
                        ProgressView().controlSize(.small)
                        Text(library.status).font(.callout).foregroundColor(.secondary)
                    } else { Text(library.notice.isEmpty ? "\(library.games.count) installed games" : library.notice).font(.callout).foregroundColor(.secondary) }
                    Spacer()
                    Button { library.chooseImport() } label: {
                        Label("Import game", systemImage: "plus")
                    }.buttonStyle(.borderedProminent).disabled(library.busy)
                }.padding(14)
            }.frame(minWidth: 500).background(theme.background)
        }
        .background(theme.background).tint(theme.primary)
        .preferredColorScheme(appearance == "Dark" ? .dark : appearance == "Light" ? .light : nil)
        .toolbar {
            ToolbarItemGroup {
                Button { library.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(library.busy)
                Button { settingsPresented = true } label: { Label("Settings", systemImage: "gearshape") }.disabled(library.busy)
            }
        }
        .sheet(isPresented: $settingsPresented) { settings }
        .sheet(item: $management) { item in
            NativeManagementView(library: library, selection: item)
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTarget) { providers in
            guard !library.busy, providers.count == 1, let provider = providers.first else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data = data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else { return }
                DispatchQueue.main.async { dropURL = url }
            }
            return true
        }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(dropTarget ? theme.primary : Color.clear, lineWidth: 3).allowsHitTesting(false))
        .confirmationDialog("Import dropped game?", isPresented: Binding(get: { dropURL != nil }, set: { if !$0 { dropURL = nil } }), titleVisibility: .visible) {
            Button("Import") { if let url = dropURL { library.importGame(url); dropURL = nil } }
            Button("Cancel", role: .cancel) { dropURL = nil }
        } message: { Text(dropURL?.lastPathComponent ?? "") }
        .alert("AliceHub", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK", role: .cancel) { library.error = nil }
        } message: { Text(library.error ?? "") }
        .task { if library.root.isEmpty { library.refresh() } }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("AliceHub", systemImage: "gamecontroller.fill").font(.title2.bold())
                .foregroundColor(theme.primary).padding(.bottom, 16)
            Text("LIBRARY").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            ForEach(LibraryFilter.allCases, id: \.self) { item in
                Button { filter = item; selectedID = nil } label: {
                    HStack {
                        Label(item.title, systemImage: item.symbol)
                        Spacer()
                        if item == filter && selectedID == nil { Image(systemName: "checkmark") }
                    }.padding(10).background(item == filter && selectedID == nil ? theme.variant : Color.clear)
                     .clipShape(RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            }
            Divider().padding(.vertical, 8)
            Text("MANAGEMENT").font(.caption.weight(.semibold)).foregroundColor(.secondary)
            sidebarAction("Online catalog", "arrow.down.circle") { management = .online }
            sidebarAction("Download tasks", "tray.and.arrow.down") { management = .online }
            sidebarAction("Classic launcher", "rectangle.on.rectangle") { library.classic() }
            Spacer()
            Text("Native ARM64 • Experimental").font(.caption2).foregroundColor(.secondary)
        }.padding(16).frame(maxHeight: .infinity, alignment: .topLeading).background(theme.surface)
    }
    private func sidebarAction(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }.buttonStyle(.plain).disabled(library.busy)
    }
    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField("Search games", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
                }.padding(12).background(theme.surface).clipShape(RoundedRectangle(cornerRadius: 12))
                HStack {
                    Text(filter.title).font(.title2.bold())
                    Spacer()
                    Picker("Sort", selection: $sort) { Text("Name").tag("Name"); Text("Engine").tag("Engine") }.frame(width: 160)
                }
                if visibleGames.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "gamecontroller").font(.largeTitle).foregroundColor(.secondary)
                        Text(query.isEmpty ? "No games to show" : "No matching games").font(.headline)
                        Button(query.isEmpty ? "Import game" : "Clear search") {
                            if query.isEmpty { library.chooseImport() } else { query = "" }
                        }.disabled(library.busy)
                    }.frame(maxWidth: .infinity).padding(48)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                        ForEach(visibleGames) { game in
                            Button { selectedID = game.id } label: {
                                HStack(spacing: 16) {
                                    MacArtwork(game: game, theme: theme)
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(game.name).font(.headline).lineLimit(2)
                                        HStack(spacing: 6) {
                                            Text("Installed").font(.caption.bold()).foregroundColor(.green)
                                            Text(game.engineLabel).font(.caption).foregroundColor(.secondary)
                                        }
                                        if favorites.contains(game.id) { Label("Favorite", systemImage: "star.fill").font(.caption).foregroundColor(.orange) }
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(.secondary)
                                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                 .background(theme.surface).clipShape(RoundedRectangle(cornerRadius: 22))
                            }.buttonStyle(.plain).contextMenu {
                                Button("Start game") { library.play(game) }.disabled(library.busy)
                                Button(favorites.contains(game.id) ? "Remove favorite" : "Add favorite") { toggleFavorite(game) }
                                Button("Reveal in Finder") { library.reveal(game.path) }
                            }
                        }
                    }
                }
            }.padding(20).frame(maxWidth: 1000).frame(maxWidth: .infinity)
        }
    }
    private func detail(_ game: MacGame) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button { selectedID = nil } label: { Label("Back to library", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundColor(theme.primary)
                VStack(spacing: 12) {
                    MacArtwork(game: game, theme: theme, size: 100)
                    Text(game.name).font(.title2.bold()).multilineTextAlignment(.center)
                    HStack {
                        Text("Installed").foregroundColor(.green)
                        Text(game.engineLabel).foregroundColor(.secondary)
                    }.font(.callout)
                    Button { library.play(game) } label: { Label("Start game", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).disabled(library.busy)
                    if let encoding = game.encoding { Text("Text encoding: \(encoding)").font(.caption).foregroundColor(.secondary) }
                }.padding(20).frame(maxWidth: .infinity).background(theme.surface).clipShape(RoundedRectangle(cornerRadius: 22))
                VStack(alignment: .leading, spacing: 10) {
                    Label("Local game directory", systemImage: "folder").font(.headline)
                    Text(game.path).textSelection(.enabled).font(.callout).foregroundColor(.secondary)
                    HStack {
                        Button("Reveal in Finder") { library.reveal(game.path) }
                        if let save = game.savePath { Button("Save folder") { library.reveal(save) } }
                    }.disabled(library.busy)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(theme.surface)
                 .clipShape(RoundedRectangle(cornerRadius: 18))
                Text("Game management").font(.title3.bold())
                VStack(spacing: 0) {
                    managementRow("Save manager", "externaldrive") { management = .saves(game) }
                    if game.engine != "system3" {
                        Divider()
                        managementRow("MODs and translation patches", "shippingbox") { management = .mods(game) }
                    }
                    Divider()
                    managementRow("More game settings", "slider.horizontal.3") { library.classic("details", game: game) }
                }.background(theme.surface).clipShape(RoundedRectangle(cornerRadius: 18))
                Text("Advanced options remain available in the classic launcher.").font(.caption).foregroundColor(.secondary)
                Button { toggleFavorite(game) } label: {
                    Label(favorites.contains(game.id) ? "Remove favorite" : "Add favorite",
                          systemImage: favorites.contains(game.id) ? "star.fill" : "star")
                }.buttonStyle(.bordered)
            }.padding(20).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
    }
    private func managementRow(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol).foregroundColor(theme.primary).frame(width: 28)
                Text(title).font(.body.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }.padding(16).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(library.busy)
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Appearance & settings").font(.title2.bold())
                Spacer()
                Button("Done") { settingsPresented = false }.keyboardShortcut(.defaultAction)
            }
            Picker("Appearance", selection: $appearance) {
                ForEach(["System", "Light", "Dark"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            Text("Theme color").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 10)], spacing: 10) {
                ForEach(MacTheme.names, id: \.self) { name in
                    let preview = MacTheme.make(name, dark: colorScheme == .dark, custom: customAccent)
                    Button { palette = name } label: {
                        VStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 6).fill(preview.primary).frame(height: 22)
                            Text(name).font(.caption.weight(.medium))
                        }.padding(10).background(preview.surface)
                         .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette == name ? preview.primary : Color.clear, lineWidth: 2))
                         .clipShape(RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }
            if palette == "Custom" { TextField("Accent hex (RRGGBB)", text: $customAccent) }
            Divider()
            Text("Data directory").font(.headline)
            Text(library.root.isEmpty ? "Not loaded" : library.root).font(.callout).foregroundColor(.secondary).textSelection(.enabled)
            HStack {
                Button("Reveal data folder") { library.reveal(library.root) }.disabled(library.root.isEmpty)
                Spacer()
                Button("Classic settings…") { settingsPresented = false; library.classic("settings") }.disabled(library.busy)
            }
            Text("Native appearance and favorites are separate preferences. Game data and saves are shared.")
                .font(.caption).foregroundColor(.secondary)
        }.padding(24).frame(width: 560).background(theme.background)
    }
}
