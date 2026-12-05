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

    private var lastTargetHeight: CGFloat = 0

    /// Resizes the panel to the SwiftUI content height while keeping its top edge in place.
    /// While on screen the change is animated, so the glass grows and shrinks together with the cards.
    func fitContentHeight(_ height: CGFloat) {
        let target = ceil(max(80, height))
        guard abs(lastTargetHeight - target) > 0.5 else { return }
        lastTargetHeight = target
        var f = frame
        let top = f.maxY
        f.size.height = target
        f.origin.y = top - target
        if let visible = (screen ?? NSScreen.main)?.visibleFrame, f.minY < visible.minY + 8 {
            f.origin.y = visible.minY + 8
        }
        guard isVisible, alphaValue > 0.01 else {
            setFrame(f, display: true)
            invalidateShadow()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
            ctx.allowsImplicitAnimation = true
            self.animator().setFrame(f, display: true)
        }, completionHandler: { [weak self] in
            self?.invalidateShadow()
        })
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

/// Where a freshly dropped card starts its flight (the drop point, in the Stack's root space).
private struct LandingInfo: Equatable {
    var origin: CGPoint
    var bounds: CGSize
    var delay: Double
}

struct PasteStackView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    /// Reports the ideal content height so the hosting panel can size itself to fit.
    var onHeightChange: ((CGFloat) -> Void)? = nil

    @State private var listContentHeight: CGFloat = 0
    @State private var rootHeight: CGFloat = 0
    @State private var hoveredKey: String? = nil
    @State private var isDropTargeted: Bool = false
    /// Ghost slot that opens where the dragged card(s) will land.
    @State private var showDropSlot: Bool = false
    /// Snapshot of the dragged items shown as ghosts (kept stable until the slot closes).
    @State private var dropSlotItems: [ClipboardItem] = []
    /// Rows that were just dropped and still have to fly from the drop point into place.
    @State private var landing: [String: LandingInfo] = [:]

    static let rootSpace = "PasteStackRoot"
    private static let maxListHeight: CGFloat = 460
    private static let cardRadius: CGFloat = StackCardStyle.radius
    private static let dropSlotID = "drop-slot"

    /// Matches the system's "snappy but soft" feel used for layout changes in the Stack.
    private static let layoutSpring = Animation.spring(duration: 0.34, bounce: 0.12)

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

    private var isDark: Bool { colorScheme == .dark }
    private var cardColor: Color { isDark ? Color(white: 0.19) : .white }

    /// Drawer cards being dragged right now (in the order they will be added).
    private var draggedItems: [ClipboardItem] {
        appState.draggingCardIDs.compactMap { id in appState.items.first(where: { $0.id == id }) }
    }

    private var acceptsCurrentDrag: Bool {
        !appState.draggingFromStack && !appState.draggingCardIDs.isEmpty
    }

    var body: some View {
        let rows = self.rows
        VStack(spacing: 0) {
            header(count: rows.count)
            if rows.isEmpty && !showDropSlot {
                emptyState
                    .transition(.opacity)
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
            guard h > 0 else { return }
            rootHeight = h
            onHeightChange?(h)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(
            // Hairline edge matching the panel's rounded mask; gains a soft accent ring while a card hovers over the Stack
            RoundedRectangle(cornerRadius: 26, style: .circular)
                .fill(Color.accentColor.opacity(showDropSlot ? 0.06 : 0))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .circular)
                        .strokeBorder(
                            showDropSlot ? Color.accentColor.opacity(0.85) : Color.white.opacity(isDark ? 0.14 : 0.45),
                            lineWidth: showDropSlot ? 2 : 1
                        )
                )
                .allowsHitTesting(false)
        )
        .coordinateSpace(name: Self.rootSpace)
        .onDrop(of: [UTType.item], isTargeted: $isDropTargeted) { providers, location in
            handleDrop(providers, at: location)
        }
        .onChange(of: isDropTargeted) { _, targeted in
            updateDropSlot(targeted: targeted)
        }
    }

    // MARK: Drop

    private func updateDropSlot(targeted: Bool) {
        if targeted {
            guard acceptsCurrentDrag else { return }
            dropSlotItems = draggedItems
            guard !dropSlotItems.isEmpty else { return }
            withAnimation(Self.layoutSpring) { showDropSlot = true }
        } else {
            // Short grace period: when the card is actually dropped, handleDrop swaps the ghost slot
            // for the real card in place instead of collapsing and re-opening the gap.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard !isDropTargeted, showDropSlot else { return }
                withAnimation(.spring(duration: 0.3, bounce: 0)) { showDropSlot = false }
            }
        }
    }

    /// Accepts cards dragged from the ⇧⌘V drawer and appends them to the Stack.
    private func handleDrop(_ providers: [NSItemProvider], at location: CGPoint) -> Bool {
        // Never re-add an item that is being dragged out of the Stack itself
        if appState.draggingFromStack || ItemDragProvider.isFrom(.stackItem, providers) { return false }
        let ids = appState.draggingCardIDs
        guard !ids.isEmpty else { return false }
        // The marker proves the drag came from a drawer card; without it, only trust the IDs while the drawer is open.
        guard ItemDragProvider.isFrom(.drawerCard, providers) || appState.isDrawerVisible else { return false }

        // Predict the row keys the new items will get, so their landing state exists before they are inserted
        // (SwiftUI may re-render synchronously in between the state changes below).
        var counts: [UUID: Int] = [:]
        for id in appState.pasteStackItemIDs { counts[id, default: 0] += 1 }
        let validIDs = ids.filter { id in appState.items.contains(where: { $0.id == id }) }
        var newKeys: [String] = []
        for id in validIDs {
            let n = counts[id, default: 0]
            counts[id] = n + 1
            newKeys.append("\(id.uuidString)-\(n)")
        }
        if appState.pasteStackOrder == .lifo { newKeys.reverse() }

        var instant = Transaction()
        instant.disablesAnimations = true
        let bounds = CGSize(width: PasteStackPanel.panelWidth, height: max(rootHeight, 1))
        withTransaction(instant) {
            for (i, key) in newKeys.enumerated() {
                landing[key] = LandingInfo(origin: location, bounds: bounds, delay: Double(i) * 0.045)
            }
        }

        appState.addToPasteStack(ids: ids)
        // The real card(s) now sit exactly where the ghost slot was: swap without animation so nothing jumps.
        withTransaction(instant) { showDropSlot = false }
        appState.draggingCardIDs = []

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            for key in newKeys { landing[key] = nil }
        }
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
                    withAnimation(Self.layoutSpring) {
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
                    withAnimation(Self.layoutSpring) {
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
        let isFIFO = appState.pasteStackOrder == .fifo

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: needsScroll) {
                VStack(spacing: 10) {
                    if showDropSlot && !isFIFO { dropSlot(isFIFO: isFIFO) }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { displayIdx, row in
                        let info = landing[row.key]
                        stackCard(row, displayIndex: displayIdx, total: rows.count)
                            .modifier(LandingEffect(info: info))
                            .zIndex(info != nil ? 1 : 0)
                            .transition(.asymmetric(
                                insertion: info != nil ? .identity : .move(edge: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.92).combined(with: .opacity)
                            ))
                    }
                    if showDropSlot && isFIFO { dropSlot(isFIFO: isFIFO) }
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
            // Let a landing card fly in from outside the list (header / footer) without being clipped.
            .scrollClipDisabled(!needsScroll)
            .frame(height: min(measured, Self.maxListHeight))
            .onPreferenceChange(StackListHeightKey.self) { h in
                guard abs(h - listContentHeight) > 0.5 else { return }
                if listContentHeight > 0 {
                    withAnimation(Self.layoutSpring) { listContentHeight = h }
                } else {
                    listContentHeight = h
                }
            }
            .onChange(of: showDropSlot) { _, shown in
                guard shown, needsScroll else { return }
                withAnimation(Self.layoutSpring) {
                    proxy.scrollTo(Self.dropSlotID, anchor: isFIFO ? .bottom : .top)
                }
            }
        }
        .animation(Self.layoutSpring, value: appState.pasteStackItemIDs)
    }

    /// Ghost outline(s) of the dragged card(s), sized exactly like the cards they become.
    private func dropSlot(isFIFO: Bool) -> some View {
        let ghosts = isFIFO ? dropSlotItems : dropSlotItems.reversed()
        let shape = RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
        return VStack(spacing: 10) {
            ForEach(ghosts) { item in
                StackCardFace(item: item, isDark: isDark)
                    .hidden()
                    .background(shape.fill(Color.accentColor.opacity(isDark ? 0.16 : 0.10)))
                    .overlay(
                        shape.strokeBorder(
                            Color.accentColor.opacity(0.55),
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                        )
                    )
            }
        }
        .id(Self.dropSlotID)
        .transition(.asymmetric(
            insertion: .scale(scale: 0.96, anchor: isFIFO ? .top : .bottom).combined(with: .opacity),
            removal: .opacity
        ))
    }

    // MARK: Card

    private func stackCard(_ row: Row, displayIndex: Int, total: Int) -> some View {
        let item = row.item
        let hovered = hoveredKey == row.key

        return StackCardFace(item: item, isDark: isDark)
            .overlay(alignment: .topLeading) {
                if hovered {
                    Button {
                        withAnimation(Self.layoutSpring) {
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
                withAnimation(Self.layoutSpring) {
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
                    withAnimation(Self.layoutSpring) {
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
        withAnimation(Self.layoutSpring) {
            appState.movePasteStackItem(from: row.realIndex, by: delta)
        }
    }
}

// MARK: - Landing Animation

/// A just-dropped card starts exactly where the drag image was released (same face, same size),
/// slightly lifted, then springs down into its slot in the list.
private struct LandingEffect: ViewModifier {
    let info: LandingInfo?

    @State private var offset: CGSize = .zero
    @State private var scale: CGFloat = 1
    @State private var lifted = false
    @State private var waiting: Bool

    init(info: LandingInfo?) {
        self.info = info
        _waiting = State(initialValue: info != nil)
    }

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geo in
                    Color.clear.onAppear {
                        launch(from: geo.frame(in: .named(PasteStackView.rootSpace)))
                    }
                }
            )
            .shadow(color: .black.opacity(lifted ? 0.22 : 0), radius: lifted ? 16 : 0, y: lifted ? 9 : 0)
            .scaleEffect(scale)
            .offset(offset)
            .opacity(waiting ? 0 : 1)
    }

    private func launch(from frame: CGRect) {
        guard let info, waiting else { return }
        // Start centered on the drop point, kept fully inside the panel so it is never clipped.
        let halfW = frame.width / 2, halfH = frame.height / 2
        let cx = min(max(info.origin.x, halfW + 4), info.bounds.width - halfW - 4)
        let cy = min(max(info.origin.y, halfH + 4), max(halfH + 4, info.bounds.height - halfH - 4))

        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            offset = CGSize(width: cx - frame.midX, height: cy - frame.midY)
            scale = 1.035
            lifted = true
            waiting = false
        }
        // Next runloop turn so the start pose is committed before the spring begins.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01 + info.delay) {
            withAnimation(.spring(duration: 0.52, bounce: 0.2)) {
                offset = .zero
                scale = 1
                lifted = false
            }
        }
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
