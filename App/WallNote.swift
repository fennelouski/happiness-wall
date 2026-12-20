import Foundation
import Observation

enum Paper: String, Codable, CaseIterable, Identifiable {
    case pink, yellow, blue, green, lavender
    var id: String { rawValue }
}
enum Ink: String, Codable, CaseIterable, Identifiable {
    case ink, pencil, marker
    var id: String { rawValue }
}
struct WallNote: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var day = Date()
    var paper: Paper = .yellow
    var ink: Ink = .ink
    var place: String = ""
    var event: String = ""

    static func demo(now: Date = .now, calendar: Calendar = .current) -> [Self] {
        let moments = ["We stayed outside until the streetlights came on.",
            "Hot coffee on a cold morning.", "I took the long way home.",
            "We made a cake and ate the crooked slice first.",
            "A friend called just to say hello.", "The rain stopped right before our walk.",
            "There was a tiny frog in the garden.", "I finished the chapter on the train.",
            "We turned breakfast into a picnic.", "Someone saved me the window seat.",
            "We laughed so hard we forgot the punchline.", "The first tomatoes were finally ripe.",
            "We found a bookstore with a cat.", "The little one insisted on carrying the flowers.",
            "Another slow Sunday. I needed it.", "We watched the moon rise."]
        let places = ["", "Kitchen", "Garden", "", "Park", "Train", "", "Bookshop"]
        return (0..<300).map { offset in
            let number = offset + 1
            let id = UUID(uuid: (0x48, 0x57, 0, 0, 0, 0, 0x4d, 0, 0x80, 0, 0, 0, 0, 0, UInt8(number >> 8), UInt8(number & 255)))
            return Self(id: id, text: moments[(offset * 7) % moments.count],
                        day: calendar.date(byAdding: .day, value: -offset, to: now) ?? now,
                        paper: Paper.allCases[(offset * 3) % Paper.allCases.count],
                        ink: Ink.allCases[offset % Ink.allCases.count],
                        place: places[(offset * 5) % places.count],
                        event: offset % 15 == 0 ? "A day together" : "")
        }
    }

    func matches(_ query: String, paper choice: Paper?) -> Bool {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (choice == nil || choice == paper) &&
            (phrase.isEmpty || [text, place, event].contains { $0.localizedStandardContains(phrase) })
    }
}

@Observable @MainActor
final class WallStore {
    var notes: [WallNote]
    private let file: URL?
    let isDemo: Bool
    private(set) var cloudEnabled: Bool
    private(set) var cloudFailed = false
    private var cloudBusy = false
    @ObservationIgnored private let cloud = WallCloud()

    init(demo: Bool = ProcessInfo.processInfo.arguments.contains("--demo-wall")) {
        isDemo = demo
        cloudEnabled = !demo && UserDefaults.standard.bool(forKey: "wall.cloud.enabled.v1")
        if demo {
            notes = WallNote.demo()
            file = nil
        } else {
            let name = Bundle.main.bundleIdentifier ?? "HappinessWall"
            let url = URL.applicationSupportDirectory.appending(path: name).appending(path: "wall-v1.json")
            file = url
            notes = (try? JSONDecoder().decode([WallNote].self, from: Data(contentsOf: url))) ?? []
        }
    }

    @discardableResult func save(_ note: WallNote) -> Bool {
        var changed = notes.filter { $0.id != note.id }
        changed.append(note)
        guard commit(changed) else { return false }
        if cloudEnabled { Task { await sync() } }
        return true
    }

    func setCloudEnabled(_ value: Bool) {
        guard !isDemo else { return }
        UserDefaults.standard.set(value, forKey: "wall.cloud.enabled.v1")
        cloudEnabled = value
        if !value { cloudFailed = false }
    }

    func refreshWidget() {
        guard !isDemo else { return }
        let latest = notes.max { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        WallWidgetBridge.update(latest.map {
            WallWidgetBridge.Snapshot(text: String($0.text.prefix(500)), paper: $0.paper.rawValue, date: $0.day)
        })
    }

    func runCloudLoop() async {
        while cloudEnabled && !Task.isCancelled {
            await sync()
            do { try await Task.sleep(for: .seconds(90)) }
            catch { return }
        }
    }

    private func sync() async {
        guard cloudEnabled, !cloudBusy else { return }
        cloudBusy = true
        defer { cloudBusy = false }
        do {
            let remote = try await cloud.exchange(notes) { [weak self] in self?.cloudEnabled == true }
            guard cloudEnabled, !Task.isCancelled else { return }
            let localIDs = Set(notes.map(\.id))
            let additions = remote.filter { !localIDs.contains($0.id) }
            cloudFailed = !additions.isEmpty && !commit(notes + additions)
        } catch is CancellationError {
            return
        } catch {
            if cloudEnabled && !Task.isCancelled { cloudFailed = true }
        }
    }

    private func commit(_ changed: [WallNote]) -> Bool {
        if let file {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(changed).write(to: file, options: .atomic)
            } catch {
                return false
            }
        }
        notes = changed
        refreshWidget()
        return true
    }
}
