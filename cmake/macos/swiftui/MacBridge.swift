import Foundation
import SwiftUI
import AppKit

struct MacGame: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let engine: String
    let engineLabel: String
    let path: String
    let savePath: String?
    let managerPath: String?
    let artworkPath: String?
    let encoding: String?
}
struct MacLibrarySnapshot: Decodable {
    let schema: Int
    let root: String
    let games: [MacGame]
}
enum MacBridgeError: LocalizedError {
    case executableMissing, unsupportedSchema, downloadPaused, downloadCanceled
    case commandFailed(Int32, String)
    var errorDescription: String? {
        switch self {
        case .executableMissing: return "AliceHubClassic is missing from the bundle."
        case .unsupportedSchema: return "Unsupported backend library format."
        case .downloadPaused: return "Download paused."
        case .downloadCanceled: return "Download canceled."
        case let .commandFailed(status, log):
            return "Backend exited with status \(status)." + (log.isEmpty ? "" : "\n\(log)")
        }
    }
}
enum MacBridge {
    static func run(_ args: [String], captureJSON: Bool = false, extraEnvironment: [String: String] = [:]) throws -> Data {
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/AliceHubClassic")
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: executable.path) else { throw MacBridgeError.executableMissing }
        let temporary = fm.temporaryDirectory.appendingPathComponent("AliceHub-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temporary) }
        let log = temporary.appendingPathComponent("backend.log")
        guard fm.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: log)
        defer { output.closeFile() }
        let pipe = Pipe()
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        if !extraEnvironment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(extraEnvironment) { _, new in new }
        }
        process.standardError = output
        if captureJSON { process.standardOutput = pipe } else { process.standardOutput = output }
        try process.run()
        // Drain the JSON pipe while the child is running.
        let data = captureJSON ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
        if args.first == "--macos-online-install", process.terminationReason == .exit {
            if process.terminationStatus == 75 { throw MacBridgeError.downloadPaused }
            if process.terminationStatus == 76 { throw MacBridgeError.downloadCanceled }
        }
        guard process.terminationStatus == 0 else {
            let bytes = (try? Data(contentsOf: log, options: .mappedIfSafe)) ?? Data()
            let diagnostic = String(decoding: bytes.suffix(8192), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw MacBridgeError.commandFailed(process.terminationStatus, diagnostic)
        }
        return data
    }
    static func library() throws -> MacLibrarySnapshot {
        let data = try run(["--macos-library-json"], captureJSON: true)
        let snapshot = try JSONDecoder().decode(MacLibrarySnapshot.self, from: data)
        guard snapshot.schema == 1 else { throw MacBridgeError.unsupportedSchema }
        return snapshot
    }
}
@MainActor
final class MacLibrary: ObservableObject {
    @Published private(set) var games: [MacGame] = []
    @Published private(set) var root = ""
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published var error: String?
    @Published private(set) var notice = ""
    @Published private(set) var operationRevision = 0
    @Published private(set) var downloads: [NativeDownloadJob] = []
    @Published private(set) var activeDownloadID: String?
    private var downloadControl: NativeDownloadControl?
    private var downloadsRoot = ""
    static var activeSession = false

