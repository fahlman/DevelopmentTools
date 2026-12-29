import Darwin
import Foundation
import ToolSupport

/// Whether the app is in the Applications folder, at any depth. The app itself needn't exist.
///
/// It compares the folders themselves, not their names, since a path can also lead there through a link, in other
/// letter case or by the volume the folder is on. When it can't look at a folder on the way, it throws instead of
/// saying no.
func isInApplications(_ app: URL) throws -> Bool {
    guard let applications = try identity(of: "/Applications") else { return false }
    let names = app.absoluteURL.resolvingSymlinksInPath().pathComponents
    return try names.indices.dropFirst().contains { end in
        try identity(of: names[..<end].joined(separator: "/")) == applications
    }
}

/// The numbers that tell a file or folder from every other on this Mac, or nil when there is none at the path.
private func identity(of path: String) throws -> [Int64]? {
    var status = stat()
    guard unsafe stat(path, &status) != 0 else { return [Int64(status.st_dev), Int64(bitPattern: status.st_ino)] }
    let problem = errno
    guard problem == ENOENT || problem == ENOTDIR else {
        throw Failure("The check couldn't tell whether the app is in the Applications folder, so it launched nothing. "
                      + "Looking at \(path) gave error \(problem).")
    }
    return nil
}
