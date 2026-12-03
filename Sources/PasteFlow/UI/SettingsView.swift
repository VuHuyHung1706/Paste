import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case privacy = "Privacy"
    case shortcuts = "Shortcuts"
    case license = "About"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .privacy: return "hand.raised"
        case .shortcuts: return "keyboard"
        case .license: return "checkmark.seal"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedSection: SettingsSection = .general
    @State private var showEraseConfirm: Bool = false
    @State private var showResetShortcutsConfirm: Bool = false
    @State private var pendingRetentionReduction: HistoryRetention? = nil
    @State private var showHelpPopover: Bool = false
    @State private var activeRecordingShortcutID: String? = nil

    private var contentBg: Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.145, blue: 0.155)
            : Color(red: 0.933, green: 0.933, blue: 0.941)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarView
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                .frame(width: 1)
                .ignoresSafeArea(.all, edges: .top)
            detailPaneView
        }
        .ignoresSafeArea(.all, edges: .top)
        .frame(width: 688, height: 668)
        .onAppear {
            appState.refreshAccessibilityStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appState.refreshAccessibilityStatus()
        }
    }

    // MARK: - Left Sidebar (Paste 6.3.0 Style)

    private var sidebarView: some View {
        ZStack {
            SettingsSidebarBackground()
                .ignoresSafeArea(.all, edges: .top)

            VStack(alignment: .leading, spacing: 2) {
                // Space for macOS traffic lights
                Spacer().frame(height: 52)

                ForEach(SettingsSection.allCases) { section in
                    let isSelected = selectedSection == section
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            selectedSection = section
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: section.icon)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(isSelected ? .white : Color(red: 0.14, green: 0.51, blue: 1.0))
                                .frame(width: 18)

                            Text(section.rawValue)
                                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                                .foregroundColor(isSelected ? .white : .primary.opacity(0.88))

                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color(red: 0.18, green: 0.53, blue: 1.0) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                // Bottom Help Center link (matching Paste.app screenshot)
                Button {
                    showHelpPopover.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 13.5))
                            .foregroundColor(.secondary)
                        Text("Help Center")
                            .font(.system(size: 12.5))
                            .foregroundColor(.primary.opacity(0.75))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showHelpPopover, arrowEdge: .trailing) {
                    helpCenterPopover
                }
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 12)
        }
        .frame(width: 210)
    }

    private var helpCenterPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PasteFlow Quick Guide")
                .font(.system(size: 13.5, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                helpRow("Left-click Menu Bar", "Open / close clipboard drawer")
                helpRow("Right-click Menu Bar", "Pause, Paste Stack & Settings")
                helpRow("Type anywhere", "Instant Power Search")
                helpRow("Hold ⌘ + 1–9", "Quick Paste card 1 to 9")
                helpRow("Space", "Quick Look preview & editor")
                helpRow("Drag card → Pinboard", "Pin item permanently")
                helpRow("⇧↩", "Paste as Plain Text")
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    private func helpRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.primary)
            Spacer()
            Text(desc)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Right Detail Pane

    private var detailPaneView: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top section header aligned with window traffic lights
            HStack {
                Text(selectedSection.rawValue)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundColor(.primary)
                Spacer()
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedSection {
                    case .general:
                        generalContent
                    case .privacy:
                        privacyContent
                    case .shortcuts:
                        shortcutsContent
                    case .license:
                        aboutContent
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(contentBg.ignoresSafeArea(.all, edges: .top))
    }

    // MARK: - General Section (Exact Paste 6.3.0 Layout)

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Card 1: Application switches
            SettingsGroupCard {
                settingsToggleRow(
                    title: "Open at login",
                    isOn: Binding(
                        get: { appState.settings.openAtLogin },
                        set: { enabled in
                            appState.updateSettings { $0.openAtLogin = enabled }
                            LoginItemHelper.setEnabled(enabled)
                        }
                    )
                )
                insetDivider
                settingsToggleRow(
                    title: "Run in background",
                    isOn: Binding(
                        get: { appState.settings.runInBackground },
                        set: { v in appState.updateSettings { $0.runInBackground = v } }
                    )
                )
                insetDivider
                settingsToggleRow(
                    title: "Show in Menu Bar",
                    isOn: Binding(
                        get: { appState.settings.showInMenuBar },
                        set: { v in appState.updateSettings { $0.showInMenuBar = v } }
                    )
                )
                insetDivider
                settingsToggleRow(
                    title: "Sound effects",
                    isOn: Binding(
                        get: { appState.settings.soundEffectsEnabled },
                        set: { v in appState.updateSettings { $0.soundEffectsEnabled = v } }
                    )
                )
            }

            // Card 2: Paste Items (Radio + Signature Illustration + Checkbox)
            VStack(alignment: .leading, spacing: 8) {
                Text("Paste Items")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .padding(.leading, 4)

                SettingsGroupCard {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 14) {
                            pasteModeRadioRow(
                                mode: .toActiveApp,
                                title: "To active app",
                                subtitle: "Paste selected items directly to the application you are currently using."
                            )

                            if appState.settings.pasteMode == .toActiveApp {
                                HStack(spacing: 6) {
                                    Image(systemName: appState.isAccessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(appState.isAccessibilityTrusted ? .green : .orange)
                                    Text(appState.isAccessibilityTrusted ? "Accessibility enabled" : "Accessibility required")
                                        .font(.system(size: 11))
                                        .foregroundColor(appState.isAccessibilityTrusted ? .secondary : .orange)
                                    if !appState.isAccessibilityTrusted {
                                        Button("Enable ›") {
                                            _ = PasteEngine.isAccessibilityTrusted(prompt: true)
                                            PasteEngine.openAccessibilitySettings()
                                        }
                                        .buttonStyle(.link)
                                        .font(.system(size: 11, weight: .medium))
                                    }
                                }
                                .padding(.leading, 24)
                                .padding(.top, -8)
                            }

                            pasteModeRadioRow(
                                mode: .toClipboard,
                                title: "To clipboard",
                                subtitle: "Copy selected items to the system clipboard to paste manually later."
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // Signature Paste.app orange/blue vector illustration
                        PasteModeIllustration(mode: appState.settings.pasteMode)
                            .padding(.top, 2)
                    }
                    .padding(14)

                    insetDivider

                    HStack {
                        Toggle(isOn: Binding(
                            get: { appState.settings.alwaysPasteAsPlainText },
                            set: { v in appState.updateSettings { $0.alwaysPasteAsPlainText = v } }
                        )) {
                            Text("Always paste as Plain Text")
                                .font(.system(size: 13))
                                .foregroundColor(.primary)
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
            }

            // Card 3: Keep History (5-Stop Tick Slider + Erase History...)
            VStack(alignment: .leading, spacing: 8) {
                Text("Keep History")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .padding(.leading, 4)

                SettingsGroupCard {
                    VStack(spacing: 14) {
                        HistoryRetentionSlider(
                            selection: Binding(
                                get: { appState.settings.historyRetention },
                                set: { newRetention in
                                    guard newRetention != appState.settings.historyRetention else { return }
                                    // Exact Paste.app safety guard: confirm before reducing limit if older items would be deleted!
                                    if newRetention.sliderIndex < appState.settings.historyRetention.sliderIndex,
                                       appState.countHistoryItemsOlderThan(newRetention) > 0 {
                                        pendingRetentionReduction = newRetention
                                    } else {
                                        appState.updateSettings { $0.historyRetention = newRetention }
                                    }
                                }
                            )
                        )

                        HStack {
                            Spacer()
                            Button("Erase History...") {
                                showEraseConfirm = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .alert("Are you sure you want to erase your Clipboard History?", isPresented: $showEraseConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Erase", role: .destructive) {
                appState.eraseHistory()
            }
        } message: {
            Text("Pinned items and Pinboards won't be deleted. This action cannot be undone.")
        }
        .alert(
            "You have items older than the new history limit. Do you want to delete these older items and apply the new limit?",
            isPresented: Binding(
                get: { pendingRetentionReduction != nil },
                set: { shown in if !shown { pendingRetentionReduction = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                pendingRetentionReduction = nil
            }
            Button("Delete", role: .destructive) {
                if let target = pendingRetentionReduction {
                    pendingRetentionReduction = nil
                    appState.updateSettings { $0.historyRetention = target }
                }
            }
        } message: {
            Text("Pinned items and Pinboards won't be deleted. This action cannot be undone.")
        }
    }

    private func pasteModeRadioRow(mode: PasteActionMode, title: String, subtitle: String) -> some View {
        let selected = appState.settings.pasteMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                appState.updateSettings { $0.pasteMode = mode }
            }
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    Circle()
                        .fill(selected ? Color(red: 0.16, green: 0.52, blue: 1.0) : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.white))
                        .frame(width: 15, height: 15)
                        .overlay(
                            Circle()
                                .strokeBorder(selected ? Color.clear : Color.primary.opacity(0.22), lineWidth: 1)
                        )
                    if selected {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 5.5, height: 5.5)
                    }
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Privacy Section

    private var privacyContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroupCard {
                settingsSubtitleToggleRow(
                    title: "Ignore confidential content",
                    subtitle: "Do not save passwords and sensitive data when detected.",
                    isOn: Binding(
                        get: { appState.settings.ignoreConfidentialContent },
                        set: { v in appState.updateSettings { $0.ignoreConfidentialContent = v } }
                    )
                )
                insetDivider
                settingsSubtitleToggleRow(
                    title: "Ignore transient content",
                    subtitle: "Do not save temporary data generated by other apps.",
                    isOn: Binding(
                        get: { appState.settings.ignoreTransientContent },
                        set: { v in appState.updateSettings { $0.ignoreTransientContent = v } }
                    )
                )
                insetDivider
                settingsSubtitleToggleRow(
                    title: "Generate link previews",
                    subtitle: "Download web content for previews; may activate one-time or analytics-sensitive links.",
                    isOn: Binding(
                        get: { appState.settings.generateLinkPreviews },
                        set: { v in appState.updateSettings { $0.generateLinkPreviews = v } }
                    )
                )
                insetDivider
                settingsSubtitleToggleRow(
                    title: "Show during screen sharing",
                    subtitle: "Allow PasteFlow to appear to others when you share your screen.",
                    isOn: Binding(
                        get: { appState.settings.showDuringScreenSharing },
                        set: { v in appState.updateSettings { $0.showDuringScreenSharing = v } }
                    )
                )
            }

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ignore Applications")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Do not save content copied from the applications below.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                .padding(.leading, 4)

                SettingsGroupCard {
                    VStack(spacing: 0) {
                        if appState.settings.ignoredApps.isEmpty {
                            Text("No items")
                                .font(.system(size: 12.5))
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 26)
                        } else {
                            ForEach(Array(appState.settings.ignoredApps.enumerated()), id: \.element.id) { idx, ignored in
                                if idx > 0 { insetDivider }
                                HStack(spacing: 10) {
                                    if let icon = StorageManager.shared.appIcon(for: ignored.bundleID) {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 22, height: 22)
                                    } else {
                                        Image(systemName: "app.dashed")
                                            .frame(width: 22, height: 22)
                                            .foregroundColor(.secondary)
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ignored.name)
                                            .font(.system(size: 13))
                                        Text(ignored.bundleID)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        appState.updateSettings { s in
                                            s.ignoredApps.removeAll { $0.bundleID == ignored.bundleID }
                                        }
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .font(.system(size: 14))
                                            .foregroundColor(.secondary.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                            }
                        }

                        insetDivider

                        HStack {
                            Button {
                                pickApplicationToIgnore()
                            } label: {
                                Label("Add Application…", systemImage: "plus")
                                    .font(.system(size: 12.5))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    // MARK: - Shortcuts Section

    private var shortcutsContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroupCard {
                ShortcutRow(
                    id: "activate",
                    label: "Activate PasteFlow",
                    activeRecordingID: $activeRecordingShortcutID,
                    shortcut: Binding(
                        get: { appState.settings.activateShortcut },
                        set: { v in appState.updateSettings { $0.activateShortcut = v } }
                    )
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                insetDivider

                ShortcutRow(
                    id: "stack",
                    label: "Activate Paste Stack",
                    activeRecordingID: $activeRecordingShortcutID,
                    shortcut: Binding(
                        get: { appState.settings.pasteStackShortcut },
                        set: { v in appState.updateSettings { $0.pasteStackShortcut = v } }
                    )
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                insetDivider

                ShortcutRow(
                    id: "plaintext",
                    label: "Plain Text mode",
                    activeRecordingID: $activeRecordingShortcutID,
                    shortcut: Binding(
                        get: { appState.settings.plainTextShortcut },
                        set: { v in appState.updateSettings { $0.plainTextShortcut = v } }
                    )
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                insetDivider

                ShortcutRow(
                    id: "nextboard",
                    label: "Show next Pinboard",
                    activeRecordingID: $activeRecordingShortcutID,
                    shortcut: Binding(
                        get: { appState.settings.nextPinboardShortcut },
                        set: { v in appState.updateSettings { $0.nextPinboardShortcut = v } }
                    )
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                insetDivider

                ShortcutRow(
                    id: "prevboard",
                    label: "Show previous Pinboard",
                    activeRecordingID: $activeRecordingShortcutID,
                    shortcut: Binding(
                        get: { appState.settings.prevPinboardShortcut },
                        set: { v in appState.updateSettings { $0.prevPinboardShortcut = v } }
                    )
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Navigation & Quick Paste")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.leading, 4)

                SettingsGroupCard {
                    staticShortcutRow("Quick Paste (cards 1–9)", keys: "⌘1 – ⌘9")
                    insetDivider
                    staticShortcutRow("Quick Look Preview", keys: "Space")
                    insetDivider
                    staticShortcutRow("Edit Item", keys: "⌘E")
                    insetDivider
                    staticShortcutRow("New Text Item", keys: "⌘N")
                    insetDivider
                    staticShortcutRow("Search Clipboard", keys: "⌘F")
                }
            }

            HStack {
                Spacer()
                Button("Reset shortcuts to default") {
                    showResetShortcutsConfirm = true
                }
                .buttonStyle(.bordered)
            }
        }
        .alert("Are you sure you want to reset all shortcuts to their default values?", isPresented: $showResetShortcutsConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                appState.updateSettings {
                    $0.activateShortcut = .defaultActivate
                    $0.pasteStackShortcut = .defaultPasteStack
                    $0.plainTextShortcut = .defaultPlainText
                    $0.nextPinboardShortcut = .defaultNextPinboard
                    $0.prevPinboardShortcut = .defaultPrevPinboard
                }
            }
        }
    }

    private func staticShortcutRow(_ label: String, keys: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
            Spacer()
            Text(keys)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - About Section

    private var aboutContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroupCard {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 60, height: 60)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("PasteFlow")
                            .font(.system(size: 17, weight: .bold))
                        Text("Version 1.0 · Clipboard Manager for macOS")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(16)
            }

            SettingsGroupCard {
                HStack {
                    Text("Saved Clipboard Items")
                        .font(.system(size: 13))
                    Spacer()
                    Text("\(appState.items.count)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                insetDivider

                HStack {
                    Text("Pinboards")
                        .font(.system(size: 13))
                    Spacer()
                    Text("\(appState.pinboards.count)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                insetDivider

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local Data Folder")
                            .font(.system(size: 13))
                        Text(StorageManager.shared.baseDirectory.path)
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([StorageManager.shared.baseDirectory])
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - Shared Row Helpers

    private func settingsToggleRow(title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(.primary)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func settingsSubtitleToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07))
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    private func pickApplicationToIgnore() {
        let panel = NSOpenPanel()
        panel.title = "Choose Application to Ignore"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url,
           let bundle = Bundle(url: url),
           let bundleID = bundle.bundleIdentifier {
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            appState.updateSettings { s in
                if !s.ignoredApps.contains(where: { $0.bundleID == bundleID }) {
                    s.ignoredApps.append(IgnoredApp(bundleID: bundleID, name: name))
                }
            }
        }
    }
}

// MARK: - Grouped Card Surface

private struct SettingsGroupCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.028))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.065), lineWidth: 1)
        )
    }
}

// MARK: - Sidebar Vibrancy Background

private struct SettingsSidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Paste.app Signature Orange/Blue Illustration Card

private struct PasteModeIllustration: View {
    let mode: PasteActionMode

    var body: some View {
        ZStack {
            if mode == .toActiveApp {
                toActiveAppArt
                    .transition(.opacity)
            } else {
                toClipboardArt
                    .transition(.opacity)
            }
        }
        .frame(width: 118, height: 74)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.75)
        )
        .animation(.easeInOut(duration: 0.2), value: mode)
    }

    private var toActiveAppArt: some View {
        ZStack(alignment: .bottom) {
            // Warm Paste.app amber-orange gradient background
            LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.70, blue: 0.14),
                    Color(red: 0.96, green: 0.50, blue: 0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle diagonal highlight rays
            PolygonHighlight()
                .fill(Color.white.opacity(0.14))

            // Mini target app document window
            VStack(alignment: .leading, spacing: 3.5) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.16)).frame(width: 34, height: 2.5)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.12)).frame(width: 42, height: 2.5)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.12)).frame(width: 30, height: 2.5)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.10)).frame(width: 38, height: 2.5)
            }
            .padding(7)
            .frame(width: 56, height: 42, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(0.72))
            )
            .offset(x: 6, y: -22)

            // Bottom mini Paste card shelf
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white.opacity(idx == 0 ? 0.95 : 0.45))
                        .frame(width: 20, height: 20)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(0.28))

            // Floating dragged card + curved paste arrow
            CurvedPasteArrow()
                .stroke(Color.black.opacity(0.75), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 26)
                .offset(x: -26, y: -22)
        }
    }

    private var toClipboardArt: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.24, green: 0.58, blue: 1.0),
                    Color(red: 0.36, green: 0.34, blue: 0.94)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 4) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white.opacity(0.95))
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                Text("Clipboard")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
            }
        }
    }
}

