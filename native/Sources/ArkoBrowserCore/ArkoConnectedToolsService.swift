import Foundation

public struct ArkoConnectedToolSpec: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let descriptionEn: String
    public let descriptionZh: String
    public let homeURL: String
    public let loginURL: String
    public let hostKeywords: [String]
    public let brandHex: String
    public let symbolName: String

    public func description(isZh: Bool) -> String {
        isZh ? descriptionZh : descriptionEn
    }

    public func buildQueryURL(_ rawQuery: String) -> String {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty,
              let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else { return homeURL }

        switch id {
        case "github":
            let lower = q.lowercased()
            if lower.contains("notif") || q.contains("通知") { return "https://github.com/notifications" }
            if lower.contains("issue") || q.contains("工单") { return "https://github.com/issues" }
            if lower.contains("pr") || lower.contains("pull") { return "https://github.com/pulls" }
            return "https://github.com/search?q=\(encoded)&type=pullrequests"
        case "gmail":
            return "https://mail.google.com/mail/u/0/#search/\(encoded)"
        case "google-calendar":
            return "https://calendar.google.com/calendar/u/0/r/search?q=\(encoded)"
        case "google-drive":
            return "https://drive.google.com/drive/search?q=\(encoded)"
        case "linear":
            return "https://linear.app"
        case "notion":
            return "https://www.notion.so"
        case "figma":
            return "https://www.figma.com/files/search?model_type=files&q=\(encoded)"
        case "amplitude":
            return "https://app.amplitude.com/analytics/search?query=\(encoded)"
        default:
            return homeURL
        }
    }
}

public struct ArkoConnectedToolItem: Identifiable, Sendable, Equatable {
    public let spec: ArkoConnectedToolSpec
    public var id: String { spec.id }
    public let isLoggedIn: Bool
    public let status: String // "auto-connected" | "connected" | "disconnected"
    public let matchingOpenTabId: String?

    public var isConnected: Bool {
        status == "connected" || status == "auto-connected"
    }
}

