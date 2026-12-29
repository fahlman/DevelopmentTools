import Darwin
import Foundation

/// Why a tool stopped. Its description is the message for the person running it.
package struct Failure: Error, CustomStringConvertible, Equatable {
    package let description: String

    package init(_ description: String) {
        self.description = description
    }
}

/// Prints a message to standard error.
package func complain(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

/// Prints a message to standard error and ends the tool.
package func fail(_ message: String, status: Int32 = 1) -> Never {
    complain(message)
    exit(status)
}
