import AppKit
import MarkdownEngine
import NotchNotesCore
import SwiftUI

struct NotebookContentLayoutMetrics: Equatable {
    static let contentHorizontalPadding: CGFloat = 14
    static let contentBottomPadding: CGFloat = 12
    static let sidebarDividerWidth: CGFloat = 1
    static let minimumSidebarWidth: CGFloat = SidebarWidthBounds.minWidth
    static let maximumSidebarWidth: CGFloat = SidebarWidthBounds.maxWidth
    static let sidebarWidthRatio: CGFloat = 0.27
    static let minimumEditorPanelWidth: CGFloat = 340
    static let fileShelfHeight: CGFloat = 72
    static let shelfSpacing: CGFloat = 8
    static let markdownToolbarHeight: CGFloat = 38
    static let markdownSeparatorHeight: CGFloat = 1
    static let minimumEditorPanelHeight: CGFloat = 96
    static let minimumTextEditorHeight: CGFloat = 57

    let contentTopPadding: CGFloat
    let sidebarSize: CGSize
    let maxSidebarWidth: CGFloat
    let noteEditorPanelSize: CGSize
    let fileShelfWidth: CGFloat
    let textEditorHeight: CGFloat
    let totalRequiredHeight: CGFloat

    init(
        layout: NotchLayout,
        isFileShelfVisible: Bool,
        preferredSidebarWidth: CGFloat? = nil,
        isSidebarHidden: Bool = false
    ) {
        let topPadding = layout.compactSize.height + 6
        let shelfContribution = isFileShelfVisible ? (Self.fileShelfHeight + Self.shelfSpacing) : 0
        let availablePanelHeight = layout.expandedSize.height
            - topPadding
            - Self.contentBottomPadding
            - shelfContribution
        let panelHeight = max(availablePanelHeight, Self.minimumEditorPanelHeight)
        let editorHeight = max(
            panelHeight - Self.markdownToolbarHeight - Self.markdownSeparatorHeight,
            Self.minimumTextEditorHeight
        )

        let totalContentWidth = max(layout.expandedSize.width - Self.contentHorizontalPadding * 2, 0)
        let maxAllowedSidebarWidth = max(
            Self.minimumSidebarWidth,
            min(
                Self.maximumSidebarWidth,
                totalContentWidth - Self.sidebarDividerWidth - Self.minimumEditorPanelWidth
            )
        )
        let sidebarWidth: CGFloat
        let editorPanelWidth: CGFloat
        if isSidebarHidden {
            sidebarWidth = 0
            editorPanelWidth = totalContentWidth
        } else {
            let baseSidebarWidth = preferredSidebarWidth
                ?? min(
                    max((totalContentWidth * Self.sidebarWidthRatio).rounded(), Self.minimumSidebarWidth),
                    210
                )
            sidebarWidth = min(max(baseSidebarWidth.rounded(), Self.minimumSidebarWidth), maxAllowedSidebarWidth)
            editorPanelWidth = max(totalContentWidth - sidebarWidth - Self.sidebarDividerWidth, 0)
        }

        self.contentTopPadding = topPadding
        self.sidebarSize = CGSize(width: sidebarWidth, height: panelHeight)
        self.maxSidebarWidth = maxAllowedSidebarWidth
        self.noteEditorPanelSize = CGSize(width: editorPanelWidth, height: panelHeight)
        self.fileShelfWidth = totalContentWidth
        self.textEditorHeight = editorHeight
        self.totalRequiredHeight = topPadding
            + max(panelHeight, editorHeight + Self.markdownSeparatorHeight + Self.markdownToolbarHeight)
            + shelfContribution
            + Self.contentBottomPadding
    }
}

@MainActor
final class DrawerState: ObservableObject {
    @Published var isExpanded = false
    @Published var revealProgress: CGFloat = 0
}

