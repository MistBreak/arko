import SwiftUI
import ArkoBrowserCore

/// Human-in-the-loop approval card for external agents (Claude Code, Codex, `arko` CLI, MCP).
/// This is the **only** place a pending agent action can be approved.
struct ArkoAgentApprovalCardView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let pending: ArkoPendingAgentApproval

    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var isZh: Bool { vm.isZh }

    private var remaining: Int { max(0, Int(pending.expiresAt.timeIntervalSince(now).rounded(.up))) }

    private var canAlwaysAllow: Bool {
        ArkoAgentPermissionGate.risk(of: pending.descriptor) == .mutating
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)

                Text(isZh ? "外部 Agent 请求操作" : "An agent wants to act")
                    .font(.system(size: 13.5, weight: .semibold))

                Spacer()

                Text("(remaining)s")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(pending.descriptor.summary.isEmpty ? pending.descriptor.tool : pending.descriptor.summary)
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                if !pending.descriptor.origin.isEmpty {
                    Label(pending.descriptor.origin, systemImage: "globe")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                if !pending.descriptor.detail.isEmpty {
                    Text(pending.descriptor.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(pending.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button {
                    vm.resolveAgentApproval(id: pending.id, approved: false, alwaysAllow: false)
                } label: {
                    Text(isZh ? "拒绝" : "Deny")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                if canAlwaysAllow {
                    Button {
                        vm.resolveAgentApproval(id: pending.id, approved: true, alwaysAllow: true)
                    } label: {
                        Text(isZh ? "始终允许此站" : "Always allow here")
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Button {
                    vm.resolveAgentApproval(id: pending.id, approved: true, alwaysAllow: false)
                } label: {
                    Text(isZh ? "允许一次" : "Allow once")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 26, y: 10)
        .onReceive(ticker) { tick in now = tick }
    }
}