private struct PolygonHighlight: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX * 0.65, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX * 0.35, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct CurvedPasteArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 4, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - 2, y: rect.minY + 2),
            control: CGPoint(x: rect.minX + 2, y: rect.minY + 4)
        )
        // Arrowhead
        p.move(to: CGPoint(x: rect.maxX - 7, y: rect.minY + 1))
        p.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.minY + 2))
        p.addLine(to: CGPoint(x: rect.maxX - 4, y: rect.minY + 7))
        return p
    }
}

// MARK: - 5-Stop macOS Tick Slider (Day · Week · Month · Year · Forever)

private struct HistoryRetentionSlider: View {
    @Binding var selection: HistoryRetention
    private let stops = HistoryRetention.allCases

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let usableWidth = max(1, geo.size.width - 10)
                let stepWidth = usableWidth / CGFloat(stops.count - 1)
                let thumbX = 5 + CGFloat(selection.sliderIndex) * stepWidth

                ZStack(alignment: .leading) {
                    // Horizontal track
                    Capsule()
                        .fill(Color.primary.opacity(0.14))
                        .frame(height: 3.5)
                        .padding(.horizontal, 5)

                    // 5 vertical tick marks
                    ForEach(0..<stops.count, id: \.self) { i in
                        Capsule()
                            .fill(Color.primary.opacity(0.22))
                            .frame(width: 2, height: 9)
                            .position(x: 5 + CGFloat(i) * stepWidth, y: geo.size.height / 2)
                    }

                    // macOS vertical pill thumb
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 9, height: 22)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.16), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 2.5, y: 1)
                        .position(x: thumbX, y: geo.size.height / 2)
                        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: selection)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let raw = (value.location.x - 5) / stepWidth
                            let snapped = Int(raw.rounded())
                            let next = HistoryRetention.from(sliderIndex: snapped)
                            if next != selection {
                                selection = next
                            }
                        }
                )
            }
            .frame(height: 24)

            // Aligned labels
            HStack {
                ForEach(Array(stops.enumerated()), id: \.element.id) { idx, stop in
                    Button {
                        selection = stop
                    } label: {
                        Text(stop.shortLabel)
                            .font(.system(size: 12, weight: selection == stop ? .medium : .regular))
                            .foregroundColor(selection == stop ? .primary : .primary.opacity(0.78))
                    }
                    .buttonStyle(.plain)
                    if idx < stops.count - 1 {
                        Spacer()
                    }
                }
            }
        }
    }
}