struct NotebookView: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var settingsStore: AppSettingsStore
    let imageStore: LocalImageStore
    @ObservedObject var fileShelfStore: FileShelfStore
    @ObservedObject var workspaceState: NotebookWorkspaceState
    @ObservedObject var drawerState: DrawerState
    @ObservedObject var editorInteractionState: EditorInteractionState
    @ObservedObject var slashSession: SlashCommandSession
    let layout: NotchLayout

    private static let splitCoordinateSpace = "notebookSplitContainer"
    @Environment(\.colorScheme) private var colorScheme
    @State private var dragStartSidebarWidth: CGFloat?
    @State private var isHoveringResizeDivider = false
    @State private var isShowingTrash = false
    @State private var selectedTrashedTabID: UUID?

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack(alignment: .top) {
            drawer
        }
        .frame(width: layout.expandedSize.width, height: layout.expandedSize.height, alignment: .top)
        .dropDestination(for: URL.self) { urls, _ in
            guard !workspaceState.isDraggingShelfItem else {
                workspaceState.isShelfDropTargeted = false
                return false
            }
            return receiveDroppedFiles(urls)
        } isTargeted: { isTargeted in
            withAnimation(shelfAnimation) {
                workspaceState.isShelfDropTargeted = isTargeted
                    && !workspaceState.isDraggingShelfItem
            }
        }
        .preferredColorScheme(settingsStore.appearanceMode.preferredColorScheme)
        .environment(\.locale, settingsStore.language.locale)
    }

    private var drawer: some View {
        ZStack(alignment: .top) {
            expandedContent
                .frame(width: layout.expandedSize.width, height: layout.expandedSize.height)
                .opacity(expandedContentOpacity)
        }
        .frame(width: layout.expandedSize.width, height: layout.expandedSize.height, alignment: .top)
        .background(theme.drawerBackground)
        .mask(revealShape)
        .overlay { revealShape.stroke(theme.drawerBorder, lineWidth: 1) }
        .contentShape(Rectangle())
        .allowsHitTesting(drawerState.isExpanded)
    }

    private var expandedContent: some View {
        VStack(spacing: shelfSpacing) {
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if !settingsStore.isSidebarHidden {
                        Group {
                            if isShowingTrash {
                                TrashSidebarView(
                                    store: store,
                                    selectedTrashedTabID: $selectedTrashedTabID,
                                    size: sidebarSize,
                                    language: settingsStore.language,
                                    onBack: {
                                        withAnimation(sidebarToggleAnimation) {
                                            isShowingTrash = false
                                        }
                                    },
                                    onRestore: { id in
                                        restoreFromTrash(id)
                                    }
                                )
                            } else {
                                NoteSidebarView(
                                    store: store,
                                    editorInteractionState: editorInteractionState,
                                    size: sidebarSize,
                                    language: settingsStore.language,
                                    onHideSidebar: {
                                        withAnimation(sidebarToggleAnimation) {
                                            settingsStore.isSidebarHidden = true
                                        }
                                    },
                                    onOpenTrash: {
                                        openTrash()
                                    }
                                )
                            }
                        }
                        .frame(width: sidebarSize.width, height: sidebarSize.height)
                        .background(theme.sidebarBackground)
                        .transition(.move(edge: .leading).combined(with: .opacity))

                        Rectangle()
                            .fill(theme.ink(dividerLineOpacity))
                            .frame(width: sidebarDividerWidth, height: noteEditorSize.height)
                            .animation(.easeOut(duration: 0.12), value: isHoveringResizeDivider)
                            .animation(.easeOut(duration: 0.10), value: isDraggingResizeDivider)
                    }

                    if isShowingTrash && !settingsStore.isSidebarHidden {
                        TrashPreviewPanel(
                            item: selectedTrashedTab,
                            size: noteEditorSize,
                            language: settingsStore.language,
                            onRestore: { id in
                                restoreFromTrash(id)
                            },
                            onDeletePermanently: { id in
                                withAnimation(.easeOut(duration: 0.16)) {
                                    store.permanentlyDeleteTrashedTab(id)
                                }
                            }
                        )
                        .frame(width: noteEditorSize.width, height: noteEditorSize.height)
                        .background(theme.editorBackground)
                    } else {
                        MarkdownEditorPanel(
                            store: store,
                            settingsStore: settingsStore,
                            imageStore: imageStore,
                            workspaceState: workspaceState,
                            editorInteractionState: editorInteractionState,
                            slashSession: slashSession,
                            size: noteEditorSize,
                            drawerSize: layout.expandedSize,
                            onShowSidebar: {
                                withAnimation(sidebarToggleAnimation) {
                                    settingsStore.isSidebarHidden = false
                                }
                            }
                        )
                        .frame(width: noteEditorSize.width, height: noteEditorSize.height)
                        .background(theme.editorBackground)
                    }
                }

                if !settingsStore.isSidebarHidden {
                    Color.clear
                        .frame(width: 9, height: noteEditorSize.height)
                        .contentShape(Rectangle())
                        .offset(x: sidebarSize.width - 4)
                        .onHover { hovering in
                            isHoveringResizeDivider = hovering
                        }
                        .resizeLeftRightCursor(isActive: isHoveringResizeDivider || isDraggingResizeDivider)
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.splitCoordinateSpace))
                                .onChanged { value in
                                    let baseWidth = dragStartSidebarWidth ?? sidebarSize.width
                                    if dragStartSidebarWidth == nil {
                                        dragStartSidebarWidth = baseWidth
                                    }
                                    let proposed = baseWidth + value.translation.width
                                    let clamped = min(
                                        max(proposed.rounded(), NotebookContentLayoutMetrics.minimumSidebarWidth),
                                        contentMetrics.maxSidebarWidth
                                    )
                                    if settingsStore.sidebarWidth != clamped {
                                        settingsStore.sidebarWidth = clamped
                                    }
                                }
                                .onEnded { _ in
                                    dragStartSidebarWidth = nil
                                }
                        )
                        .onTapGesture(count: 2) {
                            let target = min(SidebarWidthBounds.defaultWidth, contentMetrics.maxSidebarWidth)
                            withAnimation(sidebarToggleAnimation) {
                                settingsStore.sidebarWidth = target
                            }
                        }
                        .help(settingsStore.strings.resizeSidebarHint)
                }
            }
            .coordinateSpace(name: Self.splitCoordinateSpace)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(theme.containerBorder, lineWidth: 1)
            }

            if isFileShelfVisible {
                FileShelfView(
                    store: fileShelfStore,
                    workspaceState: workspaceState,
                    size: fileShelfSize,
                    language: settingsStore.language
                )
                .frame(width: fileShelfSize.width, height: fileShelfSize.height)
                .transition(
                    .move(edge: .bottom)
                        .combined(with: .opacity)
                        .combined(with: .scale(scale: 0.97, anchor: .bottom))
                )
            }
        }
        .animation(shelfAnimation, value: isFileShelfVisible)
        .padding(.top, contentTopPadding)
        .padding(.horizontal, contentHorizontalPadding)
        .padding(.bottom, contentBottomPadding)
        .onAppear {
            editorInteractionState.onSelectionChange = { [weak store] range in
                guard let store else { return }
                store.updateSelection(for: store.activeTabID, range: range)
            }
            editorInteractionState.onEditorSnapshotChange = { [weak slashSession, weak editorInteractionState] snapshot in
                slashSession?.update(
                    text: snapshot.text,
                    selectedRange: snapshot.selectedRange,
                    hasMarkedText: snapshot.hasMarkedText
                )
                editorInteractionState?.onSlashSessionDidUpdate?()
            }
            editorInteractionState.restoreSelection(store.selectionRange(for: store.activeTabID))
        }
        .onChange(of: store.activeTabID) { _, newTabID in
            slashSession.reset()
            editorInteractionState.onSlashSessionDidUpdate?()
            editorInteractionState.restoreSelection(
                store.selectionRange(for: newTabID),
                reveal: false
            )
        }
        .onChange(of: drawerState.isExpanded) { _, isExpanded in
            if isExpanded {
                store.pruneExpiredTrash()
            } else {
                slashSession.reset()
                editorInteractionState.onSlashSessionDidUpdate?()
                isShowingTrash = false
            }
        }
        .onChange(of: settingsStore.isSidebarHidden) { _, isHidden in
            if isHidden {
                isShowingTrash = false
            }
        }
        .onChange(of: store.trashedTabs.map(\.id)) { _, ids in
            if let current = selectedTrashedTabID, !ids.contains(current) {
                selectedTrashedTabID = ids.first
            } else if selectedTrashedTabID == nil {
                selectedTrashedTabID = ids.first
            }
        }
        .onDisappear {
            slashSession.reset()
            workspaceState.isShelfDropTargeted = false
            workspaceState.isDraggingShelfItem = false
        }
    }

    private var revealShape: NotchRevealShape {
        NotchRevealShape(compact: layout.compactSize, progress: drawerState.revealProgress)
    }

    private var expandedContentOpacity: CGFloat {
        let progress = drawerState.revealProgress
        return min(max((progress - 0.42) / 0.34, 0), 1)
    }

    private var contentMetrics: NotebookContentLayoutMetrics {
        NotebookContentLayoutMetrics(
            layout: layout,
            isFileShelfVisible: isFileShelfVisible,
            preferredSidebarWidth: settingsStore.sidebarWidth,
            isSidebarHidden: settingsStore.isSidebarHidden
        )
    }

    private var isDraggingResizeDivider: Bool {
        dragStartSidebarWidth != nil
    }

    private var dividerLineOpacity: CGFloat {
        if isDraggingResizeDivider {
            return theme.isLight ? 0.34 : 0.42
        }
        if isHoveringResizeDivider {
            return theme.isLight ? 0.22 : 0.24
        }
        return theme.isLight ? 0.09 : 0.06
    }

    private var sidebarToggleAnimation: Animation {
        .spring(response: 0.24, dampingFraction: 0.88)
    }

    private var sidebarSize: CGSize {
        contentMetrics.sidebarSize
    }

    private var sidebarDividerWidth: CGFloat {
        NotebookContentLayoutMetrics.sidebarDividerWidth
    }

    private var noteEditorSize: CGSize {
        contentMetrics.noteEditorPanelSize
    }

    private var fileShelfSize: CGSize {
        CGSize(
            width: contentMetrics.fileShelfWidth,
            height: fileShelfHeight
        )
    }

    private var contentTopPadding: CGFloat {
        contentMetrics.contentTopPadding
    }

    private var contentHorizontalPadding: CGFloat {
        NotebookContentLayoutMetrics.contentHorizontalPadding
    }

    private var contentBottomPadding: CGFloat {
        NotebookContentLayoutMetrics.contentBottomPadding
    }

    private var fileShelfHeight: CGFloat {
        NotebookContentLayoutMetrics.fileShelfHeight
    }

    private var shelfSpacing: CGFloat {
        NotebookContentLayoutMetrics.shelfSpacing
    }

    private var isFileShelfVisible: Bool {
        workspaceState.isShelfDropTargeted || !fileShelfStore.items.isEmpty
    }

    private var shelfAnimation: Animation {
        .spring(response: 0.30, dampingFraction: 0.84)
    }

    private func receiveDroppedFiles(_ urls: [URL]) -> Bool {
        let didAcceptDrop = fileShelfStore.acceptDrop(urls)
        workspaceState.isShelfDropTargeted = false
        return didAcceptDrop
    }

    private var selectedTrashedTab: TrashedNoteTab? {
        if let selectedTrashedTabID,
           let match = store.trashedTabs.first(where: { $0.id == selectedTrashedTabID }) {
            return match
        }
        return store.trashedTabs.first
    }

    private func openTrash() {
        store.pruneExpiredTrash()
        selectedTrashedTabID = store.trashedTabs.first?.id
        withAnimation(sidebarToggleAnimation) {
            isShowingTrash = true
        }
    }

    private func restoreFromTrash(_ id: UUID) {
        withAnimation(sidebarToggleAnimation) {
            store.restoreTrashedTab(id)
            isShowingTrash = false
        }
    }

}

