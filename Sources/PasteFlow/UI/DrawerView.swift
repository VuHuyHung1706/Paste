import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DrawerView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @Namespace private var boardNamespace

    @State private var showFilterPopover: Bool = false
    @State private var hoveredDropBoardID: UUID? = nil
    @State private var isDropTargetedOnPlus: Bool = false

    private var visibleItems: [ClipboardItem] {
        appState.filteredItems
    }

    private var hasActiveFilters: Bool {
        appState.selectedTypeFilter != nil || appState.selectedAppFilter != nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                topNavigationBar
                cardStripArea
            }

            // Floating multi-select glass pill (only appears when 2+ items selected)
            if appState.selectedItemIDs.count > 1 {
                VStack {
                    Spacer()
                    multiSelectFloatingBar
                        .padding(.bottom, 12)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Floating toast banner
            if let toast = appState.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.80)))
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
                    .padding(.top, 48)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: appState.selectedItemIDs.count > 1)
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: appState.isSearchExpanded)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black.opacity(0.14) : Color.black.opacity(0.06))
        .onChange(of: appState.searchQuery) { _, newValue in
            if !newValue.isEmpty && !appState.isSearchExpanded {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                    appState.isSearchExpanded = true
                }
            }
            appState.ensureValidFocus()
        }
        .onChange(of: appState.selectedTypeFilter) { _, _ in
            appState.ensureValidFocus()
        }
        .onChange(of: appState.selectedAppFilter) { _, _ in
            appState.ensureValidFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPasteFlowSearch)) { _ in
            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                appState.isSearchExpanded = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                searchFocused = true
            }
        }
        .sheet(item: $appState.activeSheet) { sheet in
            ActiveSheetRouter(sheet: sheet)
                .environmentObject(appState)
        }
        .alert(
            deletePinboardAlertTitle,
            isPresented: Binding(
                get: { appState.pendingDeletePinboardID != nil },
                set: { shown in if !shown { appState.pendingDeletePinboardID = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                appState.pendingDeletePinboardID = nil
            }
            Button("Delete", role: .destructive) {
                if let bid = appState.pendingDeletePinboardID {
                    appState.deletePinboard(id: bid)
                }
            }
        } message: {
            Text("The Pinboard and all its content will be deleted. This action cannot be undone.")
        }
    }

    private var deletePinboardAlertTitle: String {
        if let bid = appState.pendingDeletePinboardID,
           let board = appState.pinboards.first(where: { $0.id == bid }) {
            return "Delete \"\(board.name)\"?"
        }
        return "Delete Pinboard?"
    }

    // MARK: - Top Navigation Bar (Exact Paste 6.3.0: Centered Search + Clipboard + Pinboards + "+" | Far-Right "•••")

    private var topNavigationBar: some View {
        ZStack {
            // CENTER CLUSTER: Search + Clipboard + Pinboards + "+" (exact Paste 6.3.0 layout!)
            HStack(spacing: 10) {
                inlineSearchControl
                pinboardTabsBar
            }
            .padding(.horizontal, 120)

            // FAR-RIGHT: Clean minimal status pills (only when active) + naked "•••" button
            HStack(spacing: 8) {
                Spacer()
                rightUtilityControls
            }
            .padding(.horizontal, 22)
        }
        .frame(height: 57)
    }

    // MARK: - Inline Expanding Power Search (Right next to Clipboard tab, matching Paste 6.3.0)

    private var inlineSearchControl: some View {
        HStack(spacing: 6) {
            if appState.isSearchExpanded || !appState.searchQuery.isEmpty || hasActiveFilters {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.secondary)

                    TextField("Search…", text: $appState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($searchFocused)
                        .frame(width: 145)

                    if let typeFilter = appState.selectedTypeFilter {
                        inlineFilterTag(typeFilter.displayName) {
                            appState.selectedTypeFilter = nil
                        }
                    }
                    if let appFilter = appState.selectedAppFilter {
                        inlineFilterTag(appFilter) {
                            appState.selectedAppFilter = nil
                        }
                    }

                    Button {
                        showFilterPopover.toggle()
                    } label: {
                        Image(systemName: hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 13))
                            .foregroundColor(hasActiveFilters ? .accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showFilterPopover, arrowEdge: .bottom) {
                        filterPopoverView
                    }

                    Button {
                        appState.searchQuery = ""
                        appState.selectedTypeFilter = nil
                        appState.selectedAppFilter = nil
                        searchFocused = false
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                            appState.isSearchExpanded = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(searchFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
                )
                .transition(.scale(scale: 0.88, anchor: .trailing).combined(with: .opacity))
            } else {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        appState.isSearchExpanded = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                        searchFocused = true
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundColor(.primary.opacity(0.68))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Search (⌘F or start typing)")
                .transition(.opacity)
            }
        }
    }

    private func inlineFilterTag(_ label: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.accentColor))
    }

    private var filterPopoverView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Filters")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if hasActiveFilters {
                    Button("Clear") {
                        appState.selectedTypeFilter = nil
                        appState.selectedAppFilter = nil
                    }
                    .font(.system(size: 11.5))
                    .buttonStyle(.link)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Content Type")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74))], spacing: 6) {
                    ForEach(ClipboardItemType.allCases) { type in
                        let selected = appState.selectedTypeFilter == type
                        Button {
                            appState.selectedTypeFilter = selected ? nil : type
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: type.systemImage)
                                    .font(.system(size: 11))
                                Text(type.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 6)
                            .background(selected ? Color.accentColor : Color.primary.opacity(0.08))
                            .foregroundColor(selected ? .white : .primary)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !appState.availableSourceApps.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Source App")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(appState.availableSourceApps, id: \.self) { appName in
                                let selected = appState.selectedAppFilter == appName
                                Button {
                                    appState.selectedAppFilter = selected ? nil : appName
                                } label: {
                                    HStack {
                                        Text(appName)
                                            .font(.system(size: 12))
                                            .foregroundColor(selected ? .white : .primary)
                                        Spacer()
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundColor(.white)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(selected ? Color.accentColor : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                }
            }
        }
        .padding(14)
        .frame(width: 250)
    }

    // MARK: - Centered Gliding Pinboard Tabs (Exact Paste 6.3.0: inline rename, color popover, drag reorder & drop-to-pin!)

    private var pinboardTabsBar: some View {
        ScrollViewReader { tabProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    clipboardTabPill
                        .id("clipboard-tab")

                    ForEach(appState.pinboards) { board in
                        PinboardTabPillView(
                            board: board,
                            isActive: appState.activeBoard == .pinboard(board.id),
                            isEditing: appState.editingPinboardID == board.id,
                            isDropTarget: hoveredDropBoardID == board.id,
                            boardNamespace: boardNamespace
                        )
                        .id(board.id)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.84).combined(with: .opacity),
                            removal: .scale(scale: 0.70).combined(with: .opacity)
                        ))
                        .onDrag {
                            appState.draggingCardIDs = []
                            appState.draggingPinboardID = board.id
                            return NSItemProvider(object: "board:\(board.id.uuidString)" as NSString)
                        }
                        .onDrop(of: [UTType.item], isTargeted: Binding(
                            get: { hoveredDropBoardID == board.id },
                            set: { targeted in
                                withAnimation(.spring(response: 0.20, dampingFraction: 0.78)) {
                                    hoveredDropBoardID = targeted ? board.id : (hoveredDropBoardID == board.id ? nil : hoveredDropBoardID)
                                }
                            }
                        )) { providers in
                            handleDropOnPinboard(providers: providers, boardID: board.id)
                        }
                    }

                    // Smart "+" button: click creates inline Pinboard, OR drop card(s) onto "+" to create & pin directly!
                    Button {
                        appState.createUntitledPinboardInline()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13.5, weight: isDropTargetedOnPlus ? .semibold : .regular))
                            .foregroundColor(isDropTargetedOnPlus ? .white : .primary.opacity(0.65))
                            .frame(width: 26, height: 26)
                            .background(
                                Circle()
                                    .fill(isDropTargetedOnPlus ? Color.accentColor : Color.clear)
                            )
                            .scaleEffect(isDropTargetedOnPlus ? 1.16 : 1.0)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                    .help("Create Pinboard (or drop an item here)")
                    .onDrop(of: [UTType.item], isTargeted: Binding(
                        get: { isDropTargetedOnPlus },
                        set: { targeted in
                            withAnimation(.spring(response: 0.20, dampingFraction: 0.78)) {
                                isDropTargetedOnPlus = targeted
                            }
                        }
                    )) { providers in
                        handleDropOnPlus(providers: providers)
                    }
                }
                .padding(.horizontal, 2)
            }
            .fixedSize(horizontal: true, vertical: false)
            .onChange(of: appState.editingPinboardID) { _, newID in
                if let newID {
                    withAnimation(.easeOut(duration: 0.2)) {
                        tabProxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    private func handleDropOnPlus(providers: [NSItemProvider]) -> Bool {
        if !appState.draggingCardIDs.isEmpty {
            let ids = appState.draggingCardIDs
            appState.draggingCardIDs = []
            appState.createUntitledPinboardInline(pinning: ids)
            return true
        }
        return false
    }

    private func handleDropOnPinboard(providers: [NSItemProvider], boardID: UUID) -> Bool {
        if let draggedBoardID = appState.draggingPinboardID {
            appState.draggingPinboardID = nil
            appState.movePinboard(draggedID: draggedBoardID, toTargetID: boardID)
            return true
        }
        if !appState.draggingCardIDs.isEmpty {
            let ids = appState.draggingCardIDs
            appState.draggingCardIDs = []
            appState.pinItems(ids, to: boardID)
            return true
        }
        return false
    }

    private var clipboardTabPill: some View {
        let isActive = appState.activeBoard == .history
        return Button {
            appState.editingPinboardID = nil
            appState.selectBoard(.history)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(isActive ? .primary.opacity(0.85) : .secondary)
                Text("Clipboard")
                    .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
                    .foregroundColor(isActive ? .primary : .primary.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.085))
                        .matchedGeometryEffect(id: "activeBoardPill", in: boardNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Minimal Far-Right Controls (Exact Paste 6.3.0 naked "•••")

    private var rightUtilityControls: some View {
        HStack(spacing: 8) {
            if appState.isPaused {
                Button {
                    appState.resumeRecording()
                    appState.showToast("PasteFlow Resumed")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pause.circle.fill")
                            .font(.system(size: 10.5))
                        Text("Paused")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.orange))
                }
                .buttonStyle(.plain)
            }

            if appState.effectivePlainTextMode {
                Button {
                    if appState.settings.alwaysPasteAsPlainText {
                        appState.updateSettings { $0.alwaysPasteAsPlainText = false }
                    }
                    appState.plainTextModeTemporary = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "textformat")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Plain Text")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.orange.opacity(0.15)))
                }
                .buttonStyle(.plain)
            }

            if appState.isPasteStackActive || !appState.pasteStackItemIDs.isEmpty {
                Button {
                    appState.togglePasteStack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 11))
                        Text("\(appState.pasteStackItemIDs.count)")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundColor(appState.isPasteStackActive ? .white : .purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(appState.isPasteStackActive ? Color.purple : Color.purple.opacity(0.15)))
                }
                .buttonStyle(.plain)
            }

            // Clean naked "•••" More Menu button (matching Paste 6.3.0!)
            Menu {
                Button("New Text Item (⌘N)") {
                    appState.activeSheet = .createNew
                }
                Button(appState.isPasteStackActive ? "Hide Paste Stack" : "Paste Stack (\(appState.settings.pasteStackShortcut.displayString))") {
                    appState.togglePasteStack()
                }
                Button(appState.effectivePlainTextMode ? "Disable Plain Text Mode" : "Paste as Plain Text") {
                    appState.plainTextModeTemporary.toggle()
                }
                Divider()
                if appState.isPaused {
                    Button("Resume PasteFlow") { appState.resumeRecording() }
                } else {
                    Menu("Pause PasteFlow") {
                        Button("For 5 minutes") { appState.pauseRecording(forMinutes: 5) }
                        Button("For 15 minutes") { appState.pauseRecording(forMinutes: 15) }
                        Button("For 1 hour") { appState.pauseRecording(forMinutes: 60) }
                        Divider()
                        Button("Until Resumed") { appState.pauseRecording(forMinutes: nil) }
                    }
                }
                Button("Create Pinboard") {
                    appState.createUntitledPinboardInline()
                }
                if appState.settings.pasteMode == .toActiveApp && !appState.isAccessibilityTrusted {
                    Divider()
                    Button("Enable Direct Paste (Accessibility)…") {
                        _ = PasteEngine.isAccessibilityTrusted(prompt: true)
                        PasteEngine.openAccessibilitySettings()
                    }
                }
                Divider()
                Button("Settings… (⌘,)") {
                    appState.onOpenSettingsWindow?()
                }
                Button("Quit PasteFlow") {
                    NSApp.terminate(nil)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.primary.opacity(0.68))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More options & Settings")
        }
    }

    // MARK: - Horizontal Card Strip (Paste 6.3.0 spacing & alignment)

    private var cardStripArea: some View {
        Group {
            if visibleItems.isEmpty {
                emptyStateView
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 24) {
                            ForEach(Array(visibleItems.enumerated()), id: \.element.id) { idx, item in
                                ClipboardCardView(
                                    item: item,
                                    cardIndex: idx,
                                    quickIndex: idx < 9 ? idx + 1 : nil
                                )
                                .id(item.id)
                                .transition(.asymmetric(
                                    insertion: .scale(scale: 0.90).combined(with: .opacity),
                                    removal: .scale(scale: 0.84).combined(with: .opacity)
                                ))
                            }
                        }
                        .padding(.horizontal, 23)
                        .padding(.top, 6)
                        .padding(.bottom, 23)
                        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: visibleItems.map(\.id))
                    }
                    .id(appState.activeBoard)
                    .transition(.asymmetric(
                        insertion: .move(edge: appState.boardTransitionDirection >= 0 ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: appState.boardTransitionDirection >= 0 ? .leading : .trailing).combined(with: .opacity)
                    ))
                    .onChange(of: appState.focusedItemID) { _, newID in
                        if let newID {
                            if appState.isDrawerVisible {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    proxy.scrollTo(newID, anchor: .center)
                                }
                            } else {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateView: some View {
        VStack(spacing: 9) {
            Image(systemName: emptyIconName)
                .font(.system(size: 34, weight: .ultraLight))
                .foregroundColor(.secondary.opacity(0.7))
            Text(emptyTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.primary.opacity(0.85))
            Text(emptySubtitle)
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)

            if case .pinboard = appState.activeBoard, appState.searchQuery.isEmpty && !hasActiveFilters {
                Button {
                    appState.activeSheet = .createNew
                } label: {
                    Label("New Text Item", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 16)
    }

    private var emptyIconName: String {
        if !appState.searchQuery.isEmpty || hasActiveFilters {
            return "magnifyingglass"
        }
        if case .pinboard = appState.activeBoard {
            return "pin.slash"
        }
        return "doc.on.clipboard"
    }

    private var emptyTitle: String {
        if !appState.searchQuery.isEmpty || hasActiveFilters {
            return "Nothing found"
        }
        if case .pinboard = appState.activeBoard {
            return "Pinboard is empty"
        }
        return "History is empty"
    }

    private var emptySubtitle: String {
        if !appState.searchQuery.isEmpty || hasActiveFilters {
            return "Try a different query or clear active filters."
        }
        if case .pinboard = appState.activeBoard {
            return "Drag cards onto this pinboard tab to keep them forever."
        }
        return "Copy text, links, images, colors, or files from any app."
    }

    // MARK: - Floating Multi-Select Glass Pill

    private var multiSelectFloatingBar: some View {
        HStack(spacing: 10) {
            Text("\(appState.selectedItemIDs.count) Selected")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary)

            Divider().frame(height: 14)

            Button("Paste") {
                appState.pasteSelected()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button("Plain Text") {
                appState.pasteSelected(forcePlainText: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Delete") {
                appState.deleteItems(appState.selectedItemIDs)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                appState.selectedItemIDs = appState.focusedItemID.map { [$0] } ?? []
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
        )
    }
}

extension Notification.Name {
    static let focusPasteFlowSearch = Notification.Name("com.pasteflow.focusSearch")
}

// MARK: - Paste.app-style Interactive Pinboard Tab (Inline Rename, Color Picker Popover, Context Menu)

private struct PinboardTabPillView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    let board: Pinboard
    let isActive: Bool
    let isEditing: Bool
    let isDropTarget: Bool
    let boardNamespace: Namespace.ID

    @State private var draftName: String = ""
    @State private var isHovered: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(board.color.swiftUIColor)
                .frame(width: 8, height: 8)

            if isEditing {
                InlinePinboardTextField(
                    initialText: board.name,
                    onCommit: { newName in
                        appState.renamePinboard(id: board.id, name: newName)
                        if appState.editingPinboardID == board.id {
                            appState.editingPinboardID = nil
                        }
                    },
                    onCancel: {
                        if appState.editingPinboardID == board.id {
                            appState.editingPinboardID = nil
                        }
                    }
                )
                .frame(width: 96, height: 18)
            } else {
                Text(board.name)
                    .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
                    .foregroundColor(isActive ? .primary : .primary.opacity(0.75))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background {
            if isEditing {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.88))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                    )
            } else if isDropTarget {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(board.color.swiftUIColor.opacity(0.25))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(board.color.swiftUIColor, lineWidth: 1.5))
            } else if isActive {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.085))
                    .matchedGeometryEffect(id: "activeBoardPill", in: boardNamespace)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045))
            }
        }
        .scaleEffect(isDropTarget ? 1.07 : 1.0)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2) {
            appState.selectBoard(.pinboard(board.id))
            draftName = board.name
            appState.editingPinboardID = board.id
        }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                if !isEditing {
                    appState.editingPinboardID = nil
                    appState.selectBoard(.pinboard(board.id))
                }
            }
        )
        // Exact Paste.app native NSMenu with embedded 8-dot color picker row on right-click!
        .overlay(
            PinboardRightClickMenuBridge(
                selectedColor: board.color,
                onRename: {
                    appState.selectBoard(.pinboard(board.id))
                    draftName = board.name
                    appState.editingPinboardID = board.id
                },
                onNewTextItem: {
                    appState.selectBoard(.pinboard(board.id))
                    appState.activeSheet = .createNew
                },
                onDelete: {
                    appState.requestDeletePinboard(id: board.id)
                },
                onSelectColor: { color in
                    appState.setPinboardColor(id: board.id, color: color)
                }
            )
        )
    }

    private func commitRename() {
        appState.renamePinboard(id: board.id, name: draftName)
        if appState.editingPinboardID == board.id {
            appState.editingPinboardID = nil
        }
    }
}

