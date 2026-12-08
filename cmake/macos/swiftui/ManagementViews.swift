import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
extension MacLibrary {
    func chooseImport() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Choose a game folder or supported ZIP / disc image. Files are copied into AliceHub."
        if panel.runModal() == .OK, let url = panel.url { importGame(url) }
    }
    func importGame(_ url: URL) {
        guard url.isFileURL else { return }
        perform(["--macos-import", url.path], message: "Importing \(url.lastPathComponent)…")
    }
}

enum NativeManagement: Identifiable {
    case saves(MacGame), mods(MacGame), online, downloads
    var id: String {
        switch self {
        case .saves(let game): return "saves-" + game.id
        case .mods(let game): return "mods-" + game.id
        case .online: return "online"
        case .downloads: return "downloads"
        }
    }
}
private struct SaveResult: Decodable {
    let copied, converted, conflicts: Int
}
private struct ModCategory: Decodable, Identifiable {
    let kind: Int
    let title, version: String
    let installed, readable: Bool
    var id: Int { kind }
}
private struct ModRelease: Decodable, Identifiable {
    let sha, version, group: String
    let fileID: Int
    let size: Int64
    let patch: Bool
    var id: String { "\(fileID)-\(sha)" }
}
private struct OnlineEntry: Decodable, Identifiable {
    let id, title: String
}
private struct OnlineCatalog: Decodable {
    let enabled: Bool
    let games: [OnlineEntry]
}
private struct InstallPlan: Decodable {
    let instanceID: String
    let installed, conflict, archives: Bool
    let downloadBytes, stageBytes, availableBytes: Int64
}
private func sizeText(_ size: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
}
@MainActor
private struct ConfirmOperation: Identifiable {
    let title, detail: String
    let action: () -> Void
    var id: String { title }
}

@MainActor
struct NativeManagementView: View {
    @ObservedObject var library: MacLibrary
    let selection: NativeManagement
    let theme: MacTheme
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                    .foregroundColor(theme.primary).frame(width: 46, height: 46)
                    .background(theme.primary.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold()).lineLimit(2)
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(HubActionStyle(theme: theme, primary: false))
                    .disabled(library.busy && library.activeDownloadID == nil).keyboardShortcut(.defaultAction)
            }.padding(20).background(theme.surface)
            Divider()
            Group {
                switch selection {
                case .saves(let game): SavePanel(library: library, game: game, theme: theme)
                case .mods(let game): ModsPanel(library: library, game: game, theme: theme)
                case .online: OnlinePanel(library: library, theme: theme)
                case .downloads: NativeDownloadsPanel(library: library, theme: theme)
                }
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                if library.busy {
                    ProgressView().controlSize(.small)
                    Text(library.status).font(.callout)
                } else if !library.notice.isEmpty {
                    Label(library.notice, systemImage: "checkmark.circle").font(.callout)
                } else { Text("Ready").font(.caption).foregroundColor(.secondary) }
                Spacer()
            }.padding(14).background(theme.surface)
        }.frame(minWidth: 600, idealWidth: 720, minHeight: 500, idealHeight: 640)
         .background(theme.background).tint(theme.primary)
         .interactiveDismissDisabled(library.busy && library.activeDownloadID == nil)
         .alert("AliceHub", isPresented: Binding(get: { library.error != nil },
             set: { if !$0 { library.error = nil } })) {
             Button("OK", role: .cancel) { library.error = nil }
         } message: { Text(library.error ?? "") }
    }
    private var symbol: String {
        switch selection {
        case .saves: return "externaldrive"
        case .mods: return "shippingbox"
        case .online: return "arrow.down.circle"
        case .downloads: return "tray.and.arrow.down"
        }
    }
    private var subtitle: String {
        switch selection {
        case .saves: return "Import, export and back up game progress."
        case .mods: return "Manage releases and local overlays."
        case .online: return "Review downloads and available disk space."
        case .downloads: return "Manage active, paused and completed downloads."
        }
    }
    private var title: String {
        switch selection {
        case .saves(let game): return "Save manager — " + game.name
        case .mods(let game): return "MOD manager — " + game.name
        case .online: return "Online catalog"
        case .downloads: return "Download tasks"
        }
    }
}

