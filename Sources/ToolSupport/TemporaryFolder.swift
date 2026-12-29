package import Foundation

/// Gives `body` a new, empty folder that only this account can open, and removes it with everything in it when `body`
/// ends, however it ends. The folder's path has no symbolic link in it, so it starts the path that macOS reports for a
/// program that runs from there.
package func withTemporaryFolder<Value>(_ name: String, _ body: (URL) async throws -> Value) async throws -> Value {
    let created = FileManager.default.temporaryDirectory.appending(path: "\(name).\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: created, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: created) }
    guard let path = try created.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath else {
        throw Failure("Could not find the full path of \(created.path)")
    }
    return try await body(URL(filePath: path, directoryHint: .isDirectory))
}
