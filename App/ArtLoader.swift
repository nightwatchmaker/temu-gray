import UIKit
import AvatarCore

/// Finds the owner's frames. Documents/Avatar wins over the bundled folder, so new
/// art can be dropped onto the device and picked up on relaunch.
final class ArtLoader {
    private(set) var available: Set<String> = []
    private(set) var searched: [String] = []
    private var directories: [URL] = []
    private var cache: [String: UIImage] = [:]

    init() { reload() }

    func reload() {
        cache.removeAll()
        available.removeAll()
        directories.removeAll()

        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            directories.append(documents.appendingPathComponent("Avatar", isDirectory: true))
        }
        if let bundled = Bundle.main.url(forResource: "Avatar", withExtension: nil) {
            directories.append(bundled)
        }
        searched = directories.map(\.path)

        for directory in directories {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.lowercased().hasSuffix(".png") {
                available.insert(String(name.dropLast(4)))
            }
        }
    }

    func image(for frame: AvatarFrame) -> UIImage? {
        if let cached = cache[frame.rawValue] { return cached }
        for directory in directories {
            let url = directory.appendingPathComponent(frame.fileName)
            if let image = UIImage(contentsOfFile: url.path) {
                cache[frame.rawValue] = image
                return image
            }
        }
        return nil
    }

    var missing: [String] {
        AvatarFrame.allCases.map(\.rawValue).filter { !available.contains($0) }
    }
}
