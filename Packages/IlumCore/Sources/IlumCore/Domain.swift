import Foundation

public enum ChatRole: String, Codable, Sendable {
    case system
    case user
    case assistant
    case tool
}

public struct ChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let role: ChatRole
    public let content: String
    public let createdAt: Date

    public init(id: UUID = UUID(), role: ChatRole, content: String, createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }
}

public struct Conversation: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public let createdAt: Date
    public var updatedAt: Date
    public var messages: [ChatMessage]

    public init(
        id: UUID = UUID(),
        title: String = "New conversation",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }
}

/// Provider context needed to resume a native tool turn, never permission authority.
public struct ToolAssistantContext: Codable, Equatable, Sendable {
    public let content: String
    public let thinking: String
    public init(content: String, thinking: String) {
        self.content = content; self.thinking = thinking
    }
}

public struct ToolHistoryEvent: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case success, denied }

    public let status: Status
    public let callID: UUID
    public let providerCallID: String
    public let tool: String
    public let version: String
    public let arguments: JSONValue
    public let data: JSONValue?
    public let warnings: [ToolWarning]
    public let metadata: [String: JSONValue]
    public let detail: String?
    public var assistantContext: ToolAssistantContext?

    public init(
        status: Status,
        callID: UUID,
        providerCallID: String,
        tool: String,
        version: String,
        arguments: JSONValue,
        data: JSONValue? = nil,
        warnings: [ToolWarning] = [],
        metadata: [String: JSONValue] = [:],
        detail: String? = nil,
        assistantContext: ToolAssistantContext? = nil
    ) {
        self.status = status
        self.callID = callID
        self.providerCallID = providerCallID
        self.tool = tool
        self.version = version
        self.arguments = arguments
        self.data = data
        self.warnings = warnings
        self.metadata = metadata
        self.detail = detail
        self.assistantContext = assistantContext
    }
}

extension ToolHistoryEvent {
    // Keep assistant context in its own protocol message, not duplicated in tool data.
    func modelResultContent() throws -> String {
        var result = self
        result.assistantContext = nil
        return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
    }
}

public enum RuntimeProgress: Sendable {
    case conversation(Conversation)
    case retrievingKnowledge
    case modelStarted
    case model(ModelProgress)
    case executingTool
}
public typealias RuntimeProgressHandler = @Sendable (RuntimeProgress) async -> Void

public enum RuntimePhase: String, Codable, Sendable {
    case idle
    case loadingConversation
    case persistingUserMessage
    case retrievingKnowledge
    case waitingForModel
    case executingTool
    case awaitingPermission
    case persistingToolResult
    case persistingAssistantMessage
    case failed
}

public struct RuntimeResponse: Sendable {
    public let conversation: Conversation
    public let assistantMessage: ChatMessage
    public let citations: [KnowledgeCitation]
    public let contextBudget: ContextBudgetReport?

    public init(
        conversation: Conversation,
        assistantMessage: ChatMessage,
        citations: [KnowledgeCitation] = [],
        contextBudget: ContextBudgetReport? = nil
    ) {
        self.conversation = conversation
        self.assistantMessage = assistantMessage
        self.citations = citations
        self.contextBudget = contextBudget
    }
}

public struct PendingToolApproval: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let conversation: Conversation
    public let permission: PermissionRequest
    public let toolName: String
    public let toolVersion: String
    public let createdAt: Date

    public init(
        id: UUID,
        conversation: Conversation,
        permission: PermissionRequest,
        toolName: String,
        toolVersion: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.conversation = conversation
        self.permission = permission
        self.toolName = toolName
        self.toolVersion = toolVersion
        self.createdAt = createdAt
    }
}

/// A stored pending action whose live permission check fails. Deliberately has
/// no `PermissionRequest`, so it can be shown and discarded but never approved.
public struct UnavailablePendingAction: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let conversation: Conversation
    public let toolName: String
    public let toolVersion: String
    public let reason: String
}

public enum RuntimeOutcome: Sendable {
    case completed(RuntimeResponse)
    case permissionRequired(PendingToolApproval)
}
