import AppKit
import Combine
import CoreAudio

struct Levels {
    private(set) var values: [String: Int]

    init(_ saved: [String: Int] = [:]) {
        values = saved.filter { (0..<100).contains($0.value) }
    }

    subscript(_ id: String) -> Int {
        get { values[id] ?? 100 }
        set { values[id] = newValue >= 100 ? nil : max(0, newValue) }
    }
}

private struct Snapshot: Equatable {
    var output: OutputDevice?
    var apps: [AudioApp] = []
    var failures: [String: String] = [:]
    var error: String?
}

// Serialize HAL work, including the first permission prompt, off the UI thread.
private final class Engine {
    private var routes: [String: AudioRoute] = [:]
    private var snapshot = Snapshot()

    func refresh(_ levels: Levels) -> Snapshot {
        do {
            let output = try OutputDevice.current()
            let apps = try AudioApp.discover(output: output)
            if snapshot.output != output {
                routes.removeAll()
                snapshot.failures.removeAll()
            }
            snapshot.output = output
            snapshot.apps = apps
            snapshot.error = nil
            let ids = Set(apps.map(\.id))
            routes = routes.filter { ids.contains($0.key) }
            snapshot.failures = snapshot.failures.filter { ids.contains($0.key) }
            for app in apps where levels[app.id] != 100 || routes[app.id] != nil {
                apply(app.id, level: levels[app.id])
            }
        } catch {
            routes.removeAll()
            snapshot = Snapshot(error: error.localizedDescription)
        }
        return snapshot
    }

    func apply(_ id: String, level: Int, retry: Bool = false) {
        if level == 100 || retry { snapshot.failures[id] = nil }
        guard level < 100, let output = snapshot.output,
            let app = snapshot.apps.first(where: { $0.id == id }),
            !app.processes.isEmpty
        else {
            routes[id] = nil
            return
        }
        if routes[id]?.processes != app.processes { routes[id] = nil }
        let gain = Float(level) / 100
        if let route = routes[id] {
            route.setGain(gain)
        } else if snapshot.failures[id] == nil {
            do {
                let route = AudioRoute(output: output, processes: app.processes)
                try route.start(gain: gain)
                routes[id] = route
            } catch {
                snapshot.failures[id] = error.localizedDescription
            }
        }
    }

    func stop() {
        routes.removeAll()
        snapshot.failures.removeAll()
    }

    var failures: [String: String] { snapshot.failures }
}

final class Mixer: ObservableObject {
    private static let defaultsKey = "applicationLevels"
    @Published private(set) var levels = Levels(
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:])
    @Published private var snapshot = Snapshot()
    private let queue = DispatchQueue(label: "local.soundmixer.audio", qos: .userInitiated)
    private let engine = Engine()
    private var timer: Timer?
    private var refreshing = false
    private var pendingRefresh = false
    private var listener: AudioObjectPropertyListenerBlock?
    private var watched = [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice]
    var visible = false

    var apps: [AudioApp] { snapshot.apps }
    var outputName: String? { snapshot.output?.name }
    var error: String? { snapshot.error }
    var failures: [String: String] { snapshot.failures }

    init() {
        let onChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.visible || !self.levels.values.isEmpty else { return }
            self.refresh()
        }
        listener = onChange
        watched = watched.filter { selector in
            var property = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            let result = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &property, .main, onChange)
            if result != noErr { NSLog("VolumeByApp: HAL listener unavailable (\(result)), polling instead") }
            return result == noErr
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.visible || !self.levels.values.isEmpty else { return }
            self.refresh()
        }
    }

    func refresh() {
        guard !refreshing else {
            pendingRefresh = true
            return
        }
        refreshing = true
        queue.async { [engine, levels] in
            let result = engine.refresh(levels)
            DispatchQueue.main.async {
                if self.snapshot != result { self.snapshot = result }
                self.refreshing = false
                if self.pendingRefresh {
                    self.pendingRefresh = false
                    self.refresh()
                }
            }
        }
    }

    func change(_ id: String, to level: Int, retry: Bool = false) {
        levels[id] = level
        UserDefaults.standard.set(levels.values, forKey: Self.defaultsKey)
        queue.async { [engine, levels] in
            engine.apply(id, level: levels[id], retry: retry)
            let errors = engine.failures
            DispatchQueue.main.async {
                if self.snapshot.failures != errors { self.snapshot.failures = errors }
            }
        }
    }

    func reset() {
        levels = Levels()
        UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
        queue.async { [engine] in
            engine.stop()
            DispatchQueue.main.async { self.snapshot.failures = [:] }
        }
    }

    func stop() {
        timer?.invalidate()
        if let listener {
            for selector in watched {
                var property = AudioObjectPropertyAddress(
                    mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
                AudioObjectRemovePropertyListenerBlock(
                    AudioObjectID(kAudioObjectSystemObject), &property, .main, listener)
            }
        }
        queue.sync { engine.stop() }
    }
}
