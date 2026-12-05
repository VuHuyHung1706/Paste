import Foundation
import SwiftUI
import AppKit

// MARK: - Content Type

enum ClipboardItemType: String, Codable, CaseIterable, Identifiable {
    case text
    case link
    case image
    case file
    case color

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: return "Text"
        case .link: return "Link"
        case .image: return "Image"
        case .file: return "File"
        case .color: return "Color"
        }
    }

    var systemImage: String {
        switch self {
        case .text: return "doc.text"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "doc"
        case .color: return "paintpalette"
        }
    }

    var defaultAccentHex: String {
        switch self {
        case .text: return "#4A90E2"
        case .link: return "#34C759"
        case .image: return "#AF52DE"
        case .file: return "#FF9500"
        case .color: return "#FF2D55"
        }
    }
}

// MARK: - Link Metadata

struct LinkMetadata: Codable, Equatable, Hashable {
    var title: String?
    var host: String?
    var description: String?
    var faviconPath: String?
    var previewImageFileName: String?
}

// MARK: - Clipboard Item

struct ClipboardItem: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var type: ClipboardItemType
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// Optional custom title (via Rename)
    var customTitle: String?

    /// Plain text representation (always populated for text/link/color, and paths/names for files)
    var text: String?

    /// Rich data (RTF or HTML) stored as base64 or Data for lossless rich-text paste
    var rtfData: Data?
    var htmlString: String?

    /// Image relative filename inside assets directory
    var imageFileName: String?
    var imageWidth: Int?
    var imageHeight: Int?
    var imageByteSize: Int?

    /// File URLs (for single or multiple files)
    var filePaths: [String]?

    /// Normalized hex color string e.g. "#FF5733"
    var colorHex: String?

    /// Link preview metadata
    var linkMetadata: LinkMetadata?

    /// Source app metadata
    var sourceAppName: String?
    var sourceAppBundleID: String?
    var headerColorHex: String?

    /// Pinboard IDs this item belongs to (empty = only in Clipboard History)
    var pinboardIDs: [UUID] = []

    /// Whether item is still in general Clipboard History (false if manually created directly inside a pinboard)
    var inHistory: Bool = true

    /// Dedup fingerprint
    var contentHash: String

    var isPinned: Bool {
        !pinboardIDs.isEmpty
    }

    var displayTitle: String {
        if let custom = customTitle, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return custom
        }
        switch type {
        case .text:
            return "Text"
        case .link:
            return "Link"
        case .image:
            return "Image"
        case .file:
            if let paths = filePaths, paths.count > 1 {
                return "\(paths.count) Files"
            }
            return "File"
        case .color:
            return "Color"
        }
    }

    var characterCount: Int {
        text?.count ?? 0
    }

    var wordCount: Int {
        guard let t = text else { return 0 }
        return t.split { $0.isWhitespace || $0.isNewline }.count
    }

    var relativeTimeString: String {
        let interval = Date().timeIntervalSince(updatedAt)
        if interval < 45 { return "now" }
        let mins = Int(interval / 60)
        if mins == 1 { return "1 minute ago" }
        if mins < 60 { return "\(mins) minutes ago" }
        let hours = Int(interval / 3600)
        if hours == 1 { return "1 hour ago" }
        if hours < 24 { return "\(hours) hours ago" }
        let days = Int(interval / 86400)
        if days == 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df.string(from: updatedAt)
    }

    var footerSummary: String {
        switch type {
        case .text:
            let chars = characterCount
            return chars == 1 ? "1 character" : "\(chars) characters"
        case .link:
            if let host = linkMetadata?.host, !host.isEmpty {
                return host
            }
            if let raw = text, let url = URL(string: raw), let host = url.host {
                return host
            }
            return "URL"
        case .image:
            if let w = imageWidth, let h = imageHeight {
                return "\(w) × \(h)"
            }
            return "Image"
        case .file:
            if let paths = filePaths {
                if paths.count == 1, let first = paths.first {
                    let ext = URL(fileURLWithPath: first).pathExtension.uppercased()
                    return ext.isEmpty ? "File" : "\(ext) file"
                }
                return "\(paths.count) files"
            }
            return "File"
        case .color:
            return colorHex?.uppercased() ?? (text ?? "Color")
        }
    }
}

// MARK: - Pinboard

enum PinboardColor: String, Codable, CaseIterable, Identifiable {
    case red
    case orange
    case yellow
    case green
    case blue
    case purple
    case pink
    case gray

    var id: String { rawValue }

