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
    case saves(MacGame), mods(MacGame), online
    var id: String {
        switch self {
        case .saves(let game): return "saves-" + game.id
        case .mods(let game): return "mods-" + game.id
        case .online: return "online"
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
                    .disabled(library.busy).keyboardShortcut(.defaultAction)
            }.padding(20).background(theme.surface)
            Divider()
            Group {
                switch selection {
                case .saves(let game): SavePanel(library: library, game: game, theme: theme)
                case .mods(let game): ModsPanel(library: library, game: game, theme: theme)
                case .online: OnlinePanel(library: library, theme: theme)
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
         .interactiveDismissDisabled(library.busy)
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
        }
    }
    private var subtitle: String {
        switch selection {
        case .saves: return "Import, export and back up game progress."
        case .mods: return "Manage releases and local overlays."
        case .online: return "Review downloads and available disk space."
        }
    }
    private var title: String {
        switch selection {
        case .saves(let game): return "Save manager — " + game.name
        case .mods(let game): return "MOD manager — " + game.name
        case .online: return "Online catalog & downloads"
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
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(catalog?.enabled == true ? "Online access enabled" : "Online access disabled").font(.headline)
                Spacer()
                Button("Access & terms") { library.classic("online.access") }.disabled(library.busy)
                Button("Refresh") { reload() }.disabled(library.busy)
            }
            if catalog?.enabled != true {
                Text("Review the existing AliceHub online terms and enable access before downloading. Use only files you have the right to use.").font(.caption).foregroundColor(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search catalog", text: $query).textFieldStyle(.plain)
            }.padding(12).modifier(HubPanel(theme: theme, radius: 10))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let selected = selected, let plan = plan {
                        Text(selected.title).font(.title3.bold())
                        Text(plan.conflict ? "Folder occupied — installation blocked" : plan.installed ? "Installed — update replaces edits/MODs" : "Not installed")
                        Text("Remaining download: \(sizeText(plan.downloadBytes))")
                        Text("Staging: \(sizeText(plan.stageBytes))" + (plan.archives ? " + archive expansion" : ""))
                        Text("Available space: \(sizeText(plan.availableBytes))")
                        Button(plan.installed ? "Review update" : "Review install") {
                            confirmation = ConfirmOperation(title: plan.installed ? "Replace installed game?" : "Install game?", detail: plan.installed ? "This replaces mods and game edits. Separate saves are kept." : "Download and verify the reviewed game before installing.") {
                                library.perform(["--macos-online-install", selected.id, plan.instanceID, plan.installed ? "update" : "new"], message: "Downloading and verifying…")
                                self.plan = nil
                            }
                        }.disabled(library.busy || plan.conflict || catalog?.enabled != true)
                        Divider()
                    }
                    ForEach((catalog?.games ?? []).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { entry in
                        HStack {
                            Text(entry.title).font(.body)
                            Spacer()
                            Button("Review") { inspect(entry) }.disabled(library.busy || catalog?.enabled != true)
                        }.padding(12).modifier(HubPanel(theme: theme, radius: 11))
                    }
                    if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
                }
            }
            Text("Native transfers currently show a busy indicator. Detailed pause, retry and task controls remain in the classic launcher.").font(.caption).foregroundColor(.secondary)
            Button("Classic download tasks") { library.classic("online.tasks") }.disabled(library.busy)
        }
        .task { reload() }
        .alert(item: $confirmation) { item in
            Alert(title: Text(item.title), message: Text(item.detail),
                  primaryButton: .default(Text("Continue"), action: item.action), secondaryButton: .cancel())
        }
    }
    private func reload() {
        Task {
            do { catalog = try await library.request(["--macos-online-catalog"], message: "Reading catalog…", as: OnlineCatalog.self); message = ""; plan = nil }
            catch { message = error.localizedDescription }
        }
    }
    private func inspect(_ entry: OnlineEntry) {
        Task {
            do {
                plan = try await library.request(["--macos-online-inspect", entry.id], message: "Checking install details…", as: InstallPlan.self)
                selected = entry; message = ""
            } catch { plan = nil; message = error.localizedDescription }
        }
    }
}
