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
struct MacTheme {
    let background, surface, variant, primary, onPrimary: Color
    static let names = ["Indigo", "Sakura", "Ocean", "Forest", "Amber", "Violet", "Custom"]
    var outline: Color { primary.opacity(0.13) }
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
        let foreground: UInt32
        if let accent = accent {
            func linear(_ component: UInt32) -> Double {
                let s = Double(component) / 255.0
                return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear((accent >> 16) & 255) +
                            0.7152 * linear((accent >> 8) & 255) + 0.0722 * linear(accent & 255)
            foreground = luminance > 0.179 ? 0x000000 : 0xFFFFFF
        } else { foreground = values[4] }
        return MacTheme(background: color(values[0]), surface: color(values[1]), variant: color(values[2]),
                        primary: color(accent ?? values[3]), onPrimary: color(foreground))
    }
}
// Shared surface language for the library and management sheets.
struct HubPanel: ViewModifier {
    let theme: MacTheme
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .background(theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(theme.outline, lineWidth: 1).allowsHitTesting(false))
    }
}

struct HubActionStyle: ButtonStyle {
    let theme: MacTheme
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .foregroundColor(primary ? theme.onPrimary : theme.primary)
            .background(primary ? theme.primary : theme.variant)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

struct MacArtwork: View {
    let game: MacGame
    let theme: MacTheme
    var size: CGFloat = 56
    var cover = false
    private static let cache = NSCache<NSString, NSImage>()