public enum ArkoConnectedToolsService {
    public static let allSpecs: [ArkoConnectedToolSpec] = [
        .init(
            id: "github",
            name: "GitHub",
            descriptionEn: "Pull requests, issues, notifications, code search, and repositories",
            descriptionZh: "Pull Requests、Issues、通知动态与代码仓库上下文",
            homeURL: "https://github.com/pulls",
            loginURL: "https://github.com/login",
            hostKeywords: ["github.com"],
            brandHex: "#24292F",
            symbolName: "chevron.left.forwardslash.chevron.right"
        ),
        .init(
            id: "gmail",
            name: "Gmail",
            descriptionEn: "Unread inbox threads, email search, senders, and message summaries",
            descriptionZh: "收件箱未读邮件、条件检索、发件人摘要与往来记录",
            homeURL: "https://mail.google.com/mail/u/0/#inbox",
            loginURL: "https://accounts.google.com/ServiceLogin?service=mail&continue=https://mail.google.com/mail/",
            hostKeywords: ["mail.google.com"],
            brandHex: "#EA4335",
            symbolName: "envelope.fill"
        ),
        .init(
            id: "google-calendar",
            name: "Google Calendar",
            descriptionEn: "Upcoming schedule, today’s agenda, meeting links, and attendees",
            descriptionZh: "今日议程、近期会议安排、参会人与会议链接",
            homeURL: "https://calendar.google.com/calendar/u/0/r/agenda",
            loginURL: "https://accounts.google.com/ServiceLogin?service=cl&continue=https://calendar.google.com/calendar/r",
            hostKeywords: ["calendar.google.com"],
            brandHex: "#4285F4",
            symbolName: "calendar"
        ),
        .init(
            id: "google-drive",
            name: "Google Drive",
            descriptionEn: "Docs, Sheets, Slides, and shared workspace folders",
            descriptionZh: "Google 文档、表格、幻灯片与团队共享云盘目录",
            homeURL: "https://drive.google.com/drive/my-drive",
            loginURL: "https://accounts.google.com/ServiceLogin?service=wise&continue=https://drive.google.com/",
            hostKeywords: ["drive.google.com", "docs.google.com"],
            brandHex: "#0F9D58",
            symbolName: "externaldrive.fill"
        ),
        .init(
            id: "google-chat",
            name: "Google Chat",
            descriptionEn: "Direct messages, team spaces, and recent conversation threads",
            descriptionZh: "团队聊天空间、私信与近期讨论串",
            homeURL: "https://mail.google.com/chat/u/0/#chat/home",
            loginURL: "https://accounts.google.com/ServiceLogin?continue=https://mail.google.com/chat/",
            hostKeywords: ["chat.google.com", "mail.google.com/chat"],
            brandHex: "#00AC47",
            symbolName: "bubble.left.and.bubble.right.fill"
        ),
        .init(
            id: "linear",
            name: "Linear",
            descriptionEn: "Active cycle issues, triage inbox, roadmaps, and project updates",
            descriptionZh: "当前迭代任务、Triage 收件箱、路线图与项目周报",
            homeURL: "https://linear.app",
            loginURL: "https://linear.app/login",
            hostKeywords: ["linear.app"],
            brandHex: "#5E6AD2",
            symbolName: "circle.grid.cross.fill"
        ),
        .init(
            id: "notion",
            name: "Notion",
            descriptionEn: "Team wikis, meeting notes, specs, and project databases",
            descriptionZh: "团队知识库、会议纪要、PRD 文档与多维数据库",
            homeURL: "https://www.notion.so",
            loginURL: "https://www.notion.so/login",
            hostKeywords: ["notion.so"],
            brandHex: "#191919",
            symbolName: "doc.text.fill"
        ),
        .init(
            id: "slack",
            name: "Slack",
            descriptionEn: "Workspace channels, threads, mentions, and direct messages",
            descriptionZh: "工作区频道讨论、@提及消息与未读私信",
            homeURL: "https://app.slack.com/client",
            loginURL: "https://slack.com/signin",
            hostKeywords: ["slack.com"],
            brandHex: "#611F69",
            symbolName: "number.square.fill"
        ),
        .init(
            id: "figma",
            name: "Figma",
            descriptionEn: "Recent design files, FigJam boards, comments, and component specs",
            descriptionZh: "最近浏览的设计稿、FigJam 白板、评论与组件规范",
            homeURL: "https://www.figma.com/files/recent",
            loginURL: "https://www.figma.com/login",
            hostKeywords: ["figma.com"],
            brandHex: "#F24E1E",
            symbolName: "paintbrush.pointed.fill"
        ),
        .init(
            id: "atlassian",
            name: "Atlassian (Jira & Confluence)",
            descriptionEn: "Jira issues, sprints, and Confluence workspace pages",
            descriptionZh: "Jira 任务单、迭代看板与 Confluence 团队知识库文档",
            homeURL: "https://start.atlassian.com",
            loginURL: "https://id.atlassian.com/login",
            hostKeywords: ["atlassian.net", "atlassian.com"],
            brandHex: "#0052CC",
            symbolName: "square.stack.3d.down.right.fill"
        ),
        .init(
            id: "amplitude",
            name: "Amplitude",
            descriptionEn: "Product analytics dashboards, charts, cohorts, and experiment metrics",
            descriptionZh: "产品数据分析看板、图表指标、留存漏斗与实验数据",
            homeURL: "https://app.amplitude.com",
            loginURL: "https://app.amplitude.com/login",
            hostKeywords: ["amplitude.com"],
            brandHex: "#1E61F0",
            symbolName: "chart.xyaxis.line"
        ),
        .init(
            id: "granola",
            name: "Granola",
            descriptionEn: "AI meeting notes, transcripts, and action item summaries",
            descriptionZh: "AI 会议纪要、转录记录与行动项摘要",
            homeURL: "https://app.granola.so",
            loginURL: "https://app.granola.so",
            hostKeywords: ["granola.so", "granola.ai"],
            brandHex: "#10B981",
            symbolName: "waveform.and.mic"
        )
    ]

    public static func evaluateTools(
        tabs: [ArkoTabRecord],
        recentHistory: [ArkoHistoryRecord],
        preferences: ArkoNativePreferences
    ) -> [ArkoConnectedToolItem] {
        let disconnected = Set(preferences.disconnectedToolIds)
        return allSpecs.map { spec in
            let openHit = tabs.first { tab in
                let lower = tab.url.lowercased()
                return spec.hostKeywords.contains(where: { lower.contains($0) }) && !lower.contains("/login") && !lower.contains("servicelogin")
            }
            let histHit = recentHistory.contains { h in
                let lower = h.url.lowercased()
                return spec.hostKeywords.contains(where: { lower.contains($0) }) && !lower.contains("/login")
            }
            let detectedSession = (openHit != nil) || histHit
            let status: String
            if disconnected.contains(spec.id) {
                status = "disconnected"
            } else if detectedSession && preferences.autoConnectTools {
                status = "auto-connected"
            } else if detectedSession {
                status = "connected"
            } else {
                status = "disconnected"
            }
            return ArkoConnectedToolItem(
                spec: spec,
                isLoggedIn: detectedSession,
                status: status,
                matchingOpenTabId: openHit?.id
            )
        }
    }
}
