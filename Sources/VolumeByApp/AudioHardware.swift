import AppKit
import AudioToolbox
import CoreAudio
import MixerDSP

struct AudioFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

private func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw AudioFailure("\(action) 실패 (\(status))") }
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
        try check(result, "오디오 속성 읽기")
        return value
    }

    fileprivate func string(_ selector: AudioObjectPropertySelector) throws -> String {
        let ref = try read(selector, Optional<Unmanaged<CFString>>.none)
        guard let ref else { throw AudioFailure("오디오 속성 값이 없습니다.") }
        return ref.takeRetainedValue() as String
    }

    fileprivate func ids(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size), "오디오 목록 크기 확인")
        guard size > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &values), "오디오 목록 읽기")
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
        guard id != kAudioObjectUnknown else { throw AudioFailure("기본 출력 기기가 없습니다.") }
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
        try check(AudioHardwareCreateProcessTap(description, &tap), "앱 오디오 연결")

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
        try check(AudioHardwareCreateAggregateDevice(spec as CFDictionary, &device), "출력 경로 생성")
        let inputs = try device.ids(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
        let outputs = try device.ids(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
        guard let input = inputs.last, let out = outputs.first,
            try device.ids(kAudioAggregateDevicePropertySubTapList).count == 1
        else { throw AudioFailure("오디오 스트림을 연결할 수 없습니다.") }

        let source = try input.read(kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
        let destination = try out.read(kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription())
        guard source.isInterleavedFloat, destination.isInterleavedFloat,
            source.mChannelsPerFrame == destination.mChannelsPerFrame,
            source.mSampleRate == destination.mSampleRate
        else { throw AudioFailure("이 출력 기기의 오디오 형식은 지원하지 않습니다.") }
        guard let buffer = MixerCreate(gain, UInt32(inputs.count - 1), source.mChannelsPerFrame)
        else { throw AudioFailure("오디오 버퍼를 만들 수 없습니다.") }
        state = buffer
        try check(MixerStart(buffer, device), "오디오 재생")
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
