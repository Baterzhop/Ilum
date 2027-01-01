import Foundation
import XCTest
@testable import IlumCore

final class BoundedUTF8Tests: XCTestCase {
    func testEveryByteLimitDropsOnlyAnIncompleteTrailingCharacter() throws {
        let text = "aїő€😀b"
        let data = Data(text.utf8)
        for limit in 1..<data.count {
            let read = try BoundedUTF8.decode(data, maxBytes: limit)
            XCTAssertTrue(read.truncated)
            XCTAssertTrue(text.hasPrefix(read.content))
            XCTAssertEqual(read.byteCount, read.content.utf8.count)
            XCTAssertLessThan(limit - read.byteCount, 4)
        }
        let full = try BoundedUTF8.decode(data, maxBytes: data.count)
        XCTAssertEqual(full.content, text)
        XCTAssertFalse(full.truncated)
    }

    func testInvalidTextStillFails() {
        XCTAssertThrowsError(try BoundedUTF8.decode(Data([0x61, 0xFF, 0x62, 0x63]), maxBytes: 3))
        XCTAssertThrowsError(try BoundedUTF8.decode(Data([0x61, 0xD1]), maxBytes: 8))
    }

    func testStreamLifetimeExceedsTheIdleTimeout() {
        XCTAssertGreaterThan(URLSessionStreamingTransport.maximumResponseSeconds, 120)
    }
}
