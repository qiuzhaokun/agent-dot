import AppKit
import Foundation
import SwiftUI
import AgentDotCore

struct SessionRowView: View {
    let session: SessionState
    let acknowledged: Bool
    let panelWidth: CGFloat
    let onJump: () -> Void
    let onAcknowledge: () -> Void
    let onClearAcknowledgment: () -> Void

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        VStack(alignment: .leading, spacing: 6) {
            // 窄窗口下依次隐藏右侧时长/状态、副标题，只保留状态点和项目名。
            Group {
                if panelWidth >= 280 {
                    rowFull(now: now)
                } else if panelWidth >= 160 {
                    rowCompact(now: now)
                } else {
                    rowMinimal
                }
            }

            MarqueeBar(state: session.state, acknowledged: acknowledged)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(height: 64)
        .overlay(alignment: .bottom) {
            // 分隔线画在行内部，保证每行严格占用 64pt，列表高度可按行数精确计算。
            LinearGradient(
                colors: [.clear, Color.primary.opacity(0.10), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            .padding(.horizontal, 14)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onJump)
        .contextMenu {
            if session.state == .waitingPermission && !acknowledged {
                Button("忽略本次提醒") {
                    onAcknowledge()
                }
            }
            if session.state == .waitingPermission && acknowledged {
                Button("重新提醒") {
                    onClearAcknowledgment()
                }
            }
            Button("复制会话 ID") {
                copy(session.sessionID)
            }
            Button("复制终端信息") {
                copy(Self.terminalInfo(for: session))
            }
        }
    }

    private func rowFull(now: Int64) -> some View {
        HStack(spacing: 8) {
            statusDot
            titleAndSubtitle(now: now, includeID: true)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(elapsedText(now: now))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                Text(stateLabel)
                    .font(.system(size: 10))
                    .foregroundColor(statusColor)
            }
            .fixedSize()
        }
    }

    private func rowCompact(now: Int64) -> some View {
        HStack(spacing: 8) {
            statusDot
            titleAndSubtitle(now: now, includeID: false)
            Spacer(minLength: 0)
        }
    }

    private var rowMinimal: some View {
        HStack(spacing: 8) {
            statusDot
            Text(session.displayName ?? session.projectName)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func titleAndSubtitle(now: Int64, includeID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(session.displayName ?? session.projectName)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Text(subtitle(now: now, includeID: includeID))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
    }

    private var statusColor: Color {
        switch session.state {
        case .waitingPermission:
            return .red
        case .error:
            return .orange
        case .running, .done:
            return .green
        case .idle, .ended:
            return .gray
        }
    }

    private var attentionLabel: String? {
        guard session.state == .waitingPermission else { return nil }
        switch session.notificationType {
        case SessionAttention.userQuestion, SessionAttention.plainQuestion:
            return "待确认"
        case SessionAttention.planApproval:
            return "待批准"
        case SessionAttention.externalWait:
            return "需要授权"
        default:
            return "等待授权"
        }
    }

    private var stateLabel: String {
        switch session.state {
        case .idle:
            return "空闲"
        case .running:
            return "运行中"
        case .waitingPermission:
            return attentionLabel ?? "等待授权"
        case .done:
            return "已完成 ✓"
        case .error:
            return "失败 !"
        case .ended:
            return "已结束"
        }
    }

    private var statusDot: some View {
        Group {
            if session.state == .waitingPermission
                && !acknowledged
                && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    let phase = (sin(time * .pi / 0.8) + 1.0) / 2.0
                    Circle()
                        .fill(Color.red.opacity(0.35 + 0.65 * phase))
                        .frame(width: 8, height: 8)
                        .scaleEffect(0.9 + 0.2 * phase)
                }
            } else {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
            }
        }
        .frame(width: 8, height: 8)
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func subtitle(now: Int64, includeID: Bool = true) -> String {
        let app = session.terminal.app == .unknown
            ? "未知终端"
            : session.terminal.app.rawValue
        let shortID = String(session.sessionID.suffix(4))
        let idSuffix = includeID ? " · \(shortID)" : ""
        if session.state == .waitingPermission, let waitingSince = session.waitingSince {
            let reason: String
            if session.notificationType == SessionAttention.externalWait,
               let tool = session.currentTool {
                reason = "\(tool) 需要授权"
            } else {
                reason = attentionLabel ?? "等待授权"
            }
            return "\(app) · \(reason) · \(duration(now - waitingSince))\(idSuffix)"
        }
        if session.state == .running, let tool = session.currentTool {
            return "\(app) · \(tool)\(idSuffix)"
        }
        return "\(app) · \(stateLabel)\(idSuffix)"
    }

    private func elapsedText(now: Int64) -> String {
        guard let startedAt = session.turnStartedAt else { return "—" }
        let end = session.turnEndedAt ?? now
        return duration(end - startedAt)
    }

    private func duration(_ seconds: Int64) -> String {
        let value = max(0, seconds)
        if value < 60 {
            return "\(value)s"
        }
        if value < 3600 {
            return "\(value / 60)m"
        }
        let hours = value / 3600
        let minutes = (value % 3600) / 60
        return String(format: "%dh %02dm", hours, minutes)
    }

    static func terminalInfo(for session: SessionState) -> String {
        let terminal = session.terminal
        return [
            "app=\(terminal.app.rawValue)",
            "tty=\(terminal.tty ?? "-")",
            "iterm=\(terminal.itermSessionID ?? "-")",
            "term=\(terminal.termSessionID ?? "-")",
            "ghostty=\(terminal.ghosttySurfaceID ?? "-")",
            "kaku=\(terminal.weztermPane ?? "-")",
            "session=\(session.sessionID)"
        ].joined(separator: " ")
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
