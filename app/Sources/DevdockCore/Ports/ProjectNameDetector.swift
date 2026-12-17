import Foundation

/// Picks a default label for a process from its working directory:
/// the `name` in the nearest package.json, otherwise the folder's name.
public struct ProjectNameDetector: Sendable {
    /// How many parent folders to search for package.json. A dev server is
    /// often started from a subfolder (e.g. `apps/web`) of a project.
    public var maxParentLevels: Int

    public init(maxParentLevels: Int = 3) {
        self.maxParentLevels = maxParentLevels
    }

    public func projectName(forDirectory path: String) -> String? {
        let start = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        // "/" and the home folder are not projects (system daemons run there).
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL
        guard start.path != "/", start.path != home.path else { return nil }

        var dir = start
        for _ in 0...maxParentLevels {
            if dir.path == "/" || dir.path == home.path { break }
            if let name = packageJSONName(in: dir) { return name }
            dir.deleteLastPathComponent()
        }
        let folder = start.lastPathComponent
        return folder.isEmpty ? nil : folder
    }

    func packageJSONName(in directory: URL) -> String? {
        let file = directory.appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String else { return nil }
        return Self.cleanPackageName(name)
    }

    /// "@acme/web-app" -> "web-app".
    static func cleanPackageName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        return base.isEmpty ? nil : base
    }
}
