import Foundation
import XCTest
@testable import IlumCore

final class UnavailablePendingActionTests: XCTestCase {
    private let resourceID = UserFileResourceID(rawValue: "lost-file")

    func testMissingFileCanOnlyBeDiscardedAndUnblocksTheSameChat() async throws {
        try await assertDiscardUnblocks(
            tools: [AnyTool(ReadTextFileTool(broker: UnavailableUserFileAccessBroker()))],
            reasonContains: "Unknown user-file resource"
        )
    }

    func testMissingToolVersionCanOnlyBeDiscardedAndUnblocksTheSameChat() async throws {
        try await assertDiscardUnblocks(tools: [], reasonContains: "Unknown tool file.readText@2")
    }

    func testRestorableActionIsNotReportedAsUnavailable() async throws {
        let (url, conversationID, pendingID) = try await makePending()
        let store = try SQLiteConversationStore(url: url)
        let runtime = try makeRuntime(store: store, tools: [AnyTool(ReadTextFileTool(broker: KnownFileBroker()))])
        let beforeRestore = try await runtime.unavailablePendingAction(conversationID: conversationID)
        XCTAssertNil(beforeRestore)
        let restored = try await runtime.restorePendingPermission(conversationID: conversationID)
        XCTAssertEqual(restored?.id, pendingID)
        let afterRestore = try await runtime.unavailablePendingAction(conversationID: conversationID)
        XCTAssertNil(afterRestore)
        let unrelated = try await runtime.unavailablePendingAction(conversationID: UUID())
        XCTAssertNil(unrelated)
    }

    private func assertDiscardUnblocks(tools: [AnyTool], reasonContains expected: String) async throws {
        let (url, conversationID, pendingID) = try await makePending()
        let store = try SQLiteConversationStore(url: url)
        let runtime = try makeRuntime(store: store, tools: tools)

        do {
            _ = try await runtime.restorePendingPermission(conversationID: conversationID)
            XCTFail("An unavailable action must not be restored as an approval")
        } catch {}

        let found = try await runtime.unavailablePendingAction(conversationID: conversationID)
        let action = try XCTUnwrap(found)
        XCTAssertEqual(action.id, pendingID)
        XCTAssertEqual(action.conversation.id, conversationID)
        XCTAssertEqual(action.conversation.messages.map(\.content), ["read it"])
        XCTAssertEqual(action.toolName, "file.readText")
        XCTAssertEqual(action.toolVersion, "2")
        XCTAssertTrue(action.reason.contains(expected), action.reason)

        // Looking at it must not resolve it, and approving it must still fail.
        do {
            _ = try await runtime.approvePermission(pendingID: pendingID, duration: .once)
            XCTFail("An unavailable action must not be approvable")
        } catch {}
        let stillPending = try await store.loadPendingExecution(conversationID: conversationID)
        XCTAssertEqual(stillPending?.id, pendingID)

        guard case .completed = try await runtime.denyPermission(pendingID: pendingID) else {
            return XCTFail("Discarding must continue the conversation")
        }
        let pendingAfter = try await store.loadPendingExecution(conversationID: conversationID)
        XCTAssertNil(pendingAfter)
        let actionAfter = try await runtime.unavailablePendingAction(conversationID: conversationID)
        XCTAssertNil(actionAfter)

        guard case .completed(let response) = try await runtime.send("next", conversationID: conversationID) else {
            return XCTFail("The same conversation must accept new messages")
        }
        XCTAssertEqual(response.conversation.messages.map(\.role), [.user, .tool, .assistant, .user, .assistant])
        let toolMessage = try XCTUnwrap(response.conversation.messages.first { $0.role == .tool })
        let event = try JSONDecoder().decode(ToolHistoryEvent.self, from: Data(toolMessage.content.utf8))
        XCTAssertEqual(event.status, .denied)
        XCTAssertNil(event.data)
    }

    private func makePending() async throws -> (url: URL, conversationID: UUID, pendingID: UUID) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ilum-unavailable-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("chat.sqlite")
        let conversationID = UUID()
        let store = try SQLiteConversationStore(url: url)
        let runtime = try makeRuntime(store: store, tools: [AnyTool(ReadTextFileTool(broker: KnownFileBroker()))])
        guard case .permissionRequired(let pending) = try await runtime.send("read it", conversationID: conversationID) else {
            throw UnavailableTestError.permissionExpected
        }
        return (url, conversationID, pending.id)
    }

    private func makeRuntime(store: SQLiteConversationStore, tools: [AnyTool]) throws -> AgentRuntime {
        AgentRuntime(
            store: store,
            model: ReadThenAnswerModel(resourceID: resourceID),
            toolRuntime: ToolRuntime(registry: try ToolRegistry(tools: tools), permissions: PermissionEngine()),
            pendingExecutionStore: store
        )
    }
}

private enum UnavailableTestError: Error { case permissionExpected }

private struct ReadThenAnswerModel: ModelProvider, Sendable {
    let resourceID: UserFileResourceID
    func respond(to request: ModelRequest) async throws -> ModelTurn {
        if request.messages.contains(where: { $0.role == .tool }) { return .final("done") }
        return .toolCall(try ToolCall.encoding(
            name: "file.readText", version: "2", input: ReadTextFileInput(resourceID: resourceID)
        ))
    }
}

private struct KnownFileBroker: UserFileAccessBroker, Sendable {
    func descriptor(for id: UserFileResourceID) throws -> UserFileDescriptor {
        UserFileDescriptor(id: id, displayName: "lost.txt", locationHint: "/user-selected/lost.txt")
    }
    func readText(resourceID: UserFileResourceID, maxBytes: Int) async throws -> UserFileTextRead {
        XCTFail("The file must never be read")
        throw UserFileAccessError.resourceUnavailable(resourceID)
    }
}
