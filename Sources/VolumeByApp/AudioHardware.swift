import AppKit
import AudioToolbox
import CoreAudio
import MixerDSP

struct AudioFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String.LocalizationValue, status: OSStatus? = nil) {
        self.message = String(localized: message) + (status.map { " (\($0))" } ?? "")
    }
}

private func check(_ status: OSStatus, _ message: String.LocalizationValue) throws {
    guard status == noErr else { throw AudioFailure(message, status: status) }
}

extension AudioObjectID {
    fileprivate func read<T>(_ selector: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, $0.baseAddress!)
        }
        try check(result, "Could not read the audio property.")
        return value
    }

    fileprivate func string(_ selector: AudioObjectPropertySelector) throws -> String {
        let ref = try read(selector, Optional<Unmanaged<CFString>>.none)
        guard let ref else { throw AudioFailure("The audio property has no value.") }
        return ref.takeRetainedValue() as String
    }

    fileprivate func ids(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size), "Could not get the audio list size.")
        guard size > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &values), "Could not read the audio list.")
        return Array(values.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}

struct OutputDevice: Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let sampleRate: Double

    static func current() throws -> Self {
        let id = try AudioObjectID(kAudioObjectSystemObject).read(kAudioHardwarePropertyDefaultOutputDevice, UInt32(0))
        guard id != kAudioObjectUnknown else { throw AudioFailure("No default output device.") }
        return try Self(
            id: id, uid: id.string(kAudioDevicePropertyDeviceUID),
            name: id.string(kAudioObjectPropertyName),
            sampleRate: id.read(kAudioDevicePropertyNominalSampleRate, 0.0))
    }
}

struct AudioApp: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL?
    var processes: [AudioObjectID] = []
    var playing = false

    static func discover(output: OutputDevice) throws -> [AudioApp] {
        var apps: [String: AudioApp] = [:]
        let running = NSWorkspace.shared.runningApplications
        for app in running where app.activationPolicy == .regular && !app.isTerminated {
            guard let key = app.bundleIdentifier, key != Bundle.main.bundleIdentifier else { continue }
            apps[key] = AudioApp(id: key, name: app.localizedName ?? key, url: app.bundleURL)
        }
        let owners = apps.keys.sorted { $0.count > $1.count }
        let objects = try AudioObjectID(kAudioObjectSystemObject).ids(kAudioHardwarePropertyProcessObjectList)
        for object in objects.sorted() {
            // Clients can disappear between enumeration and the individual HAL queries.
            guard let pid = try? object.read(kAudioProcessPropertyPID, pid_t(0)),
                pid > 0, pid != getpid(),
                let active = try? object.read(kAudioProcessPropertyIsRunningOutput, UInt32(0))
            else { continue }
            let client = NSRunningApplication(processIdentifier: pid)
            let bundle = (try? object.string(kAudioProcessPropertyBundleID)) ?? ""
            let identifier = bundle.isEmpty ? (client?.bundleIdentifier ?? "") : bundle
            guard !identifier.isEmpty, identifier != Bundle.main.bundleIdentifier else { continue }
            let key = owner(of: identifier, clientURL: client?.bundleURL, owners: owners, apps: apps)
            if apps[key] == nil {
                guard active != 0, let client, client.activationPolicy != .prohibited else { continue }
                apps[key] = AudioApp(id: key, name: client.localizedName ?? key, url: client.bundleURL)
            }
            let devices = try? object.ids(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            if let devices, !devices.isEmpty {
                guard devices.contains(output.id) else { continue }
            } else if active == 0 {
                continue
            }
            apps[key]?.processes.append(object)
            if active != 0 { apps[key]?.playing = true }
        }
        return apps.values.sorted { $0.id < $1.id }
    }

    static func owner(of identifier: String, clientURL: URL?, owners: [String], apps: [String: AudioApp]) -> String {
        if apps[identifier] != nil { return identifier }
        if let parent = owners.first(where: { identifier.hasPrefix($0 + ".") }) { return parent }
        if let path = clientURL?.path {
            for key in owners {
                if let url = apps[key]?.url, path.hasPrefix(url.path + "/Contents/") { return key }
            }
        }
        return identifier
    }
}

extension AudioStreamBasicDescription {
    fileprivate var isInterleavedFloat: Bool {
        guard mFormatID == kAudioFormatLinearPCM, (mFormatFlags & kAudioFormatFlagIsFloat) != 0 else { return false }
        return mBitsPerChannel == 32 && mChannelsPerFrame > 0 && mBytesPerFrame == mChannelsPerFrame * 4
    }
}

final class AudioRoute {
    let output: OutputDevice
    let processes: [AudioObjectID]
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var state: OpaquePointer?

    init(output: OutputDevice, processes: [AudioObjectID]) {
        self.output = output
        self.processes = processes
    }

    func start(gain: Float) throws {
        let description = CATapDescription(processes: processes, deviceUID: output.uid, stream: 0)
        description.name = "VolumeByApp"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "Could not access the app’s audio.")

        let spec: [String: Any] = [
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceNameKey: "VolumeByApp",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: output.uid, kAudioSubDeviceInputChannelsKey: 0]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]
        try check(
            AudioHardwareCreateAggregateDevice(spec as CFDictionary, &device), "Could not create the output route.")
        let inputs = try device.ids(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
        let outputs = try device.ids(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
        guard let input = inputs.last, let out = outputs.first,
            try device.ids(kAudioAggregateDevicePropertySubTapList).count == 1
        else { throw AudioFailure("Could not connect the audio streams.") }

        let source = try input.read(kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
        let destination = try out.read(kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
        guard source.isInterleavedFloat, destination.isInterleavedFloat,
            source.mChannelsPerFrame == destination.mChannelsPerFrame,
            source.mSampleRate == destination.mSampleRate
        else { throw AudioFailure("This output device’s audio format is not supported.") }
        guard let buffer = MixerCreate(gain, UInt32(inputs.count - 1), source.mChannelsPerFrame)
        else { throw AudioFailure("Could not create the audio buffer.") }
        state = buffer
        try check(MixerStart(buffer, device), "Could not start playback.")
    }

    func setGain(_ gain: Float) {
        if let state { MixerSetGain(state, gain) }
    }

    deinit {
        let stopped = state.map { MixerStop($0, device) } ?? noErr
        let destroyed = device == kAudioObjectUnknown ? noErr : AudioHardwareDestroyAggregateDevice(device)
        if let state, stopped == noErr || destroyed == noErr { MixerDestroy(state) }
        let removed = tap == kAudioObjectUnknown ? noErr : AudioHardwareDestroyProcessTap(tap)
        if stopped != noErr || destroyed != noErr || removed != noErr {
            NSLog("VolumeByApp: audio cleanup failed: \(stopped), \(destroyed), \(removed)")
        }
    }
}
