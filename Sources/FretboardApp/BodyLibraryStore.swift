import Foundation
import FretboardKit

/// The user's library of body outlines, kept in ~/Library/Application Support/Neck Modeller/bodies.json.
/// Only outlines are stored: never the photos they were traced from.
@MainActor
final class BodyLibraryStore: ObservableObject {
    static let shared = BodyLibraryStore()

    @Published private(set) var shapes: [BodyShape] = []
    /// The last save or load problem, if any.
    @Published var lastError: String?

    let url: URL

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.supportFolder + "/bodies.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: url) else { shapes = []; return }
        do { shapes = try JSONDecoder().decode([BodyShape].self, from: data) }
        catch { lastError = "Couldn't read the body library: \(error.localizedDescription)" }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(shapes).write(to: url, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Couldn't save the body library: \(error.localizedDescription)"
        }
    }

    func contains(_ id: UUID) -> Bool { shapes.contains { $0.id == id } }

    /// Adds the shape, or replaces the library entry with the same id.
    func addOrReplace(_ shape: BodyShape) {
        if let i = shapes.firstIndex(where: { $0.id == shape.id }) { shapes[i] = shape } else { shapes.append(shape) }
        save()
    }

    func delete(_ id: UUID) {
        shapes.removeAll { $0.id == id }
        save()
    }

    func rename(_ id: UUID, name: String, inspiredBy: String) {
        guard let i = shapes.firstIndex(where: { $0.id == id }) else { return }
        shapes[i].name = name
        shapes[i].inspiredBy = inspiredBy
        save()
    }

    /// The first "GMn" name not used in the library (or by `alsoTaken`).
    func nextFreeName(alsoTaken: [String] = []) -> String {
        let taken = Set((shapes.map(\.name) + alsoTaken).map { $0.uppercased() })
        var n = 1
        while taken.contains("GM\(n)") { n += 1 }
        return "GM\(n)"
    }
}