private struct SettingsMenu: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var workspaceState: NotebookWorkspaceState
    let currentExpandedSize: NSSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var cliAlertTitle = ""
    @State private var cliAlertMessage: String?

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    private var strings: AppStrings {
        settingsStore.strings
    }

    var body: some View {
        let language = settingsStore.language
        let strings = AppStrings(language: language)

        Menu {
            Text(strings.openTriggerHeader(settingsStore.triggerMode.title(for: language)))

            ForEach(TriggerMode.allCases) { mode in
                Button {
                    settingsStore.triggerMode = mode
                } label: {
                    Label(
                        mode.title(for: language),
                        systemImage: settingsStore.triggerMode == mode
                            ? "checkmark"
                            : mode.systemImage
                    )
                }
            }

            Divider()

            Menu {
                ForEach([DrawerSizePreset.small, .medium, .large]) { preset in
                    Button {
                        settingsStore.drawerSizePreset = preset
                    } label: {
                        Label(
                            strings.drawerSizePresetMenuItem(preset),
                            systemImage: settingsStore.drawerSizePreset == preset
                                ? "checkmark"
                                : preset.systemImage
                        )
                    }
                }

                Divider()

                Button {
                    SettingsDialogCoordinator.promptCustomWindowSize(
                        settingsStore: settingsStore,
                        currentExpandedSize: currentExpandedSize,
                        workspaceState: workspaceState
                    )
                } label: {
                    let title = settingsStore.drawerSizePreset == .custom
                        ? strings.customWindowSizeActiveMenuItem(
                            width: settingsStore.customDrawerWidth,
                            height: settingsStore.customDrawerHeight
                        )
                        : strings.customWindowSizeMenuItem
                    Label(
                        title,
                        systemImage: settingsStore.drawerSizePreset == .custom
                            ? "checkmark"
                            : DrawerSizePreset.custom.systemImage
                    )
                }
            } label: {
                Label(
                    strings.windowSizeHeader(strings.drawerSizeSummary(settingsStore.drawerSizePreference)),
                    systemImage: "aspectratio"
                )
            }

            Menu {
                Button {
                    settingsStore.displaySelection = .followPointer
                } label: {
                    Label(
                        strings.automaticDisplay,
                        systemImage: settingsStore.displaySelection == .followPointer
                            ? "checkmark"
                            : "rectangle.on.rectangle"
                    )
                }

                ForEach(NotchGeometry.displayOptions(language: language)) { display in
                    Button {
                        settingsStore.displaySelection = .fixed(display.id)
                    } label: {
                        Label(
                            display.name,
                            systemImage: settingsStore.displaySelection == .fixed(display.id)
                                ? "checkmark"
                                : "display"
                        )
                    }
                }
            } label: {
                Label(strings.displayHeader(selectedDisplayTitle), systemImage: "display")
            }

            Menu {
                if !store.displayStoragePath.isEmpty {
                    Text(strings.storageLocationPathHeader(store.displayStoragePath))
                    Divider()
                }

                Button {
                    SettingsDialogCoordinator.revealStorageLocation(in: store)
                } label: {
                    Label(strings.revealStorageInFinder, systemImage: "folder")
                }

                Button {
                    SettingsDialogCoordinator.chooseStorageLocation(
                        store: store,
                        settingsStore: settingsStore,
                        workspaceState: workspaceState
                    )
                } label: {
                    Label(strings.changeStorageLocation, systemImage: "folder.badge.gearshape")
                }

                Button {
                    SettingsDialogCoordinator.resetStorageLocation(
                        store: store,
                        settingsStore: settingsStore,
                        workspaceState: workspaceState
                    )
                } label: {
                    Label(strings.resetStorageLocation, systemImage: "arrow.counterclockwise")
                }
                .disabled(!store.isUsingCustomStorageDirectory)
            } label: {
                Label(strings.storageLocationMenuTitle, systemImage: "folder")
            }

            Menu {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Button {
                        settingsStore.appearanceMode = mode
                    } label: {
                        Label(
                            mode.title(for: language),
                            systemImage: settingsStore.appearanceMode == mode
                                ? "checkmark"
                                : mode.systemImage
                        )
                    }
                }
            } label: {
                Label(
                    strings.appearanceHeader(settingsStore.appearanceMode.title(for: language)),
                    systemImage: settingsStore.appearanceMode.systemImage
                )
            }

            Menu {
                ForEach(AppLanguage.allCases) { option in
                    Button {
                        settingsStore.language = option
                    } label: {
                        Label(
                            option.nativeDisplayName,
                            systemImage: language == option
                                ? "checkmark"
                                : "globe"
                        )
                    }
                }
            } label: {
                Label(strings.languageHeader, systemImage: "globe")
            }

            Divider()

            Button {
                settingsStore.toggleLaunchAtLogin()
            } label: {
                Label(
                    strings.launchAtLogin,
                    systemImage: settingsStore.isLaunchAtLoginEnabled
                        ? "checkmark"
                        : "power.circle"
                )
            }

            Button {
                installCLICommand()
            } label: {
                Label(strings.installCLICommand, systemImage: "terminal")
            }

            Button {
                copyAgentSkillPrompt()
            } label: {
                Label(strings.copyAgentSkillPrompt, systemImage: "sparkles")
            }

            Divider()

            Button {
                NSApp.terminate(nil)
            } label: {
                Label(strings.quitNotchNotes, systemImage: "power")
            }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.ink(isHovering ? 0.88 : 0.76))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.ink(isHovering ? 0.085 : 0.055))
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(theme.ink(0.76))
        .onHover { isHovering = $0 }
        .pointingHandCursor()
        .help(strings.settings)
        .accessibilityLabel(strings.settings)
        .background {
            Color.clear
                .alert(
                    strings.couldNotUpdateLaunchAtLoginTitle,
                    isPresented: Binding(
                        get: { settingsStore.launchAtLoginErrorMessage != nil },
                        set: { isPresented in
                            if !isPresented {
                                settingsStore.dismissLaunchAtLoginError()
                            }
                        }
                    )
                ) {
                    if settingsStore.launchAtLoginNeedsApproval {
                        Button(strings.openSystemSettings) {
                            settingsStore.openLaunchAtLoginApprovalSettings()
                        }
                    }
                    Button(strings.ok) {
                        settingsStore.dismissLaunchAtLoginError()
                    }
                } message: {
                    Text(settingsStore.launchAtLoginErrorMessage ?? "")
                }
        }
        .background {
            Color.clear
                .alert(
                    cliAlertTitle,
                    isPresented: Binding(
                        get: { cliAlertMessage != nil },
                        set: { isPresented in
                            if !isPresented {
                                cliAlertMessage = nil
                            }
                        }
                    )
                ) {
                    Button(strings.ok) {
                        cliAlertMessage = nil
                    }
                } message: {
                    Text(cliAlertMessage ?? "")
                }
        }
    }

    private func installCLICommand() {
        let strings = settingsStore.strings
        do {
            let result = try CLIInstaller.install()
            cliAlertTitle = strings.cliInstalledTitle
            cliAlertMessage = strings.cliInstallSuccessMessage(for: result)
        } catch {
            cliAlertTitle = strings.couldNotInstallCLITitle
            cliAlertMessage = strings.cliInstallErrorMessage(for: error)
        }
    }

    private func copyAgentSkillPrompt() {
        let strings = settingsStore.strings
        let prompt = AgentSkillSetup.installPrompt(isChinese: settingsStore.language == .chinese)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        cliAlertTitle = strings.agentSkillPromptCopiedTitle
        cliAlertMessage = strings.agentSkillPromptCopiedMessage
    }

    private var selectedDisplayTitle: String {
        let language = settingsStore.language
        let strings = AppStrings(language: language)
        guard let selectedDisplayID = settingsStore.selectedDisplayID else {
            return strings.automaticDisplay
        }
        guard let display = NotchGeometry.displayOptions(language: language).first(where: {
            $0.id == selectedDisplayID
        }) else {
            return strings.disconnectedDisplay
        }

        return display.name
    }
}

