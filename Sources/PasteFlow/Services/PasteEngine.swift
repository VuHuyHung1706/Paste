import Foundation
import AppKit
import CoreGraphics

@MainActor
final class PasteEngine {
    static let shared = PasteEngine()

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Writes one or more clipboard items to NSPasteboard.general.
    func copyToPasteboard(items: [ClipboardItem], asPlainText: Bool, monitor: ClipboardMonitor) {
        guard !items.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()

        if items.count == 1, let item = items.first {
            writeSingle(item: item, to: pb, asPlainText: asPlainText)
        } else {
            // Multiple items: join text representations or write multiple file URLs if all files
            if items.allSatisfy({ $0.type == .file }) {
                let urls = items.flatMap { ($0.filePaths ?? []).map { URL(fileURLWithPath: $0) as NSURL } }
                pb.writeObjects(urls)
            } else {
                let joined = items.compactMap { $0.text }.joined(separator: "\n")
                pb.setString(joined, forType: .string)
            }
        }

        monitor.markInternalWrite()
    }

    private func writeSingle(item: ClipboardItem, to pb: NSPasteboard, asPlainText: Bool) {
        switch item.type {
        case .text:
            if asPlainText {
                pb.setString(item.text ?? "", forType: .string)
            } else {
                var types: [NSPasteboard.PasteboardType] = [.string]
                if item.rtfData != nil { types.append(.rtf) }
                if item.htmlString != nil { types.append(.html) }
                pb.declareTypes(types, owner: nil)
                if let rtf = item.rtfData { pb.setData(rtf, forType: .rtf) }
                if let html = item.htmlString, let d = html.data(using: .utf8) { pb.setData(d, forType: .html) }
                pb.setString(item.text ?? "", forType: .string)
            }

        case .link, .color:
            pb.setString(item.text ?? item.colorHex ?? "", forType: .string)

        case .image:
            if asPlainText, let txt = item.text {
                pb.setString(txt, forType: .string)
            } else if let fileName = item.imageFileName {
                // Write BOTH PNG and TIFF so pasting works cleanly in Chrome, Slack, Figma, Discord, Notion AND native apps!
                let fileURL = StorageManager.shared.assetsDirectory.appendingPathComponent(fileName)
                let pngData = try? Data(contentsOf: fileURL)
                let img = StorageManager.shared.loadImage(fileName: fileName)
                let tiffData = img?.tiffRepresentation

                var types: [NSPasteboard.PasteboardType] = []
                if pngData != nil { types.append(.png) }
                if tiffData != nil { types.append(.tiff) }
                if !types.isEmpty {
                    pb.declareTypes(types, owner: nil)
                    if let pngData { pb.setData(pngData, forType: .png) }
                    if let tiffData { pb.setData(tiffData, forType: .tiff) }
                } else if let img {
                    pb.writeObjects([img])
                }
            }

        case .file:
            if asPlainText {
                pb.setString((item.filePaths ?? []).joined(separator: "\n"), forType: .string)
            } else if let paths = item.filePaths {
                let urls = paths.map { URL(fileURLWithPath: $0) as NSURL }
                pb.writeObjects(urls)
            }
        }
    }

    /// Pastes into the previously active app via CGEvent Cmd+V if Direct Paste & Accessibility are enabled.
    func triggerDirectPaste(targetApp: NSRunningApplication?, settings: AppSettings) {
        guard settings.pasteMode == .toActiveApp else { return }
        guard Self.isAccessibilityTrusted(prompt: false) else { return }

        if let targetApp, !targetApp.isTerminated {
            // Official macOS 14+ activation handoff from accessory panel back to target app
            NSApp.yieldActivation(to: targetApp)
            targetApp.activate(options: [])
        }

        // Wait for drawer slideOut + orderOut (0.19s) and target app activation before posting Cmd+V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            Self.postCommandV()
        }
    }

    /// Posts a synthetic ⌘V to whatever app or field currently has keyboard focus.
    static func postCommandV() {
        // Use .privateState so any lingering physical modifier (like Shift from ⇧↩) never corrupts Cmd+V
        let source = CGEventSource(stateID: .privateState)
        let keyV: CGKeyCode = 9 // 'V'
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
