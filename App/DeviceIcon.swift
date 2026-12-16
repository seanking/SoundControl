import AppKit
import IOKit.ps

/// Picks an SF Symbol that matches what macOS shows in Control Center for each kind of output.
enum DeviceIcon {
    static let fallback = "speaker.wave.2.fill"

    static func symbol(for output: AudioOutput) -> String {
        let symbol = guess(for: output)
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : fallback
    }

    private static func guess(for output: AudioOutput) -> String {
        if let info = output.airPlay {
            return symbol(forAirPlay: info)
        }

        let name = output.name.lowercased()
        let words = Set(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }))
        if name.contains("homepod mini") { return "homepodmini.fill" }
        if name.contains("homepod") { return "homepod.fill" }
        if name.contains("apple tv") { return "appletv.fill" }
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") { return "beats.headphones" }
        if name.contains("headphone") || name.contains("headset") || name.contains("buds") { return "headphones" }
        if name.contains("iphone") { return "iphone" }
        if name.contains("ipad") { return "ipad" }
        if name.contains("sonos") { return "hifispeaker.fill" }
        if words.contains("tv") || ["samsung", "vizio", "bravia"].contains(where: name.contains) { return "tv" }
        if name.contains("display") || name.contains("monitor") { return "display" }

        switch output.transport {
        case .builtIn:
            if output.usesHeadphoneJack { return "headphones" }
            return isLaptop ? "laptopcomputer" : "desktopcomputer"
        case .hdmi, .displayPort: return "display"
        case .bluetooth: return "headphones"
        case .airPlay: return "airplayaudio"
        case .usb, .thunderbolt: return "hifispeaker.fill"
        case .virtual: return "waveform"
        case .aggregate: return "square.stack.3d.up.fill"
        case .continuity: return "iphone"
        case .unknown: return fallback
        }
    }

    private static func symbol(forAirPlay info: AirPlayBrowser.Info) -> String {
        let model = info.model
        // HomePod mini is AudioAccessory5,x; full-size HomePods are 1,x and 6,x.
        if model.hasPrefix("AudioAccessory5") { return info.isStereoPair ? "homepodmini.2.fill" : "homepodmini.fill" }
        if model.hasPrefix("AudioAccessory") { return info.isStereoPair ? "homepod.2.fill" : "homepod.fill" }
        if model.hasPrefix("AppleTV") { return "appletv.fill" }
        if model.hasPrefix("MacBook") { return "laptopcomputer" }
        if model.hasPrefix("Mac") || model.hasPrefix("iMac") { return "desktopcomputer" }
        if model.hasPrefix("iPhone") { return "iphone" }
        if model.hasPrefix("iPad") { return "ipad" }
        // Third-party AirPlay speakers (Sonos, Bose…).
        return "hifispeaker.fill"
    }

    /// Apple Silicon model identifiers no longer say "MacBook", so look for an internal battery.
    static let isLaptop: Bool = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return sources.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()
}
