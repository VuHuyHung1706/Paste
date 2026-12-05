import Foundation
import SwiftUI
import AppKit

enum ActiveBoard: Equatable, Hashable {
    case history
    case pinboard(UUID)
}

enum PasteStackOrder: String, CaseIterable {
    case fifo = "In Order (FIFO)"
    case lifo = "Reverse (LIFO)"
}

enum ActiveSheet: Identifiable, Equatable {
    case preview(UUID)
    case edit(UUID)
    case createNew
    case renameItem(UUID)
    case createPinboard
    case editPinboard(UUID)

    var id: String {
        switch self {
        case .preview(let id): return "preview-\(id)"
        case .edit(let id): return "edit-\(id)"
        case .createNew: return "create-new"
        case .renameItem(let id): return "rename-\(id)"
        case .createPinboard: return "create-pinboard"
        case .editPinboard(let id): return "edit-pinboard-\(id)"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var items: [ClipboardItem] = []
    @Published var pinboards: [Pinboard] = []
    @Published var settings: AppSettings = AppSettings()

    // Navigation & Filtering
    @Published var activeBoard: ActiveBoard = .history
    @Published var searchQuery: String = ""
    @Published var selectedTypeFilter: ClipboardItemType? = nil
    @Published var selectedAppFilter: String? = nil

    // Selection (supports single & multi-select)
    @Published var selectedItemIDs: [UUID] = []
    @Published var focusedItemID: UUID? = nil
    /// Only updated on keyboard arrow navigation or programmatic reset (NEVER on mouse click!),
    /// so clicking a card on the left/right never shifts it out from under the cursor during a double-click.
    @Published var scrollToItemID: UUID? = nil
    /// Incremented offscreen after MRU reorder so LazyHStack starts with a 100% clean x=0 layout (zero overlap or clipped card #1).
    @Published var stripResetTick: Int = 0

    // Mode toggles
    @Published var plainTextModeTemporary: Bool = false
    /// Non-@Published intentionally so opening/closing the drawer triggers ZERO SwiftUI view diffs on frame 0!
    var isDrawerVisible: Bool = false
    @Published var activeSheet: ActiveSheet? = nil
    @Published var isCommandKeyHeld: Bool = false
    @Published var pastingItemIDs: Set<UUID> = []
    @Published var deletingItemIDs: Set<UUID> = []
    @Published var boardTransitionDirection: Int = 1
    @Published var isSearchExpanded: Bool = false
    @Published var isAccessibilityTrusted: Bool = PasteEngine.isAccessibilityTrusted(prompt: false)

    // Pinboard inline editing & confirmation
    @Published var editingPinboardID: UUID? = nil
    @Published var pendingDeletePinboardID: UUID? = nil
    @Published var timeRefreshMinute: Int = Int(Date().timeIntervalSinceReferenceDate / 60)

    // Active drag tracking (so external drops into Finder/Notes/Chrome carry real content,
    // while internal drops onto Pinboards / "+" know the exact card(s) or Pinboard!)
    var draggingCardIDs: [UUID] = []
    var draggingPinboardID: UUID? = nil
    /// True while an item is being dragged out of the Paste Stack panel (so the Stack ignores its own drags).
    var draggingFromStack: Bool = false

    // Pause recording
    @Published var isPaused: Bool = false
    @Published var pausedUntil: Date? = nil
    private var pauseTimer: Timer?

    // Paste Stack
    @Published var isPasteStackActive: Bool = false
    @Published var pasteStackItemIDs: [UUID] = []
    @Published var pasteStackOrder: PasteStackOrder = .fifo

    // Toast notification banner inside drawer
    @Published var toastMessage: String? = nil
    private var toastWorkItem: DispatchWorkItem?

    // Tracking previously active app for Direct Paste
    var previousApp: NSRunningApplication?

    // Callbacks wired by AppDelegate
    var onDrawerVisibilityChanged: ((Bool) -> Void)?
    var onPasteStackVisibilityChanged: ((Bool) -> Void)?
    var onSettingsChanged: ((AppSettings) -> Void)?
    var onOpenSettingsWindow: (() -> Void)?
    var onItemCopiedFeedback: (() -> Void)?
    var onPauseStateChanged: ((Bool) -> Void)?
    var onResetHorizontalScroll: (() -> Void)?

    /// Pending MRU items to bump to #1 as soon as slideOut completes (or immediately if reopened early).
    private var pendingBumpItems: [ClipboardItem] = []

    let monitor = ClipboardMonitor()

    init() {
        let store = StorageManager.shared.loadStore()
        self.items = store.items
        self.pinboards = store.pinboards
        self.settings = store.settings

        pruneExpiredHistory(save: false)
        setupMonitor()
    }

    private func setupMonitor() {
        monitor.settingsProvider = { [weak self] in self?.settings ?? AppSettings() }
        monitor.isPausedProvider = { [weak self] in self?.isPaused ?? false }
        monitor.onItemCaptured = { [weak self] captured in
            self?.handleCapturedItem(captured)
        }
        monitor.start()
    }

    // MARK: - Persistence

    func persist() {
        let store = PersistedStore(items: items, pinboards: pinboards, settings: settings)
        StorageManager.shared.saveStore(store)
    }

    // MARK: - Filtered & Visible Items

    var availableSourceApps: [String] {
        let names = Set(items.compactMap { $0.sourceAppName }.filter { !$0.isEmpty })
        return names.sorted()
    }

    var filteredItems: [ClipboardItem] {
        // 1. Board filter
        var list: [ClipboardItem]
        switch activeBoard {
        case .history:
            list = items.filter { $0.inHistory }
        case .pinboard(let boardID):
            list = items.filter { $0.pinboardIDs.contains(boardID) }
        }

        // 2. Type filter chip
        if let typeFilter = selectedTypeFilter {
            list = list.filter { $0.type == typeFilter }
        }

        // 3. App filter chip
        if let appFilter = selectedAppFilter {
            list = list.filter { $0.sourceAppName == appFilter }
        }

        // 4. Power Search (supports natural multi-token search across text, title, type name, app name, host, color!)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            let tokens = q.lowercased().split(separator: " ").map(String.init)
            list = list.filter { item in
                let haystack = [
                    item.customTitle ?? "",
                    item.text ?? "",
                    item.type.displayName,
                    item.sourceAppName ?? "",
                    item.linkMetadata?.title ?? "",
                    item.linkMetadata?.host ?? "",
                    item.colorHex ?? "",
                    (item.filePaths ?? []).joined(separator: " ")
                ].joined(separator: " ").lowercased()

                return tokens.allSatisfy { haystack.contains($0) }
            }
        }

        return list.sorted { $0.updatedAt > $1.updatedAt }
    }

    var effectivePlainTextMode: Bool {
        settings.alwaysPasteAsPlainText || plainTextModeTemporary
    }

    var pasteStackItems: [ClipboardItem] {
        pasteStackItemIDs.compactMap { id in items.first(where: { $0.id == id }) }
    }

    // MARK: - Clipboard Capture

    func handleCapturedItem(_ captured: ClipboardItem) {
        SoundManager.shared.playCopy(enabled: settings.soundEffectsEnabled)
        onItemCopiedFeedback?()

        var insertedID = captured.id

        // Deduplicate by contentHash: bump existing item to top
        if let idx = items.firstIndex(where: { $0.contentHash == captured.contentHash }) {
            items[idx].updatedAt = Date()
            items[idx].inHistory = true
            items[idx].sourceAppName = captured.sourceAppName ?? items[idx].sourceAppName
            items[idx].sourceAppBundleID = captured.sourceAppBundleID ?? items[idx].sourceAppBundleID
            items[idx].headerColorHex = captured.headerColorHex ?? items[idx].headerColorHex
            if let rtf = captured.rtfData { items[idx].rtfData = rtf }
            if let html = captured.htmlString { items[idx].htmlString = html }
            insertedID = items[idx].id
            let item = items.remove(at: idx)
            items.insert(item, at: 0)
        } else {
            items.insert(captured, at: 0)

            // Fetch link preview metadata asynchronously if enabled
            if captured.type == .link, settings.generateLinkPreviews, let urlStr = captured.text {
                let itemID = captured.id
                Task {
                    if let meta = await StorageManager.shared.fetchLinkMetadata(for: urlStr) {
                        await MainActor.run {
                            if let i = self.items.firstIndex(where: { $0.id == itemID }) {
                                self.items[i].linkMetadata = meta
                                self.persist()
                            }
                        }
                    }
                }
            }
        }

        // If Paste Stack is open, automatically enqueue newly copied items!
        if isPasteStackActive {
            pasteStackItemIDs.append(insertedID)
        }

        // Pre-focus the newest item while the drawer is hidden so opening the drawer needs ZERO SwiftUI re-layout!
        if !isDrawerVisible && activeBoard == .history && searchQuery.isEmpty && selectedTypeFilter == nil && selectedAppFilter == nil {
            focusedItemID = insertedID
            selectedItemIDs = [insertedID]
            onResetHorizontalScroll?()
        }

        pruneExpiredHistory(save: false)
        persist()
    }

    // MARK: - Drawer Control

    func refreshAccessibilityStatus() {
        Task {
            let trusted = await Task.detached(priority: .utility) {
                AXIsProcessTrusted()
            }.value
            if self.isAccessibilityTrusted != trusted {
                self.isAccessibilityTrusted = trusted
            }
        }
    }

    func flushPendingBumpIfNeeded() {
        guard !pendingBumpItems.isEmpty else { return }
        let itemsToBump = pendingBumpItems
        pendingBumpItems = []
        if !pastingItemIDs.isEmpty { pastingItemIDs.removeAll() }
        bumpItemsToTop(itemsToBump, animated: false)
        stripResetTick += 1
        onResetHorizontalScroll?()
    }

    func showDrawer() {
        if !isDrawerVisible {
            // If a paste just finished/was mid-slideOut, commit its MRU reorder & x=0 scroll BEFORE sliding in
            flushPendingBumpIfNeeded()

            if let front = NSWorkspace.shared.frontmostApplication,
               front.bundleIdentifier != Bundle.main.bundleIdentifier {
                previousApp = front
            }
            if !pastingItemIDs.isEmpty { pastingItemIDs.removeAll() }
            draggingCardIDs = []
            draggingPinboardID = nil
            draggingFromStack = false
            let cmd = NSEvent.modifierFlags.contains(.command)
            if isCommandKeyHeld != cmd { isCommandKeyHeld = cmd }
            // Reset focus silently only if needed (avoid triggering competing animations during slide-in)
            if searchQuery.isEmpty && selectedTypeFilter == nil && selectedAppFilter == nil {
                let firstID = filteredItems.first?.id
                if focusedItemID != firstID { focusedItemID = firstID }
                let targetSel = firstID.map { [$0] } ?? []
                if selectedItemIDs != targetSel { selectedItemIDs = targetSel }
            } else {
                ensureValidFocus()
            }
            isDrawerVisible = true
            onDrawerVisibilityChanged?(true)
            refreshAccessibilityStatus()
            // Refresh relative timestamps ("now" -> "1 minute ago") AFTER slide-in finishes so slide stays 120fps!
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.isDrawerVisible else { return }
                let nowMin = Int(Date().timeIntervalSinceReferenceDate / 60)
                if self.timeRefreshMinute != nowMin {
                    self.timeRefreshMinute = nowMin
                }
            }
        }
    }