private struct KeepAwakeButton: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var steamBurstID = 0

    var body: some View {
        let strings = settingsStore.strings

        Button {
            settingsStore.toggleKeepAwake()
        } label: {
            ZStack {
                Image(systemName: settingsStore.isKeepingAwake ? "cup.and.saucer.fill" : "cup.and.saucer")

                if steamBurstID > 0 {
                    CoffeeSteamBurst()
                        .id(steamBurstID)
                        .offset(y: -12)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 28, height: 28)
            .overlay(alignment: .bottomTrailing) {
                if settingsStore.isUsingExternalKeepAwake {
                    Image(systemName: "link")
                        .font(.system(size: 8, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KeepAwakeButtonStyle(isActive: settingsStore.isKeepingAwake))
        .disabled(settingsStore.isChangingKeepAwake)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityValue(
            settingsStore.isUsingExternalKeepAwake
                ? strings.accessibilityExternalOn
                : (settingsStore.isKeepingAwake ? strings.accessibilityOn : strings.accessibilityOff)
        )
        .onChange(of: settingsStore.isKeepingAwake) { oldValue, newValue in
            if !oldValue, newValue, !reduceMotion {
                steamBurstID += 1
            }
        }
        .alert(
            strings.couldNotKeepMacAwakeTitle,
            isPresented: Binding(
                get: { settingsStore.keepAwakeErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        settingsStore.dismissKeepAwakeError()
                    }
                }
            )
        ) {
            if settingsStore.keepAwakeNeedsApproval {
                Button(strings.openSystemSettings) {
                    settingsStore.openKeepAwakeApprovalSettings()
                }
            }
            Button(strings.ok) {
                settingsStore.dismissKeepAwakeError()
            }
        } message: {
            Text(settingsStore.keepAwakeErrorMessage ?? "")
        }
    }

    private var helpText: String {
        let strings = settingsStore.strings
        if settingsStore.isChangingKeepAwake {
            return strings.changingKeepAwake
        }
        if settingsStore.isUsingExternalKeepAwake {
            return strings.externalKeepAwakeHelp
        }
        return settingsStore.isKeepingAwake
            ? strings.stopKeepingAwake
            : strings.keepMacAwake
    }
}

private struct CoffeeSteamBurst: View {
    var body: some View {
        HStack(spacing: 0.5) {
            CoffeeSteamTrail(delay: 0, bend: -1.15, drift: -0.75, height: 10)
            CoffeeSteamTrail(delay: 0.07, bend: 1.05, drift: 0.25, height: 12)
            CoffeeSteamTrail(delay: 0.14, bend: -0.9, drift: 0.75, height: 9)
        }
        .frame(width: 18, height: 14, alignment: .bottom)
    }
}

private struct CoffeeSteamTrail: View {
    let delay: Double
    let bend: CGFloat
    let drift: CGFloat
    let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var progress: CGFloat = 0
    @State private var trailOpacity = 0.0

    var body: some View {
        let theme = NotchTheme(colorScheme: colorScheme)
        CoffeeSteamCurve(bend: bend)
            .trim(from: max(0, progress - 0.52), to: progress)
            .stroke(
                theme.ink(0.94),
                style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
            )
            .frame(width: 4.5, height: height)
            .opacity(trailOpacity)
            .offset(
                x: drift * progress,
                y: 4 - (10 * progress)
            )
            .task {
                do {
                    try await Task.sleep(for: .seconds(delay))

                    withAnimation(.easeOut(duration: 0.16)) {
                        trailOpacity = 0.94
                    }
                    withAnimation(.easeOut(duration: 0.8)) {
                        progress = 1
                    }

                    try await Task.sleep(for: .milliseconds(380))

                    withAnimation(.easeIn(duration: 0.34)) {
                        trailOpacity = 0
                    }
                } catch {
                    trailOpacity = 0
                }
            }
    }
}

private struct CoffeeSteamCurve: Shape {
    let bend: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.midX + bend, y: rect.midY),
            control1: CGPoint(x: rect.midX - bend, y: rect.maxY * 0.82),
            control2: CGPoint(x: rect.midX + (bend * 1.35), y: rect.maxY * 0.64)
        )
        path.addCurve(
            to: CGPoint(x: rect.midX, y: rect.minY),
            control1: CGPoint(x: rect.midX + (bend * 0.65), y: rect.maxY * 0.34),
            control2: CGPoint(x: rect.midX - bend, y: rect.maxY * 0.18)
        )
        return path
    }
}

