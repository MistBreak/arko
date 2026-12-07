import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ArkoBrowserCore

// MARK: - 1. Connected Tools Modal (`⇧⌘K` — 1:1 Port of `main:ConnectToolsModal.tsx`)

struct ArkoConnectToolsModalView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let onClose: () -> Void

    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }
    private var tools: [ArkoConnectedToolItem] { vm.evaluatedConnectedTools }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.isZh ? "已连接的工作流工具 (Connected Tools)" : "Connected Workspace Tools")
                        .font(.system(size: 15, weight: .semibold))
                    Text(vm.isZh
                        ? "复用浏览器已登录会话，在对话中输入 @github、@gmail、@linear 即可零配置引入上下文"
                        : "Reuse your signed-in browser sessions with @mentions in Dia Chat — zero API tokens required")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle(
                    vm.isZh ? "自动连接已登录站点" : "Auto-connect signed-in apps",
                    isOn: Binding(
                        get: { vm.preferences.autoConnectTools },
                        set: { next in
                            vm.preferences.autoConnectTools = next
                            let snap = vm.preferences
                            Task { await vm.persistence.savePreferences(snap) }
                        }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5, weight: .medium))

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(tools) { item in
                        toolCard(item)
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 720, height: 540)
        .background(vm.effectiveIsDark ? Color(red: 0.10, green: 0.10, blue: 0.115) : Color(white: 0.985))
    }

    @ViewBuilder
    private func toolCard(_ item: ArkoConnectedToolItem) -> some View {
        let brandColor = Color(arkoHex: item.spec.brandHex)
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(brandColor.opacity(vm.effectiveIsDark ? 0.28 : 0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: item.spec.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(vm.effectiveIsDark ? .white : brandColor)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.spec.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    if item.isConnected {
                        Text(item.status == "auto-connected" ? (vm.isZh ? "已自动连接" : "Auto") : (vm.isZh ? "已连接" : "Connected"))
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.green.opacity(0.14)))
                    }
                }

                Text(item.spec.description(isZh: vm.isZh))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(height: 30, alignment: .topLeading)

                HStack(spacing: 6) {
                    if item.isConnected {
                        Button {
                            onClose()
                            vm.askAIWithConnectedTool(item.spec)
                        } label: {
                            Text("@\(item.spec.id)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(accent.opacity(0.13)))
                        }
                        .buttonStyle(.plain)

                        Button(vm.isZh ? "打开主页" : "Open") {
                            onClose()
                            if let tid = item.matchingOpenTabId {
                                vm.selectTab(tid)
                            } else {
                                _ = vm.createTab(url: item.spec.homeURL, tier: .today, activate: true)
                            }
                        }
                        .controlSize(.mini)

                        Spacer()

                        Button(vm.isZh ? "断开" : "Disconnect") {
                            vm.disconnectTool(item.id)
                        }
                        .font(.system(size: 10.5))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    } else {
                        Button {
                            onClose()
                            vm.connectTool(item.spec)
                        } label: {
                            Text(vm.isZh ? "登录并连接" : "Sign in & Connect")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(accent))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(vm.effectiveIsDark ? Color.white.opacity(0.045) : .white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    item.isConnected ? Color.green.opacity(0.28) : Color.primary.opacity(0.08),
                    lineWidth: 0.9
                )
        )
    }
}

// MARK: - 2. Bookmarks & History Library Modal (`⌘Y` — 1:1 Port of `main:LibraryModal.tsx`)

