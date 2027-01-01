import Foundation

public struct UserFileResourceID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init() { self.rawValue = UUID().uuidString.lowercased() }
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public var description: String { rawValue }
}

public struct UserFileDescriptor: Equatable, Sendable {
    public let id: UserFileResourceID
    public let displayName: String
    public let locationHint: String?
    public init(id: UserFileResourceID, displayName: String, locationHint: String? = nil) {
        self.id = id; self.displayName = displayName; self.locationHint = locationHint
    }
}

public struct UserFileTextRead: Equatable, Sendable {
    public let descriptor: UserFileDescriptor
    public let content: String
    public let byteCount: Int
    public let truncated: Bool
    public init(descriptor: UserFileDescriptor, content: String, byteCount: Int, truncated: Bool) {
        self.descriptor = descriptor; self.content = content; self.byteCount = byteCount; self.truncated = truncated
    }
}

/// Decodes a bounded UTF-8 read. `data` may hold more than `maxBytes` bytes to
/// signal that the file continues. A byte limit can split a multi-byte character,
/// so an incomplete trailing sequence is dropped; invalid text still fails.
public enum BoundedUTF8 {
    public static func decode(_ data: Data, maxBytes: Int) throws -> (content: String, byteCount: Int, truncated: Bool) {
        guard data.count > maxBytes else {
            guard let content = String(data: data, encoding: .utf8) else { throw UserFileAccessError.notUTF8 }
            return (content, data.count, false)
        }
        var bytes = Array(data.prefix(maxBytes))
        var lead = bytes.count - 1
        while lead >= 0, bytes.count - lead < 4, bytes[lead] & 0xC0 == 0x80 { lead -= 1 }
        if lead >= 0 {
            let length: Int
            switch bytes[lead] {
            case 0xC2...0xDF: length = 2
            case 0xE0...0xEF: length = 3
            case 0xF0...0xF4: length = 4
            default: length = 1
            }
            if bytes.count - lead < length { bytes.removeSubrange(lead...) }
        }
        guard let content = String(data: Data(bytes), encoding: .utf8) else { throw UserFileAccessError.notUTF8 }
        return (content, bytes.count, true)
    }
}

public protocol UserFileAccessBroker: Sendable {
    func descriptor(for id: UserFileResourceID) throws -> UserFileDescriptor
    func readText(resourceID: UserFileResourceID, maxBytes: Int) async throws -> UserFileTextRead
}

public enum UserFileAccessError: Error, CustomStringConvertible, Sendable {
    case unknownResource(UserFileResourceID)
    case invalidLimit
    case notUTF8
    case accessDenied(UserFileResourceID)
    case resourceUnavailable(UserFileResourceID)

    public var description: String {
        switch self {
        case .unknownResource(let id): return "Unknown user-file resource \(id.rawValue)."
        case .invalidLimit: return "maxBytes must be between 1 and 16 MiB."
        case .notUTF8: return "The selected file is not valid UTF-8 text."
        case .accessDenied(let id): return "Access to user-file resource \(id.rawValue) was denied by the platform."
        case .resourceUnavailable(let id): return "User-file resource \(id.rawValue) is no longer available."
        }
    }
}

public struct UnavailableUserFileAccessBroker: UserFileAccessBroker, Sendable {
    public init() {}
    public func descriptor(for id: UserFileResourceID) throws -> UserFileDescriptor { throw UserFileAccessError.unknownResource(id) }
    public func readText(resourceID: UserFileResourceID, maxBytes: Int) async throws -> UserFileTextRead { throw UserFileAccessError.unknownResource(resourceID) }
}
