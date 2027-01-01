import Foundation

/// Explicit test profiles keep acceptance databases, registered files, and UI
/// preferences separate from the user's ordinary Ilum installation.
public struct IlumDataProfile: Sendable {
    public let acceptanceID: UUID?
    public let storageDirectory: URL
    public var preferencesSuite: String? {
        acceptanceID.map { "local.ilum.acceptance.\($0.uuidString.lowercased())" }
    }

    public enum ProfileError: LocalizedError {
        case invalidID, unsafeDirectory, unexpectedExistingProfile, unavailablePreferences
        public var errorDescription: String? {
            switch self {
            case .invalidID: "ILUM_ACCEPTANCE_PROFILE must be a UUID."
            case .unsafeDirectory: "An acceptance profile path is not a safe directory."
            case .unexpectedExistingProfile: "The existing acceptance directory does not belong to this profile."
            case .unavailablePreferences: "Acceptance preferences are unavailable."
            }
        }
    }

    public static func resolve(
        environment: [String: String], applicationSupport: URL,
        fileManager: FileManager = .default
    ) throws -> IlumDataProfile {
        guard let raw = environment["ILUM_ACCEPTANCE_PROFILE"] else {
            return IlumDataProfile(acceptanceID: nil, storageDirectory: applicationSupport.appendingPathComponent("Ilum", isDirectory: true))
        }
        guard let id = UUID(uuidString: raw) else { throw ProfileError.invalidID }
        let parent = applicationSupport.appendingPathComponent("IlumAcceptance", isDirectory: true)
        let directory = parent.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        let marker = directory.appendingPathComponent(".ilum-acceptance-profile")
        let markerValue = id.uuidString.lowercased()
        func rejectLink(_ url: URL) throws {
            if (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw ProfileError.unsafeDirectory
            }
        }
        try rejectLink(parent)
        try rejectLink(directory)
        if fileManager.fileExists(atPath: directory.path) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw ProfileError.unsafeDirectory
            }
            for entry in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                try rejectLink(entry)
            }
            guard (try? String(contentsOf: marker, encoding: .utf8)) == markerValue else {
                throw ProfileError.unexpectedExistingProfile
            }
        } else {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try markerValue.write(to: marker, atomically: true, encoding: .utf8)
        }
        return IlumDataProfile(acceptanceID: id, storageDirectory: directory)
    }

    public func makeDefaults() throws -> UserDefaults {
        guard let suite = preferencesSuite else { return .standard }
        guard let defaults = UserDefaults(suiteName: suite) else { throw ProfileError.unavailablePreferences }
        return defaults
    }
}