    private var image: NSImage? {
        guard let path = game.artworkPath else { return nil }
        // Invalidate the cache when an import/MOD replaces the artwork.
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let stamp = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(path)-\(stamp)" as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOfFile: path), image.isValid else { return nil }
        Self.cache.countLimit = 128
        Self.cache.setObject(image, forKey: key)
        return image
    }
    private var picture: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [theme.variant, theme.primary.opacity(0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let image = image {
                    if cover {
                        // Soft edge-fill behind the intact artwork, never stretch covers.
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped().blur(radius: 18).opacity(0.25)
                    }
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    Image(systemName: "gamecontroller")
                        .font(.system(size: cover ? 36 : size * 0.38, weight: .light))
                        .foregroundColor(theme.primary.opacity(0.8))
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
    }
    var body: some View {
        Group {
            if cover { picture.aspectRatio(16.0 / 10.0, contentMode: .fit) }
            else { picture.frame(width: size, height: size) }
        }
        .clipShape(RoundedRectangle(cornerRadius: cover ? 10 : 9, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct HubGameCard: View {
    let game: MacGame
    let theme: MacTheme
    let favorite: Bool
    let compact: Bool
    let open: () -> Void
    let toggle: () -> Void
    @State private var hovering = false
    private var info: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(game.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text(game.engineLabel).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }.accessibilityLabel("Installed, " + game.engineLabel)
        }
    }
    private var favoriteButton: some View {
        Button(action: toggle) {
            Image(systemName: favorite ? "star.fill" : "star")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(favorite ? .orange : .secondary)
                .frame(width: 28, height: 28)
                .background(theme.surface.opacity(0.92))
                .clipShape(Circle())
        }.buttonStyle(.plain)
         .help(favorite ? "Remove from favorites" : "Add to favorites")
         .accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
    }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: open) {
                Group {
                    if compact {
                        HStack(spacing: 14) {
                            MacArtwork(game: game, theme: theme, size: 52)
                            info
                            Spacer(minLength: 24)
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            MacArtwork(game: game, theme: theme, cover: true)
                            info.frame(minHeight: 40, alignment: .topLeading)
                        }
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                 .contentShape(Rectangle())
            }.buttonStyle(.plain)
            favoriteButton.padding(compact ? 12 : 17)
                .padding(.trailing, compact ? 18 : 0)
        }
        .modifier(HubPanel(theme: theme, radius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.primary.opacity(hovering ? 0.55 : 0),
                 lineWidth: 1).allowsHitTesting(false))
        .onHover { hovering = $0 }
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
    @AppStorage("macos.layout") private var layout = "Grid"
    @State private var filter = LibraryFilter.all
    @State private var query = ""
    @State private var selectedID: String?
    @State private var settingsPresented = false
    @State private var management: NativeManagement?
    @State private var dropTarget = false
    @State private var dropURL: URL?
    private var isDark: Bool { appearance == "Dark" || (appearance == "System" && colorScheme == .dark) }
    private var theme: MacTheme { MacTheme.make(palette, dark: isDark, custom: customAccent) }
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
            sidebar.frame(minWidth: 190, idealWidth: 215, maxWidth: 275)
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
                    }.buttonStyle(HubActionStyle(theme: theme)).disabled(library.busy)
                }.padding(.horizontal, 22).padding(.vertical, 12).background(theme.surface)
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
            NativeManagementView(library: library, selection: item, theme: theme)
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 11) {
                Image(systemName: "gamecontroller.fill").font(.system(size: 20, weight: .medium))
                    .foregroundColor(theme.onPrimary).frame(width: 38, height: 38)
                    .background(theme.primary).clipShape(RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("AliceHub").font(.system(size: 19, weight: .bold))
                    Text("Game library").font(.caption).foregroundColor(.secondary)
                }
            }.padding(.vertical, 12).padding(.bottom, 14)
            sidebarCaption("Library")
            ForEach(LibraryFilter.allCases, id: \.self) { item in
                let active = item == filter && selectedID == nil
                Button { filter = item; selectedID = nil } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).frame(width: 18)
                        Text(item.title).font(.system(size: 13, weight: active ? .semibold : .regular))
                        Spacer(minLength: 0)
                        Text("\(count(item))").font(.caption.monospacedDigit()).foregroundColor(.secondary)
                    }.foregroundColor(active ? theme.primary : .primary)
                     .padding(.horizontal, 10).padding(.vertical, 10)
                     .background(active ? theme.primary.opacity(0.12) : Color.clear)
                     .clipShape(RoundedRectangle(cornerRadius: 8))
                     .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? [.isSelected] : [])
            }
            sidebarCaption("Management").padding(.top, 18)
            sidebarAction("Online catalog", "arrow.down.circle", allowDuringDownload: true) { management = .online }
            sidebarAction("Download tasks", "tray.and.arrow.down", allowDuringDownload: true) { management = .downloads }
            sidebarAction("Classic launcher", "rectangle.on.rectangle") { library.classic() }
            Spacer(minLength: 10)
            Divider().padding(.bottom, 5)
            sidebarAction("Settings", "gearshape") { settingsPresented = true }
            HStack(spacing: 5) {
                Circle().fill(theme.primary).frame(width: 6, height: 6)
                Text("ARM64 · Development build").font(.caption2).foregroundColor(.secondary)
            }.padding(.horizontal, 10).padding(.top, 8)
        }.padding(14).frame(maxHeight: .infinity, alignment: .topLeading).background(theme.surface)
    }
    private func count(_ item: LibraryFilter) -> Int {
        switch item {
        case .all: return library.games.count
        case .favorites: return library.games.filter { favorites.contains($0.id) }.count
        default: return library.games.filter { $0.engine == item.rawValue }.count
        }
    }
    private func sidebarCaption(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold))
            .tracking(1.1).foregroundColor(.secondary).padding(.horizontal, 10).padding(.bottom, 3)
    }
    private func sidebarAction(_ title: String, _ icon: String, allowDuringDownload: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundColor(.secondary).frame(width: 18)
                Text(title).font(.system(size: 13))
                Spacer()
            }.padding(.horizontal, 10).padding(.vertical, 10).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(library.busy && !(allowDuringDownload && library.activeDownloadID != nil))
    }
    private var searchBox: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField("Search your library", text: $query).textFieldStyle(.plain)
                .accessibilityLabel("Search your library")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                }.buttonStyle(.plain).help("Clear search")
            }
        }.padding(.horizontal, 12).padding(.vertical, 10)
         .modifier(HubPanel(theme: theme, radius: 9))
    }
    private var libraryHeader: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 5) {
                Text(filter == .all ? "Your library" : filter.title)
                    .font(.system(size: 30, weight: .bold, design: .default))
                Text("\(count(filter)) games · Ready to explore")
                    .font(.subheadline).foregroundColor(.secondary)
            }
            searchBox
            HStack {
                Text("\(visibleGames.count) \(visibleGames.count == 1 ? "game" : "games")")
                    .font(.caption.weight(.medium)).foregroundColor(.secondary)
                Spacer()
                Picker("Sort", selection: $sort) {
                    Text("Name").tag("Name")
                    Text("Engine").tag("Engine")
                }.frame(width: 132)
                Picker("View", selection: $layout) {
                    Image(systemName: "square.grid.2x2").tag("Grid")
                    Image(systemName: "list.bullet").tag("List")
                }.labelsHidden().pickerStyle(.segmented).frame(width: 78)
            }
        }
    }
    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                libraryHeader
                if visibleGames.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: query.isEmpty ? "square.grid.2x2" : "magnifyingglass")
                            .font(.system(size: 34, weight: .light)).foregroundColor(theme.primary)
                            .frame(width: 70, height: 70).background(theme.variant)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        Text(query.isEmpty ? "Nothing here yet" : "No matching games").font(.title3.bold())
                        Text(query.isEmpty ? "Import a game folder or archive, or drop it here." :
                             "Try another title or clear your search.")
                            .foregroundColor(.secondary).font(.callout).multilineTextAlignment(.center)
                        Button(query.isEmpty ? "Import game" : "Clear search") {
                            if query.isEmpty { library.chooseImport() } else { query = "" }
                        }.buttonStyle(HubActionStyle(theme: theme)).disabled(library.busy)
                    }.padding(38).frame(maxWidth: .infinity)
                     .modifier(HubPanel(theme: theme, radius: 18))
                } else {
                    let compact = layout == "List"
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 420 : 196), spacing: 16)], spacing: 16) {
                        ForEach(visibleGames) { game in
                            HubGameCard(game: game, theme: theme, favorite: favorites.contains(game.id),
                                        compact: compact, open: { selectedID = game.id },
                                        toggle: { toggleFavorite(game) })
                                .contextMenu {
                                    Button("Start game") { library.play(game) }.disabled(library.busy)
                                    Button(favorites.contains(game.id) ? "Remove favorite" : "Add favorite") { toggleFavorite(game) }
                                    Button("Reveal in Finder") { library.reveal(game.path) }
                                }
                        }
                    }
                }
            }.padding(24).frame(maxWidth: 1440).frame(maxWidth: .infinity)
        }
    }
    private func detail(_ game: MacGame) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button { selectedID = nil } label: { Label("Library", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundColor(theme.primary)
                detailHero(game)
                Text("Manage game").font(.title3.bold())
                VStack(spacing: 0) {
                    managementRow("Save manager", "Back up, import, export and sync your saves", "externaldrive") { management = .saves(game) }
                    if game.engine != "system3" {
                        Divider().padding(.leading, 62)
                        managementRow("MODs and translation patches", "Browse releases or install a local archive", "shippingbox") { management = .mods(game) }
                    }
                    Divider().padding(.leading, 62)
                    managementRow("Advanced settings", "Engine configuration and additional tools", "slider.horizontal.3") { library.classic("details", game: game) }
                }.modifier(HubPanel(theme: theme))
                VStack(alignment: .leading, spacing: 12) {
                    Label("Game files", systemImage: "folder").font(.headline)
                    Text(game.path).textSelection(.enabled).font(.callout).foregroundColor(.secondary)
                    HStack {
                        Button("Reveal in Finder") { library.reveal(game.path) }
                        if let save = game.savePath { Button("Save folder") { library.reveal(save) } }
                    }.disabled(library.busy)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                 .modifier(HubPanel(theme: theme))
            }.padding(24).frame(maxWidth: 1020).frame(maxWidth: .infinity)
        }
    }
    private func detailHero(_ game: MacGame) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            MacArtwork(game: game, theme: theme, cover: true)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("Installed", systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    Text("·").foregroundColor(.secondary)
                    Text(game.engineLabel).foregroundColor(.secondary)
                }.font(.caption.weight(.medium))
                Text(game.name).font(.system(size: 28, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                if let encoding = game.encoding {
                    Label("Text encoding: " + encoding, systemImage: "textformat")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 10) {
                Button { library.play(game) } label: {
                    Label("Play game", systemImage: "play.fill").frame(minWidth: 100)
                }.buttonStyle(HubActionStyle(theme: theme)).disabled(library.busy)
                Button { toggleFavorite(game) } label: {
                    Label(favorites.contains(game.id) ? "Favorited" : "Favorite",
                          systemImage: favorites.contains(game.id) ? "star.fill" : "star")
                }.buttonStyle(HubActionStyle(theme: theme, primary: false))
                Spacer(minLength: 0)
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
         .background(LinearGradient(colors: [theme.primary.opacity(0.10), theme.surface],
                     startPoint: .topLeading, endPoint: .bottomTrailing))
         .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
         .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(theme.outline, lineWidth: 1))
    }
    private func managementRow(_ title: String, _ subtitle: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundColor(theme.primary).frame(width: 34, height: 34)
                    .background(theme.primary.opacity(0.10)).clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.medium))
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }.padding(14).contentShape(Rectangle())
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
                    let preview = MacTheme.make(name, dark: isDark, custom: customAccent)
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