@MainActor
private struct SavePanel: View {
    @ObservedObject var library: MacLibrary
    let game: MacGame
    let theme: MacTheme
    @State private var files: [String] = []
    @State private var message = ""
    @State private var confirmation: ConfirmOperation?
    private let operations: [(String, String, String)] = [
        ("Prepare import / sync folders", "prepare", "Create the management folders."),
        ("Import saves", "import", "Merge from Import; existing files are backed up."),
        ("Export original saves", "export", "Replace the SaveData export folder."),
        ("Export PC-compatible saves", "export-pc", "Replace the PC_SaveData export folder."),
        ("Create backup", "backup", "Create a backup of active saves."),
        ("Restore latest backup", "restore", "Replace active saves; current files are backed up first."),
        ("Sync missing files both ways", "sync", "Copy missing files; leave different files untouched."),
        ("Pull from sync folder", "pull", "Use matching sync copies; active files are backed up first."),
        ("Push to sync folder", "push", "Use active saves for matching files in Sync.")
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let manager = game.managerPath {
                    Text(manager).font(.caption).textSelection(.enabled).foregroundColor(.secondary)
                    Button("Reveal management folder") { library.reveal(manager) }
                }
                Text("Save operations").font(.headline)
                ForEach(operations.indices, id: \.self) { index in
                    let op = operations[index]
                    HStack(spacing: 12) {
                        Image(systemName: saveSymbol(op.1)).foregroundColor(theme.primary)
                            .frame(width: 34, height: 34).background(theme.primary.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(op.0).font(.system(size: 13, weight: .semibold))
                            Text(op.2).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button("Run") { confirmation = ConfirmOperation(title: op.0, detail: op.2) { run(op.1) } }
                            .buttonStyle(HubActionStyle(theme: theme, primary: false)).disabled(library.busy)
                    }.padding(12).modifier(HubPanel(theme: theme, radius: 11))
                }
                if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
                Text("Active save folder").font(.headline)
                if let path = game.savePath {
                    Button("Reveal active saves") { library.reveal(path) }
                    ForEach(files, id: \.self) { name in Label(name, systemImage: "doc").font(.caption) }
                }
                Button("Advanced save tools (classic)") { library.classic("saves.manager", game: game) }.disabled(library.busy)
            }
        }
        .onAppear { reloadFiles() }
        .alert(item: $confirmation) { item in
            Alert(title: Text(item.title), message: Text(item.detail),
                  primaryButton: .default(Text("Continue"), action: item.action), secondaryButton: .cancel())
        }
    }
    private func saveSymbol(_ operation: String) -> String {
        switch operation {
        case "backup": return "archivebox"
        case "restore": return "clock.arrow.circlepath"
        case "prepare": return "folder.badge.plus"
        case "export", "export-pc", "push": return "square.and.arrow.up"
        case "import", "pull": return "square.and.arrow.down"
        default: return "arrow.triangle.2.circlepath"
        }
    }
    private func reloadFiles() {
        guard let path = game.savePath else { return }
        files = Array(((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted().prefix(200))
    }
    private func run(_ op: String) {
        Task {
            do {
                let result = try await library.request(["--macos-save", game.id, op], message: "Working on saves…", as: SaveResult.self)
                message = "\(result.copied) copied · \(result.converted) converted · \(result.conflicts) conflicts"
                reloadFiles()
            } catch { message = error.localizedDescription }
        }
    }
}

@MainActor
private struct ModsPanel: View {
    @ObservedObject var library: MacLibrary
    let game: MacGame
    let theme: MacTheme
    @State private var categories: [ModCategory] = []
    @State private var selected: ModCategory?
    @State private var releases: [ModRelease] = []
    @State private var confirmation: ConfirmOperation?
    @State private var message = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Installed overlays").font(.headline)
                    Spacer()
                    Button("Refresh") { reload() }.disabled(library.busy)
                }
                if categories.isEmpty { Text("No matching overlay catalog, or not loaded.").foregroundColor(.secondary) }
                ForEach(categories) { category in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(category.title).font(.headline)
                        Text(!category.readable ? "Restore record unreadable" : category.installed ? "Installed: \(category.version)" : "Not installed")
                            .font(.caption).foregroundColor(.secondary)
                        HStack {
                            Button("Online releases") { browse(category) }.disabled(library.busy)
                            if category.kind != 2 {
                                Button("Local archive…") { chooseArchive(category) }.disabled(library.busy || !category.readable)
                            }
                            if category.installed {
                                Button("Remove", role: .destructive) {
                                    confirmation = ConfirmOperation(title: "Remove overlay?", detail: "Restore backed-up files. Separate saves are kept.") {
                                        library.perform(["--macos-mod-remove", game.id, String(category.kind)], message: "Removing overlay…")
                                    }
                                }.disabled(library.busy || !category.readable)
                            }
                        }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                     .modifier(HubPanel(theme: theme))
                }
                if let category = selected {
                    Text(category.title + " — releases").font(.headline)
                    ForEach(releases) { release in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(release.version).font(.headline)
                                Text("\(release.group) · \(sizeText(release.size))" + (release.patch ? " · Incremental" : ""))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("Install") {
                                confirmation = ConfirmOperation(title: "Install \(release.version)?", detail: "Existing overlay files may be replaced. Required base is installed when needed. Saves are separate.") {
                                    library.perform(["--macos-mod-install", game.id, String(category.kind), String(release.fileID), release.sha], message: "Installing verified overlay…")
                                }
                            }.disabled(library.busy || !category.readable)
                        }.padding(12).modifier(HubPanel(theme: theme, radius: 11))
                    }
                }
                if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
                Button("Online access settings (classic)") { library.classic("online.access") }.disabled(library.busy)
                Button("Classic MOD manager") { library.classic("mods.categories", game: game) }.disabled(library.busy)
            }
        }
        .task { reload() }
        .alert(item: $confirmation) { item in
            Alert(title: Text(item.title), message: Text(item.detail),
                  primaryButton: .default(Text("Continue"), action: item.action), secondaryButton: .cancel())
        }
    }
    private func reload() {
        Task {
            do {
                categories = try await library.request(["--macos-mod-state", game.id], message: "Reading overlays…", as: [ModCategory].self)
                selected = nil; releases = []; message = ""
            } catch { message = error.localizedDescription }
        }
    }
    private func browse(_ category: ModCategory) {
        Task {
            do {
                releases = try await library.request(["--macos-mod-releases", game.id, String(category.kind)], message: "Loading releases…", as: [ModRelease].self)
                selected = category; message = ""
            } catch { message = error.localizedDescription }
        }
    }
    private func chooseArchive(_ category: ModCategory) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            confirmation = ConfirmOperation(title: "Install local overlay?", detail: url.lastPathComponent + " — existing game files may be replaced after backup.") {
                library.perform(["--macos-mod-local", game.id, String(category.kind), url.path], message: "Installing local overlay…")
            }
        }
    }
}

