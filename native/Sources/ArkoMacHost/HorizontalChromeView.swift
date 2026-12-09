import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import ArkoBrowserCore

extension Color {
    init(arkoRGBA rgba: ArkoRGBA) {
        self.init(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }
}

// MARK: - 1. Shared Rich Tab Context Menu (1:1 Port of `main:TabContextMenu.tsx`)

struct ArkoSidebarBatchActionsMenuSection: View {
    @Bindable var vm: ArkoBrowserViewModel

    private var organizableWebTabCount: Int {
        vm.activeSpaceTabs.filter {
            !ArkoBrowserViewModel.isInternalURL($0.url) && $0.folderId == nil && $0.tier != .favorites
        }.count
    }

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                vm.organizeOpenTabsIntoTopicFolders()
            }
        } label: {
            Label(vm.isZh ? "一键整理标签页" : "Tidy Tabs into Folders", systemImage: "wand.and.stars")
        }
        .disabled(organizableWebTabCount < 2)

        Button(role: .destructive) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                vm.clearTodayTabs()
            }
        } label: {
            Label(vm.isZh ? "一键删除临时标签页" : "Clear All Today Tabs", systemImage: "xmark.bin")
        }
        .disabled(vm.todayTabs.isEmpty)
    }
}

struct ArkoTabContextMenuContent: View {
    @Bindable var vm: ArkoBrowserViewModel
    let tab: ArkoTabRecord

    var body: some View {
        Group {
            Button {
                vm.toggleSplitView(with: tab.id)
            } label: {
                Label(vm.isZh ? "在右侧分屏打开" : "Open in Split View", systemImage: "rectangle.split.2x1")
            }

            if !ArkoBrowserViewModel.isInternalURL(tab.url) {
                Button {
                    _ = vm.dispatch(.openLittleArc(url: tab.url))
                } label: {
                    Label(vm.isZh ? "弹出为 Little Arko 快查窗" : "Pop Out to Little Arko", systemImage: "pip.exit")
                }
            }

            Divider()

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tab.url, forType: .string)
                vm.showToast(vm.isZh ? "🔗 已复制页面链接" : "🔗 Copied page URL")
            } label: {
                Label(vm.isZh ? "复制链接" : "Copy Link", systemImage: "link")
            }

            Button {
                vm.duplicateTab(tab.id)
            } label: {
                Label(vm.isZh ? "复制标签页" : "Duplicate Tab", systemImage: "plus.square.on.square")
            }

            Button {
                vm.surfacesByTabId[tab.id]?.reload()
            } label: {
                Label(vm.isZh ? "重新加载" : "Reload Tab", systemImage: "arrow.clockwise")
            }

            Button {
                vm.toggleMuteTab(tab.id)
            } label: {
                Label(
                    tab.isAudioMuted
                        ? (vm.isZh ? "取消静音标签页" : "Unmute Tab")
                        : (vm.isZh ? "静音此标签页" : "Mute Tab"),
                    systemImage: tab.isAudioMuted ? "speaker.wave.2" : "speaker.slash"
                )
            }

            if !ArkoBrowserViewModel.isInternalURL(tab.url) && !vm.isTabSleeping(tab) {
                Button {
                    vm.hibernateTab(tab.id)
                } label: {
                    Label(vm.isZh ? "休眠标签页（释放内存）" : "Hibernate Tab (Free Memory)", systemImage: "moon.zzz")
                }
            }

            if !ArkoBrowserViewModel.isInternalURL(tab.url) {
                Button {
                    vm.siteBoostPopoverOpen = true
                } label: {
                    Label(vm.isZh ? "定制此网站外观 (Site Boost)…" : "Boost This Site…", systemImage: "paintbrush.pointed")
                }
            }

            Divider()

            if tab.tier != .favorites {
                Button {
                    vm.setTabTier(tab.id, tier: .favorites)
                } label: {
                    Label(vm.isZh ? "设为顶部常驻图标 (Favorite)" : "Pin to Favorites", systemImage: "star.square")
                }
            }

            if tab.tier != .pinned {
                Button {
                    vm.setTabTier(tab.id, tier: .pinned)
                } label: {
                    Label(vm.isZh ? "固定到当前空间 (Pin)" : "Pin Tab", systemImage: "pin")
                }
            }

            if tab.tier != .today {
                Button {
                    vm.setTabTier(tab.id, tier: .today)
                } label: {
                    Label(vm.isZh ? "取消固定 (移至 Today)" : "Unpin Tab", systemImage: "pin.slash")
                }

                if let pinned = tab.pinnedUrl, pinned != tab.url {
                    Button {
                        vm.resetPinnedTab(tab.id)
                    } label: {
                        Label(vm.isZh ? "还原至固定初始网址" : "Reset to Pinned URL", systemImage: "arrow.uturn.backward")
                    }
                }
            }

