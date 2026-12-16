import AppKit
import Network

/// Control Center only gives us AirPlay speakers' names. Bonjour's TXT records tell us what they
/// actually are (HomePod, HomePod mini, Apple TV…) and whether they're a stereo pair, so we can
/// pick the right icon.
@MainActor
final class AirPlayBrowser {
    struct Info: Equatable, Sendable {
        var model: String
        var isStereoPair: Bool
    }

    private(set) var speakers: [String: Info] = [:]
    /// Speaker names as Control Center shows them, sorted. Same-named speakers appear once each.
    private(set) var names: [String] = []
    var onChange: (() -> Void)?

    private var browser: NWBrowser?
    /// A pair stops advertising as one while it's playing, so remember pairs once seen.
    private var knownPairs: Set<String> = []

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [String: Info] = [:]
        var groupSizes: [String: Int] = [:]
        var entries: [(name: String, model: String, group: String?)] = []
        let ownName = Host.current().localizedName

        for result in results {
            guard case let .service(serviceName, _, _, _) = result.endpoint,
                  case let .bonjour(txt) = result.metadata,
                  let model = txt["model"]
            else { continue }
            guard serviceName != ownName else { continue }
            // Both halves of a stereo pair advertise the pair's name in `gpn` ("Office", "Office (2)" → "Office")
            // and share `tsid`; `gid` alone splits per HomePod while the pair is playing.
            // Other name clashes get a " (2)" suffix that Control Center doesn't show.
            let group = txt["tsid"] ?? (txt["gpn"] != nil ? txt["gid"] : nil)
            let name = txt["gpn"] ?? serviceName.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression)
            entries.append((name, model, group))
            if let group { groupSizes[group, default: 0] += 1 }
        }
        for entry in entries {
            if let group = entry.group, groupSizes[group, default: 0] > 1 { knownPairs.insert(entry.name) }
            found[entry.name] = Info(model: entry.model, isStereoPair: knownPairs.contains(entry.name))
        }

        var seenGroups: Set<String> = []
        let foundNames = entries
            .filter { entry in entry.group.map { seenGroups.insert($0).inserted } ?? true }
            .map(\.name)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        guard found != speakers || foundNames != names else { return }
        speakers = found
        names = foundNames
        onChange?()
    }
}
