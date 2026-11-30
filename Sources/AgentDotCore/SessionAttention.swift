import Foundation

/// Claude Code 需要用户介入的状态标识（写入 SessionState.notificationType）。
public enum SessionAttention {
    /// 数据库类 MCP 工具执行超过阈值仍未返回，可能正在等待系统/IDE 授权。
    public static let externalWait = "external_wait"
    /// Stop 时检测到 Claude 的最后回复在向用户提问。
    public static let plainQuestion = "plain_question"
    /// AskUserQuestion 工具等待用户选择。
    public static let userQuestion = "user_question"
    /// ExitPlanMode 等待用户批准计划。
    public static let planApproval = "plan_approval"
    /// MCP elicitation 弹窗（普通 / URL）。
    public static let elicitationDialog = "elicitation_dialog"
    public static let elicitationURLDialog = "elicitation_url_dialog"
    public static let workerPermissionPrompt = "worker_permission_prompt"

    /// 数据库类 IDEA MCP 工具超过该秒数仍未返回时，提示可能正在等待 IDE/数据库授权。
    public static let databaseMCPWaitThreshold: Int64 = 10

    /// 只有 IDEA 数据库类 MCP 工具参与「外部等待」推断。
    /// 普通工具（Bash/Edit 等）和其他 MCP 工具不参与，避免 Maven 等长任务误报。
    public static func isDatabaseMCPTool(_ tool: String?) -> Bool {
        guard let tool, tool.hasPrefix("mcp__idea__") else { return false }
        let name = String(tool.dropFirst("mcp__idea__".count))
        return name.contains("sql")
            || name.contains("database")
            || name.contains("schema")
            || name.contains("query")
            || name.contains("table_data")
    }

    /// 这些状态不依赖「终端标签是否激活」自动消警，必须等工具结束或用户手动忽略。
    public static func requiresManualAcknowledgment(_ notificationType: String?) -> Bool {
        notificationType == externalWait || notificationType == plainQuestion
    }

    public static func isElicitation(_ notificationType: String?) -> Bool {
        notificationType == elicitationDialog
            || notificationType == elicitationURLDialog
            || notificationType == workerPermissionPrompt
    }
}

public extension SessionState {
    /// 数据库类 MCP 工具长时间未返回时，推导为「等待外部处理」。
    func applyingExternalWaitAttention(now: Int64) -> SessionState {
        guard state == .running,
              let tool = currentTool,
              SessionAttention.isDatabaseMCPTool(tool),
              lastActivityAt > 0,
              now - lastActivityAt >= SessionAttention.databaseMCPWaitThreshold else {
            return self
        }
        var copy = self
        copy.state = .waitingPermission
        copy.notificationType = SessionAttention.externalWait
        copy.waitingSince = lastActivityAt
        return copy
    }

    /// Stop 后若最后一条回复是在向用户提问，则不要标记为已完成。
    func applyingPlainQuestionAttention(now: Int64, isQuestion: Bool) -> SessionState {
        guard isQuestion, state == .done else { return self }
        var copy = self
        copy.state = .waitingPermission
        copy.notificationType = SessionAttention.plainQuestion
        copy.waitingSince = now
        copy.turnEndedAt = now
        copy.currentTool = nil
        copy.lastActivityAt = now
        return copy
    }
}
