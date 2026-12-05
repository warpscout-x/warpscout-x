import SwiftUI
import UIKit

struct ProfileShare: Identifiable {
    let directory: URL
    let file: URL
    var id: URL { directory }

    private static let staging = FileManager.default.temporaryDirectory
        .appendingPathComponent("WarpScoutProfiles", isDirectory: true)

    init(filename: String, config: String) throws {
        let directory = Self.staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent(filename)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try Data(config.utf8).write(to: file, options: [.atomic, .completeFileProtection])
            self.directory = directory
            self.file = file
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    func cleanUp() { try? FileManager.default.removeItem(at: directory) }

    static func cleanPreviousExports() {
        try? FileManager.default.removeItem(at: staging)
    }
}

struct ProfileActivity: UIViewControllerRepresentable {
    let share: ProfileShare

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [share.file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in share.cleanUp() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
