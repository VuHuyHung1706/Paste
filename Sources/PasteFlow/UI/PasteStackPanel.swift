import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Compact floating glass panel for Paste Stack (FIFO / LIFO batch paste queue).
/// The panel height follows its SwiftUI content, anchored at the top edge.
final class PasteStackPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static let panelWidth: CGFloat = 300
    private static let cornerRadius: CGFloat = 26

    private var hasPositionedOnce = false
    private var visibilityGeneration = 0

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 220),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        // Sits just above the ⇧⌘V drawer so it stays a visible drop target while dragging cards.
        self.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Cards must start drags instead of moving the window; the header is the move handle.
        self.isMovableByWindowBackground = false
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true
        self.animationBehavior = .none

        // Behind-window blur ignores layer.cornerRadius, so the rounded shape comes from maskImage
        // (this also gives the window shadow the rounded outline).
        let glass = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 220))
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        glass.autoresizingMask = [.width, .height]

        // Plain autoresizing keeps the SwiftUI content exactly the size of the window at all times.
        contentView.translatesAutoresizingMaskIntoConstraints = true
        contentView.frame = glass.bounds
        contentView.autoresizingMask = [.width, .height]
        glass.addSubview(contentView)

        self.contentView = glass
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    /// Resizes the panel to the SwiftUI content height while keeping its top edge in place.
    func fitContentHeight(_ height: CGFloat) {
        let target = ceil(max(80, height))
        guard abs(frame.height - target) > 0.5 else { return }
        var f = frame
        let top = f.maxY
        f.size.height = target
        f.origin.y = top - target
        if let visible = (screen ?? NSScreen.main)?.visibleFrame, f.minY < visible.minY + 8 {
            f.origin.y = visible.minY + 8
        }
        setFrame(f, display: true)
        invalidateShadow()
    }

    private func positionOnActiveScreen() {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        // Keep the whole panel (up to ~520pt) above the 326pt drawer when there is room.
        let top = min(visible.minY + OverlayPanel.drawerHeight + 540, visible.maxY - 20)
        let x = visible.maxX - Self.panelWidth - 24
        setFrameOrigin(NSPoint(x: x, y: max(visible.minY + 8, top - frame.height)))
    }

    func animateShow() {
        if !hasPositionedOnce {
            positionOnActiveScreen()
            hasPositionedOnce = true
        }
        visibilityGeneration += 1
        if !isVisible { alphaValue = 0 }
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
            self.animator().alphaValue = 1.0
        }
    }

    func animateHide() {
        visibilityGeneration += 1
        let gen = visibilityGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self, self.visibilityGeneration == gen else { return }
            self.orderOut(nil)
        })
    }
}

// MARK: - Stack View

