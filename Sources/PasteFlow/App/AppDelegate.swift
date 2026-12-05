import AppKit
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let appState = AppState()

    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var overlayPanel: OverlayPanel?
    private var pasteStackPanel: PasteStackPanel?
    private var settingsWindow: NSWindow?

    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var localFlagsMonitor: Any?
    private var localScrollMonitor: Any?
    private var localMouseMonitor: Any?
    private var localEditKeyMonitor: Any?
    private var copyPulseGeneration: Int = 0
    private var stackPasteHotkeyRegistered = false
    private var stackObservers = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(appState.settings.runInBackground ? .accessory : .regular)

        setupMainMenu()
        setupOverlayPanel()
        setupStatusBarItem()
        wireCallbacks()
        registerHotkeys()
        installLocalMonitors()
        observePasteStackShortcut()

        // Show drawer briefly on launch so the user sees PasteFlow immediately
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.appState.showDrawer()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        appState.showDrawer()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyManager.shared.unregisterAll()
        appState.monitor.stop()
        appState.persist()
        // Saves run on a background queue; make sure the last one hits disk before the process exits.
        StorageManager.shared.flushPendingSaves()
    }

    // MARK: - Main Menu & Text Editing Shortcuts

    /// Standard app + Edit menus. Shown only when "Run in background" is off, but they also give
    /// the Settings window the usual ⌘X / ⌘C / ⌘V / ⌘A / ⌘Z behaviour.
    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "PasteFlow")
        let settings = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit PasteFlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    /// The drawer is a non-activating panel, so the main menu never sees its key events.
    /// Route the standard editing shortcuts straight to whichever text field has focus
    /// (search box, New Text Item, Edit, Rename, Pinboard rename, Settings…).
    private static func editingAction(for event: NSEvent) -> Selector? {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        if mods == [.command, .shift], key == "z" { return Selector(("redo:")) }
        guard mods == .command else { return nil }
        switch key {
        case "x": return #selector(NSText.cut(_:))
        case "c": return #selector(NSText.copy(_:))
        case "v": return #selector(NSText.paste(_:))
        case "a": return #selector(NSText.selectAll(_:))
        case "z": return Selector(("undo:"))
        default: return nil
        }
    }

    // MARK: - Panels & Windows

    private func setupOverlayPanel() {
        let rootView = DrawerView().environmentObject(appState)
        let hosting = NSHostingView(rootView: rootView)
        let panel = OverlayPanel(contentView: hosting)
        panel.updateScreenSharingPrivacy(showDuringScreenSharing: appState.settings.showDuringScreenSharing)
        self.overlayPanel = panel
    }

    private func setupPasteStackPanel() {
        // The panel is created after the view, so the height callback reaches it through a weak reference.
        weak var panelRef: PasteStackPanel?
        let rootView = PasteStackView(onHeightChange: { height in
            panelRef?.fitContentHeight(height)
        })
        .environmentObject(appState)
        let hosting = NSHostingView(rootView: rootView)
        // The panel sizes itself from the reported height; keep the hosting view from adding size constraints.
        hosting.sizingOptions = []
        let panel = PasteStackPanel(contentView: hosting)
        panelRef = panel
        panel.sharingType = appState.settings.showDuringScreenSharing ? .readOnly : .none
        self.pasteStackPanel = panel
    }

    private func openSettingsWindow() {
        appState.hideDrawer()

        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingView(rootView: SettingsView().environmentObject(appState))
        hosting.safeAreaRegions = []
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 688, height: 668),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = ""
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.contentView = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = win
    }

    // MARK: - Menu Bar (with Paste-style Copy Animation & Paused Icon)

    private func setupStatusBarItem() {
        if !appState.settings.showInMenuBar {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
            return
        }

        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                button.target = self
                button.action = #selector(statusItemClicked(_:))
                button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            }
            statusItem = item
        }
        updateStatusIcon(symbol: appState.isPaused ? "pause.circle" : "doc.on.clipboard")
        statusItem?.button?.toolTip = "PasteFlow — Left-click to open, Right-click for menu"
        rebuildStatusMenu()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            appState.toggleDrawer()
            return
        }

        if event.type == .rightMouseDown || event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            rebuildStatusMenu()
            guard let statusItem, let menu = statusMenu else { return }
            menu.delegate = self
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        } else {
            appState.toggleDrawer()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem?.menu === menu {
            statusItem?.menu = nil
        }
    }

    private func updateStatusIcon(symbol: String) {
        guard let button = statusItem?.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "PasteFlow")?.withSymbolConfiguration(config)
        img?.isTemplate = true
        button.image = img
    }

    private func animateStatusBarCopyPulse() {
        guard !appState.isPaused, statusItem?.button != nil else { return }
        copyPulseGeneration += 1
        let gen = copyPulseGeneration
        updateStatusIcon(symbol: "doc.on.clipboard.fill")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, self.copyPulseGeneration == gen, !self.appState.isPaused else { return }
            self.updateStatusIcon(symbol: "checkmark.circle.fill")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
            guard let self, self.copyPulseGeneration == gen else { return }
            self.updateStatusIcon(symbol: self.appState.isPaused ? "pause.circle" : "doc.on.clipboard")
        }
    }

    private func rebuildStatusMenu() {
        guard statusItem != nil else { return }
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "Open PasteFlow (\(appState.settings.activateShortcut.displayString))", action: #selector(menuToggleDrawer), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let stackItem = NSMenuItem(
            title: appState.isPasteStackActive ? "Hide Paste Stack" : "Show Paste Stack (\(appState.settings.pasteStackShortcut.displayString))",
            action: #selector(menuTogglePasteStack),
            keyEquivalent: ""
        )
        stackItem.target = self
        menu.addItem(stackItem)

        menu.addItem(.separator())

        if appState.isPaused {
            let resumeItem = NSMenuItem(title: "Resume PasteFlow", action: #selector(menuResume), keyEquivalent: "")
            resumeItem.target = self
            menu.addItem(resumeItem)
        } else {
            let pauseMenu = NSMenu()
            let p5 = NSMenuItem(title: "Pause for 5 minutes", action: #selector(menuPause5), keyEquivalent: "")
            p5.target = self
            let p15 = NSMenuItem(title: "Pause for 15 minutes", action: #selector(menuPause15), keyEquivalent: "")
            p15.target = self
            let p60 = NSMenuItem(title: "Pause for 1 hour", action: #selector(menuPause60), keyEquivalent: "")
            p60.target = self
            let pIndef = NSMenuItem(title: "Pause Until Resumed", action: #selector(menuPauseIndef), keyEquivalent: "")
            pIndef.target = self
            pauseMenu.addItem(p5)
            pauseMenu.addItem(p15)
            pauseMenu.addItem(p60)
            pauseMenu.addItem(.separator())
            pauseMenu.addItem(pIndef)

            let pauseParent = NSMenuItem(title: "Pause PasteFlow", action: nil, keyEquivalent: "")
            pauseParent.submenu = pauseMenu
            menu.addItem(pauseParent)
        }

        let plainItem = NSMenuItem(title: "Always Paste as Plain Text", action: #selector(menuTogglePlainText), keyEquivalent: "")
        plainItem.target = self
        plainItem.state = appState.settings.alwaysPasteAsPlainText ? .on : .off
        menu.addItem(plainItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit PasteFlow", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusMenu = menu
    }

    @objc private func menuToggleDrawer() { appState.toggleDrawer() }
    @objc private func menuTogglePasteStack() { appState.togglePasteStack(); rebuildStatusMenu() }
    @objc private func menuResume() { appState.resumeRecording() }
    @objc private func menuPause5() { appState.pauseRecording(forMinutes: 5) }
    @objc private func menuPause15() { appState.pauseRecording(forMinutes: 15) }
    @objc private func menuPause60() { appState.pauseRecording(forMinutes: 60) }
    @objc private func menuPauseIndef() { appState.pauseRecording(forMinutes: nil) }
    @objc private func menuTogglePlainText() {
        appState.updateSettings { $0.alwaysPasteAsPlainText.toggle() }
        rebuildStatusMenu()
    }
    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Wiring & Hotkeys

    private func wireCallbacks() {
        appState.onDrawerVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.overlayPanel?.updateScreenSharingPrivacy(showDuringScreenSharing: self.appState.settings.showDuringScreenSharing)
                self.overlayPanel?.slideInOnActiveScreen()
                self.installOutsideClickMonitor()
            } else {
                self.removeOutsideClickMonitor()
                self.overlayPanel?.slideOut { [weak self] in
                    self?.appState.flushPendingBumpIfNeeded()
                }
            }
        }

        appState.onResetHorizontalScroll = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                if let sv = Self.findHorizontalScrollView(in: self.overlayPanel?.contentView) {
                    sv.contentView.scroll(to: .zero)
                    sv.reflectScrolledClipView(sv.contentView)
                }
            }
        }

        appState.onPasteStackVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                if self.pasteStackPanel == nil {
                    self.setupPasteStackPanel()
                }
                self.pasteStackPanel?.sharingType = self.appState.settings.showDuringScreenSharing ? .readOnly : .none
                self.pasteStackPanel?.animateShow()
            } else {
                self.pasteStackPanel?.animateHide()
            }
            self.rebuildStatusMenu()
        }

        appState.onSettingsChanged = { [weak self] newSettings in
            guard let self else { return }
            let desiredPolicy: NSApplication.ActivationPolicy = newSettings.runInBackground ? .accessory : .regular
            if NSApp.activationPolicy() != desiredPolicy {
                NSApp.setActivationPolicy(desiredPolicy)
            }
            self.overlayPanel?.updateScreenSharingPrivacy(showDuringScreenSharing: newSettings.showDuringScreenSharing)
            self.pasteStackPanel?.sharingType = newSettings.showDuringScreenSharing ? .readOnly : .none
            self.setupStatusBarItem()
            self.registerHotkeys()
        }

        appState.onOpenSettingsWindow = { [weak self] in
            self?.openSettingsWindow()
        }

        appState.onItemCopiedFeedback = { [weak self] in
            self?.animateStatusBarCopyPulse()
        }

        appState.onPauseStateChanged = { [weak self] paused in
            guard let self else { return }
            self.updateStatusIcon(symbol: paused ? "pause.circle" : "doc.on.clipboard")
            self.rebuildStatusMenu()
        }
    }

    private func registerHotkeys() {
        let s = appState.settings
        HotkeyManager.shared.register(action: .activateDrawer, spec: s.activateShortcut) { [weak self] in
            self?.appState.toggleDrawer()
        }
        HotkeyManager.shared.register(action: .togglePasteStack, spec: s.pasteStackShortcut) { [weak self] in
            self?.appState.togglePasteStack()
        }
        // Unregister plainText as a global system-wide hotkey so it doesn't hijack ⇧⌘P in Chrome/VS Code/Figma;
        // it is handled cleanly as an in-drawer shortcut below (matching Paste.app).
        HotkeyManager.shared.unregister(action: .togglePlainText)
    }

    // MARK: - Paste Stack ⌘V (sequential paste)

    /// While the Stack is open, has items and Accessibility is granted, plain ⌘V in any app
    /// pastes the next Stack item. Otherwise ⌘V is left completely alone.
    private func observePasteStackShortcut() {
        Publishers.CombineLatest3(appState.$isPasteStackActive, appState.$pasteStackItemIDs, appState.$isAccessibilityTrusted)
            .receive(on: RunLoop.main)
            .sink { [weak self] active, ids, trusted in
                self?.updateStackPasteHotkey(active: active, hasItems: !ids.isEmpty, trusted: trusted)
            }
            .store(in: &stackObservers)
    }

    private func updateStackPasteHotkey(active: Bool, hasItems: Bool, trusted: Bool) {
        let wanted = active && hasItems && trusted
        guard wanted != stackPasteHotkeyRegistered else { return }
        if wanted {
            HotkeyManager.shared.register(action: .stackPaste, spec: ShortcutSpec(keyCode: 9, modifiers: 0x0100)) { [weak self] in
                self?.handleStackCommandV()
            }
        } else {
            HotkeyManager.shared.unregister(action: .stackPaste)
        }
        stackPasteHotkeyRegistered = wanted
    }

    private func handleStackCommandV() {
        // Inside PasteFlow's own drawer, ⌘V keeps its normal meaning (e.g. pasting into the search box).
        if !appState.isDrawerVisible {
            appState.preparePasteNextFromStack()
        }
        // Step our shortcut out of the way, send a real ⌘V to the focused app, then re-arm.
        HotkeyManager.shared.unregister(action: .stackPaste)
        stackPasteHotkeyRegistered = false
        PasteEngine.postCommandV()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.updateStackPasteHotkey(
                active: self.appState.isPasteStackActive,
                hasItems: !self.appState.pasteStackItemIDs.isEmpty,
                trusted: self.appState.isAccessibilityTrusted
            )
        }
    }

    // MARK: - Outside Click Dismissal

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.appState.isDrawerVisible,
                      self.appState.activeSheet == nil,
                      self.appState.pendingDeletePinboardID == nil else { return }
                let mouseLoc = NSEvent.mouseLocation
                // Ignore clicks on the Menu Bar status icon itself so left-click cleanly toggles instead of close+reopen
                if let btnFrame = self.statusItem?.button?.window?.frame, btnFrame.contains(mouseLoc) {
                    return
                }
                if let frame = self.overlayPanel?.frame, !frame.contains(mouseLoc) {
                    if let stackFrame = self.pasteStackPanel?.frame, self.appState.isPasteStackActive, stackFrame.contains(mouseLoc) {
                        return
                    }
                    // Commit any in-progress inline Pinboard rename before closing the drawer
                    if self.appState.editingPinboardID != nil {
                        self.overlayPanel?.makeFirstResponder(nil)
                    }
                    self.appState.hideDrawer()
                }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let mon = globalClickMonitor {
            NSEvent.removeMonitor(mon)
            globalClickMonitor = nil
        }
    }

    // MARK: - Local Event Monitors (Keyboard Navigation, Command-Key Overlay, Smooth Horizontal Scroll Wheel)

    private func installLocalMonitors() {
        // Editing shortcuts inside any PasteFlow text field (see editingAction(for:))
        localEditKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let action = Self.editingAction(for: event),
                  let responder = event.window?.firstResponder,
                  responder is NSText else {
                return event
            }
            return responder.tryToPerform(action, with: nil) ? nil : event
        }

        // 0. Click on empty space inside the drawer commits & finishes inline Pinboard rename immediately!
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self,
                  self.appState.isDrawerVisible,
                  self.appState.editingPinboardID != nil,
                  event.window == self.overlayPanel else {
                return event
            }
            if let fieldEditor = self.overlayPanel?.firstResponder as? NSTextView,
               let textField = fieldEditor.delegate as? NSView {
                let ptInField = textField.convert(event.locationInWindow, from: nil)
                if !textField.bounds.contains(ptInField) {
                    self.overlayPanel?.makeFirstResponder(nil)
                }
            } else {
                self.overlayPanel?.makeFirstResponder(nil)
                self.appState.editingPinboardID = nil
            }
            return event
        }

        // 1. Command-key live monitor -> shows/hides ⌘1..⌘9 Quick Paste badges smoothly just like Paste.app!
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self, self.appState.isDrawerVisible, self.appState.activeSheet == nil else { return event }
            let cmdHeld = event.modifierFlags.contains(.command)
            if self.appState.isCommandKeyHeld != cmdHeld {
                self.appState.isCommandKeyHeld = cmdHeld
            }
            return event
        }

        // 2. Smooth Vertical-to-Horizontal Scroll Wheel Bridge for mouse wheels & trackpads over the card strip!
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self,
                  self.appState.isDrawerVisible,
                  self.appState.activeSheet == nil,
                  event.window == self.overlayPanel else {
                return event
            }
            // Only convert when scrolling primarily vertically over the card strip area (below the 58pt top bar)
            let locY = event.locationInWindow.y
            let panelHeight = self.overlayPanel?.frame.height ?? OverlayPanel.drawerHeight
            guard locY < panelHeight - 58 else { return event }

            let dy = event.scrollingDeltaY
            let dx = event.scrollingDeltaX
            if abs(dy) > abs(dx) && abs(dy) > 0.1 {
                if let scrollView = Self.findHorizontalScrollView(in: self.overlayPanel?.contentView) {
                    let clipView = scrollView.contentView
                    var origin = clipView.bounds.origin
                    let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 14.0
                    let delta = -dy * multiplier
                    let maxX = max(0, (scrollView.documentView?.frame.width ?? 0) - clipView.bounds.width)
                    origin.x = min(max(0, origin.x + delta), maxX)
                    clipView.scroll(to: origin)
                    scrollView.reflectScrolledClipView(clipView)
                    return nil
                }
            }
            return event
        }

        // 3. Keyboard navigation & "Start typing to search"
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard self.appState.isDrawerVisible else { return event }
            if self.appState.activeSheet != nil || self.appState.pendingDeletePinboardID != nil { return event }
            if let keyWin = NSApp.keyWindow, keyWin != self.overlayPanel { return event }

            // While inline-renaming a Pinboard tab, let all typing/return/backspace/arrow keys reach the TextField;
            // only intercept Esc to commit/exit inline rename cleanly without dismissing the drawer!
            if self.appState.editingPinboardID != nil {
                if event.keyCode == 53 {
                    self.appState.editingPinboardID = nil
                    self.overlayPanel?.makeFirstResponder(nil)
                    return nil
                }
                return event
            }

            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyCode = event.keyCode

            let isEditingSearchText = (NSApp.keyWindow?.firstResponder is NSTextView)

            // Escape: clear search & collapse search bar first, then close drawer
            if keyCode == 53 {
                if !self.appState.searchQuery.isEmpty || self.appState.selectedTypeFilter != nil || self.appState.selectedAppFilter != nil || self.appState.isSearchExpanded {
                    self.appState.searchQuery = ""
                    self.appState.selectedTypeFilter = nil
                    self.appState.selectedAppFilter = nil
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        self.appState.isSearchExpanded = false
                    }
                    self.overlayPanel?.makeFirstResponder(nil)
                } else {
                    self.appState.hideDrawer()
                }
                return nil
            }

            // Return / Shift+Return: paste selected
            if keyCode == 36 || keyCode == 76 {
                self.appState.pasteSelected(forcePlainText: mods.contains(.shift))
                return nil
            }

            // Left / Right arrows (move card selection unless editing text cursor inside search field)
            if keyCode == 123 && (!isEditingSearchText || mods.contains(.command)) {
                self.appState.moveSelection(by: -1)
                return nil
            }
            if keyCode == 124 && (!isEditingSearchText || mods.contains(.command)) {
                self.appState.moveSelection(by: 1)
                return nil
            }

            // Space: Quick Look preview whenever text field isn't focused
            if keyCode == 49 && mods.isEmpty && !isEditingSearchText {
                if let focused = self.appState.focusedItemID {
                    self.appState.activeSheet = .preview(focused)
                    return nil
                }
            }

            // Cmd+Delete or Delete whenever text field isn't focused: delete selected items
            if keyCode == 51 && (mods.contains(.command) || !isEditingSearchText) {
                if !self.appState.selectedItemIDs.isEmpty {
                    self.appState.deleteItems(self.appState.selectedItemIDs)
                    return nil
                }
            }

            // Customizable in-drawer shortcuts: Plain Text mode (default ⇧⌘P) & Pinboard switching (defaults ⌘[ / ⌘])
            let carbonMods = KeyCodeMapper.carbonModifiers(from: mods)
            let plainSpec = self.appState.settings.plainTextShortcut
            if UInt32(keyCode) == plainSpec.keyCode && carbonMods == plainSpec.modifiers {
                self.appState.plainTextModeTemporary.toggle()
                self.appState.showToast(self.appState.effectivePlainTextMode ? "Plain Text mode ON" : "Rich Paste mode ON")
                return nil
            }
            let prevSpec = self.appState.settings.prevPinboardShortcut
            if UInt32(keyCode) == prevSpec.keyCode && carbonMods == prevSpec.modifiers {
                self.appState.switchPinboard(delta: -1)
                return nil
            }
            let nextSpec = self.appState.settings.nextPinboardShortcut
            if UInt32(keyCode) == nextSpec.keyCode && carbonMods == nextSpec.modifiers {
                self.appState.switchPinboard(delta: 1)
                return nil
            }

            // Cmd shortcuts
            if mods.contains(.command) {
                // Cmd+1..9 Quick Paste
                let digitMap: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
                if let idx = digitMap[keyCode] {
                    self.appState.quickPaste(index: idx, forcePlainText: mods.contains(.shift))
                    return nil
                }

                // Cmd+F expand & focus search
                if keyCode == 3 {
                    NotificationCenter.default.post(name: .focusPasteFlowSearch, object: nil)
                    return nil
                }

                // Cmd+N create new text item
                if keyCode == 45 {
                    self.appState.activeSheet = .createNew
                    return nil
                }

                // Cmd+, open settings
                if keyCode == 43 {
                    self.openSettingsWindow()
                    return nil
                }

                // Cmd+C copy selected item(s) to clipboard without dismissing drawer (unless editing search text)
                if keyCode == 8 && !(NSApp.keyWindow?.firstResponder is NSTextView) {
                    let visible = self.appState.filteredItems
                    let chosen = visible.filter { self.appState.selectedItemIDs.contains($0.id) }
                    if !chosen.isEmpty {
                        self.appState.pasteItems(chosen, forcePlainText: mods.contains(.shift), copyOnly: true)
                        return nil
                    }
                }

                // Cmd+A select all visible items (unless editing search text)
                if keyCode == 0 && !(NSApp.keyWindow?.firstResponder is NSTextView) {
                    let visible = self.appState.filteredItems
                    if !visible.isEmpty {
                        self.appState.selectedItemIDs = visible.map(\.id)
                        self.appState.focusedItemID = visible.first?.id
                        return nil
                    }
                }

                // Cmd+E edit focused text/image item
                if keyCode == 14, let focused = self.appState.focusedItemID,
                   let item = self.appState.items.first(where: { $0.id == focused }),
                   (item.type == .text || item.type == .image) {
                    self.appState.activeSheet = .edit(focused)
                    return nil
                }

                // Cmd+O open selected link/file
                if keyCode == 31, let focused = self.appState.focusedItemID,
                   let item = self.appState.items.first(where: { $0.id == focused }) {
                    if item.type == .link, let raw = item.text, let url = URL(string: raw) {
                        NSWorkspace.shared.open(url)
                        self.appState.hideDrawer()
                        return nil
                    } else if item.type == .file, let first = item.filePaths?.first {
                        NSWorkspace.shared.open(URL(fileURLWithPath: first))
                        self.appState.hideDrawer()
                        return nil
                    }
                }
            }

            // "Start typing to search" — typing any letter/number auto-expands search bar!
            if mods.subtracting(.shift).isEmpty,
               let chars = event.characters,
               chars.count == 1,
               let scalar = chars.unicodeScalars.first,
               CharacterSet.alphanumerics.contains(scalar) || scalar == "#" {
                if !(NSApp.keyWindow?.firstResponder is NSTextView) {
                    NotificationCenter.default.post(name: .focusPasteFlowSearch, object: nil)
                    self.appState.searchQuery.append(chars)
                    return nil
                }
            }

            return event
        }
    }

    /// Finds the widest NSScrollView inside the drawer (the horizontal card strip).
    private static func findHorizontalScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var candidates: [NSScrollView] = []
        func walk(_ v: NSView) {
            if let sv = v as? NSScrollView, sv.frame.height > 150 {
                candidates.append(sv)
            }
            for sub in v.subviews {
                walk(sub)
            }
        }
        walk(view)
        return candidates.max(by: { $0.frame.width < $1.frame.width })
    }
}