// MARK: - Reliable AppKit Inline TextField (Guaranteed instant focus + Select-All inside nonactivatingPanel!)

private struct InlinePinboardTextField: NSViewRepresentable {
    let initialText: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCommit: onCommit, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField(string: initialText)
        tf.placeholderString = "Untitled"
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        tf.lineBreakMode = .byTruncatingTail
        tf.usesSingleLineMode = true
        tf.delegate = context.coordinator

        // Reliably focus & select all text on the next runloop turn inside our nonactivating OverlayPanel
        DispatchQueue.main.async { [weak tf] in
            guard let tf, let win = tf.window else { return }
            win.makeKey()
            win.makeFirstResponder(tf)
            tf.currentEditor()?.selectAll(nil)
        }
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onCommit: (String) -> Void
        var onCancel: () -> Void
        private var finished = false

        init(onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                guard !finished else { return true }
                finished = true
                onCommit(control.stringValue)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !finished else { return true }
                finished = true
                onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !finished, let tf = obj.object as? NSTextField else { return }
            finished = true
            onCommit(tf.stringValue)
        }
    }
}

// MARK: - Native NSMenu Right-Click Bridge with Embedded Paste.app 8-Dot Color Row

private struct PinboardRightClickMenuBridge: NSViewRepresentable {
    let selectedColor: PinboardColor
    let onRename: () -> Void
    let onNewTextItem: () -> Void
    let onDelete: () -> Void
    let onSelectColor: (PinboardColor) -> Void