// MARK: - Interactive Shortcut Recorder Row

struct ShortcutRow: View {
    let id: String
    let label: String
    @Binding var activeRecordingID: String?
    @Binding var shortcut: ShortcutSpec
    @State private var eventMonitor: Any? = nil

    private var isRecording: Bool {
        activeRecordingID == id
    }

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
            Spacer()
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "Press shortcut…" : shortcut.displayString)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(isRecording ? .white : .primary)
                    .frame(minWidth: 94)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isRecording ? Color.accentColor : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
        }
        .onChange(of: activeRecordingID) { _, newID in
            if newID != id, eventMonitor != nil {
                removeMonitorOnly()
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        activeRecordingID = id
        removeMonitorOnly()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            let mods = KeyCodeMapper.carbonModifiers(from: event.modifierFlags)
            if (mods & 0x0100 != 0) || (mods & 0x1000 != 0) {
                shortcut = ShortcutSpec(keyCode: UInt32(event.keyCode), modifiers: mods)
                stopRecording()
                return nil
            }
            return nil
        }
    }

    private func stopRecording() {
        if activeRecordingID == id {
            activeRecordingID = nil
        }
        removeMonitorOnly()
    }

    private func removeMonitorOnly() {
        if let mon = eventMonitor {
            NSEvent.removeMonitor(mon)
            eventMonitor = nil
        }
    }
}

// MARK: - Open at Login Helper (User LaunchAgent)

enum LoginItemHelper {
    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.pasteflow.app.plist")
    }

    static func setEnabled(_ enabled: Bool) {
        if !enabled {
            try? FileManager.default.removeItem(at: plistURL)
            return
        }
        guard let execPath = Bundle.main.executablePath else { return }
        let plist: [String: Any] = [
            "Label": "com.pasteflow.app",
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: plistURL, options: .atomic)
        }
    }
}