            Menu {
                Button(vm.isZh ? (vm.preferences.layoutMode == .vertical ? "移出文件夹" : "移出分组") : "No Folder") {
                    vm.assignTab(tab.id, toFolder: nil)
                }
                if !vm.activeSpaceFolders.isEmpty {
                    Divider()
                    ForEach(vm.activeSpaceFolders) { folder in
                        Button {
                            vm.assignTab(tab.id, toFolder: folder.id)
                        } label: {
                            HStack {
                                Text(folder.title)
                                if tab.folderId == folder.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Divider()
                if vm.preferences.layoutMode == .vertical {
                    Button {
                        if let created = vm.createFolderAndBeginRename(
                            parentId: nil,
                            zone: tab.tier == .today ? "unpinned" : "pinned"
                        ) {
                            vm.assignTab(tab.id, toFolder: created.id)
                        }
                    } label: {
                        Text(vm.isZh ? "+ 新建文件夹并移入" : "+ New Folder")
                    }
                } else {
                    ForEach(ArkoTabGroupColor.allCases, id: \.self) { color in
                        Button {
                            let title = vm.isZh ? "\(color.label(isZh: true))分组" : "\(color.label(isZh: false)) Group"
                            if let created = vm.createColoredFolder(
                                title: title,
                                color: color,
                                zone: tab.tier == .today ? "unpinned" : "pinned"
                            ) {
                                vm.assignTab(tab.id, toFolder: created.id)
                            }
                        } label: {
                            Text(vm.isZh ? "+ 新建「\(color.label(isZh: true))」分组并移入" : "+ New \(color.label(isZh: false)) Group")
                        }
                    }
                }
            } label: {
                Label(
                    vm.preferences.layoutMode == .vertical
                        ? (vm.isZh ? "移入文件夹" : "Move to Folder")
                        : (vm.isZh ? "移入彩色标签分组" : "Move to Tab Group"),
                    systemImage: "folder"
                )
            }

            if vm.preferences.layoutMode == .vertical {
                Button {
                    vm.createFolderAndBeginRename(parentId: nil, zone: "pinned")
                } label: {
                    Label(vm.isZh ? "新建文件夹" : "New Folder", systemImage: "folder.badge.plus")
                }
            }

            if vm.spaces.count > 1 {
                Menu {
                    ForEach(vm.spaces) { sp in
                        if sp.id != tab.spaceId {
                            Button {
                                vm.moveTabToSpace(tab.id, targetSpaceId: sp.id)
                            } label: {
                                Text("\(sp.iconEmoji) \(sp.name)")
                            }
                        }
                    }
                } label: {
                    Label(vm.isZh ? "移至其他工作空间" : "Move to Space", systemImage: "arrow.right.square")
                }
            }

            Divider()

            if vm.preferences.layoutMode == .vertical {
                ArkoSidebarBatchActionsMenuSection(vm: vm)
                Divider()
            }

            Button {
                vm.closeOtherTabs(keeping: tab.id)
            } label: {
                Label(vm.isZh ? "关闭其他临时标签页" : "Close Other Today Tabs", systemImage: "xmark.square")
            }

            Button {
                vm.closeTabsToRight(of: tab.id)
            } label: {
                Label(vm.isZh ? "关闭下方/右侧临时标签页" : "Close Tabs to the Right", systemImage: "arrow.right.to.line")
            }

            if tab.tier != .today && vm.isPinnedTabOpen(tab) {
                Button {
                    vm.closePinnedTabSession(tab.id)
                } label: {
                    Label(
                        vm.isZh ? "关闭标签页（保留固定）" : "Close Tab (Keep Pinned)",
                        systemImage: "minus"
                    )
                }
            }

            Button(role: .destructive) {
                vm.closeTab(tab.id)
            } label: {
                Label(
                    tab.tier == .today
                        ? (vm.isZh ? "关闭标签页" : "Close Tab")
                        : (vm.isZh ? "从固定区移除" : "Remove Pinned Tab"),
                    systemImage: "trash"
                )
            }
        }
    }
}

// MARK: - 2. Space Editor & Switcher Popover (1:1 Port of `main:SpaceEditorPopover.tsx`)

struct ArkoSpaceEditorPopoverView: View {
    @Bindable var vm: ArkoBrowserViewModel
    var initialMode: String = "menu" // "menu" | "edit" | "create"
    var initialSpaceId: String? = nil
    let onClose: () -> Void

    @State private var mode: String = "menu"
    @State private var cameFromMenu: Bool = true
    @State private var targetSpaceId: String = ""
    @State private var draftName: String = ""
    @State private var draftEmoji: String = "✨"
    @State private var draftHex: String = "#4F46E5"
    @State private var customHexText: String = "#4F46E5"
    @State private var selectedProfileId: String = "profile-personal"
    @State private var selectedEngine: SpaceEnginePreference = .auto
    @State private var showEmojiGrid: Bool = false
    @State private var confirmDelete: Bool = false

    private var targetSpace: ArcSpaceModel {
        vm.spaces.first(where: { $0.id == targetSpaceId }) ?? vm.activeSpace
    }

    var body: some View {
        VStack(alignment: .leading, spacing: mode == "menu" ? 8 : 12) {
            if mode == "menu" {
                menuModeContent
            } else {
                editorModeContent
            }
        }
        .padding(mode == "menu" ? 10 : 14)
        .frame(width: mode == "menu" ? 228 : 276)
        .onAppear {
            mode = initialMode
            cameFromMenu = (initialMode == "menu")
            let sid = initialSpaceId ?? vm.activeSpace.id
            targetSpaceId = sid
            syncDraftFields(forMode: initialMode, spaceId: sid)
        }
    }

    private func syncDraftFields(forMode nextMode: String, spaceId: String) {
        confirmDelete = false
        if nextMode == "create" {
            draftName = ""
            draftEmoji = "✨"
            let nextColor = ArcSpaceThemeEngine.pickNextDistinctSpaceColor(existingColors: vm.spaces.map(\.themeHex))
            draftHex = nextColor
            customHexText = nextColor
            selectedProfileId = vm.activeSpace.profileId
            selectedEngine = .auto
        } else if let sp = vm.spaces.first(where: { $0.id == spaceId }) {
            draftName = sp.name
            draftEmoji = sp.iconEmoji
            draftHex = ArcSpaceThemeEngine.normalizeSpaceHex(sp.themeHex)
            customHexText = draftHex
            selectedProfileId = sp.profileId
            selectedEngine = sp.preferredEngine
        }
    }

    @ViewBuilder
    private var menuModeContent: some View {
        let activeProf = vm.profile(for: vm.activeSpace)

        if vm.profiles.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(vm.profiles) { prof in
                        let isCurProf = prof.id == activeProf.id
                        Button {
                            if !isCurProf {
                                vm.switchProfile(to: prof.id)
                                onClose()
                            }
                        } label: {
                            Text(prof.name)
                                .font(.system(size: 11, weight: isCurProf ? .semibold : .medium))
                                .foregroundStyle(isCurProf ? .primary : .secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isCurProf ? Color.primary.opacity(0.09) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.5)
        }

        VStack(spacing: 2) {
            ForEach(Array(vm.spaces.enumerated()), id: \.element.id) { idx, sp in
                let isActive = sp.id == vm.activeSpace.id
                let spColor = Color(arkoHex: sp.themeHex)
                let prof = vm.profile(for: sp)

                HStack(spacing: 6) {
                    Button {
                        vm.switchSpace(to: sp.id)
                        onClose()
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(spColor)
                                .frame(width: 7.5, height: 7.5)

                            Text(sp.name)
                                .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                                .foregroundStyle(Color.primary.opacity(isActive ? 1.0 : 0.84))
                                .lineLimit(1)

                            if vm.profiles.count > 1 && prof.name.lowercased() != sp.name.lowercased() {
                                Text(prof.name)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary.opacity(0.75))
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if idx < 9 {
                                Text("⌃\(idx + 1)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary.opacity(0.5))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        cameFromMenu = true
                        targetSpaceId = sp.id
                        mode = "edit"
                        syncDraftFields(forMode: "edit", spaceId: sp.id)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.65))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(vm.isZh ? "编辑空间" : "Customize Space")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? Color.primary.opacity(0.07) : Color.clear)
                )
            }
        }

        Divider().opacity(0.5)

        HStack(spacing: 6) {
            Button {
                cameFromMenu = true
                mode = "create"
                syncDraftFields(forMode: "create", spaceId: targetSpaceId)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(vm.isZh ? "新建空间" : "New Space")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            if !vm.todayTabs.isEmpty {
                Button {
                    vm.clearTodayTabs()
                    onClose()
                } label: {
                    Text(vm.isZh ? "清理临时标签" : "Clear Today")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.8))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var editorModeContent: some View {
        HStack(spacing: 8) {
            if cameFromMenu {
                Button {
                    mode = "menu"
                    confirmDelete = false
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }

            Text(mode == "create"
                ? (vm.isZh ? "新建独立空间" : "Create New Space")
                : (vm.isZh ? "编辑空间外观" : "Customize Space"))
                .font(.system(size: 13, weight: .semibold))
            Spacer()
        }

        // Emoji + Space Name Row
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    showEmojiGrid.toggle()
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(arkoHex: draftHex).opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color(arkoHex: draftHex).opacity(0.55), lineWidth: 1)
                        )
                    Text(draftEmoji)
                        .font(.system(size: 17))
                }
                .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)

            TextField(vm.isZh ? "空间名称（如：工作、个人、调研）" : "Space Name (e.g. Work, Study)", text: $draftName)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    commitChanges()
                }
                .onChange(of: draftName) { _, next in
                    if mode == "edit" {
                        let clean = next.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            vm.updateSpace(id: targetSpaceId, name: clean, emoji: draftEmoji, themeHex: draftHex)
                        }
                    }
                }
        }

        if showEmojiGrid {
            let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 8)
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(ArcSpaceThemeEngine.emojiPresets, id: \.self) { em in
                    Button {
                        draftEmoji = em
                        if mode == "edit" {
                            vm.updateSpace(id: targetSpaceId, name: draftName, emoji: em, themeHex: draftHex)
                        }
                    } label: {
                        Text(em)
                            .font(.system(size: 14))
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(draftEmoji == em ? Color(arkoHex: draftHex).opacity(0.25) : Color.primary.opacity(0.04))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
        }

        // Arc Atmospheric Theme Swatches
        VStack(alignment: .leading, spacing: 6) {
            Text(vm.isZh ? "空间氛围主题色" : "Space Atmosphere Tint")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            let colorCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)
            LazyVGrid(columns: colorCols, spacing: 8) {
                ForEach(ArcSpaceThemeEngine.accentPresets) { preset in
                    let selected = ArcSpaceThemeEngine.normalizeSpaceHex(draftHex) == preset.hex
                    Button {
                        draftHex = preset.hex
                        customHexText = preset.hex
                        if mode == "edit" {
                            vm.updateSpace(id: targetSpaceId, name: draftName, emoji: draftEmoji, themeHex: preset.hex)
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color(arkoHex: preset.hex))
                                .frame(width: 26, height: 26)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(2)
                        .overlay(
                            Circle()
                                .strokeBorder(selected ? Color.primary.opacity(0.65) : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(preset.label(isZh: vm.isZh))
                }
            }

            HStack(spacing: 6) {
                Text("HEX")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                TextField("#4F46E5", text: $customHexText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onSubmit {
                        let norm = ArcSpaceThemeEngine.normalizeSpaceHex(customHexText, fallback: draftHex)
                        draftHex = norm
                        customHexText = norm
                        if mode == "edit" {
                            vm.updateSpace(id: targetSpaceId, name: draftName, emoji: draftEmoji, themeHex: norm)
                        }
                    }
            }
            .padding(.top, 2)
        }

        // Arc M:N Profile Binding Selector (Share logins across Spaces or isolate!)
        VStack(alignment: .leading, spacing: 5) {
            Text(vm.isZh ? "绑定会话档案 (Profile · 共享登录态与 Favorites)" : "Browser Profile (Shared Cookies & Favorites)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            Picker("", selection: $selectedProfileId) {
                ForEach(vm.profiles) { prof in
                    Text("\(prof.iconEmoji) \(prof.name)").tag(prof.id)
                }
                if mode == "create" {
                    Text(vm.isZh ? "➕ 新建独立专属档案" : "➕ New Isolated Profile").tag("__new_isolated__")
                    Text(vm.isZh ? "🕶️ 无痕临时会话 (Incognito)" : "🕶️ Incognito Session").tag("__new_incognito__")
                }
            }
            .labelsHidden()
            .onChange(of: selectedProfileId) { _, nextProfId in
                if mode == "edit" && !nextProfId.hasPrefix("__") {
                    vm.updateSpace(id: targetSpaceId, name: draftName, emoji: draftEmoji, themeHex: draftHex, profileId: nextProfId)
                }
            }
        }

        // Hybrid Dual-Engine Selector (Per-Space WebKit 120Hz Low-Power vs Chromium Full)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(vm.isZh ? "渲染内核策略 (Hybrid Dual-Engine)" : "Rendering Engine (Hybrid Dual-Engine)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(selectedEngine.shortBadgeLabel)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .foregroundStyle(.secondary)
            }

            Picker("", selection: $selectedEngine) {
                ForEach(SpaceEnginePreference.allCases, id: \.self) { pref in
                    Text(pref.displayTitle(isZh: vm.isZh)).tag(pref)
                }
            }
            .labelsHidden()
            .onChange(of: selectedEngine) { _, nextEngine in
                if mode == "edit" {
                    vm.setSpacePreferredEngine(spaceId: targetSpaceId, engine: nextEngine)
                }
            }
        }

        Divider()

        HStack {
            if mode == "edit" && vm.spaces.count > 1 {
                if confirmDelete {
                    Button(role: .destructive) {
                        vm.deleteSpaceAndSwitch(id: targetSpaceId)
                        onClose()
                    } label: {
                        Text(vm.isZh ? "确认删除此空间" : "Confirm Delete")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                } else {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label(vm.isZh ? "删除空间" : "Delete", systemImage: "trash")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                }
            }

            Spacer()

            if mode == "create" {
                Button(vm.isZh ? "取消" : "Cancel") {
                    if cameFromMenu {
                        mode = "menu"
                    } else {
                        onClose()
                    }
                }
                .controlSize(.small)

                Button(vm.isZh ? "创建空间" : "Create Space") {
                    commitChanges()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button(vm.isZh ? "完成" : "Done") {
                    commitChanges()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func commitChanges() {
        if mode == "create" {
            let clean = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if selectedProfileId == "__new_incognito__" {
                vm.createSpace(name: clean, emoji: draftEmoji, themeHex: draftHex, incognito: true, preferredEngine: selectedEngine)
            } else if selectedProfileId == "__new_isolated__" {
                vm.createSpace(name: clean, emoji: draftEmoji, themeHex: draftHex, profileId: nil, preferredEngine: selectedEngine)
            } else {
                vm.createSpace(name: clean, emoji: draftEmoji, themeHex: draftHex, profileId: selectedProfileId, preferredEngine: selectedEngine)
            }
            onClose()
        } else {
            let clean = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                vm.updateSpace(id: targetSpaceId, name: clean, emoji: draftEmoji, themeHex: draftHex, profileId: selectedProfileId)
            }
            vm.setSpacePreferredEngine(spaceId: targetSpaceId, engine: selectedEngine)
            onClose()
        }
    }
}

// MARK: - 3. Chrome Classic Horizontal Bar (Connected Top Tabs + Capsule Omnibox Toolbar & Optional Compact 1-Row)

/// Classic macOS Chrome active tab contour: rounded top corners (`topRadius`) + smooth outward concave bottom flares (`bottomFlare`)
/// that merge seamlessly into the toolbar surface below with zero bottom seam.
private struct ChromeConnectedTabShape: Shape {
    var topRadius: CGFloat = 9.0
    var bottomFlare: CGFloat = 6.5

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let f = min(bottomFlare, min(h * 0.45, w * 0.22))
        let r = min(topRadius, min(h - f, (w - 2 * f) * 0.5))

        var p = Path()
        p.move(to: CGPoint(x: 0, y: h))
        // Bottom-left concave flare curving up into left vertical wall
        p.addArc(
            center: CGPoint(x: 0, y: h - f),
            radius: f,
            startAngle: .degrees(90),
            endAngle: .degrees(0),
            clockwise: true
        )
        p.addLine(to: CGPoint(x: f, y: r))
        // Top-left convex rounded corner
        p.addArc(
            center: CGPoint(x: f + r, y: r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: w - f - r, y: 0))
        // Top-right convex rounded corner
        p.addArc(
            center: CGPoint(x: w - f - r, y: r),
            radius: r,
            startAngle: .degrees(270),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: w - f, y: h - f))
        // Bottom-right concave flare curving out to toolbar baseline
        p.addArc(
            center: CGPoint(x: w, y: h - f),
            radius: f,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        p.closeSubpath()
        return p
    }
}

/// Open-bottom stroke path for `ChromeConnectedTabShape` so active tabs have a subtle top/side edge highlight without any bottom seam.
private struct ChromeConnectedTabOpenBorderShape: Shape {
    var topRadius: CGFloat = 9.0
    var bottomFlare: CGFloat = 6.5

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let f = min(bottomFlare, min(h * 0.45, w * 0.22))
        let r = min(topRadius, min(h - f, (w - 2 * f) * 0.5))

        var p = Path()
        p.move(to: CGPoint(x: 0, y: h))
        p.addArc(
            center: CGPoint(x: 0, y: h - f),
            radius: f,
            startAngle: .degrees(90),
            endAngle: .degrees(0),
            clockwise: true
        )
        p.addLine(to: CGPoint(x: f, y: r))
        p.addArc(
            center: CGPoint(x: f + r, y: r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: w - f - r, y: 0))
        p.addArc(
            center: CGPoint(x: w - f - r, y: r),
            radius: r,
            startAngle: .degrees(270),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: w - f, y: h - f))
        p.addArc(
            center: CGPoint(x: w, y: h - f),
            radius: f,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        return p
    }
}

@MainActor
@Observable
private final class HorizontalPinnedStripDragController {
    var activeTab: ArkoTabRecord? = nil
    var floatingX: CGFloat = 0.0
    var isSettling: Bool = false

    @ObservationIgnored private var initialX: CGFloat = 0.0
    @ObservationIgnored private var lastSwapAt: CFTimeInterval = 0.0
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    func beginIfNeeded(tab: ArkoTabRecord, slotIndex: Int, vm: ArkoBrowserViewModel) {
        if activeTab?.id == tab.id && !isSettling { return }
        settleTask?.cancel()
        settleTask = nil
        isSettling = false
        let startCenterX = CGFloat(slotIndex) * 31.5 + 14.0
        initialX = startCenterX
        floatingX = startCenterX
        lastSwapAt = 0.0
        activeTab = tab
        vm.draggingTabId = tab.id
    }

    func update(translationX: CGFloat, stripTabs: [ArkoTabRecord], vm: ArkoBrowserViewModel) {
        guard let active = activeTab, !isSettling else { return }
        let maxCenter = max(14.0, CGFloat(max(0, stripTabs.count - 1)) * 31.5 + 14.0)
        let nextX = min(maxCenter + 12.0, max(2.0, initialX + translationX))
        floatingX = nextX

        let now = CACurrentMediaTime()
        guard now - lastSwapAt >= 0.045, stripTabs.count > 1 else { return }
        for idx in 0..<stripTabs.count {
            let slotCenter = CGFloat(idx) * 31.5 + 14.0
            if Swift.abs(nextX - slotCenter) <= 9.5 {
                let target = stripTabs[idx]
                if target.id != active.id,
                   target.tier == active.tier,
                   let curIdx = stripTabs.firstIndex(where: { $0.id == active.id }) {
                    lastSwapAt = now
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                    withAnimation(.spring(response: 0.21, dampingFraction: 0.86)) {
                        vm.reorderTab(
                            sourceTabId: active.id,
                            targetTabId: target.id,
                            insertAfter: idx > curIdx,
                            targetTier: target.tier,
                            targetFolderId: .some(nil),
                            persistImmediately: false
                        )
                    }
                }
                break
            }
        }
    }

    func finish(stripTabs: [ArkoTabRecord], vm: ArkoBrowserViewModel) {
        guard let active = activeTab, !isSettling else { return }
        vm.commitPendingTabOrderIfNeeded()
        if let finalIdx = stripTabs.firstIndex(where: { $0.id == active.id }) {
            let destX = CGFloat(finalIdx) * 31.5 + 14.0
            withAnimation(.spring(response: 0.15, dampingFraction: 0.90)) {
                isSettling = true
                floatingX = destX
            }
            settleTask?.cancel()
            settleTask = Task { @MainActor [weak self, weak vm] in
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard let self, !Task.isCancelled else { return }
                self.activeTab = nil
                self.isSettling = false
                vm?.draggingTabId = nil
            }
        } else {
            activeTab = nil
            isSettling = false
            vm.draggingTabId = nil
        }
    }
}

private struct HorizontalPinnedFloatingCloneView: View {
    let drag: HorizontalPinnedStripDragController
    let isDark: Bool
    let accent: Color

    var body: some View {
        if let tab = drag.activeTab {
            ZStack {
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(isDark ? Color(white: 0.22).opacity(0.95) : Color.white.opacity(0.98))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .strokeBorder(accent.opacity(0.55), lineWidth: 1.1)
                    )
                TabLeadingGlyph(tab: tab, size: 14.5)
            }
            .frame(width: 28, height: 28)
            .scaleEffect(drag.isSettling ? 1.0 : 1.07)
            .shadow(color: .black.opacity(drag.isSettling ? 0.10 : (isDark ? 0.42 : 0.16)), radius: drag.isSettling ? 2 : 9, y: drag.isSettling ? 1 : 4)
            .position(x: drag.floatingX, y: 14.0)
            .allowsHitTesting(false)
        }
    }
}

struct ArkoHorizontalChromeBarView: View {
    @Bindable var vm: ArkoBrowserViewModel

    @State private var pinDrag = HorizontalPinnedStripDragController()
    @State private var hoveredTabId: String?
    @State private var dropTargetTabId: String?
    @State private var showSpacePopover: Bool = false
    @State private var spacePopoverInitialMode: String = "menu"
    @State private var newTabButtonHovered: Bool = false

    private var theme: ArcSpaceThemeTokens {
        vm.currentSpaceTheme
    }

    private var accent: Color {
        Color(arkoHex: vm.effectiveSpaceHex)
    }

    /// Matches `ArkoAdaptiveTopBarView` Row 2 surface so the connected Chrome active tab merges seamlessly into Row 2.
    private var activeToolbarMatchedSurface: Color {
        if let tab = vm.activeTab,
           !ArkoBrowserViewModel.isInternalURL(tab.url),
           let hex = tab.themeHex,
           hex.hasPrefix("#") {
            return Color(arkoHex: hex)
        }
        return vm.isTopBarDark
            ? Color(red: 0.067, green: 0.067, blue: 0.075)
            : Color.white
    }

    private var pinnedStripTabs: [ArkoTabRecord] {
        vm.favoriteTabs + vm.pinnedTabs.filter { $0.folderId == nil }
    }

    private var unpinnedStripTabs: [ArkoTabRecord] {
        vm.pinnedTabs.filter { $0.folderId != nil } + vm.todayTabs
    }

    private var ungroupedWebCount: Int {
        vm.activeSpaceTabs.filter { !ArkoBrowserViewModel.isInternalURL($0.url) && $0.folderId == nil && $0.tier == .today }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            // ROW 1: Chrome Tab Strip (Traffic Lights + Sidebar Toggle + Space Pill + Pinned Icons + Connected Tabs + `+`)
            horizontalTabStripRow

            // ROW 2: Classic Address & Toolbar Row (Hidden smoothly when `compactTopBar` single-row mode is active)
            if !vm.preferences.compactTopBar {
                ArkoAdaptiveTopBarView(vm: vm, isEmbeddedUnderHorizontalTabs: true)
            }
        }
        .ignoresSafeArea()
        // Floats directly on unified window `.sidebar` vibrancy + Space atmosphere gradient
        .background(Color.clear)
    }

    @ViewBuilder
    private var horizontalTabStripRow: some View {
        let curActiveId = vm.activeTab?.id
        let curActiveURL = vm.activeTab?.url
        let curSplit = vm.activeSplitView
        let curSpaceTabs = vm.activeSpaceTabs
        let curPinned = vm.favoriteTabs + curSpaceTabs.filter { $0.tier == .pinned && $0.folderId == nil }
        let curUnpinned = curSpaceTabs.filter { ($0.tier == .pinned && $0.folderId != nil) || $0.tier == .today }
        let tabsByFolder = Dictionary(grouping: curUnpinned, by: \.folderId)
        let curUngroupedWebCount = (tabsByFolder[nil] ?? []).reduce(into: 0) { cnt, t in
            if t.tier == .today && !ArkoBrowserViewModel.isInternalURL(t.url) { cnt += 1 }
        }

        HStack(spacing: 5) {
            // macOS Traffic Light Clearance
            Spacer().frame(width: 72)

            // Switch to Arc Vertical Sidebar Mode
            Button {
                vm.setLayoutMode(.vertical)
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.78))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help(vm.isZh ? "切换为 Arko 垂直空间侧边栏 (⇧⌘L)" : "Switch to Arko Vertical Sidebar (⇧⌘L)")

            // Minimalist Typographic Space Switcher (`● SpaceName`)
            Button {
                spacePopoverInitialMode = "menu"
                showSpacePopover.toggle()
            } label: {
                HStack(spacing: 5.5) {
                    if vm.activeSpace.incognito {
                        Image(systemName: "eyeglasses")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        Circle()
                            .fill(Color(arkoHex: vm.activeSpace.themeHex))
                            .frame(width: 6.5, height: 6.5)
                    }
                    Text(vm.activeSpace.name)
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(-0.1)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(height: 25)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(showSpacePopover ? Color.primary.opacity(0.10) : Color.primary.opacity(0.045))
                )
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showSpacePopover, arrowEdge: .bottom) {
                ArkoSpaceEditorPopoverView(
                    vm: vm,
                    initialMode: spacePopoverInitialMode,
                    initialSpaceId: vm.activeSpace.id,
                    onClose: { showSpacePopover = false }
                )
            }

            // Compact Mode Inline Nav + Smart Pill
            if vm.preferences.compactTopBar {
                let compactSlot = curActiveId.map { vm.tabSlot(for: $0) }
                let isCompactLoading = compactSlot?.isLoading ?? false
                let compactRawProgress = compactSlot?.progress ?? 0.0

                HStack(spacing: 2) {
                    compactNavIcon("chevron.left", enabled: compactSlot?.canGoBack ?? false) {
                        vm.goBack()
                    }
                    compactNavIcon("chevron.right", enabled: compactSlot?.canGoForward ?? false) {
                        vm.goForward()
                    }
                    compactNavIcon(
                        isCompactLoading ? "xmark" : "arrow.clockwise",
                        enabled: isCompactLoading || (curActiveId != nil && !ArkoBrowserViewModel.isInternalURL(curActiveURL ?? "")),
                        help: isCompactLoading
                            ? (vm.isZh ? "停止加载 (⌘.)" : "Stop Loading (⌘.)")
                            : (vm.isZh ? "刷新页面 (⌘R)" : "Reload (⌘R)")
                    ) {
                        if isCompactLoading {
                            vm.stopLoadingActiveTab()
                        } else {
                            vm.reload()
                        }
                    }
                }

                let isEditingCompactBar = vm.commandBarOpen && !vm.commandBarCreatesNewTab
                let compactProbeSignature = "\(vm.preferences.layoutMode.rawValue)-\(vm.preferences.compactTopBar)-\(vm.activeSpace.id)-\(vm.isAISidebarDocked)"
                let compactParts = ArkoAdaptiveTopBarView.formatURLDomainAndPath(curActiveURL ?? "")
                let isCompactPlaceholder = curActiveURL == nil || curActiveURL == "arko://newtab" || (curActiveURL?.isEmpty ?? true)

                HStack(spacing: 3) {
                    Button {
                        vm.siteControlsMenuOpen = false
                        vm.openCommandBar(forNewTab: false)
                    } label: {
                        HStack(spacing: 5) {
                            if isCompactPlaceholder {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14, alignment: .center)
                                Text(compactAddressSummary)
                                    .font(.system(size: 11.5, weight: .regular))
                                    .lineLimit(1)
                                    .foregroundStyle(.secondary)
                            } else {
                                HStack(spacing: 0) {
                                    Text(compactParts.domain)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                        .layoutPriority(1)
                                        .foregroundStyle(.primary.opacity(0.92))
                                    if !compactParts.pathSuffix.isEmpty {
                                        Text(compactParts.pathSuffix)
                                            .font(.system(size: 11.5, weight: .regular))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                            .foregroundStyle(.secondary.opacity(0.85))
                                    }
                                }
                            }
                            Spacer(minLength: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if let u = curActiveURL, !ArkoBrowserViewModel.isInternalURL(u) {
                        Button {
                            withAnimation(.spring(response: 0.16, dampingFraction: 0.90)) {
                                vm.siteControlsMenuOpen.toggle()
                            }
                        } label: {
                            ArkoSiteControlsSlidersIcon(
                                color: Color.primary.opacity(vm.siteControlsMenuOpen ? 0.92 : 0.62),
                                size: 12
                            )
                            .frame(width: 21, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(vm.siteControlsMenuOpen ? Color.primary.opacity(0.12) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .background(
                            OmniboxAnchorProbeView(
                                isActiveAnchor: vm.preferences.layoutMode == .horizontal && vm.preferences.compactTopBar,
                                layoutSignature: "compact-site-\(compactProbeSignature)"
                            ) { rect in
                                vm.siteControlsAnchorRect = rect
                            }
                        )
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, 5)
                .frame(width: 244, height: 27)
                .opacity(isEditingCompactBar ? 0.0 : 1.0)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(
                                isEditingCompactBar
                                    ? Color.clear
                                    : (vm.effectiveIsDark ? Color.white.opacity(0.085) : Color(red: 0.945, green: 0.949, blue: 0.957))
                            )
                        ArkoFluorescentAddressProgressOverlay(
                            tabId: curActiveId,
                            isLoading: isCompactLoading,
                            rawProgress: compactRawProgress,
                            isDark: vm.effectiveIsDark,
                            cornerRadius: 7.5
                        )
                    }
                )
                .allowsHitTesting(!isEditingCompactBar)
                .background(
                    OmniboxAnchorProbeView(
                        isActiveAnchor: vm.preferences.layoutMode == .horizontal && vm.preferences.compactTopBar,
                        layoutSignature: compactProbeSignature
                    ) { rect in
                        vm.omniboxAnchorRect = rect
                    }
                )
            }

            // Pinned / Favorite Compact Icon Tiles (120Hz Direct Pointer Drag!)
            if !curPinned.isEmpty {
                HStack(spacing: 3.5) {
                    ForEach(Array(curPinned.enumerated()), id: \.element.id) { idx, pinTab in
                        let isSelected = curActiveId == pinTab.id
                        let isBeingDragged = vm.draggingTabId == pinTab.id
                        let isPinHovered = hoveredTabId == pinTab.id && pinDrag.activeTab == nil
                        let inSplit = curSplit.enabled &&
                            (curSplit.leftTabId == pinTab.id || curSplit.rightTabId == pinTab.id)

                        ZStack {
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(
                                    isBeingDragged
                                        ? Color.primary.opacity(0.04)
                                        : (isSelected
                                            ? Color(arkoRGBA: theme.activeTabBg)
                                            : (inSplit ? accent.opacity(0.14) : (isPinHovered ? Color.primary.opacity(0.06) : Color.clear)))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .strokeBorder(
                                            isBeingDragged
                                                ? accent.opacity(0.45)
                                                : (isSelected ? Color(arkoRGBA: theme.activeTabBorder) : (inSplit ? accent.opacity(0.4) : Color.clear)),
                                            style: isBeingDragged ? StrokeStyle(lineWidth: 1, dash: [3, 2]) : StrokeStyle(lineWidth: 1)
                                        )
                                )
                            if vm.tabSlot(for: pinTab.id).isLoading {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                TabLeadingGlyph(tab: pinTab, size: 14.5)
                                    .opacity(isBeingDragged ? 0.0 : 1.0)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .onHover { inside in
                            hoveredTabId = inside ? pinTab.id : (hoveredTabId == pinTab.id ? nil : hoveredTabId)
                            vm.notifyTabHoverChanged(tab: pinTab, isHovered: inside)
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0.0, coordinateSpace: .named("arkoHorizPinStrip"))
                                .onChanged { value in
                                    let dist = hypot(value.translation.width, value.translation.height)
                                    if dist < 3.5 && pinDrag.activeTab == nil {
                                        if !isSelected && !NSEvent.modifierFlags.contains(.control) {
                                            // Instant 0ms mouseDown activation on horizontal pinned icon!
                                            vm.selectTab(pinTab.id)
                                        }
                                        return
                                    }
                                    pinDrag.beginIfNeeded(tab: pinTab, slotIndex: idx, vm: vm)
                                    pinDrag.update(translationX: value.translation.width, stripTabs: curPinned, vm: vm)
                                }
                                .onEnded { _ in
                                    if pinDrag.activeTab != nil {
                                        pinDrag.finish(stripTabs: curPinned, vm: vm)
                                    }
                                }
                        )
                        .help(pinTab.title)
                        .onDrop(
                            of: [.text, .url],
                            delegate: HorizontalStripTabDropDelegate(
                                vm: vm,
                                targetTab: pinTab,
                                targetTier: pinTab.tier,
                                dropTargetTabId: $dropTargetTabId
                            )
                        )
                        .contextMenu {
                            ArkoTabContextMenuContent(vm: vm, tab: pinTab)
                        }
                    }
                }
                .frame(height: 28)
                .coordinateSpace(name: "arkoHorizPinStrip")
                .overlay(alignment: .topLeading) {
                    HorizontalPinnedFloatingCloneView(drag: pinDrag, isDark: vm.effectiveIsDark, accent: accent)
                }
                .animation(.spring(response: 0.21, dampingFraction: 0.86), value: curPinned.map(\.id))

                Rectangle()
                    .fill(Color(arkoRGBA: theme.divider))
                    .frame(width: 1, height: 16)
                    .padding(.horizontal, 2)
            }

            // Scrollable Horizontal Tab Strip (with Colored Group Pills + Chrome Connected Active Tab + Separators + `+` + `Group`)
            ScrollView(.horizontal, showsIndicators: false) {
                let ungroupedList = tabsByFolder[nil] ?? []
                let isTwoRowChrome = !vm.preferences.compactTopBar

                HStack(alignment: isTwoRowChrome ? .bottom : .center, spacing: 2) {
                    // Render Colored Group Pills + Group Tabs
                    ForEach(vm.activeSpaceFolders) { folder in
                        let groupTabs = tabsByFolder[folder.id] ?? []
                        if !groupTabs.isEmpty || folder.keepEmpty {
                            horizontalFolderPill(folder, count: groupTabs.count)
                                .padding(.bottom, isTwoRowChrome ? 5 : 0)
                            let visibleGroupTabs = folder.isCollapsed
                                ? groupTabs.filter { $0.id == curActiveId || (curSplit.enabled && ($0.id == curSplit.leftTabId || $0.id == curSplit.rightTabId)) }
                                : groupTabs
                            ForEach(Array(visibleGroupTabs.enumerated()), id: \.element.id) { idx, tab in
                                let nextTab = (idx + 1 < visibleGroupTabs.count) ? visibleGroupTabs[idx + 1] : nil
                                let showTrailingDivider = isTwoRowChrome
                                    && nextTab != nil
                                    && curActiveId != tab.id
                                    && curActiveId != nextTab?.id
                                    && hoveredTabId != tab.id
                                    && hoveredTabId != nextTab?.id
                                horizontalTabChip(
                                    tab,
                                    folderColorHex: folder.colorHex,
                                    activeTabId: curActiveId,
                                    split: curSplit,
                                    showTrailingDivider: showTrailingDivider
                                )
                            }
                        }
                    }

                    // Ungrouped Tabs
                    ForEach(Array(ungroupedList.enumerated()), id: \.element.id) { idx, tab in
                        let nextTab = (idx + 1 < ungroupedList.count) ? ungroupedList[idx + 1] : nil
                        let showTrailingDivider = isTwoRowChrome
                            && nextTab != nil
                            && curActiveId != tab.id
                            && curActiveId != nextTab?.id
                            && hoveredTabId != tab.id
                            && hoveredTabId != nextTab?.id
                        horizontalTabChip(
                            tab,
                            folderColorHex: nil,
                            activeTabId: curActiveId,
                            split: curSplit,
                            showTrailingDivider: showTrailingDivider
                        )
                    }

                    // Chrome Circular `+` New Tab Button
                    Button {
                        _ = vm.createTab(url: "arko://newtab", tier: .today, activate: true)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary.opacity(newTabButtonHovered ? 0.92 : 0.72))
                            .frame(width: 26, height: 26)
                            .background(
                                Circle()
                                    .fill(newTabButtonHovered ? Color.primary.opacity(0.09) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { newTabButtonHovered = $0 }
                    .padding(.leading, 2)
                    .padding(.bottom, isTwoRowChrome ? 5 : 0)
                    .help(vm.isZh ? "新建标签页 (⌘T)" : "New Tab (⌘T)")

                    // AI Auto-Organize Group Pill (shown when >= 3 ungrouped web tabs, 1:1 with main!)
                    if curUngroupedWebCount >= 3 {
                        Button {
                            vm.organizeOpenTabsIntoTopicFolders()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.badge.gearshape")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(vm.isZh ? "智能分组" : "Group")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .background(Capsule().fill(accent.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, isTwoRowChrome ? 5 : 0)
                        .help(vm.isZh ? "AI 自动按主题整理打开的标签页分组 (/organize)" : "Organize open tabs into topic groups (/organize)")
                    }
                }
                .animation(.spring(response: 0.23, dampingFraction: 0.85), value: curUnpinned.map(\.id))
                .padding(.horizontal, isTwoRowChrome ? 5 : 1)
                .padding(.top, 4)
                .padding(.bottom, isTwoRowChrome ? 0 : 4)
                .frame(maxHeight: .infinity, alignment: isTwoRowChrome ? .bottom : .center)
            }

            // Right Compact Controls (when Row 2 Smart Bar is collapsed)
            if vm.preferences.compactTopBar {
                HStack(spacing: 4) {
                    compactNavIcon("arrow.up.left.and.arrow.down.right", help: vm.isZh ? "展开完整智能地址栏 (⇧⌘B)" : "Expand Smart Bar (⇧⌘B)") {
                        vm.toggleCompactTopBar()
                    }
                    compactNavIcon(
                        "puzzlepiece.extension",
                        active: vm.extensionsPopoverOpen,
                        help: vm.isZh ? "浏览器插件管理与添加" : "Browser Extensions"
                    ) {
                        vm.siteControlsMenuOpen = false
                        vm.extensionsPopoverOpen.toggle()
                    }
                    .popover(isPresented: $vm.extensionsPopoverOpen, arrowEdge: .bottom) {
                        ExtensionsQuickPopover(vm: vm)
                    }
                    compactNavIcon("rectangle.split.2x1", active: vm.activeSplitView.enabled, help: vm.isZh ? "并排分屏" : "Split View") {
                        vm.toggleSplitView()
                    }
                    Button {
                        vm.toggleAISidebar()
                    } label: {
                        let isOpen = vm.preferences.aiSidebarOpen
                        let blueHex = vm.effectiveIsDark ? "#0A84FF" : "#0088FF"
                        HStack(spacing: 5) {
                            ArkoChatBubbleShape()
                                .fill(Color(arkoHex: blueHex))
                                .frame(width: 12.5, height: 12.5)
                            Text("Chat")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(isOpen ? (vm.effectiveIsDark ? Color(arkoHex: "#64D2FF") : Color(arkoHex: "#0066CC")) : .primary)
                        .padding(.horizontal, 9.5)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(isOpen ? Color(arkoHex: blueHex).opacity(vm.effectiveIsDark ? 0.22 : 0.12) : Color.primary.opacity(0.08))
                        )
                    }
                    .buttonStyle(ArcPressableButtonStyle())
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: vm.preferences.compactTopBar ? 42 : 38)
        .background(ArkoWindowDragArea())
        .overlay(alignment: .bottom) {
            if vm.preferences.compactTopBar {
                Rectangle()
                    .fill(Color(arkoRGBA: theme.topBarBorder))
                    .frame(height: 1)
            }
        }
    }

    private var compactAddressSummary: String {
        guard let tab = vm.activeTab else { return "Arko" }
        if tab.url == "arko://newtab" {
            return vm.isZh ? "搜索或向 Arko 提问…" : "Search or ask Arko…"
        }
        let dom = ArkoBrowserViewModel.displayDomain(for: tab.url)
        if tab.title.isEmpty || tab.title == dom { return dom }
        return "\(dom) · \(tab.title)"
    }

    private func isTabActiveOrInSplit(_ id: String) -> Bool {
        if vm.activeTab?.id == id { return true }
        if vm.activeSplitView.enabled {
            return vm.activeSplitView.leftTabId == id || vm.activeSplitView.rightTabId == id
        }
        return false
    }

    @ViewBuilder
    private func horizontalFolderPill(_ folder: ArkoTabFolderRecord, count: Int) -> some View {
        let fColor = Color(arkoHex: folder.colorHex)
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                vm.toggleFolderCollapsed(folder.id)
            }
        } label: {
            HStack(spacing: 4.5) {
                Circle()
                    .fill(fColor)
                    .frame(width: 6.5, height: 6.5)
                Text(folder.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .bold))
                    .opacity(0.65)
                Image(systemName: folder.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(0.7)
            }
            .foregroundStyle(fColor)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(fColor.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(fColor.opacity(0.32), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .onDrop(of: [.text, .url], isTargeted: nil) { providers in
            handleTabOrURLDrop(providers: providers, onto: nil, targetTier: .today, folderId: folder.id)
        }
        .contextMenu {
            Menu(vm.isZh ? "更改分组颜色" : "Group Color") {
                ForEach(ArkoTabGroupColor.allCases, id: \.self) { c in
                    Button(c.label(isZh: vm.isZh)) {
                        vm.updateFolder(id: folder.id, title: folder.title, color: c, parentId: folder.parentId)
                    }
                }
            }
            Divider()
            Button(vm.isZh ? "删除此分组（保留标签）" : "Ungroup Tabs", role: .destructive) {
                vm.deleteFolder(folder.id)
            }
        }
    }

    private func horizontalTabSplitRole(for tabId: String, split: ArkoSplitViewRecord) -> String? {
        guard split.enabled else { return nil }
        if split.leftTabId == tabId { return vm.isZh ? "左" : "L" }
        if split.rightTabId == tabId { return vm.isZh ? "右" : "R" }
        return nil
    }

    @ViewBuilder
    private func horizontalTabChip(
        _ tab: ArkoTabRecord,
        folderColorHex: String?,
        activeTabId: String?,
        split: ArkoSplitViewRecord,
        showTrailingDivider: Bool = false
    ) -> some View {
        let isActive = activeTabId == tab.id
        let isTwoRowConnected = isActive && !vm.preferences.compactTopBar
        let splitRole = horizontalTabSplitRole(for: tab.id, split: split)
        let isHovered = hoveredTabId == tab.id
        let isDropTarget = dropTargetTabId == tab.id
        let slot = vm.tabSlot(for: tab.id)
        let isPlayingAudio = slot.isAudioPlaying || tab.isAudioMuted
        let isSleeping = !isActive && vm.isTabSleeping(tab)
        let activeFg: Color = isTwoRowConnected
            ? (vm.isTopBarDark ? Color(red: 0.957, green: 0.957, blue: 0.965) : Color(red: 0.094, green: 0.094, blue: 0.106))
            : Color.primary
        let chipFill: Color = isActive
            ? Color(arkoRGBA: theme.activeTabBg)
            : (splitRole != nil ? accent.opacity(0.10) : (isHovered ? Color.primary.opacity(0.065) : Color.clear))
        let chipStroke: Color = isDropTarget
            ? accent
            : (isActive ? Color(arkoRGBA: theme.activeTabBorder) : Color.clear)
        let chipLineWidth: CGFloat = isDropTarget ? 1.5 : 0.9

        HStack(spacing: 0) {
            HStack(spacing: 5.5) {
                HStack(spacing: 5.5) {
                    if slot.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 14, height: 14)
                    } else {
                        TabLeadingGlyph(tab: tab, size: 13)
                            .opacity(isSleeping ? 0.88 : 1.0)
                    }

                    if isSleeping {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary.opacity(0.65))
                    }

                    if let splitRole {
                        Text(splitRole)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3.5).fill(accent.opacity(0.18)))
                    }

                    SoftFadeTitleText(
                        text: tab.title.isEmpty ? ArkoBrowserViewModel.displayDomain(for: tab.url) : tab.title,
                        font: .system(size: 11.5, weight: isActive ? .semibold : .regular),
                        color: isActive ? activeFg : Color.primary.opacity(0.82),
                        fadeWidth: 14
                    )
                    .frame(minWidth: 52, maxWidth: 148, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0.0)
                        .onChanged { value in
                            let dist = hypot(value.translation.width, value.translation.height)
                            if dist < 3.0 && !isActive && !NSEvent.modifierFlags.contains(.control) {
                                // Instant 0ms mouseDown activation on horizontal tab strip!
                                vm.selectTab(tab.id)
                            }
                        }
                )

                if isPlayingAudio {
                    Button {
                        vm.toggleMuteTab(tab.id)
                    } label: {
                        Image(systemName: tab.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(tab.isAudioMuted ? .secondary : accent)
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    vm.closeTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isTwoRowConnected ? activeFg.opacity(0.62) : .secondary)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill((isTwoRowConnected ? activeFg : Color.primary).opacity(isHovered ? 0.11 : 0.0)))
                }
                .buttonStyle(.plain)
                .opacity((isHovered || isActive) ? 1.0 : 0.0)
            }
            .padding(.horizontal, isTwoRowConnected ? 13 : 8.5)
            .padding(.bottom, isTwoRowConnected ? 2 : 0)
            .frame(height: isTwoRowConnected ? 34 : 28)
            .background {
                if isTwoRowConnected {
                    ChromeConnectedTabShape(topRadius: 8.5, bottomFlare: 6.0)
                        .fill(activeToolbarMatchedSurface)
                        .shadow(color: .black.opacity(vm.effectiveIsDark ? 0.22 : 0.06), radius: 3, y: -1)
                        .padding(.horizontal, -4)
                } else {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(chipFill)
                }
            }
            .overlay {
                if isTwoRowConnected {
                    ChromeConnectedTabOpenBorderShape(topRadius: 8.5, bottomFlare: 6.0)
                        .stroke(
                            isDropTarget
                                ? accent
                                : (vm.isTopBarDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)),
                            lineWidth: isDropTarget ? 1.5 : 0.75
                        )
                        .padding(.horizontal, -4)
                } else {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .strokeBorder(chipStroke, lineWidth: chipLineWidth)
                }
            }
            .overlay(alignment: isTwoRowConnected ? .top : .bottom) {
                if let folderColorHex {
                    Capsule()
                        .fill(Color(arkoHex: folderColorHex).opacity(0.90))
                        .frame(height: 2)
                        .padding(.horizontal, isTwoRowConnected ? 10 : 7)
                } else if isActive && vm.preferences.compactTopBar {
                    Capsule()
                        .fill(accent)
                        .frame(height: 2)
                        .padding(.horizontal, 8)
                }
            }
            .padding(.bottom, (!vm.preferences.compactTopBar && !isActive) ? 5 : 0)

            if showTrailingDivider {
                Rectangle()
                    .fill(Color.primary.opacity(vm.effectiveIsDark ? 0.16 : 0.14))
                    .frame(width: 1, height: 15)
                    .padding(.bottom, !vm.preferences.compactTopBar ? 5 : 0)
            }
        }
        .zIndex(isActive ? 2 : (isHovered ? 1 : 0))
        .opacity(vm.draggingTabId == tab.id ? 0.42 : 1.0)
        .scaleEffect(vm.draggingTabId == tab.id ? 0.96 : 1.0)
        .contentShape(Rectangle())
        .onHover { inside in
            hoveredTabId = inside ? tab.id : (hoveredTabId == tab.id ? nil : hoveredTabId)
            vm.notifyTabHoverChanged(tab: tab, isHovered: inside)
        }
        .onTapGesture {
            if !isActive {
                vm.selectTab(tab.id)
            }
        }
        .onDrag {
            vm.draggingTabId = tab.id
            return NSItemProvider(object: tab.id as NSString)
        }
        .onDrop(
            of: [.text, .url],
            delegate: HorizontalStripTabDropDelegate(
                vm: vm,
                targetTab: tab,
                targetTier: tab.tier,
                dropTargetTabId: $dropTargetTabId
            )
        )
        .contextMenu {
            ArkoTabContextMenuContent(vm: vm, tab: tab)
        }
    }

    @ViewBuilder
    private func compactNavIcon(
        _ symbol: String,
        enabled: Bool = true,
        active: Bool = false,
        help: String = "",
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(active ? accent : .primary.opacity(enabled ? 0.8 : 0.3))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(active ? accent.opacity(0.14) : Color.clear))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private func handleTabOrURLDrop(
        providers: [NSItemProvider],
        onto targetTab: ArkoTabRecord?,
        targetTier: ArcTabTier,
        folderId: String?
    ) -> Bool {
        if let draggedId = vm.draggingTabId {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                vm.draggingTabId = nil
                if draggedId != targetTab?.id {
                    vm.reorderTab(
                        sourceTabId: draggedId,
                        targetTabId: targetTab?.id,
                        insertAfter: nil,
                        targetTier: targetTier,
                        targetFolderId: .some(folderId),
                        persistImmediately: true
                    )
                } else {
                    vm.commitPendingTabOrderIfNeeded()
                }
            }
            return true
        }
        return ArkoSidebarDropPayloadHelper.consumeProviders(
            providers,
            vm: vm,
            targetTabId: targetTab?.id,
            insertAfter: nil,
            targetTier: targetTier,
            folderId: folderId
        )
    }
}

@MainActor
private struct HorizontalStripTabDropDelegate: DropDelegate {
    let vm: ArkoBrowserViewModel
    let targetTab: ArkoTabRecord
    let targetTier: ArcTabTier
    @Binding var dropTargetTabId: String?

    func validateDrop(info: DropInfo) -> Bool {
        vm.draggingFolderId == nil
    }

    func dropEntered(info: DropInfo) {
        guard let draggedId = vm.draggingTabId,
              draggedId != targetTab.id
        else { return }
        dropTargetTabId = nil
        withAnimation(.spring(response: 0.23, dampingFraction: 0.83)) {
            vm.reorderTab(
                sourceTabId: draggedId,
                targetTabId: targetTab.id,
                insertAfter: nil,
                targetTier: targetTier,
                targetFolderId: .some(targetTier == .favorites ? nil : targetTab.folderId),
                persistImmediately: false
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if vm.draggingTabId == nil {
            dropTargetTabId = targetTab.id
            return DropProposal(operation: .copy)
        }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetTabId == targetTab.id {
            dropTargetTabId = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        dropTargetTabId = nil
        if let draggedId = vm.draggingTabId {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                if draggedId != targetTab.id {
                    vm.reorderTab(
                        sourceTabId: draggedId,
                        targetTabId: targetTab.id,
                        insertAfter: nil,
                        targetTier: targetTier,
                        targetFolderId: .some(targetTier == .favorites ? nil : targetTab.folderId),
                        persistImmediately: true
                    )
                } else {
                    vm.commitPendingTabOrderIfNeeded()
                }
                vm.draggingTabId = nil
            }
            return true
        }
        return ArkoSidebarDropPayloadHelper.consumeProviders(
            info.itemProviders(for: [.text, .url]),
            vm: vm,
            targetTabId: targetTab.id,
            insertAfter: false,
            targetTier: targetTier,
            folderId: targetTier == .favorites ? nil : targetTab.folderId
        )
    }
}