    func refresh() {
        guard !busy else { return }
        begin("Loading library…")
        Task {
            defer { end() }
            do { apply(try await Task.detached { try MacBridge.library() }.value) }
            catch { self.error = error.localizedDescription }
        }
    }
    func play(_ game: MacGame) { execute(["--macos-play", game.id], message: "Playing \(game.name)…") }
    func classic(_ screen: String? = nil, game: MacGame? = nil) {
        var args: [String] = []
        if let screen = screen {
            args = ["--macos-open", screen]
            if let game = game { args.append(game.id) }
        }
        execute(args, message: "Close the classic window to return.")
    }
    func perform(_ args: [String], message: String) { execute(args, message: message) }
    func request<T: Decodable>(_ args: [String], message: String, as: T.Type) async throws -> T {
        guard !busy else { throw CocoaError(.userCancelled) }
        begin(message)
        defer { end() }
        let data = try await Task.detached { try MacBridge.run(args, captureJSON: true) }.value
        return try JSONDecoder().decode(T.self, from: data)
    }
    private func execute(_ args: [String], message: String) {
        guard !busy else { return }
        begin(message)
        Task {
            defer { end(); operationRevision &+= 1; NSApp.activate(ignoringOtherApps: true) }
            do { _ = try await Task.detached { try MacBridge.run(args) }.value; notice = "Operation completed." }
            catch { self.error = error.localizedDescription }
            do { apply(try await Task.detached { try MacBridge.library() }.value) }
            catch { if self.error == nil { self.error = error.localizedDescription } }
        }
    }
    private func apply(_ snapshot: MacLibrarySnapshot) {
        root = snapshot.root; games = snapshot.games
        if downloadsRoot != root {
            downloadsRoot = root
            downloads = NativeDownloadJob.restore(root: root)
            persistDownloads()
        }
    }
    private func persistDownloads() {
        if !downloadsRoot.isEmpty { NativeDownloadJob.save(downloads, root: downloadsRoot) }
    }
    private func editDownload(_ id: String, _ change: (inout NativeDownloadJob) -> Void) {
        if let i = downloads.firstIndex(where: { $0.id == id }) { change(&downloads[i]) }
    }
    func startDownload(id: String, title: String, instanceID: String, update: Bool, expectedBytes: Int64) {
        guard !busy, !root.isEmpty else { return }
        launchDownload(NativeDownloadJob(id: id, title: title, instanceID: instanceID, update: update,
                                        expectedBytes: UInt64(max(0, expectedBytes))))
    }
    func resumeDownload(_ id: String) {
        guard !busy, let job = downloads.first(where: { $0.id == id }),
              job.state == .paused || job.state == .failed else { return }
        // The installer rechecks the exact previously reviewed target and current
        // consent. If either changed, it fails rather than replacing another game.
        launchDownload(job)
    }
    private func launchDownload(_ original: NativeDownloadJob) {
        guard !busy, !root.isEmpty else { return }
        let control: NativeDownloadControl
        do { control = try NativeDownloadControl() }
        catch { self.error = error.localizedDescription; return }
        var job = original
        job.state = .running; job.progress = nil; job.lastProgressAt = nil; job.detail = ""
        downloads.removeAll { $0.id == job.id }
        downloads.insert(job, at: 0)
        activeDownloadID = job.id; downloadControl = control
        begin("Downloading " + job.title + "…")
        persistDownloads()
        let id = job.id
        let args = ["--macos-online-install", id, job.instanceID, job.update ? "update" : "new"]
        let environment = control.environment
        Task {
            let poll = Task {
                while !Task.isCancelled {
                    if let snapshot = control.snapshot(), activeDownloadID == id {
                        editDownload(id) { item in
                            if item.progress != snapshot {
                                item.progress = snapshot; item.lastProgressAt = Date()
                            }
                        }
                    }
                    do { try await Task.sleep(nanoseconds: 250_000_000) } catch { break }
                }
            }
            defer {
                poll.cancel()
                control.cleanup()
                downloadControl = nil; activeDownloadID = nil
                end(); persistDownloads(); operationRevision &+= 1
            }
            do {
                _ = try await Task.detached { try MacBridge.run(args, extraEnvironment: environment) }.value
                editDownload(id) { item in
                    item.state = .completed; item.detail = "Installed successfully."
                    if let snapshot = control.snapshot() { item.progress = snapshot }
                }
                notice = job.title + " installed."
            } catch MacBridgeError.downloadPaused {
                editDownload(id) { item in item.state = .paused; item.detail = "Paused. Resumable cache retained." }
            } catch MacBridgeError.downloadCanceled {
                editDownload(id) { item in item.state = .canceled; item.detail = "Canceled. Partial files removed." }
            } catch {
                editDownload(id) { item in item.state = .failed; item.detail = error.localizedDescription }
            }
            // Only after the backend has finished rollback/commit and released its lock.
            do { apply(try await Task.detached { try MacBridge.library() }.value) }
            catch { if self.error == nil { self.error = error.localizedDescription } }
        }
    }
    func pauseDownload(_ id: String) { requestDownloadStop(id, cancel: false) }
    func cancelDownload(_ id: String) {
        guard let job = downloads.first(where: { $0.id == id }) else { return }
        if job.state == .running { requestDownloadStop(id, cancel: true); return }
        guard !busy, job.state == .paused || job.state == .failed else { return }
        activeDownloadID = id
        editDownload(id) { $0.state = .canceling; $0.detail = "Removing partial files…" }
        begin("Removing cached download…")
        persistDownloads()
        Task {
            defer { activeDownloadID = nil; end(); persistDownloads(); operationRevision &+= 1 }
            do {
                _ = try await Task.detached { try MacBridge.run(["--macos-online-clear-cache", id]) }.value
                editDownload(id) { $0.state = .canceled; $0.detail = "Canceled. Partial files removed." }
            } catch {
                editDownload(id) { $0.state = .failed; $0.detail = error.localizedDescription }
            }
        }
    }
    private func requestDownloadStop(_ id: String, cancel: Bool) {
        guard activeDownloadID == id, let control = downloadControl,
              let job = downloads.first(where: { $0.id == id }), job.state == .running,
              job.progress?.phase != "committing" else { return }
        do {
            try control.stop(cancel: cancel)
            editDownload(id) { item in
                item.state = cancel ? .canceling : .pausing
                item.detail = "Waiting for the installer to stop safely…"
            }
            status = cancel ? "Canceling safely…" : "Pausing safely…"
            persistDownloads()
        } catch { self.error = error.localizedDescription }
    }
    func removeDownload(_ id: String) {
        guard !busy, let job = downloads.first(where: { $0.id == id }),
              job.state == .completed || job.state == .canceled else { return }
        downloads.removeAll { $0.id == id }; persistDownloads()
    }
    private func begin(_ text: String) { busy = true; Self.activeSession = true; status = text; error = nil; notice = "" }
    private func end() { busy = false; Self.activeSession = false; status = "" }
    func reveal(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            error = "Folder does not exist yet: \(path)"; return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
