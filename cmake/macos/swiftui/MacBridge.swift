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
    case executableMissing, unsupportedSchema
    case commandFailed(Int32, String)
    var errorDescription: String? {
        switch self {
        case .executableMissing: return "AliceHubClassic is missing from the bundle."
        case .unsupportedSchema: return "Unsupported backend library format."
        case let .commandFailed(status, log):
            return "Backend exited with status \(status)." + (log.isEmpty ? "" : "\n\(log)")
        }
    }
}
enum MacBridge {
    static func run(_ args: [String], captureJSON: Bool = false) throws -> Data {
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
        process.standardError = output
        if captureJSON { process.standardOutput = pipe } else { process.standardOutput = output }
        try process.run()
        // Drain the JSON pipe while the child is running.
        let data = captureJSON ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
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
    private func apply(_ snapshot: MacLibrarySnapshot) { root = snapshot.root; games = snapshot.games }
    private func begin(_ text: String) { busy = true; Self.activeSession = true; status = text; error = nil; notice = "" }
    private func end() { busy = false; Self.activeSession = false; status = "" }
    func reveal(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            error = "Folder does not exist yet: \(path)"; return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