struct ArkoLibraryModalView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let onClose: () -> Void

    @State private var tabSection: String = "bookmarks" // "bookmarks" | "history" | "archive"
    @State private var query: String = ""
    @State private var asyncHistoryItems: [ArkoHistoryRecord] = []
    @FocusState private var searchFocused: Bool

    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }

    private var filteredBookmarks: [ArkoBookmarkRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return vm.bookmarks }
        return vm.bookmarks.filter {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
    }

    private var filteredArchivedTabs: [ArkoArchivedTabRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return vm.archivedTabs }
        return vm.archivedTabs.filter {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Header & Tab Switcher
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    sectionButton(id: "bookmarks", icon: "star.fill", title: vm.isZh ? "收藏 (\(vm.bookmarks.count))" : "Bookmarks (\(vm.bookmarks.count))")
                    sectionButton(id: "history", icon: "clock.arrow.circlepath", title: vm.isZh ? "历史 (FTS5)" : "History (FTS5)")
                    sectionButton(id: "archive", icon: "archivebox", title: vm.isZh ? "自动归档 (\(vm.archivedTabs.count))" : "Archive (\(vm.archivedTabs.count))")
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(
                        tabSection == "bookmarks"
                            ? (vm.isZh ? "检索收藏书签…" : "Filter bookmarks…")
                            : (vm.isZh ? "使用 SQLite FTS5 全文检索历史记录…" : "Full-text search browsing history…"),
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.055)))

                if tabSection == "history" {
                    Button(role: .destructive) {
                        asyncHistoryItems = []
                        query = ""
                        Task { await vm.persistence.clearHistory() }
                        vm.showToast(vm.isZh ? "已清空浏览历史" : "Cleared browsing history")
                    } label: {
                        Text(vm.isZh ? "清空历史" : "Clear All")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                } else if tabSection == "archive" && !vm.archivedTabs.isEmpty {
                    Button(role: .destructive) {
                        vm.archivedTabs.removeAll()
                        Task { await vm.persistence.clearArchivedTabs() }
                        vm.showToast(vm.isZh ? "已清空归档抽屉" : "Cleared archived tabs")
                    } label: {
                        Text(vm.isZh ? "清空归档" : "Clear Archive")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 4) {
                    if tabSection == "bookmarks" {
                        if filteredBookmarks.isEmpty {
                            emptyPlaceholder(
                                icon: "star.slash",
                                text: vm.isZh ? "暂无匹配的收藏书签（在任意网页按 ⌘D 一键收藏）" : "No matching bookmarks (press ⌘D on any page to bookmark)"
                            )
                        } else {
                            ForEach(filteredBookmarks) { bm in
                                HStack(spacing: 10) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.yellow)
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bm.title.isEmpty ? bm.url : bm.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Text(bm.url)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()

                                    Button {
                                        onClose()
                                        let created = vm.createTab(url: bm.url, tier: .today, activate: false)
                                        vm.toggleSplitView(with: created.id)
                                    } label: {
                                        Image(systemName: "rectangle.split.2x1")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                    .help(vm.isZh ? "在右侧分屏打开" : "Open in Split View")

                                    Button(role: .destructive) {
                                        let removedId = bm.id
                                        vm.bookmarks.removeAll { $0.id == removedId }
                                        Task { await vm.persistence.deleteBookmarkById(id: removedId) }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.03)))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    onClose()
                                    _ = vm.createTab(url: bm.url, tier: .today, activate: true)
                                }
                            }
                        }
                    } else if tabSection == "archive" {
                        if filteredArchivedTabs.isEmpty {
                            emptyPlaceholder(
                                icon: "archivebox",
                                text: vm.isZh ? "暂无已归档的 Today 标签页（超时未访问的临时标签页会自动归档至此）" : "No archived Today tabs yet (idle Today tabs auto-archive here)"
                            )
                        } else {
                            ForEach(filteredArchivedTabs) { arch in
                                HStack(spacing: 10) {
                                    Image(systemName: arch.reason == "auto-archive" ? "clock.badge.checkmark" : "archivebox")
                                        .font(.system(size: 12))
                                        .foregroundStyle(accent)
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(arch.title.isEmpty ? arch.url : arch.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Text(arch.url)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()

                                    Button(vm.isZh ? "恢复标签" : "Restore") {
                                        onClose()
                                        vm.restoreArchivedTab(arch)
                                    }
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.03)))
                            }
                        }
                    } else {
                        let historyItems = asyncHistoryItems
                        if historyItems.isEmpty {
                            emptyPlaceholder(
                                icon: "clock",
                                text: vm.isZh ? "暂无匹配的浏览历史记录" : "No matching browsing history"
                            )
                        } else {
                            ForEach(historyItems) { h in
                                HStack(spacing: 10) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 12))
                                        .foregroundStyle(accent)
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(h.title.isEmpty ? h.url : h.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Text(h.url)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()

                                    Text(vm.isZh ? "访问 \(h.visitCount) 次" : "\(h.visitCount)x")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)

                                    Button {
                                        onClose()
                                        let created = vm.createTab(url: h.url, tier: .today, activate: false)
                                        vm.toggleSplitView(with: created.id)
                                    } label: {
                                        Image(systemName: "rectangle.split.2x1")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.03)))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    onClose()
                                    _ = vm.createTab(url: h.url, tier: .today, activate: true)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 700, height: 520)
        .background(vm.effectiveIsDark ? Color(red: 0.10, green: 0.10, blue: 0.115) : Color(white: 0.985))
        .onAppear { searchFocused = true }
        .task(id: "\(tabSection)|\(query)") {
            let rows = await vm.persistence.searchHistory(query: query, limit: 120)
            if !Task.isCancelled {
                asyncHistoryItems = rows
            }
        }
    }

    @ViewBuilder
    private func sectionButton(id: String, icon: String, title: String) -> some View {
        let active = tabSection == id
        Button {
            tabSection = id
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? (vm.effectiveIsDark ? Color.white.opacity(0.12) : .white) : .clear)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func emptyPlaceholder(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(.secondary.opacity(0.5))
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
    }
}

