import CoreAudio
import Foundation

enum AudioTransport: Sendable {
    case builtIn, bluetooth, airPlay, hdmi, displayPort, usb, thunderbolt, virtual, aggregate, continuity, unknown

    init(_ raw: UInt32) {
        switch raw {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeThunderbolt: self = .thunderbolt
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: self = .aggregate
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            self = .continuity
        default: self = .unknown
        }
    }

    var label: String {
        switch self {
        case .builtIn: "Built-in"
        case .bluetooth: "Bluetooth"
        case .airPlay: "AirPlay"
        case .hdmi: "HDMI"
        case .displayPort: "DisplayPort"
        case .usb: "USB"
        case .thunderbolt: "Thunderbolt"
        case .virtual: "Virtual"
        case .aggregate: "Aggregate"
        case .continuity: "Continuity"
        case .unknown: ""
        }
    }
}

struct AudioOutput: Identifiable, Equatable, Sendable {
    enum Target: Equatable, Sendable {
        /// A CoreAudio device, switched instantly. Older macOS exposes AirPlay speakers as data sources.
        case device(AudioDeviceID, dataSource: UInt32?)
        /// An AirPlay speaker reachable only through Control Center. Names can repeat, hence `occurrence`.
        case controlCenter(name: String, occurrence: Int)
    }

    let id: String
    let target: Target
    let name: String
    let transport: AudioTransport
    var detail: String?
    var usesHeadphoneJack = false
    var airPlay: AirPlayBrowser.Info?

    var subtitle: String { detail ?? transport.label }
    var symbolName: String { DeviceIcon.symbol(for: self) }
}

@MainActor
final class AudioDeviceManager {
    private static let controlCenterNamesKey = "airPlayNames"
    private static let activeAirPlayKey = "activeAirPlay"

    private(set) var outputs: [AudioOutput] = []
    private(set) var currentID: String?
    var onChange: (() -> Void)?
    var onError: ((Error) -> Void)?

    private let airPlay = AirPlayBrowser()
    private let controlCenter = ControlCenterBridge()
    /// AirPlay speakers in Control Center's order (duplicates kept), learned whenever we switch
    /// through it. Until then the list comes from Bonjour.
    private var controlCenterNames: [String] {
        didSet { UserDefaults.standard.set(controlCenterNames, forKey: Self.controlCenterNamesKey) }
    }
    /// macOS names a live AirPlay device just "AirPlay", so remember which speaker it is.
    private var activeAirPlayID: String? {
        didSet { UserDefaults.standard.set(activeAirPlayID, forKey: Self.activeAirPlayKey) }
    }