struct MarkdownEditorPanel: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var settingsStore: AppSettingsStore
    let imageStore: LocalImageStore
    @ObservedObject var workspaceState: NotebookWorkspaceState
    let editorInteractionState: EditorInteractionState
    @ObservedObject var slashSession: SlashCommandSession
    let size: CGSize
    let drawerSize: NSSize
    var onShowSidebar: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    private let toolbarHeight: CGFloat = NotebookContentLayoutMetrics.markdownToolbarHeight
    private let separatorHeight: CGFloat = NotebookContentLayoutMetrics.markdownSeparatorHeight

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            MarkdownNoteEditor(
                store: store,
                imageStore: imageStore,
                editorInteractionState: editorInteractionState,
                slashSession: slashSession,
                language: settingsStore.language,
                editorSize: CGSize(width: size.width, height: editorHeight)
            )
            .frame(width: size.width, height: editorHeight)

            Rectangle()
                .fill(theme.separatorColor)
                .frame(width: size.width, height: separatorHeight)

            MarkdownShortcutToolbar(
                store: store,
                settingsStore: settingsStore,
                workspaceState: workspaceState,
                editorInteractionState: editorInteractionState,
                drawerSize: drawerSize,
                onShowSidebar: onShowSidebar
            )
                .frame(width: size.width, height: toolbarHeight)
                .background(theme.toolbarBackground)
        }
    }

    private var editorHeight: CGFloat {
        max(
            size.height - toolbarHeight - separatorHeight,
            NotebookContentLayoutMetrics.minimumTextEditorHeight
        )
    }
}

struct MarkdownShortcutToolbar: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var workspaceState: NotebookWorkspaceState
    let editorInteractionState: EditorInteractionState
    let drawerSize: NSSize
    var onShowSidebar: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = NotchTheme(colorScheme: colorScheme)
        HStack(alignment: .center, spacing: 3) {
            if settingsStore.isSidebarHidden, let onShowSidebar {
                Button(action: onShowSidebar) {
                    Image(systemName: "sidebar.left")
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MarkdownToolbarButtonStyle())
                .help(settingsStore.strings.showSidebar)
                .accessibilityLabel(settingsStore.strings.showSidebar)

                Rectangle()
                    .fill(theme.ink(0.10))
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 2)
            }

            ForEach(MarkdownCommand.allCases) { command in
                Button {
                    editorInteractionState.applyMarkdownCommand(command)
                } label: {
                    MarkdownCommandLabel(command: command)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MarkdownToolbarButtonStyle())
                .help(command.help(for: settingsStore.language))
            }

            Spacer(minLength: 0)

            KeepAwakeButton(settingsStore: settingsStore)
                .fixedSize()

            SettingsMenu(
                store: store,
                settingsStore: settingsStore,
                workspaceState: workspaceState,
                currentExpandedSize: drawerSize
            )
                .fixedSize()
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .padding(.horizontal, 10)
    }
}

struct MarkdownCommandLabel: View {
    let command: MarkdownCommand

    var body: some View {
        switch command {
        case .bold:
            Image(systemName: "bold")
        case .italic:
            Image(systemName: "italic")
        case .strikethrough:
            Image(systemName: "strikethrough")
        case .inlineCode:
            Text("`")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
        case .link:
            Image(systemName: "link")
        case .quote:
            Image(systemName: "quote.opening")
        case .unorderedList:
            Image(systemName: "list.bullet")
        case .orderedList:
            Image(systemName: "list.number")
        case .todoList:
            Image(systemName: "checklist")
        }
    }
}

struct NoteSidebarView: View {
    @ObservedObject var store: NoteStore
    let editorInteractionState: EditorInteractionState
    let size: CGSize
    var language: AppLanguage = .english
    var onHideSidebar: (() -> Void)? = nil
    var onOpenTrash: (() -> Void)? = nil

    private static let listCoordinateSpace = "noteSidebarListSpace"
    private let headerHeight: CGFloat = 34
    private let footerHeight: CGFloat = 32
    private let rowHeight: CGFloat = 30
    private let rowSpacing: CGFloat = 3

    @Environment(\.colorScheme) private var colorScheme
    @State private var draggingTabID: UUID?
    @State private var dragStartIndex: Int?
    @State private var dragTranslationY: CGFloat = 0

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    private var rowPitch: CGFloat {
        rowHeight + rowSpacing
    }