// MARK: - 3. Rich Calm Reader Modal (`⇧⌘R` — 1:1 Port of `main:ReaderModal.tsx`)

struct ArkoRichReaderModalView: View {
    @Bindable var vm: ArkoBrowserViewModel
    let payload: ExtractedReaderPayload
    let onClose: () -> Void

    @State private var useSerif: Bool = false
    @State private var copied: Bool = false

    private var accent: Color { Color(arkoHex: vm.effectiveSpaceHex) }
    private var estMinutes: Int { max(1, Int(Double(payload.content.count) / 550.0)) }

    private var fullMarkdownDocument: String {
        "# \(payload.title)\n\n> \(payload.url)\n\n\(payload.content)"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Reader Toolbar
            HStack(spacing: 10) {
                Image(systemName: "book.pages")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)

                Text(vm.isZh ? "Arko 沉浸阅读视图" : "Arko Calm Reader")
                    .font(.system(size: 13, weight: .semibold))

                Text(vm.isZh
                    ? "· 约 \(payload.content.count) 字 · 预计 \(estMinutes) 分钟读完"
                    : "· ~\(payload.content.count) chars · \(estMinutes) min read")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    useSerif.toggle()
                } label: {
                    Label(useSerif ? (vm.isZh ? "衬线体" : "Serif") : (vm.isZh ? "现代体" : "Sans"), systemImage: "textformat")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(fullMarkdownDocument, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Label(copied ? (vm.isZh ? "已复制" : "Copied") : (vm.isZh ? "复制 Markdown" : "Copy MD"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)

                Button {
                    exportMarkdownFile()
                } label: {
                    Label(vm.isZh ? "导出 .md" : "Export .md", systemImage: "arrow.down.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)

                Button {
                    onClose()
                    if !vm.preferences.aiSidebarOpen {
                        vm.preferences.aiSidebarOpen = true
                        vm.store.savePreferences(vm.preferences)
                        vm.onLayoutChangeRequested?(true, true)
                    }
                    let prompt = vm.expandCustomOrBuiltinSkillPrompt("/summarize")
                    vm.sendChatPrompt(prompt, includeActiveTab: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        Text(vm.isZh ? "AI 提炼全文" : "AI Summarize")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Capsule().fill(accent))
                }
                .buttonStyle(.plain)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            .background(vm.effectiveIsDark ? Color(red: 0.085, green: 0.085, blue: 0.10) : .white)

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(payload.title)
                        .font(.system(size: 26, weight: .bold, design: useSerif ? .serif : .default))
                        .lineSpacing(4)

                    Text(payload.url)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    Divider()

                    Text(payload.content)
                        .font(.system(size: 16, weight: .regular, design: useSerif ? .serif : .default))
                        .lineSpacing(7.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.vertical, 34)
                .padding(.horizontal, 36)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(width: 820, height: 660)
        .background(vm.effectiveIsDark ? Color(red: 0.10, green: 0.10, blue: 0.12) : Color(red: 0.985, green: 0.985, blue: 0.976))
    }

    private func exportMarkdownFile() {
        let save = NSSavePanel()
        save.allowedContentTypes = [.plainText]
        let safeTitle = payload.title
            .replacingOccurrences(of: "[^a-zA-Z0-9\\u4e00-\\u9fa5_-]+", with: "-", options: .regularExpression)
            .prefix(48)
        save.nameFieldStringValue = "\(safeTitle.isEmpty ? "article" : String(safeTitle)).md"
        guard save.runModal() == .OK, let url = save.url else { return }
        try? Data(fullMarkdownDocument.utf8).write(to: url)
        vm.showToast(vm.isZh ? "📄 已导出 Markdown 文件" : "📄 Exported Markdown file")
    }
}