// The complete upstream document is staged from docs/online-download-terms.md.
// No network request or consent write happens just by showing this view.
@MainActor
private struct NativeOnlineTerms: View {
    let theme: MacTheme
    let busy: Bool
    let agree: () -> Void
    let decline: () -> Void
    @State private var language = "English"
    @State private var accepted = false
    private let termsURL = URL(string: "https://github.com/TomorrowX6/AliceHub/blob/main/docs/online-download-terms.md")!

    private var sections: [String: String] {
        guard let url = Bundle.main.url(forResource: "online-download-terms", withExtension: "md"),
              let document = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for section in document.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n## ").dropFirst() {
            let parts = section.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { result[String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)] = String(parts[1]) }
        }
        return result
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Online download terms", systemImage: "doc.text")
                .font(.title3.bold())
            Text("Online installation is optional. Only use this feature for works you have lawfully licensed, subject to the full terms below.")
                .font(.callout).foregroundColor(.secondary)
            HStack {
                Picker("Language", selection: $language) {
                    Text("English").tag("English")
                    Text("简体中文").tag("简体中文")
                    Text("日本語").tag("日本語")
                }.frame(width: 230)
                Spacer()
                Link("View current terms on GitHub", destination: termsURL)
            }
            if let content = sections[language], !content.isEmpty {
                ScrollView {
                    Text(verbatim: content).font(.system(size: 13))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }.frame(minHeight: 155)
                 .modifier(HubPanel(theme: theme))
                Toggle("I have read and agree to the full terms.", isOn: $accepted)
                    .toggleStyle(.checkbox).disabled(busy)
            } else {
                Text("The bundled terms are unavailable. Rebuild the app with its resources, or use the original access settings.")
                    .foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Decline") { decline() }.disabled(busy)
                Spacer()
                Button("Read & Agree") { agree() }
                    .buttonStyle(HubActionStyle(theme: theme))
                    .disabled(busy || !accepted || sections[language]?.isEmpty != false)
            }
        }
        .onChange(of: language) { _ in accepted = false }
    }
}

