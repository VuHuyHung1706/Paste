import SwiftUI
import AppKit

/// Compact floating HUD panel for Paste Stack (FIFO / LIFO batch paste queue) with Paste.app aesthetics & spring slide animation.
final class PasteStackPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 308, height: 390),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isMovableByWindowBackground = true
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = true

        let visualEffect = NSVisualEffectView()
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 16
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.75
        visualEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        contentView.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
        ])

        self.contentView = visualEffect
    }

    private var hasPositionedOnce = false

    private func positionOnActiveScreen() {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let x = screen.visibleFrame.maxX - 332
            let y = min(screen.visibleFrame.minY + 360, screen.visibleFrame.maxY - 410)
            self.setFrameOrigin(NSPoint(x: x, y: max(screen.visibleFrame.minY + 24, y)))
        }
    }

    func animateShow() {
        if !hasPositionedOnce {
            positionOnActiveScreen()
            hasPositionedOnce = true
        }
        let targetFrame = self.frame
        var startFrame = targetFrame
        startFrame.origin.y -= 18
        self.alphaValue = 0.0
        self.setFrame(startFrame, display: true)
        self.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.19, 1.0, 0.22, 1.0)
            self.animator().setFrame(targetFrame, display: true)
            self.animator().alphaValue = 1.0
        }
    }

    func animateHide() {
        let currentFrame = self.frame
        var endFrame = currentFrame
        endFrame.origin.y -= 14

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().setFrame(endFrame, display: true)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.orderOut(nil)
            self?.setFrame(currentFrame, display: false)
        })
    }
}

struct PasteStackView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.24))
                        .frame(width: 14, height: 14)
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                }

                Text("Paste Stack")
                    .font(.system(size: 13.5, weight: .semibold))

                if !appState.pasteStackItems.isEmpty {
                    Text("\(appState.pasteStackItems.count)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor))
                }

                Spacer()

                if !appState.pasteStackItems.isEmpty {
                    Button("Clear") {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                            appState.clearPasteStack()
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                }

                Button {
                    appState.togglePasteStack()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(.secondary.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Order selector
            Picker("", selection: $appState.pasteStackOrder) {
                ForEach(PasteStackOrder.allCases, id: \.self) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider().opacity(0.2)

            // Stack List
            if appState.pasteStackItems.isEmpty {
                VStack(spacing: 9) {
                    Spacer()
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 32, weight: .ultraLight))
                        .foregroundColor(.secondary.opacity(0.75))
                    Text("Stack is empty")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Copy items in any app — they will queue here automatically in order.")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 22)
                    Spacer()
                }
            } else {
                let ordered = appState.pasteStackOrder == .fifo
                    ? Array(appState.pasteStackItems.enumerated())
                    : Array(appState.pasteStackItems.enumerated().reversed())

                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(Array(ordered.enumerated()), id: \.element.offset) { displayIdx, pair in
                            let (realIndex, item) = pair
                            let isNext = displayIdx == 0
                            HStack(spacing: 9) {
                                Text("\(displayIdx + 1)")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .foregroundColor(isNext ? .white : .secondary)
                                    .frame(width: 21, height: 21)
                                    .background(Circle().fill(isNext ? Color.accentColor : Color.primary.opacity(0.10)))

                                if let icon = StorageManager.shared.appIcon(for: item.sourceAppBundleID) {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 18, height: 18)
                                } else {
                                    Image(systemName: item.type.systemImage)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                }

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(itemPreviewLine(item))
                                        .font(.system(size: 12, weight: isNext ? .semibold : .regular))
                                        .lineLimit(1)
                                    if isNext {
                                        Text("Next to paste")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundColor(.accentColor)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                HStack(spacing: 4) {
                                    if ordered.count > 1 {
                                        Button {
                                            let delta = appState.pasteStackOrder == .fifo ? -1 : 1
                                            appState.movePasteStackItem(from: realIndex, by: delta)
                                        } label: {
                                            Image(systemName: "chevron.up")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(displayIdx == 0)
                                        .opacity(displayIdx == 0 ? 0.25 : 0.85)

                                        Button {
                                            let delta = appState.pasteStackOrder == .fifo ? 1 : -1
                                            appState.movePasteStackItem(from: realIndex, by: delta)
                                        } label: {
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(displayIdx == ordered.count - 1)
                                        .opacity(displayIdx == ordered.count - 1 ? 0.25 : 0.85)
                                    }

                                    Button {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                            appState.removeFromPasteStack(at: realIndex)
                                        }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isNext ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(isNext ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1.2)
                                    )
                            )
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                    appState.pasteSpecificFromStack(at: realIndex)
                                }
                            }
                            .transition(.asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.88).combined(with: .opacity)
                            ))
                        }
                    }
                    .padding(11)
                    .animation(.spring(response: 0.28, dampingFraction: 0.82), value: appState.pasteStackItemIDs)
                }
            }

            Divider().opacity(0.2)

            // Footer
            HStack {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        appState.pasteNextFromStack()
                    }
                } label: {
                    Label("Paste Next", systemImage: "doc.on.clipboard")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.pasteStackItems.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 308, height: 390)
    }

    private func itemPreviewLine(_ item: ClipboardItem) -> String {
        if let custom = item.customTitle, !custom.isEmpty { return custom }
        switch item.type {
        case .text, .link:
            return (item.text ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        case .color:
            return item.colorHex ?? "Color"
        case .image:
            return "Image (\(item.footerSummary))"
        case .file:
            return item.text ?? "File"
        }
    }
}
