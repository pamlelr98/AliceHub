import Foundation
import SwiftUI

struct NativeDownloadProgress: Codable, Equatable {
    let phase, detail: String
    let done, total, received, remaining: UInt64
    let remainingKnown: Bool
    let speed: Double
}
enum NativeDownloadState: String, Codable {
    case running, pausing, canceling, paused, failed, completed, canceled
    var title: String { rawValue.capitalized }
    var interrupted: Bool { self == .running || self == .pausing || self == .canceling }
}
struct NativeDownloadJob: Codable, Identifiable {
    let id, title, instanceID: String
    let update: Bool
    let expectedBytes: UInt64
    var state: NativeDownloadState = .paused
    var progress: NativeDownloadProgress?
    var lastProgressAt: Date?
    var detail = ""

    private static func key(_ root: String) -> String { "macos.downloads.v1:" + root }
    static func restore(root: String) -> [Self] {
        guard let data = UserDefaults.standard.data(forKey: key(root)),
              var jobs = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        for i in jobs.indices where jobs[i].state.interrupted {
            jobs[i].state = .failed
            jobs[i].detail = "Previous session interrupted. Retry to recover and reuse valid cached data."
        }
        return jobs
    }
    static func save(_ jobs: [Self], root: String) {
        if let data = try? JSONEncoder().encode(jobs) {
            UserDefaults.standard.set(data, forKey: key(root))
        }
    }
}

// Private, per-run IPC directory. Only the backend decides when a transaction
// can stop. A stop can be requested even before the child starts.
struct NativeDownloadControl: Sendable {
    let directory: URL
    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AliceHub-download-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }
    private var progressURL: URL { directory.appendingPathComponent("progress.json") }
    private var stopURL: URL { directory.appendingPathComponent("stop") }
    var environment: [String: String] {
        ["ALICEHUB_NATIVE_DOWNLOAD_PROGRESS": progressURL.path,
         "ALICEHUB_NATIVE_DOWNLOAD_STOP": stopURL.path]
    }
    func snapshot() -> NativeDownloadProgress? {
        guard let data = try? Data(contentsOf: progressURL), data.count < 16384 else { return nil }
        return try? JSONDecoder().decode(NativeDownloadProgress.self, from: data)
    }
    func stop(cancel: Bool) throws {
        try Data((cancel ? "cancel" : "pause").utf8).write(to: stopURL, options: .atomic)
    }
    func cleanup() { try? FileManager.default.removeItem(at: directory) }
}

@MainActor
struct NativeDownloadsPanel: View {
    @ObservedObject var library: MacLibrary
    let theme: MacTheme
    @State private var cancelID: String?
    private func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }
    private func eta(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 864000 else { return "—" }
        let whole = Int(seconds.rounded(.up))
        if whole >= 3600 { return String(format: "%dh %02dm", whole / 3600, (whole % 3600) / 60) }
        if whole >= 60 { return String(format: "%dm %02ds", whole / 60, whole % 60) }
        return "\(whole)s"
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Downloads").font(.title2.bold())
                    Spacer()
                    Text("\(library.downloads.count) tasks").font(.caption).foregroundColor(.secondary)
                }
                Text("One installation runs at a time. Pause keeps resumable files; cancel removes only that download's cache.")
                    .font(.caption).foregroundColor(.secondary)
                if library.downloads.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray.and.arrow.down").font(.largeTitle).foregroundColor(theme.primary)
                        Text("No download tasks").font(.headline)
                        Text("Choose a game from Online catalog.").foregroundColor(.secondary)
                    }.padding(28).frame(maxWidth: .infinity).modifier(HubPanel(theme: theme))
                }
                ForEach(library.downloads) { job in
                    taskCard(job)
                }
            }.padding(2)
        }
        .alert("Cancel download?", isPresented: Binding(get: { cancelID != nil }, set: { if !$0 { cancelID = nil } })) {
            Button("Keep download", role: .cancel) { cancelID = nil }
            Button("Cancel & clear cache", role: .destructive) {
                if let id = cancelID { library.cancelDownload(id) }
                cancelID = nil
            }
        } message: {
            Text("The installer will stop safely and roll back unfinished changes before clearing this game's partial download files. Installed games and saves are not deleted.")
        }
    }
    private func stateColor(_ state: NativeDownloadState) -> Color {
        switch state {
        case .completed: return .green
        case .failed: return .orange
        case .paused, .canceled: return .secondary
        default: return theme.primary
        }
    }
    private func taskCard(_ job: NativeDownloadJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "gamecontroller.fill").foregroundColor(theme.primary)
                    .frame(width: 38, height: 38).background(theme.variant)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.title).font(.headline)
                    Text(job.state.title).font(.caption.weight(.semibold)).foregroundColor(stateColor(job.state))
                }
                Spacer()
                if job.state == .completed {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                }
            }
            if let p = job.progress, p.total > 0 {
                let fraction = job.state == .completed ? 1.0 : min(1.0, Double(p.done) / Double(p.total))
                ProgressView(value: fraction).tint(theme.primary)
                HStack {
                    Text(String(format: "%.0f%%", fraction * 100)).font(.caption.monospacedDigit())
                    Spacer()
                    Text("\(bytes(p.done)) / \(bytes(p.total)) payload").font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                if job.state.interrupted {
                    Text(p.detail).font(.caption).foregroundColor(.secondary).lineLimit(2)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let fresh = job.lastProgressAt.map { context.date.timeIntervalSince($0) < 3 } ?? false
                        let moving = fresh && job.state == .running && p.phase == "downloading" && p.speed > 0
                        HStack {
                            Text("\(bytes(p.received)) received")
                            Spacer()
                            if moving {
                                Text(bytes(UInt64(clamping: Int64(min(p.speed, Double(Int64.max / 2))))) + "/s")
                                Text(p.remainingKnown ? "ETA " + eta(Double(p.remaining) / p.speed) : "ETA —")
                            } else { Text("Preparing / verifying…") }
                        }.font(.caption.monospacedDigit()).foregroundColor(.secondary)
                    }
                    if p.remainingKnown {
                        Text("Estimated network bytes remaining: " + bytes(p.remaining))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            } else if job.state.interrupted {
                ProgressView().tint(theme.primary)
                Text("Preparing download · " + bytes(job.expectedBytes) + " estimated")
                    .font(.caption).foregroundColor(.secondary)
            }
            if !job.detail.isEmpty {
                Text(job.detail).font(.callout).foregroundColor(job.state == .failed ? .orange : .secondary)
                    .textSelection(.enabled)
            }
            HStack {
                if job.state == .running {
                    Button { library.pauseDownload(job.id) } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(HubActionStyle(theme: theme, primary: false))
                        .disabled(job.progress?.phase == "committing")
                    Button("Cancel", role: .destructive) { cancelID = job.id }
                        .disabled(job.progress?.phase == "committing")
                } else if job.state == .paused || job.state == .failed {
                    Button { library.resumeDownload(job.id) } label: {
                        Label(job.state == .paused ? "Resume" : "Retry", systemImage: "play.fill")
                    }.buttonStyle(HubActionStyle(theme: theme)).disabled(library.busy)
                    Button("Cancel", role: .destructive) { cancelID = job.id }.disabled(library.busy)
                } else if job.state == .completed || job.state == .canceled {
                    Button("Remove task") { library.removeDownload(job.id) }.disabled(library.busy)
                }
                Spacer()
            }
        }.padding(14).modifier(HubPanel(theme: theme))
    }
}