    private var strings: AppStrings {
        AppStrings(language: language)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if let onHideSidebar {
                    Button(action: onHideSidebar) {
                        Image(systemName: "sidebar.left")
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TabIconButtonStyle())
                    .fixedSize()
                    .help(strings.hideSidebar)
                    .accessibilityLabel(strings.hideSidebar)
                }

                Text(strings.noteCountSummary(store.tabs.count))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.ink(0.50))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    rememberCurrentSelection()
                    withAnimation(tabSwitchAnimation) {
                        store.addTab()
                    }
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TabIconButtonStyle())
                .fixedSize()
                .help(strings.newNote)
                .accessibilityLabel(strings.newNote)
            }
            .padding(.horizontal, 6)
            .frame(width: size.width, height: headerHeight)

            Rectangle()
                .fill(theme.separatorColor)
                .frame(width: size.width, height: 1)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: rowSpacing) {
                        ForEach(Array(store.tabs.enumerated()), id: \.element.id) { index, tab in
                            let isSelected = tab.id == store.activeTabID
                            let isDragging = draggingTabID == tab.id
                            let title = store.title(for: tab.id, language: language)
                            NoteSidebarRowView(
                                title: title,
                                language: language,
                                isSelected: isSelected,
                                isDragging: isDragging,
                                isAnyRowDragging: draggingTabID != nil,
                                canClose: store.tabs.count > 1,
                                canRestoreDeletedNote: store.canRestoreDeletedNote,
                                onSelect: {
                                    rememberCurrentSelection()
                                    withAnimation(tabSwitchAnimation) {
                                        store.selectTab(tab.id)
                                    }
                                },
                                onClose: {
                                    rememberCurrentSelection()
                                    withAnimation(tabSwitchAnimation) {
                                        store.removeTab(tab.id)
                                    }
                                },
                                onRestoreDeleted: {
                                    rememberCurrentSelection()
                                    withAnimation(tabSwitchAnimation) {
                                        store.restoreLastDeletedTab()
                                    }
                                }
                            )
                            .id(tab.id)
                            .offset(y: dragOffset(for: tab.id, currentIndex: index))
                            .zIndex(isDragging ? 10 : 0)
                            .highPriorityGesture(
                                DragGesture(
                                    minimumDistance: 6,
                                    coordinateSpace: .named(Self.listCoordinateSpace)
                                )
                                .onChanged { value in
                                    handleRowDragChanged(
                                        tabID: tab.id,
                                        translationY: value.translation.height,
                                        proxy: proxy
                                    )
                                }
                                .onEnded { _ in
                                    endRowDrag()
                                },
                                including: store.tabs.count > 1 ? .all : .none
                            )
                        }
                    }
                    .coordinateSpace(name: Self.listCoordinateSpace)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
                .frame(width: size.width, height: listHeight, alignment: .top)
                .onAppear {
                    proxy.scrollTo(store.activeTabID)
                }
                .onChange(of: store.activeTabID) { _, newTabID in
                    guard draggingTabID == nil else { return }
                    scrollToTab(newTabID, using: proxy)
                }
                .onChange(of: store.tabs.map(\.id)) { _, _ in
                    guard draggingTabID == nil else { return }
                    scrollToTab(store.activeTabID, using: proxy)
                }
                .onDisappear {
                    endRowDrag()
                }
            }

            if let onOpenTrash {
                Rectangle()
                    .fill(theme.separatorColor)
                    .frame(width: size.width, height: 1)

                Button(action: onOpenTrash) {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.ink(0.56))

                        Text(strings.trashTitle)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.ink(0.66))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if !store.trashedTabs.isEmpty {
                            Text("\(store.trashedTabs.count)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(theme.ink(0.74))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(theme.ink(0.10))
                                )
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(width: size.width, height: footerHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .help(strings.trashTitle)
                .accessibilityLabel(strings.trashTitle)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .contentShape(Rectangle())
    }

    private var listHeight: CGFloat {
        let footerContribution = onOpenTrash != nil ? (footerHeight + 1) : 0
        return max(size.height - headerHeight - 1 - footerContribution, 0)
    }

    private var tabSwitchAnimation: Animation {
        .spring(response: 0.26, dampingFraction: 0.82)
    }

    private var reorderAnimation: Animation {
        .spring(response: 0.22, dampingFraction: 0.86)
    }

    private func dragOffset(for tabID: UUID, currentIndex: Int) -> CGFloat {
        guard draggingTabID == tabID, let startIndex = dragStartIndex else { return 0 }
        return dragTranslationY - CGFloat(currentIndex - startIndex) * rowPitch
    }

    private func handleRowDragChanged(
        tabID: UUID,
        translationY: CGFloat,
        proxy: ScrollViewProxy
    ) {
        guard store.tabs.count > 1 else { return }
        if draggingTabID != tabID {
            guard let initialIndex = store.tabs.firstIndex(where: { $0.id == tabID }) else { return }
            draggingTabID = tabID
            dragStartIndex = initialIndex
        }
        dragTranslationY = translationY

        guard let startIndex = dragStartIndex,
              let currentIndex = store.tabs.firstIndex(where: { $0.id == tabID }) else {
            return
        }

        let stepsMoved = Int((translationY / rowPitch).rounded())
        let targetIndex = min(max(startIndex + stepsMoved, 0), store.tabs.count - 1)
        guard targetIndex != currentIndex else { return }

        withAnimation(reorderAnimation) {
            store.moveTab(id: tabID, toIndex: targetIndex)
        }
        proxy.scrollTo(tabID)
    }

    private func endRowDrag() {
        withAnimation(reorderAnimation) {
            draggingTabID = nil
            dragStartIndex = nil
            dragTranslationY = 0
        }
    }

    private func scrollToTab(_ id: UUID, using proxy: ScrollViewProxy) {
        withAnimation(tabSwitchAnimation) {
            proxy.scrollTo(id)
        }
        DispatchQueue.main.async {
            withAnimation(tabSwitchAnimation) {
                proxy.scrollTo(id)
            }
        }
    }

    private func rememberCurrentSelection() {
        guard let range = editorInteractionState.currentSelectionRange() else { return }
        store.updateSelection(for: store.activeTabID, range: range)
    }
}

private struct NoteSidebarRowView: View {
    let title: String
    let language: AppLanguage
    let isSelected: Bool
    let isDragging: Bool
    let isAnyRowDragging: Bool
    let canClose: Bool
    let canRestoreDeletedNote: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onRestoreDeleted: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var isHoveringClose = false

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    private var strings: AppStrings {
        AppStrings(language: language)
    }

