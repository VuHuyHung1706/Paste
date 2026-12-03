import AppKit
import SwiftUI
import QuartzCore

/// Full-width bottom-edge frosted shelf using pure GPU WindowServer RenderServer Core Animation
/// (zero per-frame CPU/IPC calls, zero SwiftUI re-layout on open, 100% opaque physical slide
/// matching Paste.app's silky-smooth 60/120Hz motion).
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    static let drawerHeight: CGFloat = 326

    private let shelfView: NSVisualEffectView
    private var animationGeneration: Int = 0
    private var isShowing: Bool = false

    init(contentView: NSView) {
        let shelf = NSVisualEffectView()
        shelf.material = .hudWindow
        shelf.blendingMode = .behindWindow
        shelf.state = .active
        shelf.wantsLayer = true
        self.shelfView = shelf

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: Self.drawerHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.level = .statusBar
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.hidesOnDeactivate = false
        self.isMovable = false
        self.animationBehavior = .none

        // Fixed clipping container at the bottom edge of the screen.
        // The window frame NEVER moves per frame — WindowServer's Metal GPU translates shelfView.layer!
        let container = NSView()
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        let topHairline = NSBox()
        topHairline.boxType = .separator
        topHairline.translatesAutoresizingMaskIntoConstraints = false

        shelf.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false

        shelf.addSubview(contentView)
        shelf.addSubview(topHairline)
        container.addSubview(shelf)

        NSLayoutConstraint.activate([
            shelf.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            shelf.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            shelf.topAnchor.constraint(equalTo: container.topAnchor),
            shelf.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            contentView.leadingAnchor.constraint(equalTo: shelf.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: shelf.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: shelf.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: shelf.bottomAnchor),

            topHairline.leadingAnchor.constraint(equalTo: shelf.leadingAnchor),
            topHairline.trailingAnchor.constraint(equalTo: shelf.trailingAnchor),
            topHairline.topAnchor.constraint(equalTo: shelf.topAnchor),
            topHairline.heightAnchor.constraint(equalToConstant: 1)
        ])

        self.contentView = container
    }

    func updateScreenSharingPrivacy(showDuringScreenSharing: Bool) {
        self.sharingType = showDuringScreenSharing ? .readOnly : .none
    }

    func slideInOnActiveScreen() {
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        animationGeneration += 1
        let gen = animationGeneration
        isShowing = true

        let h = Self.drawerHeight
        let targetFrame = NSRect(
            x: screen.frame.minX,
            y: screen.frame.minY,
            width: screen.frame.width,
            height: h
        )

        let wasVisibleOnSameScreen = self.isVisible && self.frame == targetFrame
        if self.frame != targetFrame {
            self.setFrame(targetFrame, display: false)
        }

        let scale = screen.backingScaleFactor
        self.contentView?.layer?.contentsScale = scale
        self.shelfView.layer?.contentsScale = scale

        guard let layer = shelfView.layer else {
            self.alphaValue = 1.0
            self.orderFrontRegardless()
            self.makeKey()
            return
        }

        let startY: CGFloat
        if wasVisibleOnSameScreen, let pres = layer.presentation() {
            startY = pres.transform.m42
        } else {
            startY = -h
        }

        layer.removeAllAnimations()

        // Step 1: Place shelf at startY (offscreen below bezel), 100% opaque, and ensure surface is mapped & rendered!
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 1.0
        layer.transform = CATransform3DMakeTranslation(0, startY, 0)
        CATransaction.commit()

        self.ignoresMouseEvents = false
        self.alphaValue = 1.0
        if !self.isVisible {
            self.contentView?.layoutSubtreeIfNeeded()
            self.orderFrontRegardless()
            self.displayIfNeeded()
            CATransaction.flush()
        }
        self.makeKey()

        // Step 2: Launch pure GPU WindowServer slide animation on the very next turn so frame 0 NEVER gets eaten by window mapping!
        let remainingRatio = max(0.25, min(1.0, abs(startY) / h))
        let duration = 0.22 * Double(remainingRatio)

        let runSlide = { [weak self] in
            guard let self, self.animationGeneration == gen, self.isShowing, let layer = self.shelfView.layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()

            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = startY
            slide.toValue = 0.0
            slide.duration = duration
            // Paste.app silky exponential ease-out (zero bounce, locked 60/120fps on GPU RenderServer)
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
            slide.isRemovedOnCompletion = true
            layer.add(slide, forKey: "drawerSlide")
        }

        if wasVisibleOnSameScreen {
            runSlide()
        } else {
            DispatchQueue.main.async(execute: runSlide)
        }
    }

    func slideOut(completion: (() -> Void)? = nil) {
        animationGeneration += 1
        let gen = animationGeneration
        isShowing = false

        // Immediately release key-window focus & mouse hit-testing so target app can receive Direct Paste Cmd+V right away!
        self.ignoresMouseEvents = true
        if self.isKeyWindow {
            self.resignKey()
        }

        guard let layer = shelfView.layer else {
            self.orderOut(nil)
            completion?()
            return
        }

        let h = Self.drawerHeight
        let currentY = layer.presentation()?.transform.m42 ?? 0.0
        let remainingRatio = max(0.25, min(1.0, abs(-h - currentY) / h))

        layer.removeAllAnimations()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.animationGeneration == gen, !self.isShowing else { return }
            self.orderOut(nil)
            completion?()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, -h, 0)
        CATransaction.commit()

        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = currentY
        slide.toValue = -h
        slide.duration = 0.19 * Double(remainingRatio)
        // Immediate responsive launch on frame 1, silky glide under the bottom bezel (matches Paste.app close)
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.28, 0.0, 0.35, 1.0)
        slide.isRemovedOnCompletion = true
        layer.add(slide, forKey: "drawerSlide")

        CATransaction.commit()
        CATransaction.flush()
    }
}
