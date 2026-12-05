import SwiftUI
import AppKit

/// Shared metrics for Paste Stack cards. The drag preview uses the exact same face,
/// so a card dragged from the drawer already looks like the Stack card it will become.
enum StackCardStyle {
    static let width: CGFloat = 272          // panel width 300 − 2 × 14pt inset
    static let radius: CGFloat = 18
    static let accessoryWidth: CGFloat = 50
}

/// The visual face of one Paste Stack card (text + optional accessory strip on the right).
struct StackCardFace: View {
    let item: ClipboardItem
    let isDark: Bool

    private var cardColor: Color { isDark ? Color(white: 0.19) : .white }
    private var textColor: Color { isDark ? Color.white.opacity(0.92) : Color(red: 0.11, green: 0.11, blue: 0.12) }
    private var stripColor: Color { isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.035) }

    var body: some View {
        let accessory = Self.hasAccessory(item)
        Text(Self.primaryLine(for: item))
            .font(.system(size: 14.5))
            .foregroundColor(textColor)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .padding(.leading, 16)
            .padding(.trailing, accessory ? StackCardStyle.accessoryWidth + 12 : 16)
            .padding(.vertical, 14)
            .background(cardColor)
            .overlay(alignment: .trailing) {
                if accessory {
                    accessoryView
                        .frame(width: StackCardStyle.accessoryWidth)
                        .frame(maxHeight: .infinity)
                        .background(stripColor)
                        .clipped()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: StackCardStyle.radius, style: .continuous))
    }

    // MARK: Content

    static func primaryLine(for item: ClipboardItem) -> String {
        if let custom = item.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        switch item.type {
        case .link:
            return displayURL(item.text ?? "")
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
    static func displayURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] where s.lowercased().hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if s.lowercased().hasPrefix("www.") { s = String(s.dropFirst(4)) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    static func hasAccessory(_ item: ClipboardItem) -> Bool {
        item.type != .text
    }

    @ViewBuilder
    private var accessoryView: some View {
        switch item.type {
        case .link:
            linkBadge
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
    private var linkBadge: some View {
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

/// Drag image for cards: the Stack card face (a small fanned pile with a count badge for multi-selection).
struct StackDragPreview: View {
    let items: [ClipboardItem]
    let isDark: Bool

    var body: some View {
        let pile = Array(items.prefix(3).enumerated())
        ZStack(alignment: .topLeading) {
            ForEach(pile.reversed(), id: \.offset) { idx, item in
                StackCardFace(item: item, isDark: isDark)
                    .frame(width: StackCardStyle.width)
                    .offset(x: CGFloat(idx) * 5, y: CGFloat(idx) * 5)
                    .shadow(color: .black.opacity(0.20), radius: 10, y: 5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if items.count > 1 {
                Text("\(items.count)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.accentColor))
                    .offset(x: 6, y: -8)
            }
        }
        .padding(12)
    }
}
