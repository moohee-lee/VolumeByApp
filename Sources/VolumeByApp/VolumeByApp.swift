import SwiftUI

private final class AppDelegate: NSObject, NSApplicationDelegate {
    let mixer = Mixer()
    let bridge = TabBridge()

    func applicationDidFinishLaunching(_ notification: Notification) {
        bridge.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge.stop()
        mixer.stop()
    }
}

@main
struct VolumeByApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("VolumeByApp", systemImage: "slider.vertical.3") {
            MixerPanel(mixer: delegate.mixer, bridge: delegate.bridge)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MixerPanel: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject var bridge: TabBridge
    @State private var showAll = false
    @State private var showSetup = false
    @State private var collapsed: Set<String> = []

    private var apps: [AudioApp] {
        var rows = mixer.apps.filter { app in
            showAll || app.playing || mixer.levels[app.id] != 100
                || bridge.tabs.contains { $0.browser.bundleID == app.id }
        }
        for browser in bridge.connected where !rows.contains(where: { $0.id == browser.bundleID }) {
            if bridge.tabs.contains(where: { $0.browser == browser }) {
                rows.append(AudioApp(id: browser.bundleID, name: browser.name, url: nil))
            }
        }
        return rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VolumeByApp").font(.title2.bold())
                    Label(mixer.outputName ?? String(localized: "Detecting output…"), systemImage: "hifispeaker")
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    mixer.reset()
                    bridge.reset()
                } label: {
                    Label("Reset All", systemImage: "arrow.counterclockwise")
                }
                .disabled(mixer.levels.values.isEmpty && bridge.tabs.allSatisfy { $0.level == 100 })
                .help("Reset saved app volumes and all connected tabs.")
            }
            .padding(16)
            Divider()
            HStack {
                Text("100% = system volume").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Toggle("All Apps", isOn: $showAll).toggleStyle(.switch).controlSize(.small)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            if let error = mixer.error {
                Label(error, systemImage: "exclamationmark.triangle").padding(.horizontal)
            }
            let rows = apps
            ScrollView {
                LazyVStack(spacing: 8) {
                    if rows.isEmpty {
                        ContentUnavailableView(
                            "No audio playing", systemImage: "waveform",
                            description: Text("Play some audio or turn on All Apps to set volumes in advance.")
                        )
                        .frame(minHeight: 160)
                    }
                    ForEach(rows) { app in
                        group(app)
                    }
                }.padding(.horizontal, 12).padding(.bottom, 12)
            }
            .frame(height: showSetup ? 160 : 322)
            Divider()
            if showSetup {
                BrowserSetup(bridge: bridge)
                Divider()
            }
            HStack {
                Button {
                    showSetup.toggle()
                } label: {
                    Label(
                        showSetup ? String(localized: "Close Setup") : String(localized: "Connect Browser"),
                        systemImage: "puzzlepiece.extension")
                }
                if bridge.error != nil {
                    Text("Connection error").foregroundStyle(.red)
                } else if !bridge.connected.isEmpty {
                    Text("Tabs: \(bridge.tabs.count)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }.buttonStyle(.borderless).padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: 388)
        .onAppear {
            mixer.visible = true
            mixer.refresh()
        }
        .onDisappear { mixer.visible = false }
    }

    private func group(_ app: AudioApp) -> some View {
        let tabs = bridge.tabs.filter { $0.browser.bundleID == app.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let url = app.url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 32, height: 32).accessibilityHidden(true)
                } else {
                    Image(systemName: "globe").font(.title2).frame(width: 32)
                }
                if mixer.apps.contains(where: { $0.id == app.id }) {
                    LevelRow(name: app.name, playing: app.playing, level: mixer.levels[app.id]) {
                        mixer.change(app.id, to: $0)
                    }
                } else {
                    Text(app.name).font(.headline)
                }
            }
            if let failure = mixer.failures[app.id] {
                Text("\(failure) Check system audio recording access in System Settings → Privacy & Security.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Retry") { mixer.change(app.id, to: mixer.levels[app.id], retry: true) }
            }
            if !tabs.isEmpty {
                Divider()
                Button {
                    if !collapsed.insert(app.id).inserted { collapsed.remove(app.id) }
                } label: {
                    Label(
                        "Media tabs: \(tabs.count) · Relative to app volume",
                        systemImage: collapsed.contains(app.id) ? "chevron.right" : "chevron.down")
                }.buttonStyle(.borderless).font(.callout)
                if !collapsed.contains(app.id) {
                    ForEach(tabs) { tab in
                        LevelRow(name: tab.title, playing: tab.playing, level: tab.level) {
                            bridge.change(tab.id, to: $0)
                        }.padding(.leading, 20)
                    }
                }
            }
        }
        .padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct LevelRow: View {
    let name: String
    let playing: Bool
    let level: Int
    let change: (Int) -> Void
    @State private var beforeMute = 100

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text(name).font(.headline).lineLimit(1).help(name)
                if playing {
                    Image(systemName: "waveform").foregroundStyle(.tint).accessibilityLabel("Playing")
                }
                Spacer()
                Text("\(level)%").monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button {
                    if level > 0 {
                        beforeMute = level
                        change(0)
                    } else {
                        change(beforeMute)
                    }
                } label: {
                    Image(systemName: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 22, height: 22)
                }
                .help(level == 0 ? Text("Unmute") : Text("Mute"))
                .accessibilityLabel(level == 0 ? Text("Unmute \(name)") : Text("Mute \(name)"))
                Slider(
                    value: Binding(get: { Double(level) }, set: { change(Int($0.rounded())) }),
                    in: 0...100, step: 1
                )
                .accessibilityLabel("Volume for \(name)").accessibilityValue("\(level)%")
                Button {
                    change(100)
                } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 22, height: 22)
                }.disabled(level == 100).help("Reset volume").accessibilityLabel("Reset \(name)")
            }.buttonStyle(.borderless)
        }
    }
}