    var swiftUIColor: Color {
        switch self {
        case .red:    return Color(red: 0.96, green: 0.33, blue: 0.28)
        case .orange: return Color(red: 1.00, green: 0.58, blue: 0.05)
        case .yellow: return Color(red: 1.00, green: 0.75, blue: 0.00)
        case .green:  return Color(red: 0.30, green: 0.85, blue: 0.39)
        case .blue:   return Color(red: 0.35, green: 0.64, blue: 0.98)
        case .purple: return Color(red: 0.71, green: 0.38, blue: 0.91)
        case .pink:   return Color(red: 1.00, green: 0.30, blue: 0.43)
        case .gray:   return Color(red: 0.56, green: 0.56, blue: 0.58)
        }
    }

    var displayName: String {
        rawValue.capitalized
    }
}

struct Pinboard: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var color: PinboardColor = .blue
    var createdAt: Date = Date()
}

// MARK: - Settings

enum HistoryRetention: String, Codable, CaseIterable, Identifiable {
    case oneDay = "1 Day"
    case oneWeek = "1 Week"
    case oneMonth = "1 Month"
    case oneYear = "1 Year"
    case forever = "Forever"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .oneDay: return "Day"
        case .oneWeek: return "Week"
        case .oneMonth: return "Month"
        case .oneYear: return "Year"
        case .forever: return "Forever"
        }
    }

    var sliderIndex: Int {
        switch self {
        case .oneDay: return 0
        case .oneWeek: return 1
        case .oneMonth: return 2
        case .oneYear: return 3
        case .forever: return 4
        }
    }

    static func from(sliderIndex: Int) -> HistoryRetention {
        switch max(0, min(4, sliderIndex)) {
        case 0: return .oneDay
        case 1: return .oneWeek
        case 2: return .oneMonth
        case 3: return .oneYear
        default: return .forever
        }
    }

    var timeInterval: TimeInterval? {
        switch self {
        case .oneDay: return 86400
        case .oneWeek: return 86400 * 7
        case .oneMonth: return 86400 * 30
        case .oneYear: return 86400 * 365
        case .forever: return nil
        }
    }
}

enum PasteActionMode: String, Codable, CaseIterable, Identifiable {
    case toActiveApp = "To active app"
    case toClipboard = "To clipboard"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .toActiveApp:
            return "Paste selected items directly into the application you are currently using."
        case .toClipboard:
            return "Copy selected items to the system clipboard to paste manually later."
        }
    }
}

struct ShortcutSpec: Codable, Equatable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier flags (cmdKey, shiftKey, optionKey, controlKey)

    static let defaultActivate = ShortcutSpec(keyCode: 9, modifiers: 0x0100 | 0x0200)      // ⇧⌘V
    static let defaultPasteStack = ShortcutSpec(keyCode: 8, modifiers: 0x0100 | 0x0200)    // ⇧⌘C
    static let defaultPlainText = ShortcutSpec(keyCode: 35, modifiers: 0x0100 | 0x0200)    // ⇧⌘P
    static let defaultNextPinboard = ShortcutSpec(keyCode: 30, modifiers: 0x0100)          // ⌘]
    static let defaultPrevPinboard = ShortcutSpec(keyCode: 33, modifiers: 0x0100)          // ⌘[

    var displayString: String {
        var parts = ""
        if modifiers & 0x1000 != 0 { parts += "⌃" } // controlKey
        if modifiers & 0x0800 != 0 { parts += "⌥" } // optionKey
        if modifiers & 0x0200 != 0 { parts += "⇧" } // shiftKey
        if modifiers & 0x0100 != 0 { parts += "⌘" } // cmdKey
        parts += KeyCodeMapper.symbol(for: keyCode)
        return parts
    }
}

struct IgnoredApp: Identifiable, Codable, Equatable, Hashable {
    var id: String { bundleID }
    var bundleID: String
    var name: String
}

struct AppSettings: Codable, Equatable {
    // General
    var pasteMode: PasteActionMode = .toActiveApp
    var alwaysPasteAsPlainText: Bool = false
    var historyRetention: HistoryRetention = .oneMonth
    var soundEffectsEnabled: Bool = true
    var showInMenuBar: Bool = true
    var openAtLogin: Bool = false
    var runInBackground: Bool = true

    // Privacy
    var ignoreConfidentialContent: Bool = true
    var ignoreTransientContent: Bool = true
    var generateLinkPreviews: Bool = true
    var showDuringScreenSharing: Bool = false
    var ignoredApps: [IgnoredApp] = [
        IgnoredApp(bundleID: "com.apple.keychainaccess", name: "Keychain Access"),
        IgnoredApp(bundleID: "com.1password.1password", name: "1Password"),
        IgnoredApp(bundleID: "com.bitwarden.desktop", name: "Bitwarden")
    ]

