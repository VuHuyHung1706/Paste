import AppKit
import UniformTypeIdentifiers

/// Where an in-app drag started. Carried as a process-private marker type on the drag item,
/// so drop targets can tell PasteFlow drags apart from content dragged in from other apps.
enum ItemDragSource: String {
    case drawerCard = "com.pasteflow.drag.card"
    case stackItem = "com.pasteflow.drag.stack-item"
}

enum ItemDragProvider {
    /// Builds a drag item that drops the real content (text / rich text / URL / image / file / color)
    /// into Finder, browsers, Notes, Slack, Figma…, plus the private source marker.
    static func make(for item: ClipboardItem, source: ItemDragSource, plainText: Bool) -> NSItemProvider {
        let provider = contentProvider(for: item, plainText: plainText)
        provider.registerDataRepresentation(forTypeIdentifier: source.rawValue, visibility: .ownProcess) { completion in
            completion(Data(item.id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    static func isFrom(_ source: ItemDragSource, _ providers: [NSItemProvider]) -> Bool {
        providers.contains { $0.registeredTypeIdentifiers.contains(source.rawValue) }
    }

    private static func contentProvider(for item: ClipboardItem, plainText: Bool) -> NSItemProvider {
        let fallbackText = (item.text ?? item.colorHex ?? "") as NSString
        switch item.type {
        case .image:
            if let fn = item.imageFileName,
               let provider = NSItemProvider(contentsOf: StorageManager.shared.assetsDirectory.appendingPathComponent(fn)) {
                return provider
            }
            return NSItemProvider(object: fallbackText)
        case .file:
            if let first = item.filePaths?.first {
                return NSItemProvider(object: URL(fileURLWithPath: first) as NSURL)
            }
            return NSItemProvider(object: fallbackText)
        case .link:
            if let raw = item.text, let url = URL(string: raw) {
                let provider = NSItemProvider(object: url as NSURL)
                // Plain-text fields (terminals, code editors, chat boxes) only accept text
                provider.registerObject(raw as NSString, visibility: .all)
                return provider
            }
            return NSItemProvider(object: fallbackText)
        case .color:
            return NSItemProvider(object: (item.colorHex ?? item.text ?? "") as NSString)
        case .text:
            if !plainText, let rtf = item.rtfData {
                // Rich text first (Pages, Notes, Mail keep formatting), plain text for everything else
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: UTType.rtf.identifier, visibility: .all) { completion in
                    completion(rtf, nil)
                    return nil
                }
                provider.registerObject(fallbackText, visibility: .all)
                return provider
            }
            return NSItemProvider(object: fallbackText)
        }
    }
}