@MainActor
private struct OnlinePanel: View {
    @ObservedObject var library: MacLibrary
    let theme: MacTheme
    @State private var catalog: OnlineCatalog?
    @State private var query = ""
    @State private var selected: OnlineEntry?
    @State private var plan: InstallPlan?
    @State private var confirmation: ConfirmOperation?
    @State private var message = ""
    @State private var showingTerms = false
    @State private var pendingEntry: OnlineEntry?
    @State private var showingDownloads = false

    private var enabled: Bool { catalog?.enabled == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showingTerms {
                NativeOnlineTerms(theme: theme, busy: library.busy,
                    agree: { changeAccess(true) },
                    decline: { showingTerms = false; pendingEntry = nil })
            } else {
                HStack {
                    Button("Catalog") { showingDownloads = false }
                        .buttonStyle(HubActionStyle(theme: theme, primary: !showingDownloads))
                    Button("Downloads (\(library.downloads.count))") { showingDownloads = true }
                        .buttonStyle(HubActionStyle(theme: theme, primary: showingDownloads))
                    Spacer()
                }
                if showingDownloads {
                    NativeDownloadsPanel(library: library, theme: theme)
                } else {
                    accessBanner
                    if let entry = selected, let review = plan {
                        installReview(entry, review)
                    } else {
                        catalogList
                    }
                }
            }
            if !message.isEmpty {
                Label(message, systemImage: "info.circle")
                    .font(.callout).textSelection(.enabled)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).modifier(HubPanel(theme: theme, radius: 10))
            }
        }
        .task {
            if library.activeDownloadID != nil { showingDownloads = true }
            await loadCatalog()
        }
        // Reload after a classic window or a native installation closes.
        // Requests themselves don't increment the revision, preventing a reload loop.
        .onChange(of: library.operationRevision) { _ in
            Task { await loadCatalog() }
        }
        .alert(item: $confirmation) { item in
            Alert(title: Text(item.title), message: Text(item.detail),
                  primaryButton: .default(Text("Continue"), action: item.action), secondaryButton: .cancel())
        }
    }

    private var accessBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: enabled ? "checkmark.shield" : "lock.shield")
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(theme.primary).frame(width: 40, height: 40)
                .background(theme.primary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(catalog == nil ? "Online catalog" : enabled ? "Online access enabled" : "Online access is off")
                    .font(.headline)
                Text(enabled ? "Choose a game to review its download and storage requirements." :
                     "Read and accept the terms to enable online downloads.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            if enabled {
                Menu {
                    Link("Read terms", destination: URL(string: "https://github.com/TomorrowX6/AliceHub/blob/main/docs/online-download-terms.md")!)
                    Button("Disable online access") {
                        confirmation = ConfirmOperation(title: "Disable online access?",
                            detail: "Local games and saves will not be removed.") { changeAccess(false) }
                    }
                    Button("Classic access settings") { library.classic("online.access") }
                } label: { Label("Access", systemImage: "gearshape") }
                .disabled(library.busy)
            } else {
                Button("Enable downloads") {
                    pendingEntry = nil; message = ""; showingTerms = true
                }.buttonStyle(HubActionStyle(theme: theme)).disabled(library.busy || catalog == nil)
            }
            Button { Task { await loadCatalog() } } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh catalog").disabled(library.busy)
        }.padding(12).modifier(HubPanel(theme: theme, radius: 12))
    }

    private var catalogList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search games", text: $query).textFieldStyle(.plain)
            }.padding(12).modifier(HubPanel(theme: theme, radius: 10))
            let games = (catalog?.games ?? []).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if catalog == nil {
                        Text(library.busy ? "Loading catalog…" : "Catalog unavailable. Try Refresh.")
                            .font(.callout).foregroundColor(.secondary).padding(20)
                    } else if games.isEmpty {
                        Text("No matching games").foregroundColor(.secondary).padding(20)
                    }
                    ForEach(games) { entry in
                        HStack(spacing: 12) {
                            Image(systemName: "gamecontroller").foregroundColor(theme.primary)
                                .frame(width: 40, height: 40).background(theme.variant)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).font(.headline)
                                Text("Available in catalog").font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            Button { beginDownload(entry) } label: {
                                Label("Download", systemImage: "arrow.down")
                            }.buttonStyle(HubActionStyle(theme: theme)).disabled(library.busy)
                        }.padding(12).modifier(HubPanel(theme: theme, radius: 11))
                    }
                }
            }
        }
    }

    private func installReview(_ entry: OnlineEntry, _ review: InstallPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { selected = nil; plan = nil; message = "" } label: {
                    Label("Back to catalog", systemImage: "chevron.left")
                }.buttonStyle(.plain).foregroundColor(theme.primary).disabled(library.busy)
                Text(entry.title).font(.title2.bold())
                Text(review.conflict ? "Folder occupied — installation blocked" :
                    review.installed ? "Installed — update replaces edits and MODs" : "Ready to install")
                    .font(.callout).foregroundColor(review.conflict ? .orange : .secondary)
                VStack(spacing: 12) {
                    metric("Remaining download", sizeText(review.downloadBytes))
                    Divider()
                    metric("Staging space", sizeText(review.stageBytes) + (review.archives ? " + archive expansion" : ""))
                    Divider()
                    metric("Available space", sizeText(review.availableBytes))
                }.padding(16).modifier(HubPanel(theme: theme))
                if review.installed {
                    Label("Back up your game modifications before updating. Separate saves are kept.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundColor(.orange)
                }
                Button {
                    confirmation = ConfirmOperation(title: review.installed ? "Replace installed game?" : "Download & install?",
                        detail: review.installed ? "This replaces mods and game edits. Separate saves are kept. Continue only if you have a lawful license." :
                            "Download and verify this game, then install it. Continue only if you have a lawful license.") {
                        library.startDownload(id: entry.id, title: entry.title, instanceID: review.instanceID,
                            update: review.installed, expectedBytes: review.downloadBytes)
                        selected = nil; plan = nil; message = ""; showingDownloads = true
                    }
                } label: {
                    Label(review.installed ? "Download update" : "Download & install", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(HubActionStyle(theme: theme))
                 .disabled(library.busy || review.conflict || !enabled)
            }.padding(4)
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value).font(.system(.body, design: .monospaced)).textSelection(.enabled)
        }.font(.callout)
    }

    private func loadCatalog() async {
        guard !library.busy else { return }
        do {
            catalog = try await library.request(["--macos-online-catalog"],
                message: "Reading catalog…", as: OnlineCatalog.self)
            message = ""
            if !enabled { selected = nil; plan = nil }
        } catch { message = error.localizedDescription }
    }

    private func beginDownload(_ entry: OnlineEntry) {
        message = ""
        if enabled {
            Task { await inspect(entry) }
        } else {
            pendingEntry = entry
            showingTerms = true
        }
    }

    private func changeAccess(_ allow: Bool) {
        guard !library.busy else { return }
        Task {
            do {
                catalog = try await library.request(["--macos-online-consent", allow ? "accept" : "disable"],
                    message: allow ? "Enabling downloads…" : "Disabling downloads…", as: OnlineCatalog.self)
                showingTerms = false
                message = ""
                let entry = pendingEntry
                pendingEntry = nil
                selected = nil; plan = nil
                // Only inspect the explicitly selected title; the download still requires
                // a separate confirmation in the reviewed install screen.
                if allow, enabled, let entry = entry { await inspect(entry) }
            } catch { message = error.localizedDescription }
        }
    }

    private func inspect(_ entry: OnlineEntry) async {
        guard !library.busy, enabled else { return }
        selected = nil; plan = nil; message = ""
        do {
            plan = try await library.request(["--macos-online-inspect", entry.id],
                message: "Checking " + entry.title + "…", as: InstallPlan.self)
            selected = entry
        } catch { message = error.localizedDescription }
    }
}
