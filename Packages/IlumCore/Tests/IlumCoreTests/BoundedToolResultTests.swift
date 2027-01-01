import Foundation
import XCTest
@testable import IlumCore

final class BoundedToolResultTests: XCTestCase {
    private let resourceID = UserFileResourceID(rawValue: "large-file")
    private let budget = ContextBudgetManager(policy: ContextBudgetPolicy(
        contextWindow: 4_096, reservedOutputTokens: 512, safetyMarginTokens: 256
    ))

    func testPrefixKeepsWholeCharactersAtEveryLimit() {
        let text = "aїő€👩‍👩‍👧e\u{301}\r\nb"
        for limit in 0...text.utf8.count {
            let prefix = BoundedToolResult.prefix(of: text, maxBytes: limit)
            XCTAssertLessThanOrEqual(prefix.utf8.count, limit)
            XCTAssertTrue(text.hasPrefix(prefix))
            XCTAssertEqual(Array(prefix), Array(text.prefix(prefix.count)))
        }
        XCTAssertEqual(BoundedToolResult.prefix(of: text, maxBytes: 100), text)
    }

    func testPathologicalClusterStillYieldsValidText() {
        let text = "a" + String(repeating: "\u{301}", count: 5_000)
        let prefix = BoundedToolResult.prefix(of: text, maxBytes: 1_000)
        XCTAssertLessThanOrEqual(prefix.utf8.count, 1_000)
        XCTAssertGreaterThan(prefix.utf8.count, 900)
    }

    func testShrinkFindsTheExactLargestPrefix() throws {
        let content = String(repeating: "x", count: 5_000)
        let source = event(content: content)
        let limited = try XCTUnwrap(BoundedToolResult.shrink(source) { self.content(of: $0).utf8.count <= 1_234 })
        XCTAssertEqual(self.content(of: limited).utf8.count, 1_234)
        XCTAssertNil(BoundedToolResult.shrink(source) { _ in false })
        XCTAssertNil(BoundedToolResult.shrink(event(content: content, tool: "other.tool")) { _ in true })
    }

    func testLargeFileIsLimitedAndHonestlyReported() async throws {
        let text = String(repeating: "Привіт, 👩‍👩‍👧 \"світ\"\n", count: 20_000)
        let run = try await approveRead(of: text)
        guard case .completed(let response) = run.outcome else { return XCTFail("Expected completion") }
        XCTAssertEqual(response.assistantMessage.content, "done")
        XCTAssertEqual(response.contextBudget?.fits, true)

        let stored = try await run.store.loadConversation(id: run.conversationID)
        XCTAssertEqual(stored?.messages.map(\.role), [.user, .assistant, .user, .tool, .assistant])
        XCTAssertEqual(stored?.messages.prefix(2).map(\.content), ["earlier question", "earlier answer"])

        let event = try toolEvent(in: stored)
        let content = content(of: event)
        XCTAssertTrue(text.hasPrefix(content))
        XCTAssertGreaterThan(content.utf8.count, 1_000)
        guard case .object(let data)? = event.data else { return XCTFail("Missing data") }
        let byteCount = JSONValue.number(Double(content.utf8.count))
        XCTAssertEqual(data["byteCount"], byteCount)
        XCTAssertEqual(data["truncated"], .bool(true))
        XCTAssertEqual(data["displayName"], .string("large.txt"))
        XCTAssertNotNil(data["resourceID"])
        XCTAssertEqual(event.metadata["bytesRead"], byteCount)
        XCTAssertEqual(event.metadata["truncated"], .bool(true))
        XCTAssertEqual(event.warnings.map(\.code), [BoundedToolResult.warningCode])
        XCTAssertEqual(run.broker.reads, 1)
    }

    func testLargeFileIsLimitedWhenApprovedAfterRestart() async throws {
        let text = String(repeating: "line of text\n", count: 50_000)
        let run = try await approveRead(of: text, restart: true)
        guard case .completed = run.outcome else { return XCTFail("Expected completion") }
        let event = try toolEvent(in: try await run.store.loadConversation(id: run.conversationID))
        XCTAssertTrue(text.hasPrefix(content(of: event)))
        XCTAssertEqual(event.warnings.map(\.code), [BoundedToolResult.warningCode])
        XCTAssertEqual(run.broker.reads, 1)
        let pending = try await run.store.loadPendingExecution(conversationID: run.conversationID)
        XCTAssertNil(pending)
    }

    func testSmallResultIsUnchanged() async throws {
        let run = try await approveRead(of: "short content")
        let event = try toolEvent(in: try await run.store.loadConversation(id: run.conversationID))
        XCTAssertEqual(content(of: event), "short content")
        XCTAssertTrue(event.warnings.isEmpty)
        XCTAssertEqual(event.metadata["truncated"], .bool(false))
    }

    func testDeniedLargeFileIsNeverRead() async throws {
        let run = try await approveRead(of: String(repeating: "secret ", count: 50_000), approve: false)
        let event = try toolEvent(in: try await run.store.loadConversation(id: run.conversationID))
        XCTAssertEqual(event.status, .denied)
        XCTAssertNil(event.data)
        XCTAssertEqual(run.broker.reads, 0)
    }

