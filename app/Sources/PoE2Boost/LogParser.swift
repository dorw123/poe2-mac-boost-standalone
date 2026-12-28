import Foundation

/// One game session, rebuilt from ~/Library/Logs/poe2-mac-boost.log.
struct GameSession: Identifiable {
    struct Sample {
        let minutes: Double
        let fps: Double
        let gpuBusy: Int
    }

    let id: String
    let pid: Int
    let started: String
    var cpuQos: Bool?
    var fullscreen: Bool?
    var untestedBuild = false
    var boostOff = false
    var samples: [Sample] = []

    /// Latest reported average (after the first 30 s sample, the 5-minute averages are the meaningful ones).
    var lastSample: Sample? { samples.last }
}

enum LogParser {
    /// Reads the last ~400 KB of the log and returns the sessions, newest first.
    static func sessions(from url: URL, limit: Int = 8) -> [GameSession] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 400_000
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? handle.readToEnd() else { return [] }
        let text = String(decoding: data, as: UTF8.self)

        // Create the regexes locally (no global non-Sendable state).
        guard let healthRegex = try? NSRegularExpression(
                  pattern: #"health \(([\d.]+) min\): ([\d.]+) fps, GPU (\d+)% busy"#),
              let loadedRegex = try? NSRegularExpression(
                  pattern: #"loaded \(standalone, pid (\d+)\)"#) else { return [] }

        var sessions: [GameSession] = []
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            let timestamp = line.count >= 19 ? String(line.prefix(19)) : ""

            if let m = loadedRegex.firstMatch(in: line, range: range),
               let pid = Int(ns.substring(with: m.range(at: 1))) {
                // The game re-execs on the same PID: the second "loaded" line belongs to the same session.
                if sessions.last?.pid != pid {
                    sessions.append(GameSession(id: "\(pid)-\(timestamp)", pid: pid, started: timestamp))
                }
                continue
            }
            guard !sessions.isEmpty else { continue }
            let i = sessions.count - 1

            if line.contains("boost: cpu qos on") {
                sessions[i].cpuQos = true
            } else if line.contains("boost: cpu qos off") {
                sessions[i].cpuQos = false
            } else if line.contains("boost off (Settings)") {
                sessions[i].boostOff = true
            } else if line.contains("hasn't been tested with boost") {
                sessions[i].untestedBuild = true
            } else if line.contains("boost: window ") {
                if line.contains(", fullscreen,") || line.contains(" fullscreen ") {
                    sessions[i].fullscreen = true
                } else if line.contains("windowed") {
                    sessions[i].fullscreen = false
                }
            } else if let m = healthRegex.firstMatch(in: line, range: range),
                      let minutes = Double(ns.substring(with: m.range(at: 1))),
                      let fps = Double(ns.substring(with: m.range(at: 2))),
                      let gpu = Int(ns.substring(with: m.range(at: 3))) {
                sessions[i].samples.append(.init(minutes: minutes, fps: fps, gpuBusy: gpu))
            }
        }
        return Array(sessions.suffix(limit).reversed())
    }
}
