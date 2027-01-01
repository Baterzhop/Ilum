import Foundation
import XCTest
@testable import IlumMacSupport

final class IlumDataProfileTests: XCTestCase {
    func testNormalAndIndependentAcceptanceProfiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let production = try IlumDataProfile.resolve(environment: [:], applicationSupport: root)
        XCTAssertEqual(production.storageDirectory, root.appendingPathComponent("Ilum", isDirectory: true))
        XCTAssertNil(production.preferencesSuite)
        let first = UUID(), second = UUID()
        let a = try IlumDataProfile.resolve(environment: ["ILUM_ACCEPTANCE_PROFILE": first.uuidString], applicationSupport: root)
        let b = try IlumDataProfile.resolve(environment: ["ILUM_ACCEPTANCE_PROFILE": second.uuidString], applicationSupport: root)
        XCTAssertNotEqual(a.storageDirectory, b.storageDirectory)
        XCTAssertNotEqual(a.storageDirectory, production.storageDirectory)
        XCTAssertNotEqual(a.preferencesSuite, b.preferencesSuite)
        XCTAssertFalse(FileManager.default.fileExists(atPath: production.storageDirectory.path))
        let restored = try IlumDataProfile.resolve(environment: ["ILUM_ACCEPTANCE_PROFILE": first.uuidString], applicationSupport: root)
        XCTAssertEqual(a.storageDirectory, restored.storageDirectory)
        let da = try a.makeDefaults(), db = try b.makeDefaults()
        let key = "test-isolation-\(UUID())"
        defer { da.removeObject(forKey: key); db.removeObject(forKey: key) }
        da.set("synthetic", forKey: key)
        XCTAssertNil(db.string(forKey: key))
        XCTAssertEqual(try restored.makeDefaults().string(forKey: key), "synthetic")
    }

    func testInvalidIDAndSymlinkFailClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try IlumDataProfile.resolve(environment: ["ILUM_ACCEPTANCE_PROFILE": "../Ilum"], applicationSupport: root))
        let production = root.appendingPathComponent("Ilum", isDirectory: true)
        try FileManager.default.createDirectory(at: production, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("IlumAcceptance"), withDestinationURL: production)
        XCTAssertThrowsError(try IlumDataProfile.resolve(environment: ["ILUM_ACCEPTANCE_PROFILE": UUID().uuidString], applicationSupport: root))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: production.path).isEmpty)
    }

    func testUnmarkedExistingDirectoryRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let path = root.appendingPathComponent("IlumAcceptance").appendingPathComponent(id.uuidString.lowercased())
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        XCTAssertThrowsError(try IlumDataProfile.resolve(environment: ["ILUM_ACCEPTANCE_PROFILE": id.uuidString], applicationSupport: root))
    }
}