    func testOverflowStaysExplicitWhenTheMinimumDoesNotFit() async throws {
        // Leave about 100 tokens after the question: less than the smallest excerpt needs.
        let tools = [ReadTextFileTool.descriptor]
        let empty = try budget.pack(
            request: ModelRequest(messages: [ChatMessage(role: .user, content: "")], availableTools: tools),
            model: ReadOnceModel(resourceID: resourceID)
        ).report
        let available = budget.policy.contextWindow - budget.policy.reservedOutputTokens - budget.policy.safetyMarginTokens
        let question = String(repeating: "q", count: (available - empty.estimatedInputTokens - 100) * 3)
        do {
            _ = try await approveRead(of: String(repeating: "x", count: 50_000), question: question)
            XCTFail("Expected an explicit budget error")
        } catch let error as AgentRuntimeError {
            guard case .contextBudgetExceeded = error else { return XCTFail("Unexpected error: \(error)") }
        }
    }

    // MARK: - Helpers

    private struct Run {
        let outcome: RuntimeOutcome
        let store: SQLiteConversationStore
        let broker: CountingBroker
        let conversationID: UUID
    }

    private func approveRead(
        of text: String, question: String = "Read the file", restart: Bool = false, approve: Bool = true
    ) async throws -> Run {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ilum-bounded-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("chat.sqlite")
        let broker = CountingBroker(resourceID: resourceID, content: text)
        let conversationID = UUID()
        var store = try SQLiteConversationStore(url: url)
        try await store.saveConversation(Conversation(id: conversationID, title: "Test", messages: [
            ChatMessage(role: .user, content: "earlier question"),
            ChatMessage(role: .assistant, content: "earlier answer")
        ]))
        var runtime = try makeRuntime(store: store, broker: broker)
        guard case .permissionRequired(let pending) = try await runtime.send(question, conversationID: conversationID) else {
            throw BoundedTestError.permissionExpected
        }
        if restart {
            store = try SQLiteConversationStore(url: url)
            runtime = try makeRuntime(store: store, broker: broker)
            let restored = try await runtime.restorePendingPermission(conversationID: conversationID)
            XCTAssertEqual(restored?.id, pending.id)
        }
        let outcome = approve
            ? try await runtime.approvePermission(pendingID: pending.id, duration: .once)
            : try await runtime.denyPermission(pendingID: pending.id)
        return Run(outcome: outcome, store: store, broker: broker, conversationID: conversationID)
    }

    private func makeRuntime(store: SQLiteConversationStore, broker: CountingBroker) throws -> AgentRuntime {
        let registry = try ToolRegistry(tools: [AnyTool(ReadTextFileTool(broker: broker))])
        return AgentRuntime(
            store: store,
            model: ReadOnceModel(resourceID: resourceID),
            toolRuntime: ToolRuntime(registry: registry, permissions: PermissionEngine()),
            pendingExecutionStore: store,
            contextBudgetManager: budget
        )
    }

    private func event(content: String, tool: String = "file.readText") -> ToolHistoryEvent {
        ToolHistoryEvent(
            status: .success, callID: UUID(), providerCallID: "call", tool: tool, version: "2",
            arguments: .object([:]), data: .object(["content": .string(content)])
        )
    }

    private func toolEvent(in conversation: Conversation?) throws -> ToolHistoryEvent {
        let message = try XCTUnwrap(conversation?.messages.first { $0.role == .tool })
        return try JSONDecoder().decode(ToolHistoryEvent.self, from: Data(message.content.utf8))
    }

    private func content(of event: ToolHistoryEvent) -> String {
        guard case .object(let data)? = event.data, case .string(let text)? = data["content"] else { return "" }
        return text
    }
}

private enum BoundedTestError: Error { case permissionExpected }

/// Uses the real provider's cost accounting, so the limit covers JSON escaping,
/// metadata and tool definitions, but answers without a server.
private struct ReadOnceModel: ModelProvider, Sendable {
    let resourceID: UserFileResourceID

    func contextCosts(for request: ModelRequest, estimator: any TokenEstimating, messageOverhead: Int) throws -> ModelContextCosts? {
        try OllamaChatProvider(model: "test").contextCosts(for: request, estimator: estimator, messageOverhead: messageOverhead)
    }

    func respond(to request: ModelRequest) async throws -> ModelTurn {
        if request.messages.contains(where: { $0.role == .tool }) { return .final("done") }
        return .toolCall(try ToolCall.encoding(
            name: "file.readText", version: "2", input: ReadTextFileInput(resourceID: resourceID)
        ))
    }
}

private final class CountingBroker: UserFileAccessBroker, @unchecked Sendable {
    private let lock = NSLock()
    private let resourceID: UserFileResourceID
    private let content: String
    private var count = 0
    var reads: Int { lock.withLock { count } }

    init(resourceID: UserFileResourceID, content: String) {
        self.resourceID = resourceID
        self.content = content
    }

    func descriptor(for id: UserFileResourceID) throws -> UserFileDescriptor {
        guard id == resourceID else { throw UserFileAccessError.unknownResource(id) }
        return UserFileDescriptor(id: id, displayName: "large.txt", locationHint: "/user-selected/large.txt")
    }

    func readText(resourceID: UserFileResourceID, maxBytes: Int) async throws -> UserFileTextRead {
        lock.withLock { count += 1 }
        let read = try BoundedUTF8.decode(Data(content.utf8), maxBytes: maxBytes)
        return UserFileTextRead(
            descriptor: try descriptor(for: resourceID), content: read.content,
            byteCount: read.byteCount, truncated: read.truncated
        )
    }
}