    init() {
        controlCenterNames = UserDefaults.standard.stringArray(forKey: Self.controlCenterNamesKey) ?? []
        activeAirPlayID = UserDefaults.standard.string(forKey: Self.activeAirPlayKey)
        refresh()
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = CA.address(selector)
            AudioObjectAddPropertyListenerBlock(CA.system, &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        airPlay.onChange = { [weak self] in self?.refresh() }
    }

    func startDiscovery() {
        airPlay.start()
    }

    func refresh() {
        var (found, current) = coreAudioOutputs()
        let airPlayRows = airPlayRows()

        let live = found.first { $0.id == current && $0.transport == .airPlay }
        if let live, let picked = airPlayRows.first(where: { $0.id == activeAirPlayID }) {
            found.removeAll { $0.id == live.id }
            current = picked.id
        }
        found += airPlayRows

        guard found != outputs || current != currentID else { return }
        outputs = found
        currentID = current
        onChange?()
    }

    func select(_ output: AudioOutput) async {
        switch output.target {
        case let .device(deviceID, dataSource):
            setDefault(deviceID, dataSource: dataSource)
            refresh()
        case let .controlCenter(name, occurrence):
            let entries = await runInControlCenter { try await $0.select(name: name, occurrence: occurrence) }
            if let entries {
                learn(entries)
                activeAirPlayID = output.id
            }
            refresh()
        }
    }

    func rescanAirPlay() async {
        if let entries = await runInControlCenter({ try await $0.scan() }) { learn(entries) }
        refresh()
    }

    // MARK: Private

    private func runInControlCenter(
        _ action: (ControlCenterBridge) async throws -> [ControlCenterBridge.Entry]
    ) async -> [ControlCenterBridge.Entry]? {
        do {
            return try await action(controlCenter)
        } catch ControlCenterBridge.BridgeError.notTrusted {
            // Prompt once per launch; after that, explain and offer System Settings instead.
            if !ControlCenterBridge.requestTrust() { onError?(ControlCenterBridge.BridgeError.notTrusted) }
        } catch {
            onError?(error)
        }
        return nil
    }

    /// Control Center lists local outputs too; keep only what CoreAudio can't switch to directly.
    private func learn(_ entries: [ControlCenterBridge.Entry]) {
        let localNames = Set(coreAudioOutputs().outputs.filter { $0.transport != .airPlay }.map(\.name))
        let remote = entries.filter { !localNames.contains($0.name) }
        controlCenterNames = remote.map(\.name)

        var seen: [String: Int] = [:]
        for entry in remote {
            let occurrence = seen[entry.name, default: 0]
            seen[entry.name] = occurrence + 1
            if entry.isSelected { activeAirPlayID = Self.airPlayID(entry.name, occurrence) }
        }
    }

    private static func airPlayID(_ name: String, _ occurrence: Int) -> String { "airplay:\(name)#\(occurrence)" }

    private func airPlayRows() -> [AudioOutput] {
        let names = controlCenterNames.isEmpty ? airPlay.names : controlCenterNames
        let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        let rows = names.map { name in
            let occurrence = seen[name, default: 0]
            seen[name] = occurrence + 1
            let count = counts[name, default: 1]
            // Same-named speakers are indistinguishable in Control Center, so don't guess their icon.
            return AudioOutput(
                id: Self.airPlayID(name, occurrence), target: .controlCenter(name: name, occurrence: occurrence),
                name: name, transport: .airPlay,
                detail: count > 1 ? "AirPlay · \(occurrence + 1) of \(count)" : nil,
                airPlay: count > 1 ? nil : airPlay.speakers[name])
        }
        // Sorted by name so number shortcuts stay put; the sort is stable, so duplicates keep their order.
        return rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func coreAudioOutputs() -> (outputs: [AudioOutput], current: String?) {
        let defaultDevice = CA.uint32(CA.system, CA.address(kAudioHardwarePropertyDefaultOutputDevice)) ?? 0
        var found: [AudioOutput] = []
        var current: String?

        for device in CA.uint32s(CA.system, CA.address(kAudioHardwarePropertyDevices)) {
            guard CA.hasOutputStreams(device),
                  CA.uint32(device, CA.address(kAudioDevicePropertyIsHidden)) != 1,
                  CA.uint32(device, CA.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput)) != 0,
                  let uid = CA.string(device, CA.address(kAudioDevicePropertyDeviceUID)),
                  let name = CA.string(device, CA.address(kAudioObjectPropertyName))
            else { continue }

            let transport = AudioTransport(CA.uint32(device, CA.address(kAudioDevicePropertyTransportType)) ?? 0)
            let activeSource = CA.uint32(device, CA.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput))

            if transport == .airPlay {
                let sources = CA.uint32s(device, CA.address(kAudioDevicePropertyDataSources, kAudioObjectPropertyScopeOutput))
                if !sources.isEmpty {
                    for source in sources {
                        let sourceName = CA.dataSourceName(device, source) ?? name
                        let output = AudioOutput(
                            id: "\(uid)#\(source)", target: .device(device, dataSource: source),
                            name: sourceName, transport: .airPlay, airPlay: airPlay.speakers[sourceName])
                        found.append(output)
                        if device == defaultDevice && source == activeSource { current = output.id }
                    }
                    continue
                }
            }

            let output = AudioOutput(
                id: uid, target: .device(device, dataSource: nil), name: name, transport: transport,
                usesHeadphoneJack: transport == .builtIn && activeSource == CA.headphonesSource,
                airPlay: transport == .airPlay ? airPlay.speakers[name] : nil)
            found.append(output)
            if device == defaultDevice { current = output.id }
        }

        // Stable order so number shortcuts don't move around: built-in first, then by name.
        found.sort {
            if ($0.transport == .builtIn) != ($1.transport == .builtIn) { return $0.transport == .builtIn }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return (found, current)
    }

    private func setDefault(_ deviceID: AudioDeviceID, dataSource: UInt32?) {
        let defaultAddress = CA.address(kAudioHardwarePropertyDefaultOutputDevice)
        let systemAddress = CA.address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        let previousDefault = CA.uint32(CA.system, defaultAddress)
        let systemFollowsDefault = CA.uint32(CA.system, systemAddress) == previousDefault

        if let dataSource {
            CA.set(deviceID, CA.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput), dataSource)
        }
        CA.set(CA.system, defaultAddress, deviceID)
        // Keep alert sounds on the same device, unless the user deliberately split them.
        if systemFollowsDefault {
            CA.set(CA.system, systemAddress, deviceID)
        }
    }
}

/// Thin wrappers around the CoreAudio property C API.
private enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let headphonesSource: UInt32 = 0x6864_706E // 'hdpn'

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func uint32(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> UInt32? {
        var address = address
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func uint32s(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [UInt32] {
        var address = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var values = [UInt32](repeating: 0, count: Int(size) / MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == noErr else { return [] }
        return values
    }

    static func string(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> String? {
        var address = address
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func dataSourceName(_ device: AudioObjectID, _ source: UInt32) -> String? {
        var address = address(kAudioDevicePropertyDataSourceNameForIDCFString, kAudioObjectPropertyScopeOutput)
        var source = source
        var name: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &source) { input in
            withUnsafeMutablePointer(to: &name) { output in
                var translation = AudioValueTranslation(
                    mInputData: input, mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: output, mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size))
                var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
                return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &translation)
            }
        }
        guard status == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    static func hasOutputStreams(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    @discardableResult
    static func set(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: UInt32) -> Bool {
        var address = address
        var value = value
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