    // Shortcuts
    var activateShortcut: ShortcutSpec = .defaultActivate
    var pasteStackShortcut: ShortcutSpec = .defaultPasteStack
    var plainTextShortcut: ShortcutSpec = .defaultPlainText
    var nextPinboardShortcut: ShortcutSpec = .defaultNextPinboard
    var prevPinboardShortcut: ShortcutSpec = .defaultPrevPinboard

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        pasteMode = try c.decodeIfPresent(PasteActionMode.self, forKey: .pasteMode) ?? d.pasteMode
        alwaysPasteAsPlainText = try c.decodeIfPresent(Bool.self, forKey: .alwaysPasteAsPlainText) ?? d.alwaysPasteAsPlainText
        historyRetention = try c.decodeIfPresent(HistoryRetention.self, forKey: .historyRetention) ?? d.historyRetention
        soundEffectsEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEffectsEnabled) ?? d.soundEffectsEnabled
        showInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? d.showInMenuBar
        openAtLogin = try c.decodeIfPresent(Bool.self, forKey: .openAtLogin) ?? d.openAtLogin
        runInBackground = try c.decodeIfPresent(Bool.self, forKey: .runInBackground) ?? d.runInBackground
        ignoreConfidentialContent = try c.decodeIfPresent(Bool.self, forKey: .ignoreConfidentialContent) ?? d.ignoreConfidentialContent
        ignoreTransientContent = try c.decodeIfPresent(Bool.self, forKey: .ignoreTransientContent) ?? d.ignoreTransientContent
        generateLinkPreviews = try c.decodeIfPresent(Bool.self, forKey: .generateLinkPreviews) ?? d.generateLinkPreviews
        showDuringScreenSharing = try c.decodeIfPresent(Bool.self, forKey: .showDuringScreenSharing) ?? d.showDuringScreenSharing
        ignoredApps = try c.decodeIfPresent([IgnoredApp].self, forKey: .ignoredApps) ?? d.ignoredApps
        activateShortcut = try c.decodeIfPresent(ShortcutSpec.self, forKey: .activateShortcut) ?? d.activateShortcut
        pasteStackShortcut = try c.decodeIfPresent(ShortcutSpec.self, forKey: .pasteStackShortcut) ?? d.pasteStackShortcut
        plainTextShortcut = try c.decodeIfPresent(ShortcutSpec.self, forKey: .plainTextShortcut) ?? d.plainTextShortcut
        nextPinboardShortcut = try c.decodeIfPresent(ShortcutSpec.self, forKey: .nextPinboardShortcut) ?? d.nextPinboardShortcut
        prevPinboardShortcut = try c.decodeIfPresent(ShortcutSpec.self, forKey: .prevPinboardShortcut) ?? d.prevPinboardShortcut
    }
}

// MARK: - Key Code Display Mapper

enum KeyCodeMapper {
    static func symbol(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
            27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
            36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
            123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        return map[keyCode] ?? "Key(\(keyCode))"
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= 0x0100 }
        if flags.contains(.shift)   { carbon |= 0x0200 }
        if flags.contains(.option)  { carbon |= 0x0800 }
        if flags.contains(.control) { carbon |= 0x1000 }
        return carbon
    }
}

// MARK: - Tolerant Decoding
// Fields that have a sensible default may be missing (older store files, or fields added later),
// so a schema change never makes the saved history unreadable.

extension ClipboardItem {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let now = Date()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try c.decode(ClipboardItemType.self, forKey: .type)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? now
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        customTitle = try c.decodeIfPresent(String.self, forKey: .customTitle)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        rtfData = try c.decodeIfPresent(Data.self, forKey: .rtfData)
        htmlString = try c.decodeIfPresent(String.self, forKey: .htmlString)
        imageFileName = try c.decodeIfPresent(String.self, forKey: .imageFileName)
        imageWidth = try c.decodeIfPresent(Int.self, forKey: .imageWidth)
        imageHeight = try c.decodeIfPresent(Int.self, forKey: .imageHeight)
        imageByteSize = try c.decodeIfPresent(Int.self, forKey: .imageByteSize)
        filePaths = try c.decodeIfPresent([String].self, forKey: .filePaths)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        linkMetadata = try? c.decodeIfPresent(LinkMetadata.self, forKey: .linkMetadata)
        sourceAppName = try c.decodeIfPresent(String.self, forKey: .sourceAppName)
        sourceAppBundleID = try c.decodeIfPresent(String.self, forKey: .sourceAppBundleID)
        headerColorHex = try c.decodeIfPresent(String.self, forKey: .headerColorHex)
        pinboardIDs = try c.decodeIfPresent([UUID].self, forKey: .pinboardIDs) ?? []
        inHistory = try c.decodeIfPresent(Bool.self, forKey: .inHistory) ?? true
        contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash) ?? "legacy:\(id.uuidString)"
    }
}

extension Pinboard {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        color = (try? c.decodeIfPresent(PinboardColor.self, forKey: .color)) ?? .blue
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