    func hideDrawer() {
        if isDrawerVisible {
            isDrawerVisible = false
            draggingCardIDs = []
            draggingPinboardID = nil
            draggingFromStack = false
            // Only mutate @Published properties if they actually changed — avoids triggering a SwiftUI re-render during slideOut!
            if activeSheet != nil { activeSheet = nil }
            if editingPinboardID != nil { editingPinboardID = nil }
            if pendingDeletePinboardID != nil { pendingDeletePinboardID = nil }
            if plainTextModeTemporary { plainTextModeTemporary = false }
            if isCommandKeyHeld { isCommandKeyHeld = false }
            if isSearchExpanded && searchQuery.isEmpty && selectedTypeFilter == nil && selectedAppFilter == nil {
                isSearchExpanded = false
            }
            onDrawerVisibilityChanged?(false)
        }
    }

    func toggleDrawer() {
        if isDrawerVisible {
            hideDrawer()
        } else {
            showDrawer()
        }
    }

    // MARK: - Paste Stack Control

    func togglePasteStack() {
        isPasteStackActive.toggle()
        if isPasteStackActive { refreshAccessibilityStatus() }
        onPasteStackVisibilityChanged?(isPasteStackActive)
    }

    /// Used by the ⌘V shortcut while the Stack is open: takes the next item off the Stack
    /// (respecting FIFO / LIFO) and puts it on the clipboard. Returns false if the Stack was empty.
    @discardableResult
    func preparePasteNextFromStack() -> Bool {
        while !pasteStackItemIDs.isEmpty {
            let targetID = pasteStackOrder == .fifo ? pasteStackItemIDs[0] : pasteStackItemIDs[pasteStackItemIDs.count - 1]
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                if pasteStackOrder == .fifo {
                    _ = pasteStackItemIDs.removeFirst()
                } else {
                    _ = pasteStackItemIDs.removeLast()
                }
            }
            guard let item = items.first(where: { $0.id == targetID }) else { continue }
            PasteEngine.shared.copyToPasteboard(items: [item], asPlainText: effectivePlainTextMode, monitor: monitor)
            SoundManager.shared.playPaste(enabled: settings.soundEffectsEnabled)
            bumpItemsToTop([item], animated: false)
            return true
        }
        return false
    }

    func addToPasteStack(_ item: ClipboardItem) {
        addToPasteStack(ids: [item.id])
    }

    /// Appends items (in the given order) to the Paste Stack and opens the Stack panel if needed.
    func addToPasteStack(ids: [UUID]) {
        let valid = ids.filter { id in items.contains(where: { $0.id == id }) }
        guard !valid.isEmpty else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            pasteStackItemIDs.append(contentsOf: valid)
        }
        if !isPasteStackActive {
            isPasteStackActive = true
            onPasteStackVisibilityChanged?(true)
        }
        showToast(valid.count == 1 ? "Added to Paste Stack" : "Added \(valid.count) items to Paste Stack")
    }

    func pasteNextFromStack() {
        guard !pasteStackItemIDs.isEmpty else { return }
        let targetID: UUID
        switch pasteStackOrder {
        case .fifo:
            targetID = pasteStackItemIDs.removeFirst()
        case .lifo:
            targetID = pasteStackItemIDs.removeLast()
        }
        guard let item = items.first(where: { $0.id == targetID }) else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }
        PasteEngine.shared.copyToPasteboard(items: [item], asPlainText: effectivePlainTextMode, monitor: monitor)
        SoundManager.shared.playPaste(enabled: settings.soundEffectsEnabled)
        bumpItemsToTop([item], animated: false)
        PasteEngine.shared.triggerDirectPaste(targetApp: previousApp, settings: settings)
    }

    func removeFromPasteStack(at index: Int) {
        guard pasteStackItemIDs.indices.contains(index) else { return }
        pasteStackItemIDs.remove(at: index)
    }

    func movePasteStackItem(from index: Int, by delta: Int) {
        let dest = index + delta
        guard pasteStackItemIDs.indices.contains(index), pasteStackItemIDs.indices.contains(dest) else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
            let id = pasteStackItemIDs.remove(at: index)
            pasteStackItemIDs.insert(id, at: dest)
        }
    }

    func pasteSpecificFromStack(at index: Int) {
        guard pasteStackItemIDs.indices.contains(index) else { return }
        let targetID = pasteStackItemIDs.remove(at: index)
        guard let item = items.first(where: { $0.id == targetID }) else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }
        PasteEngine.shared.copyToPasteboard(items: [item], asPlainText: effectivePlainTextMode, monitor: monitor)
        SoundManager.shared.playPaste(enabled: settings.soundEffectsEnabled)
        bumpItemsToTop([item], animated: false)
        PasteEngine.shared.triggerDirectPaste(targetApp: previousApp, settings: settings)
    }

    func clearPasteStack() {
        pasteStackItemIDs.removeAll()
    }

    // MARK: - Paste & Copy Actions

    /// Moves recently used/pasted item(s) to the front (MRU order) and persists.
    private func bumpItemsToTop(_ targetItems: [ClipboardItem], animated: Bool) {
        guard !targetItems.isEmpty else { return }
        let now = Date()
        let mutate = {
            // Iterate in reverse so the first selected item ends up at index 0 with the newest timestamp
            for (offset, target) in targetItems.enumerated().reversed() {
                if let idx = self.items.firstIndex(where: { $0.id == target.id }) {
                    var moved = self.items.remove(at: idx)
                    moved.updatedAt = now.addingTimeInterval(-Double(offset) * 0.001)
                    self.items.insert(moved, at: 0)
                }
            }
            if let first = targetItems.first {
                self.focusedItemID = first.id
                self.selectedItemIDs = [first.id]
            }
        }
        if animated {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                mutate()
            }
            onResetHorizontalScroll?()
        } else {
            mutate()
        }
        persist()
    }

    func pasteItems(_ targetItems: [ClipboardItem], forcePlainText: Bool = false, copyOnly: Bool = false) {
        guard !targetItems.isEmpty else { return }
        let usePlain = forcePlainText || effectivePlainTextMode
        PasteEngine.shared.copyToPasteboard(items: targetItems, asPlainText: usePlain, monitor: monitor)
        SoundManager.shared.playPaste(enabled: settings.soundEffectsEnabled)

        if copyOnly {
            bumpItemsToTop(targetItems, animated: true)
            showToast(usePlain ? "Copied as Plain Text" : "Copied to Clipboard")
            return
        }

        let targetApp = previousApp
        let needsAccessibilityHint = (settings.pasteMode == .toActiveApp && !isAccessibilityTrusted)
        if needsAccessibilityHint {
            showToast("Copied — Enable Direct Paste in Settings")
        }
        // Queue MRU bump to run cleanly right after slideOut orders the window out (zero overlap / zero jump!)
        pendingBumpItems = targetItems

        // Tactile Paste.app pop-up card pulse right before sliding drawer down
        withAnimation(.spring(response: 0.16, dampingFraction: 0.7)) {
            pastingItemIDs = Set(targetItems.map(\.id))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.085) { [weak self] in
            guard let self else { return }
            self.hideDrawer()
            PasteEngine.shared.triggerDirectPaste(targetApp: targetApp, settings: self.settings)
        }
    }

    func pasteSelected(forcePlainText: Bool = false) {
        let visible = filteredItems
        let chosen: [ClipboardItem]
        if !selectedItemIDs.isEmpty {
            chosen = visible.filter { selectedItemIDs.contains($0.id) }
        } else if let focused = focusedItemID, let item = visible.first(where: { $0.id == focused }) {
            chosen = [item]
        } else if let first = visible.first {
            chosen = [first]
        } else {
            return
        }
        pasteItems(chosen, forcePlainText: forcePlainText)
    }

    func quickPaste(index: Int, forcePlainText: Bool = false) {
        let visible = filteredItems
        guard index >= 0 && index < visible.count else { return }
        pasteItems([visible[index]], forcePlainText: forcePlainText)
    }

    // MARK: - Selection & Keyboard Navigation

    func ensureValidFocus() {
        let visible = filteredItems
        if let focused = focusedItemID, visible.contains(where: { $0.id == focused }) {
            return
        }
        focusedItemID = visible.first?.id
        if let f = focusedItemID {
            selectedItemIDs = [f]
        } else {
            selectedItemIDs = []
        }
    }

    func selectItem(_ item: ClipboardItem, extending: Bool, toggling: Bool) {
        let visible = filteredItems
        if toggling {
            if let idx = selectedItemIDs.firstIndex(of: item.id) {
                selectedItemIDs.remove(at: idx)
            } else {
                selectedItemIDs.append(item.id)
            }
            focusedItemID = item.id
        } else if extending,
                  let anchorID = focusedItemID,
                  let aIdx = visible.firstIndex(where: { $0.id == anchorID }),
                  let bIdx = visible.firstIndex(where: { $0.id == item.id }) {
            let range = min(aIdx, bIdx)...max(aIdx, bIdx)
            selectedItemIDs = visible[range].map(\.id)
            focusedItemID = item.id
        } else {
            selectedItemIDs = [item.id]
            focusedItemID = item.id
        }
    }

    func moveSelection(by delta: Int) {
        let visible = filteredItems
        guard !visible.isEmpty else { return }
        let currentIndex = focusedItemID.flatMap { id in visible.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIndex = max(0, min(visible.count - 1, currentIndex + delta))
        let nextItem = visible[nextIndex]
        focusedItemID = nextItem.id
        selectedItemIDs = [nextItem.id]
        scrollToItemID = nextItem.id
    }

    func switchPinboard(delta: Int) {
        var boards: [ActiveBoard] = [.history]
        boards.append(contentsOf: pinboards.map { .pinboard($0.id) })
        guard let idx = boards.firstIndex(of: activeBoard) else {
            activeBoard = .history
            return
        }
        boardTransitionDirection = delta >= 0 ? 1 : -1
        let nextIdx = (idx + delta + boards.count) % boards.count
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            activeBoard = boards[nextIdx]
        }
        ensureValidFocus()
    }

    func selectBoard(_ board: ActiveBoard) {
        var boards: [ActiveBoard] = [.history]
        boards.append(contentsOf: pinboards.map { .pinboard($0.id) })
        let oldIdx = boards.firstIndex(of: activeBoard) ?? 0
        let newIdx = boards.firstIndex(of: board) ?? 0
        boardTransitionDirection = newIdx >= oldIdx ? 1 : -1
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            activeBoard = board
        }
        ensureValidFocus()
    }

    // MARK: - Item CRUD & Pinning

    func createTextItem(title: String?, text: String) {
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        var targetPinboards: [UUID] = []
        var inHistory = true
        if case .pinboard(let bid) = activeBoard {
            targetPinboards = [bid]
            inHistory = false
        }
        let item = ClipboardItem(
            type: .text,
            customTitle: (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil,
            text: text,
            sourceAppName: "PasteFlow",
            sourceAppBundleID: Bundle.main.bundleIdentifier ?? "com.pasteflow.app",
            headerColorHex: "#4A90E2",
            pinboardIDs: targetPinboards,
            inHistory: inHistory,
            contentHash: StorageManager.shared.sha256("custom:\(UUID().uuidString):\(text)")
        )
        items.insert(item, at: 0)
        focusedItemID = item.id
        selectedItemIDs = [item.id]
        persist()
        showToast("Created text item")
    }

    func updateItemText(id: UUID, newText: String, newTitle: String?, rtfData: Data? = nil) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let textChanged = items[idx].text != newText
        items[idx].text = newText
        items[idx].rtfData = rtfData
        items[idx].htmlString = nil
        if textChanged {
            // Same fingerprint formula as ClipboardMonitor: copying the ORIGINAL text again now creates
            // a fresh item instead of merging into (and pasting) this edited one.
            items[idx].contentHash = StorageManager.shared.sha256("text:" + newText)
        }
        if let t = newTitle?.trimmingCharacters(in: .whitespacesAndNewlines) {
            items[idx].customTitle = t.isEmpty ? nil : t
        }
        items[idx].updatedAt = Date()
        persist()
        showToast("Saved changes")
    }

    func renameItem(id: UUID, newTitle: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        items[idx].customTitle = trimmed.isEmpty ? nil : trimmed
        persist()
    }

    func updateItemImage(id: UUID, newImage: NSImage) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              let saved = StorageManager.shared.saveImage(newImage) else {
            return
        }
        let oldFileName = items[idx].imageFileName
        items[idx].imageFileName = saved.fileName
        items[idx].imageWidth = saved.width
        items[idx].imageHeight = saved.height
        items[idx].imageByteSize = saved.byteSize
        items[idx].contentHash = "img:" + saved.hash
        items[idx].updatedAt = Date()
        if oldFileName != saved.fileName {
            StorageManager.shared.deleteAssetIfUnused(fileName: oldFileName, remainingItems: items)
        }
        persist()
        showToast("Image updated")
    }

    func duplicateItem(_ item: ClipboardItem) {
        var copy = item
        copy.id = UUID()
        copy.createdAt = Date()
        copy.updatedAt = Date()
        copy.contentHash = StorageManager.shared.sha256("dup:\(copy.id.uuidString):\(item.contentHash)")
        items.insert(copy, at: 0)
        persist()
        showToast("Duplicated item")
    }

    func pinItems(_ itemIDs: [UUID], to pinboardID: UUID) {
        var pinnedCount = 0
        for itemID in itemIDs {
            if let idx = items.firstIndex(where: { $0.id == itemID }),
               !items[idx].pinboardIDs.contains(pinboardID) {
                items[idx].pinboardIDs.append(pinboardID)
                pinnedCount += 1
            }
        }
        if pinnedCount > 0 {
            persist()
            if let name = pinboards.first(where: { $0.id == pinboardID })?.name {
                showToast(pinnedCount == 1 ? "Pinned to \(name)" : "Pinned \(pinnedCount) items to \(name)")
            }
        }
    }

    func pinItem(_ itemID: UUID, to pinboardID: UUID) {
        pinItems([itemID], to: pinboardID)
    }

    func unpinItem(_ itemID: UUID, from pinboardID: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].pinboardIDs.removeAll { $0 == pinboardID }
        // If item is neither in history nor in any pinboard, remove it cleanly
        if !items[idx].inHistory && items[idx].pinboardIDs.isEmpty {
            let removed = items.remove(at: idx)
            cleanupUnusedAssets(for: [removed])
        }
        persist()
    }

    private func assetFileNames(in item: ClipboardItem) -> [String] {
        var names: [String] = []
        if let f = item.imageFileName { names.append(f) }
        if let p = item.linkMetadata?.previewImageFileName { names.append(p) }
        return names
    }

    private func cleanupUnusedAssets(for removedItems: [ClipboardItem]) {
        for removed in removedItems {
            for asset in assetFileNames(in: removed) {
                StorageManager.shared.deleteAssetIfUnused(fileName: asset, remainingItems: items)
            }
        }
    }

    func deleteItems(_ ids: [UUID]) {
        let freshIDs = ids.filter { !deletingItemIDs.contains($0) }
        guard !freshIDs.isEmpty else { return }

        // Remember current visible slot index so focus stays cleanly on the next card that slides in!
        let visibleBefore = filteredItems
        let firstDeletedSlot = visibleBefore.firstIndex(where: { freshIDs.contains($0.id) }) ?? 0

        // Phase 1: Crisp Paste.app shrink & vanish right in place (works 100% reliably inside LazyHStack)
        withAnimation(.easeIn(duration: 0.14)) {
            deletingItemIDs.formUnion(freshIDs)
        }

        // Phase 2: Remove items with smooth spring so all cards to the right glide left to close the gap
        let boardSnapshot = activeBoard
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
            guard let self else { return }
            let idSet = Set(freshIDs)
            var removedItems: [ClipboardItem] = []

            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                switch boardSnapshot {
                case .history:
                    for i in self.items.indices.reversed() {
                        if idSet.contains(self.items[i].id) {
                            if self.items[i].isPinned {
                                self.items[i].inHistory = false
                            } else {
                                removedItems.append(self.items.remove(at: i))
                            }
                        }
                    }
                case .pinboard(let bid):
                    for i in self.items.indices.reversed() {
                        if idSet.contains(self.items[i].id) {
                            self.items[i].pinboardIDs.removeAll { $0 == bid }
                            if !self.items[i].inHistory && self.items[i].pinboardIDs.isEmpty {
                                removedItems.append(self.items.remove(at: i))
                            }
                        }
                    }
                }

                self.deletingItemIDs.subtract(idSet)
                let validIDs = Set(self.items.map(\.id))
                self.pasteStackItemIDs.removeAll { !validIDs.contains($0) }

                // Keep focus on the card sliding into the deleted slot (exact Paste.app behavior!)
                let visibleAfter = self.filteredItems
                if !visibleAfter.isEmpty {
                    let targetSlot = min(firstDeletedSlot, visibleAfter.count - 1)
                    let nextItem = visibleAfter[targetSlot]
                    self.focusedItemID = nextItem.id
                    self.selectedItemIDs = [nextItem.id]
                } else {
                    self.focusedItemID = nil
                    self.selectedItemIDs = []
                }
            }

            self.cleanupUnusedAssets(for: removedItems)
            self.persist()
        }
    }

    func eraseHistory() {
        var removedItems: [ClipboardItem] = []
        for i in items.indices.reversed() {
            if items[i].isPinned {
                items[i].inHistory = false
            } else {
                removedItems.append(items.remove(at: i))
            }
        }
        cleanupUnusedAssets(for: removedItems)
        let validIDs = Set(items.map(\.id))
        pasteStackItemIDs.removeAll { !validIDs.contains($0) }
        selectedItemIDs.removeAll()
        ensureValidFocus()
        persist()
        showToast("Clipboard history erased")
    }

    func countHistoryItemsOlderThan(_ retention: HistoryRetention) -> Int {
        guard let maxAge = retention.timeInterval else { return 0 }
        let cutoff = Date().addingTimeInterval(-maxAge)
        return items.filter { $0.inHistory && !$0.isPinned && $0.updatedAt < cutoff }.count
    }

    func pruneExpiredHistory(save: Bool = true) {
        guard let maxAge = settings.historyRetention.timeInterval else { return }
        let cutoff = Date().addingTimeInterval(-maxAge)
        var removedItems: [ClipboardItem] = []

        for i in items.indices.reversed() {
            if items[i].inHistory && items[i].updatedAt < cutoff {
                if items[i].isPinned {
                    items[i].inHistory = false
                } else {
                    removedItems.append(items.remove(at: i))
                }
            }
        }
        if !removedItems.isEmpty {
            cleanupUnusedAssets(for: removedItems)
            let validIDs = Set(items.map(\.id))
            pasteStackItemIDs.removeAll { !validIDs.contains($0) }
            if save { persist() }
        }
    }

    // MARK: - Pinboards CRUD

    /// Smart Paste.app-style inline Pinboard creation:
    /// - Picks an unused color first (never duplicates the adjacent Pinboard color)
    /// - Optionally pins item(s) immediately into the newly created Pinboard (e.g. from card "Pin to -> Create Pinboard" or dragging onto "+")
    /// - Switches directly to the new Pinboard and activates inline rename right on the tab bar
    @discardableResult
    func createUntitledPinboardInline(pinning itemIDs: [UUID] = []) -> Pinboard {
        let palette: [PinboardColor] = [.blue, .purple, .orange, .green, .red, .pink, .yellow, .gray]
        let used = Set(pinboards.map(\.color))
        let lastColor = pinboards.last?.color
        let smartColor = palette.first(where: { !used.contains($0) })
            ?? palette.first(where: { $0 != lastColor })
            ?? .blue

        let board = Pinboard(name: "Untitled", color: smartColor)
        withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
            pinboards.append(board)
            for id in itemIDs {
                if let idx = items.firstIndex(where: { $0.id == id }),
                   !items[idx].pinboardIDs.contains(board.id) {
                    items[idx].pinboardIDs.append(board.id)
                }
            }
            activeBoard = .pinboard(board.id)
        }
        editingPinboardID = board.id
        ensureValidFocus()
        persist()
        if !itemIDs.isEmpty {
            showToast(itemIDs.count == 1 ? "Pinned to new Pinboard" : "Pinned \(itemIDs.count) items to new Pinboard")
        }
        return board
    }

    func createPinboard(name: String, color: PinboardColor) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let board = Pinboard(name: trimmed, color: color)
        pinboards.append(board)
        activeBoard = .pinboard(board.id)
        ensureValidFocus()
        persist()
    }

    func updatePinboard(id: UUID, name: String, color: PinboardColor) {
        guard let idx = pinboards.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        pinboards[idx].name = trimmed.isEmpty ? "Untitled" : trimmed
        pinboards[idx].color = color
        persist()
    }

    func renamePinboard(id: UUID, name: String) {
        guard let idx = pinboards.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        pinboards[idx].name = trimmed.isEmpty ? "Untitled" : trimmed
        persist()
    }

    func setPinboardColor(id: UUID, color: PinboardColor) {
        guard let idx = pinboards.firstIndex(where: { $0.id == id }) else { return }
        pinboards[idx].color = color
        persist()
    }

    func movePinboard(draggedID: UUID, toTargetID targetID: UUID) {
        guard draggedID != targetID,
              let fromIdx = pinboards.firstIndex(where: { $0.id == draggedID }),
              let toIdx = pinboards.firstIndex(where: { $0.id == targetID }) else {
            return
        }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
            let moved = pinboards.remove(at: fromIdx)
            pinboards.insert(moved, at: toIdx)
        }
        persist()
    }

    func itemCount(in pinboardID: UUID) -> Int {
        items.filter { $0.pinboardIDs.contains(pinboardID) }.count
    }

    func requestDeletePinboard(id: UUID) {
        if itemCount(in: id) > 0 {
            pendingDeletePinboardID = id
        } else {
            deletePinboard(id: id)
        }
    }

    func deletePinboard(id: UUID) {
        if editingPinboardID == id { editingPinboardID = nil }
        if pendingDeletePinboardID == id { pendingDeletePinboardID = nil }

        let oldIndex = pinboards.firstIndex(where: { $0.id == id })
        var removedItems: [ClipboardItem] = []

        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            pinboards.removeAll { $0.id == id }
            for i in items.indices.reversed() {
                items[i].pinboardIDs.removeAll { $0 == id }
                if !items[i].inHistory && items[i].pinboardIDs.isEmpty {
                    removedItems.append(items.remove(at: i))
                }
            }
            let validIDs = Set(items.map(\.id))
            pasteStackItemIDs.removeAll { !validIDs.contains($0) }
            if activeBoard == .pinboard(id) {
                boardTransitionDirection = -1
                if let oldIndex, !pinboards.isEmpty {
                    let fallback = pinboards[min(oldIndex, pinboards.count - 1)]
                    activeBoard = .pinboard(fallback.id)
                } else {
                    activeBoard = .history
                }
            }
            ensureValidFocus()
        }

        cleanupUnusedAssets(for: removedItems)
        persist()
    }

    // MARK: - Pause / Resume

    func pauseRecording(forMinutes minutes: Int? = nil) {
        pauseTimer?.invalidate()
        isPaused = true
        if let minutes {
            let until = Date().addingTimeInterval(TimeInterval(minutes * 60))
            pausedUntil = until
            pauseTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.resumeRecording()
                }
            }
        } else {
            pausedUntil = nil
        }
        onPauseStateChanged?(true)
    }

    func resumeRecording() {
        pauseTimer?.invalidate()
        pauseTimer = nil
        isPaused = false
        pausedUntil = nil
        onPauseStateChanged?(false)
    }

    // MARK: - Settings

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        pruneExpiredHistory(save: false)
        persist()
        onSettingsChanged?(settings)
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toastWorkItem?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            toastMessage = message
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeIn(duration: 0.25)) {
                self?.toastMessage = nil
            }
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}