    private var showsCloseButton: Bool {
        canClose && !isAnyRowDragging && (isHovering || isSelected)
    }

    var body: some View {
        HStack(spacing: 4) {
            Capsule(style: .continuous)
                .fill(theme.ink(isSelected ? 0.78 : 0))
                .frame(width: 2.5, height: 14)
                .padding(.leading, 4)

            Text(title)
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                .foregroundStyle(theme.ink(titleOpacity))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .padding(.leading, 2)
                .padding(.trailing, showsCloseButton ? 0 : 8)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isAnyRowDragging else { return }
                    onSelect()
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(
                    isSelected
                        ? strings.currentNoteAccessibility(title)
                        : strings.openNoteAccessibility(title)
                )

            if showsCloseButton {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.ink(isHoveringClose ? 0.92 : (isSelected ? 0.66 : 0.50)))
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(theme.ink(isHoveringClose ? 0.14 : 0))
                        )
                        .frame(width: 22, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 3)
                .onHover { isHoveringClose = $0 }
                .help(strings.deleteNote)
                .accessibilityLabel(strings.deleteNoteAccessibility(title))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(theme.ink(backgroundOpacity))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.ink(borderOpacity), lineWidth: 1)
        }
        .scaleEffect(isDragging ? 1.02 : 1)
        .shadow(
            color: .black.opacity(theme.dragShadowOpacity(isDragging)),
            radius: isDragging ? 6 : 0,
            y: isDragging ? 3 : 0
        )
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .animation(.easeOut(duration: 0.14), value: isDragging)
        .onHover { hovering in
            isHovering = hovering
            if !hovering {
                isHoveringClose = false
            }
        }
        .pointingHandCursor()
        .help(title)
        .contextMenu {
            Button(role: .destructive) {
                onClose()
            } label: {
                Label(strings.deleteThisNote, systemImage: "trash")
            }
            .disabled(!canClose)

            if canRestoreDeletedNote {
                Button {
                    onRestoreDeleted()
                } label: {
                    Label(strings.restoreDeletedNote, systemImage: "arrow.uturn.backward")
                }
            }
        }
    }

    private var titleOpacity: CGFloat {
        if isDragging || isSelected {
            return 0.96
        }
        return (!isAnyRowDragging && isHovering) ? 0.84 : 0.62
    }

    private var backgroundOpacity: CGFloat {
        if isDragging {
            return 0.18
        }
        if isSelected {
            return (isHovering && !isAnyRowDragging) ? 0.13 : 0.105
        }
        return (!isAnyRowDragging && isHovering) ? 0.055 : 0
    }

    private var borderOpacity: CGFloat {
        if isDragging {
            return 0.24
        }
        if isSelected {
            return 0.12
        }
        return (!isAnyRowDragging && isHovering) ? 0.05 : 0
    }
}

struct CompactNotchView: View {
    let layout: NotchLayout
    @ObservedObject var settingsStore: AppSettingsStore
    @State private var isHoveringActivationArea = false

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    Color.clear

                    if settingsStore.triggerMode == .click,
                       isHoveringActivationArea {
                        Capsule()
                            .fill(.white.opacity(0.72))
                            .frame(width: 48, height: 2)
                            .shadow(color: .white.opacity(0.32), radius: 4)
                            .padding(.bottom, 1)
                            .transition(.opacity.combined(with: .scale(scale: 0.82)))
                    }
                }
                .frame(width: activationSize.width, height: activationSize.height)
                .contentShape(Rectangle())
                .onHover { isHoveringActivationArea = $0 }
                .pointingHandCursor()

                Spacer(minLength: 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .animation(.easeOut(duration: 0.12), value: isHoveringActivationArea)
    }

    private var activationSize: NSSize {
        NSSize(width: layout.notchSize.width, height: layout.notchSize.height)
    }
}

struct MarkdownNoteEditor: View {
    @ObservedObject var store: NoteStore
    let imageStore: LocalImageStore
    let editorInteractionState: EditorInteractionState
    @ObservedObject var slashSession: SlashCommandSession
    var language: AppLanguage = .english
    let editorSize: CGSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var isWikiLinkActive = false
    @State private var pendingInlineReplacement: InlineReplacementRequest?

    private var theme: NotchTheme {
        NotchTheme(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            NativeTextViewWrapper(
                text: Binding(
                    get: { store.text },
                    set: { store.updateText($0) }
                ),
                isWikiLinkActive: $isWikiLinkActive,
                pendingInlineReplacement: $pendingInlineReplacement,
                configuration: configuration,
                fontName: "SF Pro",
                fontSize: 15,
                documentId: store.activeTabID.uuidString,
                isEditable: true,
                onPasteImage: savePastedImage,
                onCommandSelector: handleCommandSelector,
                onResignFirstResponder: {
                    editorInteractionState.handleEditorDidResignFirstResponder()
                }
            )
            .background {
                EditorFocusBinder(state: editorInteractionState)
            }

            if store.text.isEmpty {
                Text(AppStrings(language: language).startTypingPlaceholder)
                    .font(.system(size: 15))
                    .foregroundStyle(theme.ink(dark: 0.24, light: 0.32))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
        }
    }

    private func handleCommandSelector(_ selector: Selector) -> Bool {
        guard slashSession.isPresented else { return false }
        switch slashSession.handleCommandSelector(selector) {
        case .ignored:
            return false
        case .handled:
            return true
        case .commit(let item):
            return commitSlashCommand(item)
        }
    }

    @discardableResult
    private func commitSlashCommand(_ item: SlashCommandItem) -> Bool {
        editorInteractionState.commitSlashCommand(
            item,
            slashSession: slashSession,
            fallbackText: store.text
        )
    }

    private func savePastedImage(_ pasteboard: NSPasteboard) -> String? {
        imageStore.saveImage(from: pasteboard)
    }

    private var configuration: MarkdownEditorConfiguration {
        let theme = NotchTheme.dynamicMarkdownTheme

        let services = MarkdownEditorServices(images: imageStore)

        return MarkdownEditorConfiguration(
            theme: theme,
            services: services,
            locale: language == .chinese ? .chinese : .english,
            lists: ListStyle(indentPerLevel: 18, extraLineHeight: 1),
            headings: HeadingStyle(
                fontMultipliers: [1.45, 1.26, 1.12, 1.0, 0.94, 0.88],
                topSpacingEm: [0.28, 0.24, 0.20, 0.16, 0.12, 0.10]
            ),
            imageEmbed: ImageEmbedStyle(
                fallbackMaxWidth: max(240, editorSize.width - 24),
                paragraphSpacing: 6,
                imageGap: 6
            ),
            overscroll: OverscrollPolicy(percent: 0, maxPoints: 0, minPoints: 0),
            dragSelection: DragSelectionPolicy(movementThreshold: 8, edgeTriggerDistance: 8, scrollStepPerTick: 4, ticksPerSecond: 30),
            scrollers: .vertical,
            textInsets: TextInsets(horizontal: 12, vertical: 12)
        )
    }
}

/// Animate the clip inside fixed drawer bounds. Its top edge stays at the
/// screen edge even on the first render after the editor changes windows.
struct NotchRevealShape: Shape {
    let compact: CGSize
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = min(max(progress, 0), 1)
        let width = compact.width + (rect.width - compact.width) * t
        let height = compact.height + (rect.height - compact.height) * t
        let visible = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
        return TopAttachedRoundedShape(radius: 12 + 6 * t).path(in: visible)
    }
}

