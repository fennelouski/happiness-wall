import Foundation
import WidgetKit

enum WallWidgetBridge {
    static let group = "group.com.nathanfennel.happinesswall"
    static let kind = "HappinessWallRecentMemory"

    struct Snapshot: Codable {
        let text: String
        let paper: String
        let date: Date
    }

    private static var destination: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "memory-widget-v1.json")
    }

    static func recent() -> Snapshot? {
        guard let destination, let data = try? Data(contentsOf: destination) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static func update(_ snapshot: Snapshot?) {
        guard let destination else { return }
        if let snapshot {
            guard let data = try? JSONEncoder().encode(snapshot),
                  (try? data.write(to: destination, options: .atomic)) != nil else { return }
        } else {
            try? FileManager.default.removeItem(at: destination)
        }
        #if os(visionOS)
        if #available(visionOS 26.0, *) { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        #else
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
        #endif
    }
}
