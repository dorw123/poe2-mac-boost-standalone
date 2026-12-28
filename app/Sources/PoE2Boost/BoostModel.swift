import Foundation
import AppKit

enum BoostPaths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let dest = home.appendingPathComponent("Library/Application Support/poe2-mac-boost")
    static let lib = dest.appendingPathComponent("libpoe2boost.dylib")
    static let gamePathFile = dest.appendingPathComponent("game-app-path")
    static let disabledFlag = dest.appendingPathComponent("disabled")
    static let cpuQosFlag = dest.appendingPathComponent("cpu_qos")
    static let settings = dest.appendingPathComponent("settings.json")
    static let log = home.appendingPathComponent("Library/Logs/poe2-mac-boost.log")

    /// The setup script bundled inside the app (copied there by build.sh).
    static var setupScript: URL? {
        Bundle.main.url(forResource: "poe2-boost-standalone", withExtension: "sh")
    }
}

/// No @State/@Observable (macros that need full Xcode, not just Command Line Tools): all state lives here.
@MainActor
final class BoostModel: ObservableObject {
    // Install state
    @Published var gameApp: URL?
    @Published var libInstalled = false

    // Toggles
    @Published var boostEnabled = true
    @Published var cpuQos = false
    @Published var concurrentCompute = true
    @Published var smallPasses = true
    @Published var mergePasses = true

    // Game and performance
    @Published var gameRunning = false
    @Published var sessions: [GameSession] = []

    // Install / rebuild
    @Published var setupRunning = false
    @Published var setupOutput = ""
    @Published var setupSucceeded: Bool?
    @Published var message: String?

    private var timer: Timer?
    private var setupProcess: Process?
    private var setupPipe: Pipe?
    private var lastLogDate: Date?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [self] _ in
            Task { @MainActor in self.refresh() }
        }
    }

    var isInstalled: Bool { gameApp != nil && libInstalled }

    // MARK: - Read state

    func refresh() {
        let fm = FileManager.default
        if let text = try? String(contentsOf: BoostPaths.gamePathFile, encoding: .utf8) {
            let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
            gameApp = fm.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        } else {
            gameApp = nil
        }
        libInstalled = fm.fileExists(atPath: BoostPaths.lib.path)
        boostEnabled = !fm.fileExists(atPath: BoostPaths.disabledFlag.path)
        cpuQos = fm.fileExists(atPath: BoostPaths.cpuQosFlag.path)

        let settings = readSettings()
        concurrentCompute = flag(settings, "concurrent_compute")
        smallPasses = flag(settings, "small_passes")
        mergePasses = flag(settings, "merge_passes")

        gameRunning = NSWorkspace.shared.runningApplications.contains {
            ($0.bundleIdentifier ?? "").hasPrefix("com.GGG.PathOfExile2")
        }

        // Re-parse the log only when it changed.
        let date = (try? fm.attributesOfItem(atPath: BoostPaths.log.path))?[.modificationDate] as? Date
        if date != lastLogDate {
            lastLogDate = date
            sessions = LogParser.sessions(from: BoostPaths.log)
        }
    }

    private func readSettings() -> [String: Any] {
        guard let data = try? Data(contentsOf: BoostPaths.settings),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    /// Same rule as the boost: a key is on unless explicitly `false`.
    private func flag(_ d: [String: Any], _ key: String) -> Bool {
        (d[key] as? Bool) ?? true
    }

    // MARK: - Toggles (apply on the next game start)

    func setBoost(_ on: Bool) {
        setFlagFile(BoostPaths.disabledFlag, present: !on)
    }

    func setCPU(_ on: Bool) {
        setFlagFile(BoostPaths.cpuQosFlag, present: on)
    }

    func setPart(_ key: String, _ on: Bool) {
        var d = readSettings()
        d["enabled"] = true
        d["notch"] = false
        for k in ["concurrent_compute", "small_passes", "merge_passes"] where d[k] == nil { d[k] = true }
        d[key] = on
        do {
            try FileManager.default.createDirectory(at: BoostPaths.dest, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: BoostPaths.settings, options: .atomic)
            message = nil
        } catch {
            message = "Could not save settings: \(error.localizedDescription)"
        }
        refresh()
    }

    private func setFlagFile(_ url: URL, present: Bool) {
        let fm = FileManager.default
        do {
            if present {
                try fm.createDirectory(at: BoostPaths.dest, withIntermediateDirectories: true)
                if !fm.fileExists(atPath: url.path) { try Data().write(to: url) }
            } else if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
            message = nil
        } catch {
            message = "Could not change the setting: \(error.localizedDescription)"
        }
        refresh()
    }

    // MARK: - Launch

    func launchGame() {
        guard let app = gameApp else { return }
        var args = ["-n", "-a", app.path]
        if boostEnabled && libInstalled {
            args += ["--env", "DYLD_INSERT_LIBRARIES=\(BoostPaths.lib.path)"]
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = args
        do {
            try p.run()
            message = boostEnabled ? "Starting the game with boost… Use fullscreen (⌘+Enter) so Game Mode kicks in."
                                   : "Starting the game without boost…"
        } catch {
            message = "Could not start the game: \(error.localizedDescription)"
        }
    }

    // MARK: - Install / rebuild

    func runSetup() {
        guard !setupRunning else { return }
        guard let script = BoostPaths.setupScript else {
            message = "Setup script missing from the app bundle: rebuild the app with app/build.sh."
            return
        }
        if gameRunning {
            message = "Quit the game before rebuilding."
            return
        }

        setupOutput = ""
        setupSucceeded = nil
        setupRunning = true
        message = nil

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script.path, "setup"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["POE2_NO_LAUNCHER"] = "1"
        p.environment = env

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self.appendSetup(text) }
        }
        p.terminationHandler = { [self] process in
            let status = process.terminationStatus
            Task { @MainActor in self.setupFinished(status) }
        }

        setupProcess = p
        setupPipe = pipe
        do {
            try p.run()
        } catch {
            setupRunning = false
            message = "Could not run setup: \(error.localizedDescription)"
        }
    }

    private func appendSetup(_ text: String) {
        // The script colours its output (print -P): strip ANSI codes.
        let clean = text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        setupOutput += clean
        if setupOutput.count > 20_000 { setupOutput = String(setupOutput.suffix(20_000)) }
    }

    private func setupFinished(_ status: Int32) {
        if let handle = setupPipe?.fileHandleForReading {
            handle.readabilityHandler = nil
            let rest = handle.readDataToEndOfFile()
            if !rest.isEmpty { appendSetup(String(decoding: rest, as: UTF8.self)) }
        }
        setupPipe = nil
        setupProcess = nil
        setupRunning = false
        setupSucceeded = status == 0
        message = status == 0 ? "Boost built and installed." : "Setup failed (code \(status)). See the output below."
        lastLogDate = nil
        refresh()
    }

    // MARK: - Misc

    func openLog() {
        if FileManager.default.fileExists(atPath: BoostPaths.log.path) {
            NSWorkspace.shared.open(BoostPaths.log)
        } else {
            message = "No log yet: start the game with boost once."
        }
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: BoostPaths.dest, withIntermediateDirectories: true)
        NSWorkspace.shared.open(BoostPaths.dest)
    }
}
