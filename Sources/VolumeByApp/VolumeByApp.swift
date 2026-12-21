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
                    Label(mixer.outputName ?? "출력 기기 확인 중", systemImage: "hifispeaker")
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    mixer.reset()
                    bridge.reset()
                } label: {
                    Label("전체 초기화", systemImage: "arrow.counterclockwise")
                }
                .disabled(mixer.levels.values.isEmpty && bridge.tabs.allSatisfy { $0.level == 100 })
                .help("저장한 앱 설정과 연결된 모든 탭의 볼륨을 원래대로 되돌립니다.")
            }
            .padding(16)
            Divider()
            HStack {
                Text("100% = 시스템 볼륨 그대로").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Toggle("모든 앱", isOn: $showAll).toggleStyle(.switch).controlSize(.small)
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
                            "재생 중인 앱이 없습니다", systemImage: "waveform",
                            description: Text("소리를 재생하거나 ‘모든 앱’을 켜서\n볼륨을 미리 설정하세요.")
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
                    Label(showSetup ? "연결 안내 닫기" : "브라우저 연결", systemImage: "puzzlepiece.extension")
                }
                if bridge.error != nil {
                    Text("연결 오류").foregroundStyle(.red)
                } else if !bridge.connected.isEmpty {
                    Text("탭 \(bridge.tabs.count)개").foregroundStyle(.secondary)
                }
                Spacer()
                Button("종료") { NSApp.terminate(nil) }.keyboardShortcut("q")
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
                Text("\(failure) · 시스템 설정 > 개인정보 보호 및 보안에서 시스템 오디오 녹음 권한을 확인하세요.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("다시 시도") { mixer.change(app.id, to: mixer.levels[app.id], retry: true) }
            }
            if !tabs.isEmpty {
                Divider()
                Button {
                    if !collapsed.insert(app.id).inserted { collapsed.remove(app.id) }
                } label: {
                    Label(
                        "미디어 탭 \(tabs.count)개 · 앱 볼륨 기준",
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
                    Image(systemName: "waveform").foregroundStyle(.tint).accessibilityLabel("재생 중")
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
                .help(level == 0 ? "음소거 해제" : "음소거")
                .accessibilityLabel("\(name) \(level == 0 ? "음소거 해제" : "음소거")")
                Slider(
                    value: Binding(get: { Double(level) }, set: { change(Int($0.rounded())) }),
                    in: 0...100, step: 1
                )
                .accessibilityLabel("\(name) 볼륨").accessibilityValue("\(level)%")
                Button {
                    change(100)
                } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 22, height: 22)
                }.disabled(level == 100).help("원래 볼륨으로").accessibilityLabel("\(name) 초기화")
            }.buttonStyle(.borderless)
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
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                for file in try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                    try Data(contentsOf: file).write(
                        to: folder.appendingPathComponent(file.lastPathComponent), options: .atomic)
                }
            }
            folderError = NSWorkspace.shared.open(folder) ? nil : "폴더를 열지 못했습니다."
        } catch {
            folderError = error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = bridge.error {
                Text("로컬 연결 실패: \(error)")
                Button("재시도") { bridge.start() }
            } else {
                Text(
                    bridge.connected.isEmpty
                        ? "확장 프로그램 연결" : "연결됨: " + bridge.connected.map(\.name).sorted().joined(separator: ", ")
                ).font(.headline)
                Text("Chrome·Edge는 확장 관리의 개발자 모드에서 아래 폴더를 ‘압축 해제된 확장 프로그램’으로 로드하세요.")
                Text("Safari는 설정 > 개발자에서 서명되지 않은 확장을 허용한 뒤 확장 프로그램에서 VolumeByApp을 켜세요.")
                Text("확장 아이콘을 눌러 연결 코드를 붙여넣고 사이트 접근을 허용한 다음, 기존 탭을 새로고침하세요.")
                if let folderError { Text(folderError).foregroundStyle(.red) }
                HStack {
                    Button("확장 폴더 열기", action: openExtension)
                    Button(copied ? "복사됨" : "연결 코드 복사") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(bridge.pairingCode, forType: .string)
                    }
                }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }
}