    func makeNSView(context: Context) -> PinboardRightClickView {
        let view = PinboardRightClickView()
        updateCallbacks(view)
        return view
    }

    func updateNSView(_ nsView: PinboardRightClickView, context: Context) {
        updateCallbacks(nsView)
    }

    private func updateCallbacks(_ view: PinboardRightClickView) {
        view.selectedColor = selectedColor
        view.onRename = onRename
        view.onNewTextItem = onNewTextItem
        view.onDelete = onDelete
        view.onSelectColor = onSelectColor
    }
}

private final class PinboardRightClickView: NSView {
    var selectedColor: PinboardColor = .blue
    var onRename: (() -> Void)?
    var onNewTextItem: (() -> Void)?
    var onDelete: (() -> Void)?
    var onSelectColor: ((PinboardColor) -> Void)?

    /// Transparent to all left-clicks, double-clicks, hovers, and drags; intercepts ONLY right-click / Ctrl-click!
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        let isRightClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isRightClick else { return nil }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            showPinboardMenu(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        showPinboardMenu(with: event)
    }

    private func showPinboardMenu(with event: NSEvent) {
        let menu = NSMenu()

        let renameItem = NSMenuItem(title: "Rename", action: #selector(handleRename), keyEquivalent: "")
        renameItem.target = self
        menu.addItem(renameItem)

        let newItem = NSMenuItem(title: "New Text Item", action: #selector(handleNewTextItem), keyEquivalent: "")
        newItem.target = self
        menu.addItem(newItem)

        let deleteItem = NSMenuItem(title: "Delete", action: #selector(handleDelete), keyEquivalent: "")
        deleteItem.target = self
        menu.addItem(deleteItem)

        menu.addItem(.separator())

        // Embedded 8-dot horizontal color row (pure AppKit NSView -> 100% reliable clicks inside NSMenu tracking!)
        let colorMenuItem = NSMenuItem()
        let colorStrip = PinboardColorStripNSView(
            selectedColor: selectedColor,
            onPick: { [weak self, weak menu] color in
                self?.onSelectColor?(color)
                menu?.cancelTracking()
            }
        )
        colorMenuItem.view = colorStrip
        menu.addItem(colorMenuItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func handleRename() { onRename?() }
    @objc private func handleNewTextItem() { onNewTextItem?() }
    @objc private func handleDelete() { onDelete?() }
}

private final class PinboardColorStripNSView: NSView {
    private let orderedColors: [PinboardColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .pink, .gray
    ]
    private let selectedColor: PinboardColor
    private let onPick: (PinboardColor) -> Void
    private var hoveredIndex: Int? = nil

    private let dotDiameter: CGFloat = 15
    private let slotWidth: CGFloat = 25
    private let horizontalInset: CGFloat = 12

    init(selectedColor: PinboardColor, onPick: @escaping (PinboardColor) -> Void) {
        self.selectedColor = selectedColor
        self.onPick = onPick
        let totalWidth = horizontalInset * 2 + CGFloat(orderedColors.count) * slotWidth
        super.init(frame: NSRect(x: 0, y: 0, width: totalWidth, height: 34))
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func dotCenter(at index: Int) -> CGPoint {
        CGPoint(
            x: horizontalInset + CGFloat(index) * slotWidth + slotWidth / 2,
            y: bounds.midY
        )
    }

    private func index(at point: CGPoint) -> Int? {
        for i in orderedColors.indices {
            let c = dotCenter(at: i)
            if hypot(point.x - c.x, point.y - c.y) <= slotWidth / 2 {
                return i
            }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let idx = index(at: p)
        if hoveredIndex != idx {
            hoveredIndex = idx
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredIndex != nil {
            hoveredIndex = nil
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let idx = index(at: p) {
            onPick(orderedColors[idx])
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        for (i, color) in orderedColors.enumerated() {
            let center = dotCenter(at: i)
            let isSelected = (color == selectedColor)
            let isHovered = (hoveredIndex == i)

            if isSelected {
                // Exact Paste.app thick white outer halo ring with soft shadow around selected color dot
                ctx.saveGState()
                let ringDiameter: CGFloat = 22
                let ringRect = CGRect(
                    x: center.x - ringDiameter / 2,
                    y: center.y - ringDiameter / 2,
                    width: ringDiameter,
                    height: ringDiameter
                )
                ctx.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 2.0, color: NSColor.black.withAlphaComponent(0.22).cgColor)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: ringRect)
                ctx.restoreGState()
            }

            let d: CGFloat = isHovered ? dotDiameter + 2 : dotDiameter
            let dotRect = CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d)
            ctx.setFillColor(NSColor(color.swiftUIColor).cgColor)
            ctx.fillEllipse(in: dotRect)
        }
    }
}
