import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ClipboardCardView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    let item: ClipboardItem
    let cardIndex: Int
    let quickIndex: Int? // 1...9 for Cmd+1..Cmd+9 keycap pill

    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false
    @State private var lastClickTime: Date = .distantPast

    // Exact pixel metrics measured directly from Paste.app 6.3.0 (1919x326)
    private static let cardWidth: CGFloat = 240
    private static let cardHeight: CGFloat = 240
    private static let headerHeight: CGFloat = 52
    private static let cornerRadius: CGFloat = 11

    private var isSelected: Bool {
        appState.selectedItemIDs.contains(item.id)
    }

    private var isPasting: Bool {
        appState.pastingItemIDs.contains(item.id)
    }

    private var isDeleting: Bool {
        appState.deletingItemIDs.contains(item.id)
    }

    private var headerHex: String {
        if item.type == .color {
            // Paste.app uses a distinct vibrant header for Color cards (e.g. source app color or pink #E75190)
            if let bundleID = item.sourceAppBundleID,
               bundleID != "com.pasteflow.app",
               let fresh = StorageManager.shared.appHeaderHex(for: bundleID) {
                return fresh
            }
            return "#E75190"
        }
        if let bundleID = item.sourceAppBundleID,
           let fresh = StorageManager.shared.appHeaderHex(for: bundleID) {
            return fresh
        }
        return item.headerColorHex ?? item.type.defaultAccentHex
    }

    private var headerColor: Color {
        ColorParser.swiftUIColor(fromHex: headerHex)
    }

    private var headerTextColor: Color {
        ColorParser.isLightColor(hex: headerHex) ? Color.black.opacity(0.88) : Color.white
    }

    private var headerSubtextColor: Color {
        ColorParser.isLightColor(hex: headerHex) ? Color.black.opacity(0.60) : Color.white.opacity(0.88)
    }

    private var cardSurfaceColor: Color {
        if item.type == .color, let hex = item.colorHex {
            return ColorParser.swiftUIColor(fromHex: hex)
        }
        return colorScheme == .dark
            ? Color(red: 0.135, green: 0.135, blue: 0.148)
            : Color.white
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                cardHeader
                cardBody
            }
            .frame(width: Self.cardWidth, height: Self.cardHeight)
            .background(cardSurfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))

            cardBottomOverlay
        }
        .frame(width: Self.cardWidth, height: Self.cardHeight)
        // Outer 4pt selection ring matching Paste.app #247DF4 — wraps OUTSIDE the card without cropping the header or icon!
        .overlay(
            Group {
                if isSelected {
                    RoundedRectangle(cornerRadius: Self.cornerRadius + 2, style: .continuous)
                        .stroke(Color(red: 0.141, green: 0.490, blue: 0.957), lineWidth: 4)
                        .padding(-2)
                }
            }
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? (isHovered ? 0.45 : 0.30) : (isHovered ? 0.19 : 0.13)),
            radius: isHovered ? 12 : 8,
            x: 0,
            y: isHovered ? 5 : 3
        )
        .scaleEffect(isDeleting ? 0.68 : (isPasting ? 1.03 : (isPressed ? 0.99 : 1.0)))
        .opacity(isDeleting ? 0.0 : 1.0)
        .offset(y: isDeleting ? 10 : (isPasting ? -8 : (isHovered ? -2 : 0)))
        .animation(.easeIn(duration: 0.14), value: isDeleting)
        .animation(.spring(response: 0.18, dampingFraction: 0.84), value: isSelected)
        .animation(.spring(response: 0.18, dampingFraction: 0.80), value: isHovered)
        .animation(.spring(response: 0.14, dampingFraction: 0.78), value: isPressed)
        .animation(.spring(response: 0.16, dampingFraction: 0.74), value: isPasting)
        .animation(.easeOut(duration: 0.12), value: appState.isCommandKeyHeld)
        .onHover { hovering in
            isHovered = hovering
        }
        // Unified single + double-click handler that never conflicts with .onDrag or SwiftUI state updates
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                let event = NSApp.currentEvent
                let flags = event?.modifierFlags ?? NSEvent.modifierFlags
                let now = Date()
                let isMultiSelectMod = flags.contains(.command) || flags.contains(.shift)
                let nativeDoubleClick = (event?.clickCount ?? 1) >= 2
                let timedDoubleClick = now.timeIntervalSince(lastClickTime) <= NSEvent.doubleClickInterval

                if !isMultiSelectMod && (nativeDoubleClick || timedDoubleClick) {
                    lastClickTime = .distantPast
                    appState.pasteItems([item], forcePlainText: flags.contains(.shift))
                } else {
                    lastClickTime = now
                    appState.selectItem(
                        item,
                        extending: flags.contains(.shift),
                        toggling: flags.contains(.command)
                    )
                }
            }
        )
        .onDrag {
            let ids = (appState.selectedItemIDs.contains(item.id) && appState.selectedItemIDs.count > 1)
                ? appState.selectedItemIDs
                : [item.id]
            appState.draggingPinboardID = nil
            appState.draggingCardIDs = ids
            return makeExternalDragProvider()
        }
        .contextMenu {
            contextMenuItems
        }
    }

    /// Creates a real macOS NSItemProvider so dragging cards OUT of PasteFlow into Finder, Chrome,
    /// Notes, Slack, Discord, or Figma drops the real image/file/URL/text (never a raw UUID string!).
    private func makeExternalDragProvider() -> NSItemProvider {
        switch item.type {
        case .image:
            if let fn = item.imageFileName {
                let url = StorageManager.shared.assetsDirectory.appendingPathComponent(fn)
                if let provider = NSItemProvider(contentsOf: url) {
                    return provider
                }
            }
            return NSItemProvider(object: (item.text ?? "") as NSString)
        case .file:
            if let first = item.filePaths?.first {
                let url = URL(fileURLWithPath: first)
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: (item.text ?? "") as NSString)
        case .link:
            if let raw = item.text, let url = URL(string: raw) {
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: (item.text ?? "") as NSString)
        case .color:
            return NSItemProvider(object: (item.colorHex ?? item.text ?? "") as NSString)
        case .text:
            return NSItemProvider(object: (item.text ?? "") as NSString)
        }
    }

    // MARK: - Header (Exact Paste 6.3.0: 52pt tall, trimmed 256px app icon filling full height flush on right!)

    private var cardHeader: some View {
        ZStack(alignment: .trailing) {
            Rectangle()
                .fill(headerColor)

            // Trimmed 256x256 app icon fills full 52pt header height edge-to-edge on the right (58pt wide), zero gaps!
            if let icon = StorageManager.shared.appIcon(for: item.sourceAppBundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 58, height: 58)
                    .offset(x: 2, y: 0)
                    .shadow(color: Color.black.opacity(0.22), radius: 5, x: -3, y: 0)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(headerTextColor.opacity(0.18))
                        .frame(width: 46, height: 46)
                    Image(systemName: item.type.systemImage)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(headerTextColor.opacity(0.92))
                }
                .padding(.trailing, 4)
            }

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayTitle)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(headerTextColor)
                        .lineLimit(1)

                    let _ = appState.timeRefreshMinute
                    Text(item.relativeTimeString)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(headerSubtextColor)
                        .lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.trailing, 62)

                Spacer(minLength: 0)
            }
        }
        .frame(width: Self.cardWidth, height: Self.headerHeight)
        .clipped()
    }

    // MARK: - Bottom Metadata (Exact Paste 6.3.0: clean muted text on Text/File cards, frosted pill on Image cards)

    @ViewBuilder
    private var cardBottomOverlay: some View {
        if item.type == .color {
            // Color cards have clean centered HEX in body, only show ⌘1..9 when Command is held
            if let q = quickIndex, appState.isCommandKeyHeld {
                HStack {
                    Spacer()
                    commandKeycap(q)
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
            }
        } else {
            let needsPill = (item.type == .image)
            let pillBg = colorScheme == .dark ? Color.black.opacity(0.55) : Color(white: 0.92).opacity(0.94)
            let textFg = colorScheme == .dark ? Color.white.opacity(0.65) : Color.black.opacity(0.46)

            ZStack {
                if item.isPinned, case .history = appState.activeBoard {
                    HStack {
                        HStack(spacing: 3) {
                            ForEach(pinColors.prefix(3), id: \.self) { c in
                                Circle().fill(c).frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(pillBg))
                        Spacer()
                    }
                }

                Text(item.footerSummary)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(textFg)
                    .lineLimit(1)
                    .padding(.horizontal, needsPill ? 7 : 0)
                    .padding(.vertical, needsPill ? 2.5 : 0)
                    .background(
                        Group {
                            if needsPill {
                                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(pillBg)
                            }
                        }
                    )

                if let q = quickIndex, appState.isCommandKeyHeld {
                    HStack {
                        Spacer()
                        commandKeycap(q)
                    }
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 9)
            .padding(.bottom, 9)
            .allowsHitTesting(false)
        }
    }

    private func commandKeycap(_ q: Int) -> some View {
        let bg = colorScheme == .dark ? Color.black.opacity(0.65) : Color(white: 0.90).opacity(0.95)
        let fg = colorScheme == .dark ? Color.white.opacity(0.90) : Color.black.opacity(0.68)
        return HStack(spacing: 2) {
            Text("⌘")
                .font(.system(size: 9.5, weight: .semibold))
            Text("\(q)")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        }
        .foregroundColor(fg)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(bg))
    }

    private var pinColors: [Color] {
        item.pinboardIDs.compactMap { pid in
            appState.pinboards.first(where: { $0.id == pid })?.color.swiftUIColor
        }
    }

    // MARK: - Card Body

    @ViewBuilder
    private var cardBody: some View {
        switch item.type {
        case .text:
            textBody
        case .link:
            linkBody
        case .image:
            imageBody
        case .color:
            colorBody
        case .file:
            fileBody
        }
    }

    private var textBody: some View {
        let preview = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeCode = preview.contains("{") || preview.contains("func ") || preview.contains("const ") || preview.contains("import ") || preview.contains("def ") || preview.contains("=>")

        return ZStack(alignment: .bottom) {
            Text(preview)
                .font(looksLikeCode ? .system(size: 11.5, design: .monospaced) : .system(size: 13))
                .lineSpacing(2)
                .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.11, green: 0.11, blue: 0.12))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 30)

            LinearGradient(
                colors: [cardSurfaceColor.opacity(0), cardSurfaceColor],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 30)
            .allowsHitTesting(false)
        }
    }

    private var linkBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let previewFile = item.linkMetadata?.previewImageFileName,
               let previewImg = StorageManager.shared.loadThumbnail(fileName: previewFile) {
                // Paste.app rich Link card with og:image hero thumbnail!
                Image(nsImage: previewImg)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.cardWidth, height: 102)
                    .clipped()

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.linkMetadata?.title ?? item.linkMetadata?.host ?? (item.text ?? ""))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(2)

                    Text(item.linkMetadata?.host ?? (item.text ?? ""))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.top, 9)

                Spacer(minLength: 24)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                                .frame(width: 20, height: 20)
                            Image(systemName: "link")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.accentColor)
                        }
                        Text(item.linkMetadata?.host ?? "Link")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.top, 12)
                    .padding(.horizontal, 14)

                    if let title = item.linkMetadata?.title, !title.isEmpty {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(3)
                            .padding(.horizontal, 14)
                    }

                    if let desc = item.linkMetadata?.description, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                            .padding(.horizontal, 14)
                    } else {
                        Text(item.text ?? "")
                            .font(.system(size: 11.5))
                            .foregroundColor(.accentColor)
                            .lineLimit(4)
                            .padding(.horizontal, 14)
                    }

                    Spacer(minLength: 28)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var imageBody: some View {
        ZStack {
            CheckerboardBackground(isDark: colorScheme == .dark)

            if let fileName = item.imageFileName,
               let nsImg = StorageManager.shared.loadThumbnail(fileName: fileName) {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "photo")
                        .font(.system(size: 24, weight: .light))
                        .foregroundColor(.secondary)
                    Text("Preview unavailable")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var colorBody: some View {
        let hex = item.colorHex ?? "#34C759"
        let fg = ColorParser.isLightColor(hex: hex) ? Color.black.opacity(0.82) : Color.white
        return ZStack {
            ColorParser.swiftUIColor(fromHex: hex)
            Text(hex.uppercased())
                .font(.system(size: 17, weight: .medium, design: .default))
                .foregroundColor(fg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fileBody: some View {
        let paths = item.filePaths ?? []
        let firstPath = paths.first ?? ""
        let fileIcon = !firstPath.isEmpty
            ? StorageManager.shared.fileIcon(forPath: firstPath)
            : NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!

        return VStack(spacing: 8) {
            Spacer()
            Image(nsImage: fileIcon)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 68)
                .shadow(color: .black.opacity(0.16), radius: 4, y: 2)

            if paths.count == 1 {
                Text(URL(fileURLWithPath: firstPath).lastPathComponent)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
            } else {
                Text(paths.prefix(2).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", "))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
            }
            Spacer()
            Spacer().frame(height: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Context Menu

    @ViewBuilder
    private var contextMenuItems: some View {
        let targetAppName = appState.previousApp?.localizedName ?? "Active App"

        Button("Paste to \(targetAppName)") {
            appState.pasteItems([item])
        }
        Button("Paste as Plain Text") {
            appState.pasteItems([item], forcePlainText: true)
        }
        Button("Copy") {
            appState.pasteItems([item], copyOnly: true)
        }
        Button("Copy as Plain Text") {
            appState.pasteItems([item], forcePlainText: true, copyOnly: true)
        }

        Divider()

        Button("Preview") {
            appState.activeSheet = .preview(item.id)
        }
        if item.type == .text || item.type == .image {
            Button("Edit") {
                appState.activeSheet = .edit(item.id)
            }
        }
        Button("Rename…") {
            appState.activeSheet = .renameItem(item.id)
        }

        if item.type == .link, let raw = item.text, let url = URL(string: raw) {
            Button("Open") {
                NSWorkspace.shared.open(url)
                appState.hideDrawer()
            }
        }
        if item.type == .file, let first = item.filePaths?.first {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
                appState.hideDrawer()
            }
            Button("Open") {
                NSWorkspace.shared.open(URL(fileURLWithPath: first))
                appState.hideDrawer()
            }
        }

        Divider()

        Button("Add to Paste Stack") {
            appState.addToPasteStack(item)
        }

        Menu("Pin to") {
            if appState.pinboards.isEmpty {
                Text("No Pinboards")
            } else {
                ForEach(appState.pinboards) { board in
                    let isInBoard = item.pinboardIDs.contains(board.id)
                    Button {
                        if isInBoard {
                            appState.unpinItem(item.id, from: board.id)
                        } else {
                            appState.pinItem(item.id, to: board.id)
                        }
                    } label: {
                        if isInBoard {
                            Label(board.name, systemImage: "checkmark")
                        } else {
                            Text(board.name)
                        }
                    }
                }
            }
            Divider()
            Button("Create Pinboard") {
                let idsToPin = (appState.selectedItemIDs.contains(item.id) && appState.selectedItemIDs.count > 1)
                    ? appState.selectedItemIDs
                    : [item.id]
                appState.createUntitledPinboardInline(pinning: idsToPin)
            }
        }

        if case .pinboard(let currentBoardID) = appState.activeBoard {
            Button("Unpin") {
                appState.unpinItem(item.id, from: currentBoardID)
            }
        }

        Button("Duplicate") {
            appState.duplicateItem(item)
        }

        Button("Share…") {
            shareItem(item)
        }

        Divider()

        Button("Delete", role: .destructive) {
            if appState.selectedItemIDs.contains(item.id) && appState.selectedItemIDs.count > 1 {
                appState.deleteItems(appState.selectedItemIDs)
            } else {
                appState.deleteItems([item.id])
            }
        }
    }

    private func shareItem(_ item: ClipboardItem) {
        var shareObjects: [Any] = []
        switch item.type {
        case .image:
            if let fn = item.imageFileName, let img = StorageManager.shared.loadImage(fileName: fn) {
                shareObjects.append(img)
            }
        case .file:
            if let paths = item.filePaths {
                shareObjects.append(contentsOf: paths.map { URL(fileURLWithPath: $0) })
            }
        case .link:
            if let raw = item.text, let url = URL(string: raw) {
                shareObjects.append(url)
            }
        case .text, .color:
            if let txt = item.text ?? item.colorHex {
                shareObjects.append(txt)
            }
        }
        guard !shareObjects.isEmpty,
              let win = NSApp.keyWindow,
              let contentView = win.contentView else { return }
        let picker = NSSharingServicePicker(items: shareObjects)
        let mouseInWin = win.convertPoint(fromScreen: NSEvent.mouseLocation)
        picker.show(relativeTo: NSRect(x: mouseInWin.x, y: mouseInWin.y, width: 1, height: 1), of: contentView, preferredEdge: .minY)
    }
}

// MARK: - Cached 16x16 Tiled Checkerboard Pattern (Zero per-frame Canvas path cost!)

private struct CheckerboardBackground: View {
    let isDark: Bool

    private static let lightTile: NSImage = makeTile(light: NSColor.white, dark: NSColor(white: 0.955, alpha: 1))
    private static let darkTile: NSImage = makeTile(light: NSColor(white: 0.16, alpha: 1), dark: NSColor(white: 0.21, alpha: 1))

    private static func makeTile(light: NSColor, dark: NSColor) -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.lockFocus()
        light.setFill()
        NSRect(x: 0, y: 0, width: 16, height: 16).fill()
        dark.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        NSRect(x: 8, y: 8, width: 8, height: 8).fill()
        img.unlockFocus()
        return img
    }

    var body: some View {
        Image(nsImage: isDark ? Self.darkTile : Self.lightTile)
            .resizable(resizingMode: .tile)
    }
}
