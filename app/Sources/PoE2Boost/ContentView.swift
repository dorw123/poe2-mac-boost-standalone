import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject private var model: BoostModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                playButton
                if let message = model.message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                settingsBox
                performanceBox
                installBox
                footer
            }
            .padding(18)
        }
        .frame(width: 540, height: 760)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("PoE2 Boost").font(.title2.weight(.bold))
                HStack(spacing: 6) {
                    StatusBadge(text: model.isInstalled ? "Installed" : "Not installed",
                                color: model.isInstalled ? .green : .orange)
                    StatusBadge(text: model.boostEnabled ? "Boost on" : "Boost off",
                                color: model.boostEnabled ? .green : .gray)
                    if model.cpuQos { StatusBadge(text: "CPU boost", color: .blue) }
                    if model.gameRunning { StatusBadge(text: "Game running", color: .purple) }
                }
            }
            Spacer()
        }
    }

    // MARK: Play

    private var playButton: some View {
        Button {
            model.launchGame()
        } label: {
            HStack {
                Image(systemName: model.gameRunning ? "gamecontroller.fill" : "play.fill")
                Text(model.gameRunning ? "Path of Exile 2 is running" : "Play Path of Exile 2")
                    .font(.title3.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
        .tint(.orange)
        .controlSize(.large)
        .disabled(model.gameApp == nil || model.gameRunning || model.setupRunning)
        .help(model.gameApp == nil ? "Install the boost first (below)" : "Starts the game with the settings below")
    }

    // MARK: Settings

    private var settingsBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { model.boostEnabled }, set: { model.setBoost($0) })) {
                    OptionLabel(title: "Boost", detail: "Master switch. Off = the game starts normally.")
                }
                Divider()
                Group {
                    Toggle(isOn: Binding(get: { model.concurrentCompute }, set: { model.setPart("concurrent_compute", $0) })) {
                        OptionLabel(title: "Concurrent compute", detail: "Lets the game's compute work run in parallel on the GPU. The biggest gain.")
                    }
                    Toggle(isOn: Binding(get: { model.smallPasses }, set: { model.setPart("small_passes", $0) })) {
                        OptionLabel(title: "Small passes as compute", detail: "Small post-processing passes run as compute dispatches.")
                    }
                    Toggle(isOn: Binding(get: { model.mergePasses }, set: { model.setPart("merge_passes", $0) })) {
                        OptionLabel(title: "Pass merging", detail: "Merges consecutive render passes.")
                    }
                    Toggle(isOn: Binding(get: { model.cpuQos }, set: { model.setCPU($0) })) {
                        OptionLabel(title: "CPU boost (experimental)", detail: "Keeps game threads on the performance cores. Tested on one Mac only.")
                    }
                }
                .disabled(!model.boostEnabled)
                Text("Changes apply the next time you start the game.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .padding(6)
        } label: {
            Label("Settings", systemImage: "slider.horizontal.3")
        }
    }

    // MARK: Performance

    private var performanceBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if let latest = model.sessions.first, let sample = latest.lastSample {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(format: "%.0f", sample.fps))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("average FPS").foregroundStyle(.secondary)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("GPU \(sample.gpuBusy)% busy")
                            Text(sample.minutes < 1 ? "first 30 s" : String(format: "%.0f-min average", sample.minutes))
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    if latest.fullscreen == false {
                        Label("The game ran windowed: use fullscreen (⌘+Enter) so Game Mode kicks in.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if latest.untestedBuild {
                        Label("Game build not yet validated upstream: if you see glitches, turn the parts off one by one.", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Play a few minutes with boost: each session's FPS shows up here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if !model.sessions.isEmpty {
                    Divider()
                    Text("Recent sessions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(model.sessions) { session in
                        SessionRow(session: session)
                    }
                }
            }
            .padding(6)
        } label: {
            Label("Performance", systemImage: "speedometer")
        }
    }

    // MARK: Install

    private var installBox: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                StatusLine(ok: model.gameApp != nil,
                           text: model.gameApp.map { "Game: \($0.path)" } ?? "Game not set up yet")
                StatusLine(ok: model.libInstalled,
                           text: model.libInstalled ? "Boost library installed" : "Boost library not built yet")
                HStack {
                    Button {
                        model.runSetup()
                    } label: {
                        Label(model.isInstalled ? "Rebuild boost" : "Install boost",
                              systemImage: "hammer")
                    }
                    .disabled(model.setupRunning || model.gameRunning)
                    if model.setupRunning {
                        ProgressView().controlSize(.small)
                        Text("Building… (about a minute)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                if !model.setupOutput.isEmpty {
                    ScrollView {
                        Text(model.setupOutput)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(6)
                    }
                    .frame(height: 140)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
                Text("Rebuild after a game update or if the library is missing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        } label: {
            Label("Install", systemImage: "shippingbox")
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Open log") { model.openLog() }
                Button("Open boost folder") { model.openFolder() }
                Spacer()
            }
            .buttonStyle(.link)
            Text("Unofficial. GGG's terms forbid modifying the game client: use at your own risk.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Components

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }
}

struct OptionLabel: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct StatusLine: View {
    let ok: Bool
    let text: String

    var body: some View {
        Label {
            Text(text).lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
        }
        .font(.callout)
    }
}

struct SessionRow: View {
    let session: GameSession

    var body: some View {
        HStack(spacing: 8) {
            Text(String(session.started.dropFirst(5)))  // without the year: MM-DD HH:MM:SS
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
            if let s = session.lastSample {
                Text(String(format: "%.1f FPS", s.fps)).font(.callout.weight(.semibold)).monospacedDigit()
                Text("GPU \(s.gpuBusy)%").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("no measurements").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if session.boostOff { StatusBadge(text: "boost off", color: .gray) }
            if session.cpuQos == true { StatusBadge(text: "CPU", color: .blue) }
            if let fs = session.fullscreen {
                StatusBadge(text: fs ? "fullscreen" : "windowed", color: fs ? .green : .orange)
            }
        }
    }
}