// Update the unpacked extension in place so the browser keeps its registered path.
func installExtension(from source: URL, to folder: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    for file in try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) {
        let destination = folder.appendingPathComponent(file.lastPathComponent)
        if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            try installExtension(from: file, to: destination)
        } else {
            try Data(contentsOf: file).write(to: destination, options: .atomic)
        }
    }
}

private struct BrowserSetup: View {
    @ObservedObject var bridge: TabBridge
    @State private var copied = false
    @State private var folderError: String?

    private func openExtension() {
        do {
            let manager = FileManager.default
            let adjacent = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Chromium")
            var folder = adjacent
            if !manager.fileExists(atPath: adjacent.appendingPathComponent("manifest.json").path) {
                guard let source = Bundle.main.url(forResource: "Chromium", withExtension: nil) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let support = try manager.url(
                    for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true)
                folder = support.appendingPathComponent("VolumeByApp/Chromium")
                try installExtension(from: source, to: folder)
            }
            folderError = NSWorkspace.shared.open(folder) ? nil : String(localized: "Could not open the folder.")
        } catch {
            folderError = error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = bridge.error {
                Text("Local connection failed: \(error)")
                Button("Retry") { bridge.start() }
            } else {
                if bridge.connected.isEmpty {
                    Text("Connect the extension").font(.headline)
                } else {
                    Text("Connected: \(bridge.connected.map(\.name).sorted().formatted())").font(.headline)
                }
                Text(
                    "Chrome or Edge: Enable Developer mode in Extensions, then use Load unpacked to select the folder below."
                )
                Text(
                    "Safari: Allow unsigned extensions in Settings → Developer, then enable VolumeByApp in Extensions.")
                Text("Click the extension, paste the code, allow site access, then reload your tabs.")
                if let folderError { Text(folderError).foregroundStyle(.red) }
                HStack {
                    Button("Open Extension Folder", action: openExtension)
                    Button(copied ? String(localized: "Copied") : String(localized: "Copy Pairing Code")) {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(bridge.pairingCode, forType: .string)
                    }
                }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }
}