private struct StackPanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct StackListHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PasteStackView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    /// Reports the ideal content height so the hosting panel can size itself to fit.
    var onHeightChange: ((CGFloat) -> Void)? = nil

    @State private var listContentHeight: CGFloat = 0
    @State private var hoveredKey: String? = nil
    @State private var isDropTargeted: Bool = false

    private static let maxListHeight: CGFloat = 460
    private static let cardRadius: CGFloat = 18
    private static let accessoryWidth: CGFloat = 50

    private struct Row: Identifiable {
        let key: String
        let realIndex: Int
        let item: ClipboardItem
        var id: String { key }
    }

    /// Rows in display order. `realIndex` always points into `pasteStackItemIDs`.
    private var rows: [Row] {
        var occurrences: [UUID: Int] = [:]
        var result: [Row] = []
        for (idx, id) in appState.pasteStackItemIDs.enumerated() {
            guard let item = appState.items.first(where: { $0.id == id }) else { continue }
            let n = occurrences[id, default: 0]
            occurrences[id] = n + 1
            result.append(Row(key: "\(id.uuidString)-\(n)", realIndex: idx, item: item))
        }
        return appState.pasteStackOrder == .fifo ? result : result.reversed()
    }

    // MARK: Palette

    private var isDark: Bool { colorScheme == .dark }
    private var cardColor: Color { isDark ? Color(white: 0.19) : .white }
    private var cardTextColor: Color { isDark ? Color.white.opacity(0.92) : Color(red: 0.11, green: 0.11, blue: 0.12) }
    private var accessoryStripColor: Color { isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.035) }

    var body: some View {
        let rows = self.rows
        VStack(spacing: 0) {
            header(count: rows.count)
            if rows.isEmpty {
                emptyState
            } else {
                stackList(rows)
            }
            stackFooter(count: rows.count)
        }
        .frame(width: PasteStackPanel.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: StackPanelHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(StackPanelHeightKey.self) { h in
            if h > 0 { onHeightChange?(h) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(
            // Hairline edge matching the panel's rounded mask; turns into an accent ring while a card hovers over the Stack
            RoundedRectangle(cornerRadius: 26, style: .circular)
                .fill(Color.accentColor.opacity(isDropTargeted ? 0.10 : 0))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .circular)
                        .strokeBorder(
                            isDropTargeted ? Color.accentColor : Color.white.opacity(isDark ? 0.14 : 0.45),
                            lineWidth: isDropTargeted ? 2.5 : 1
                        )
                )
                .allowsHitTesting(false)
        )
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
        .onDrop(of: [UTType.item], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    /// Accepts cards dragged from the ⇧⌘V drawer and appends them to the Stack.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        // Never re-add an item that is being dragged out of the Stack itself
        if appState.draggingFromStack || ItemDragProvider.isFrom(.stackItem, providers) { return false }
        let ids = appState.draggingCardIDs
        guard !ids.isEmpty else { return false }
        // The marker proves the drag came from a drawer card; without it, only trust the IDs while the drawer is open.
        guard ItemDragProvider.isFrom(.drawerCard, providers) || appState.isDrawerVisible else { return false }
        appState.draggingCardIDs = []
        appState.addToPasteStack(ids: ids)
        return true
    }

    // MARK: Header

    private func header(count: Int) -> some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            Text("Stack")
                .font(.system(size: 17, weight: .semibold))

            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 0)

            Menu {
                Button("Paste Next") {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        appState.pasteNextFromStack()
                    }
                }
                .disabled(count == 0)

                Divider()

                Picker("Paste Order", selection: $appState.pasteStackOrder) {
                    ForEach(PasteStackOrder.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .pickerStyle(.inline)

                Divider()

                Button("Clear Stack", role: .destructive) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        appState.clearPasteStack()
                    }
                }
                .disabled(count == 0)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Stack options")

            Button {
                appState.togglePasteStack()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundColor(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close Paste Stack")
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 15)
        .padding(.bottom, 13)
        .background(WindowDragHandle())
    }

    // MARK: Footer Hint

    @ViewBuilder
    private func stackFooter(count: Int) -> some View {
        if !appState.isAccessibilityTrusted {
            Button {
                _ = PasteEngine.isAccessibilityTrusted(prompt: true)
                PasteEngine.openAccessibilitySettings()
            } label: {
                Label("Enable Accessibility to paste with ⌘V", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundColor(.orange)
            .padding(.horizontal, 16)
            .padding(.top, -4)
            .padding(.bottom, 14)
            // Pick up the permission as soon as it is granted in System Settings
            .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
                appState.refreshAccessibilityStatus()
            }
        } else if count > 0 {
            Text("Press ⌘V in any app to paste the next item")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .padding(.top, -4)
                .padding(.bottom, 14)
        }
    }

    // MARK: Empty State

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 22, weight: .light))
                .foregroundColor(.secondary)
            Text("Stack is empty")
                .font(.system(size: 13.5, weight: .semibold))
            Text("Copy items in any app, or drag cards here from PasteFlow — they line up in order.")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                .fill(cardColor.opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    // MARK: List

    private func stackList(_ rows: [Row]) -> some View {
        let estimated = CGFloat(rows.count) * 66 + 16
        let measured = listContentHeight > 0 ? listContentHeight : estimated
        let needsScroll = measured > Self.maxListHeight

        return ScrollView(.vertical, showsIndicators: needsScroll) {
            VStack(spacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { displayIdx, row in
                    stackCard(row, displayIndex: displayIdx, total: rows.count)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .scale(scale: 0.9).combined(with: .opacity)
                        ))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 14)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: StackListHeightKey.self, value: geo.size.height)
                }
            )
        }
        .scrollDisabled(!needsScroll)
        .frame(height: min(measured, Self.maxListHeight))
        .onPreferenceChange(StackListHeightKey.self) { h in
            if abs(h - listContentHeight) > 0.5 { listContentHeight = h }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: appState.pasteStackItemIDs)
    }

    // MARK: Card

    private func stackCard(_ row: Row, displayIndex: Int, total: Int) -> some View {
        let item = row.item
        let hovered = hoveredKey == row.key
        let accessory = hasAccessory(item)

        return Text(primaryLine(for: item))
            .font(.system(size: 14.5))
            .foregroundColor(cardTextColor)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .padding(.leading, 16)
            .padding(.trailing, accessory ? Self.accessoryWidth + 12 : 16)
            .padding(.vertical, 14)
            .background(cardColor)
            .overlay(alignment: .trailing) {
                if accessory {
                    accessoryView(for: item)
                        .frame(width: Self.accessoryWidth)
                        .frame(maxHeight: .infinity)
                        .background(accessoryStripColor)
                        .clipped()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
            .overlay(alignment: .topLeading) {
                if hovered {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            appState.removeFromPasteStack(at: row.realIndex)
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .transition(.opacity)
                    .help("Remove from Stack")
                }
            }
            .shadow(color: Color.black.opacity(hovered ? 0.16 : 0.08), radius: hovered ? 7 : 3, y: hovered ? 3 : 1)
            .scaleEffect(hovered ? 1.012 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.8), value: hovered)
            .contentShape(RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous))
            .onHover { inside in
                if inside {
                    hoveredKey = row.key
                } else if hoveredKey == row.key {
                    hoveredKey = nil
                }
            }
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                    appState.pasteSpecificFromStack(at: row.realIndex)
                }
            }
            // Drag the item straight out into any app (Finder, browser, Notes, Slack…) to drop its content there
            .onDrag {
                appState.draggingPinboardID = nil
                appState.draggingFromStack = true
                appState.draggingCardIDs = [item.id]
                return ItemDragProvider.make(for: item, source: .stackItem, plainText: appState.effectivePlainTextMode)
            }
            .contextMenu {
                Button("Paste Now") {
                    appState.pasteSpecificFromStack(at: row.realIndex)
                }
                Divider()
                Button("Move Up") { move(row, displayDelta: -1) }
                    .disabled(displayIndex == 0)
                Button("Move Down") { move(row, displayDelta: 1) }
                    .disabled(displayIndex == total - 1)
                Divider()
                Button("Remove from Stack", role: .destructive) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        appState.removeFromPasteStack(at: row.realIndex)
                    }
                }
            }
            .help(displayIndex == 0
                  ? "Next to paste · Double-click to paste now, or drag into any app"
                  : "Double-click to paste now, or drag into any app")
    }

    /// Moves a row up/down visually, translating to the underlying array direction for FIFO / LIFO.
    private func move(_ row: Row, displayDelta: Int) {
        let delta = appState.pasteStackOrder == .fifo ? displayDelta : -displayDelta
        appState.movePasteStackItem(from: row.realIndex, by: delta)
    }

    // MARK: Card Content

    private func primaryLine(for item: ClipboardItem) -> String {
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        switch item.type {
        case .link:
            return Self.displayURL(item.text ?? "")
        case .text:
            return (item.text ?? "")
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        case .color:
            return (item.colorHex ?? item.text ?? "Color").uppercased()
        case .image:
            return "Image · \(item.footerSummary)"
        case .file:
            return item.text ?? "File"
        }
    }

    /// "https://www.example.com/path/" -> "example.com/path"
    private static func displayURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] where s.lowercased().hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if s.lowercased().hasPrefix("www.") { s = String(s.dropFirst(4)) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private func hasAccessory(_ item: ClipboardItem) -> Bool {
        switch item.type {
        case .text: return false
        case .link, .image, .file, .color: return true
        }
    }

    @ViewBuilder
    private func accessoryView(for item: ClipboardItem) -> some View {
        switch item.type {
        case .link:
            linkBadge(for: item)
        case .image:
            if let fn = item.imageFileName, let thumb = StorageManager.shared.loadThumbnail(fileName: fn) {
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 15))
                    .foregroundColor(.secondary)
            }
        case .file:
            if let first = item.filePaths?.first {
                Image(nsImage: StorageManager.shared.fileIcon(forPath: first))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
            }
        case .color:
            ColorParser.swiftUIColor(fromHex: item.colorHex ?? "#000000")
        case .text:
            EmptyView()
        }
    }

    /// Small square monogram tile for the link's site (stable color per host).
    private func linkBadge(for item: ClipboardItem) -> some View {
        let host = item.linkMetadata?.host
            ?? URL(string: item.text ?? "")?.host
            ?? "?"
        let cleanHost = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
        // Use the site's main domain label (staging.bloom-plantshop.com -> "B"), not the subdomain.
        let labels = cleanHost.split(separator: ".")
        let siteLabel = labels.count >= 2 ? labels[labels.count - 2] : Substring(cleanHost)
        let letter = siteLabel.first.map { String($0).uppercased() } ?? "?"
        let palette: [Color] = [
            Color(red: 0.16, green: 0.42, blue: 0.27),
            Color(red: 0.20, green: 0.40, blue: 0.75),
            Color(red: 0.60, green: 0.30, blue: 0.70),
            Color(red: 0.85, green: 0.42, blue: 0.16),
            Color(red: 0.78, green: 0.22, blue: 0.30),
            Color(red: 0.13, green: 0.55, blue: 0.60),
            Color(red: 0.35, green: 0.35, blue: 0.40)
        ]
        let hash = cleanHost.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        let tint = palette[hash % palette.count]

        return Text(letter)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .frame(width: 20, height: 20)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint))
    }
}

// MARK: - Header Move Handle

/// Lets the user move the Stack panel by dragging its header (the card list is reserved for drag & drop).
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { HandleView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class HandleView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