private struct TopAttachedRoundedShape: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let radius = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - radius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()

        return path
    }
}

struct DarkIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RoundedHoverButtonBody(
            configuration: configuration,
            font: .system(size: 13, weight: .semibold),
            normalOpacity: 0.055,
            hoverOpacity: 0.085,
            pressedOpacity: 0.12,
            strokeOpacity: 0.06,
            foregroundOpacity: 0.76,
            pressedForegroundOpacity: 0.55
        )
    }
}

struct TabIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RoundedHoverButtonBody(
            configuration: configuration,
            font: .system(size: 11, weight: .bold),
            normalOpacity: 0,
            hoverOpacity: 0.065,
            pressedOpacity: 0.10,
            strokeOpacity: 0,
            foregroundOpacity: 0.72,
            pressedForegroundOpacity: 0.48
        )
    }
}

struct KeepAwakeButtonStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        RoundedHoverButtonBody(
            configuration: configuration,
            font: .system(size: 12, weight: .semibold),
            normalOpacity: isActive ? 0.12 : 0,
            hoverOpacity: isActive ? 0.16 : 0,
            pressedOpacity: isActive ? 0.19 : 0,
            strokeOpacity: isActive ? 0.14 : 0,
            foregroundOpacity: isActive ? 0.94 : 0.76,
            hoverForegroundOpacity: isActive ? 1 : 0.88,
            pressedForegroundOpacity: 0.62
        )
    }
}

struct MarkdownToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RoundedHoverButtonBody(
            configuration: configuration,
            font: .system(size: 11, weight: .semibold),
            normalOpacity: 0,
            hoverOpacity: 0.065,
            pressedOpacity: 0.10,
            strokeOpacity: 0,
            foregroundOpacity: 0.66,
            hoverForegroundOpacity: 0.84,
            pressedForegroundOpacity: 0.54
        )
    }
}

private struct RoundedHoverButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let font: Font?
    let normalOpacity: CGFloat
    let hoverOpacity: CGFloat
    let pressedOpacity: CGFloat
    let strokeOpacity: CGFloat
    let foregroundOpacity: CGFloat
    let hoverForegroundOpacity: CGFloat
    let pressedForegroundOpacity: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    init(
        configuration: ButtonStyle.Configuration,
        font: Font?,
        normalOpacity: CGFloat,
        hoverOpacity: CGFloat,
        pressedOpacity: CGFloat,
        strokeOpacity: CGFloat,
        foregroundOpacity: CGFloat,
        hoverForegroundOpacity: CGFloat? = nil,
        pressedForegroundOpacity: CGFloat
    ) {
        self.configuration = configuration
        self.font = font
        self.normalOpacity = normalOpacity
        self.hoverOpacity = hoverOpacity
        self.pressedOpacity = pressedOpacity
        self.strokeOpacity = strokeOpacity
        self.foregroundOpacity = foregroundOpacity
        self.hoverForegroundOpacity = hoverForegroundOpacity ?? foregroundOpacity
        self.pressedForegroundOpacity = pressedForegroundOpacity
    }

    var body: some View {
        let theme = NotchTheme(colorScheme: colorScheme)
        configuration.label
            .font(font)
            .foregroundStyle(theme.ink(currentForegroundOpacity))
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(theme.ink(currentBackgroundOpacity))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.ink(strokeOpacity), lineWidth: 1)
            }
            .animation(.easeOut(duration: 0.10), value: isHovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { hovering in
                guard isEnabled else { return }
                isHovering = hovering
            }
            .pointingHandCursor(isEnabled: isEnabled)
    }

    private var currentBackgroundOpacity: CGFloat {
        guard isEnabled else { return 0 }
        if configuration.isPressed {
            return pressedOpacity
        }
        return isHovering ? hoverOpacity : normalOpacity
    }

    private var currentForegroundOpacity: CGFloat {
        guard isEnabled else { return 0.22 }
        if configuration.isPressed {
            return pressedForegroundOpacity
        }
        return isHovering ? hoverForegroundOpacity : foregroundOpacity
    }
}

private extension View {
    func pointingHandCursor(isEnabled: Bool = true) -> some View {
        modifier(PointingHandCursorModifier(isEnabled: isEnabled))
    }

    func resizeLeftRightCursor(isActive: Bool) -> some View {
        modifier(ResizeLeftRightCursorModifier(isActive: isActive))
    }
}

private struct ResizeLeftRightCursorModifier: ViewModifier {
    let isActive: Bool
    @State private var isCursorPushed = false

    func body(content: Content) -> some View {
        content
            .onChange(of: isActive) { _, active in
                updateCursor(active: active)
            }
            .onDisappear {
                updateCursor(active: false)
            }
    }

    private func updateCursor(active: Bool) {
        if active, !isCursorPushed {
            NSCursor.resizeLeftRight.push()
            isCursorPushed = true
        } else if !active, isCursorPushed {
            NSCursor.pop()
            isCursorPushed = false
        }
    }
}

private struct PointingHandCursorModifier: ViewModifier {
    let isEnabled: Bool
    @State private var isCursorActive = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                if hovering, isEnabled, !isCursorActive {
                    NSCursor.pointingHand.push()
                    isCursorActive = true
                } else if (!hovering || !isEnabled), isCursorActive {
                    NSCursor.pop()
                    isCursorActive = false
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled, isCursorActive {
                    NSCursor.pop()
                    isCursorActive = false
                }
            }
            .onDisappear {
                if isCursorActive {
                    NSCursor.pop()
                    isCursorActive = false
                }
            }
    }
}
