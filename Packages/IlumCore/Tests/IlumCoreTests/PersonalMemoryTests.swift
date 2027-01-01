import XCTest
@testable import IlumCore

final class PersonalMemoryTests: XCTestCase {
    func testPersonalMemoryPersistsAndDeduplicatesNormalizedContent() async throws {
        let url = temporaryURL("memory.sqlite3")
        let firstID: UUID

        do {
            let store = try SQLitePersonalMemoryStore(url: url)
            let first = try await store.remember(
                content: "Prefers concise technical answers",
                kind: .preference,
                tags: ["communication"],
                importance: 0.8
            )
            let duplicate = try await store.remember(
                content: "  prefers   concise technical answers  ",
                kind: .preference,
                tags: ["style"],
                importance: 0.9
            )
            XCTAssertEqual(first.id, duplicate.id)
            firstID = first.id
        }

        let reopened = try SQLitePersonalMemoryStore(url: url)
        let results = try await reopened.search("concise technical", limit: 5)
        guard let first = results.first else {
            return XCTFail("Expected persisted personal memory")
        }
        XCTAssertEqual(first.id, firstID)
        XCTAssertEqual(first.importance, 0.9, accuracy: 0.0001)
        XCTAssertEqual(first.tags, ["style"])
    }

    func testMemoryReadCanBeAutoAllowedButWriteStillRequiresApproval() async throws {
        let store = try SQLitePersonalMemoryStore(url: temporaryURL("tools.sqlite3"))
        let permissions = PermissionEngine(automaticallyAllowedCapabilities: [.readAppData])
        let registry = try ToolRegistry(tools: [
            AnyTool(MemorySearchTool(store: store)),
            AnyTool(MemoryRememberTool(store: store))
        ])
        let runtime = ToolRuntime(registry: registry, permissions: permissions)

        let searchCall = try ToolCall.encoding(
            name: "memory.search",
            version: "1",
            input: MemorySearchInput(query: "anything")
        )
        let searchOutcome = try await runtime.execute(searchCall)
        guard case .success = searchOutcome else {
            return XCTFail("readAppData should be allowed by the configured local policy")
        }

        let rememberCall = try ToolCall.encoding(
            name: "memory.remember",
            version: "1",
            input: MemoryRememberInput(content: "A durable preference", kind: .preference)
        )
        let pending = try await runtime.execute(rememberCall)
        guard case .permissionRequired(let request) = pending else {
            return XCTFail("Personal Memory writes must require explicit permission")
        }

        _ = await runtime.grant(
            request,
            duration: .once,
            callID: rememberCall.id
        )
        let approved = try await runtime.execute(rememberCall)
        guard case .success = approved else {
            return XCTFail("The exact approved memory write should execute")
        }

        let results = try await store.search("durable preference", limit: 5)
        XCTAssertEqual(results.count, 1)
    }

    func testPersonalMemorySearchUsesImportanceOnlyAsSecondarySignal() async throws {
        let store = try SQLitePersonalMemoryStore(url: temporaryURL("ranking.sqlite3"))
        let exact = try await store.remember(
            content: "User wants a Porsche someday",
            kind: .goal,
            tags: ["car"],
            importance: 0.5
        )
        _ = try await store.remember(
            content: "User likes optimization puzzles",
            kind: .preference,
            tags: ["thinking"],
            importance: 1.0
        )

        let results = try await store.search("Porsche goal", limit: 5)
        XCTAssertEqual(results.first?.id, exact.id)
    }

    func testForgetReportsWhetherARecordWasDeleted() async throws {
        let store = try SQLitePersonalMemoryStore(url: temporaryURL("forget.sqlite3"))
        let kept = try await store.remember(content: "Keep this", kind: .note)
        let removed = try await store.remember(content: "Remove this", kind: .note)
        let tool = MemoryForgetTool(store: store)

        let missingInput = MemoryForgetInput(id: UUID())
        let missing = try await tool.execute(missingInput)
        XCTAssertFalse(missing.deleted)
        XCTAssertEqual(tool.warnings(for: missingInput, output: missing).map(\.code), ["memory_not_found"])

        let input = MemoryForgetInput(id: removed.id)
        let output = try await tool.execute(input)
        XCTAssertTrue(output.deleted)
        XCTAssertTrue(tool.warnings(for: input, output: output).isEmpty)
        let remaining = try await store.list(limit: 10)
        XCTAssertEqual(remaining.map(\.id), [kept.id])
    }

    func testRememberApprovalShowsKindAndTags() throws {
        let store = try SQLitePersonalMemoryStore(url: temporaryURL("card.sqlite3"))
        let request = try MemoryRememberTool(store: store).permissionRequest(
            for: MemoryRememberInput(content: "Visible text", kind: .goal, tags: ["first", "second"])
        )
        XCTAssertTrue(request.reason.contains("Visible text"))
        XCTAssertTrue(request.reason.contains("goal"))
        XCTAssertTrue(request.reason.contains("first, second"))
    }

    private func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ilum-memory-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(name)
    }
}
