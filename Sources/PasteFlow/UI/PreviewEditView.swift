import SwiftUI
import AppKit

struct ActiveSheetRouter: View {
    @EnvironmentObject var appState: AppState
    let sheet: ActiveSheet

    var body: some View {
        switch sheet {
        case .preview(let id):
            if let item = appState.items.first(where: { $0.id == id }) {
                ItemPreviewSheet(item: item)
            } else {
                EmptyView()
            }
        case .edit(let id):
            if let item = appState.items.first(where: { $0.id == id }) {
                ItemEditorSheet(item: item)
            } else {
                EmptyView()
            }
        case .createNew:
            CreateTextItemSheet()
        case .renameItem(let id):
            if let item = appState.items.first(where: { $0.id == id }) {
                RenameItemSheet(item: item)
            } else {
                EmptyView()
            }
        case .createPinboard:
            PinboardEditorSheet(existing: nil)
        case .editPinboard(let id):
            if let board = appState.pinboards.first(where: { $0.id == id }) {
                PinboardEditorSheet(existing: board)
            } else {
                EmptyView()
            }
        }
    }
}

// MARK: - Quick Look Preview Sheet

struct ItemPreviewSheet: View {
    @EnvironmentObject var appState: AppState
    let item: ClipboardItem

    private var headerHex: String {
        if item.type == .color {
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

    private var headerFg: Color {
        ColorParser.isLightColor(hex: headerHex) ? Color.black.opacity(0.86) : Color.white
    }

    private var headerSub: Color {
        ColorParser.isLightColor(hex: headerHex) ? Color.black.opacity(0.55) : Color.white.opacity(0.78)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Paste-style colored header matching the card
            HStack(spacing: 12) {
                if let icon = StorageManager.shared.appIcon(for: item.sourceAppBundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 38, height: 38)
                        .shadow(color: .black.opacity(0.24), radius: 4, y: 2)
                } else {
                    Image(systemName: item.type.systemImage)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(headerFg)
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 8).fill(headerFg.opacity(0.16)))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(headerFg)
                    Text("\(item.sourceAppName ?? "Clipboard") · \(item.relativeTimeString) · \(item.footerSummary)")
                        .font(.system(size: 11.5))
                        .foregroundColor(headerSub)
                }

                Spacer()

                Button {
                    appState.activeSheet = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(headerFg.opacity(0.82))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(
                LinearGradient(
                    colors: [headerColor, headerColor.opacity(0.86)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // Content
            Group {
                switch item.type {
                case .text:
                    ScrollView {
                        Text(item.text ?? "")
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }

                case .link:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let previewFile = item.linkMetadata?.previewImageFileName,
                               let img = StorageManager.shared.loadImage(fileName: previewFile) {
                                Image(nsImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(maxWidth: .infinity, maxHeight: 170)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            if let title = item.linkMetadata?.title {
                                Text(title)
                                    .font(.system(size: 17, weight: .bold))
                            }
                            if let desc = item.linkMetadata?.description {
                                Text(desc)
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }
                            Text(item.text ?? "")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.accentColor)
                                .textSelection(.enabled)

                            if let raw = item.text, let url = URL(string: raw) {
                                Button {
                                    NSWorkspace.shared.open(url)
                                    appState.hideDrawer()
                                } label: {
                                    Label("Open in Browser", systemImage: "safari")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                    }

                case .image:
                    if let fn = item.imageFileName, let img = StorageManager.shared.loadImage(fileName: fn) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(16)
                    } else {
                        Text("Preview unavailable").foregroundColor(.secondary)
                    }

                case .color:
                    colorPreviewContent

                case .file:
                    filePreviewContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Bottom Action Bar
            HStack(spacing: 10) {
                if item.type == .text || item.type == .image {
                    Button {
                        appState.activeSheet = .edit(item.id)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                }
                Spacer()
                Button("Copy") {
                    appState.pasteItems([item], copyOnly: true)
                    appState.activeSheet = nil
                }
                Button("Paste Plain Text") {
                    appState.activeSheet = nil
                    appState.pasteItems([item], forcePlainText: true)
                }
                Button("Paste") {
                    appState.activeSheet = nil
                    appState.pasteItems([item])
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 400)
    }

    private var colorPreviewContent: some View {
        let hex = item.colorHex ?? "#4A90E2"
        let rgb = ColorParser.rgbString(fromHex: hex)
        let hsl = ColorParser.hslString(fromHex: hex)
        let swiftUI = ColorParser.swiftUICodeString(fromHex: hex)

        return HStack(spacing: 18) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(ColorParser.swiftUIColor(fromHex: hex))
                .frame(width: 190, height: 190)
                .shadow(color: .black.opacity(0.2), radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 10) {
                colorCopyRow(label: "HEX", value: hex)
                colorCopyRow(label: "RGB", value: rgb)
                colorCopyRow(label: "HSL", value: hsl)
                colorCopyRow(label: "SwiftUI", value: swiftUI)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(22)
    }

    private func colorCopyRow(label: String, value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
            }
            Spacer()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                appState.monitor.markInternalWrite()
                appState.showToast("Copied \(label)")
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }

    private var filePreviewContent: some View {
        let paths = item.filePaths ?? []
        return List(paths, id: \.self) { path in
            HStack(spacing: 10) {
                Image(nsImage: StorageManager.shared.fileIcon(forPath: path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(.system(size: 13, weight: .medium))
                    Text(path)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Reveal") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
                .controlSize(.small)
            }
            .padding(.vertical, 3)
        }
    }
}

// MARK: - Rich Text & Image Editor Sheet (Paste.app Toolbar: Bold / Italic / Underline / Strikethrough / Rotate)

struct ItemEditorSheet: View {
    @EnvironmentObject var appState: AppState
    let item: ClipboardItem

    @State private var editedTitle: String = ""
    @State private var editedText: String = ""
    @State private var editedImage: NSImage? = nil
    @StateObject private var richController = RichTextEditorController()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(item.type == .image ? "Edit Image" : "Edit Text Item")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if item.type == .image {
                    Button {
                        rotateImage(byDegrees: 90)
                    } label: {
                        Label("Rotate left", systemImage: "rotate.left")
                    }
                    .controlSize(.small)

                    Button {
                        rotateImage(byDegrees: -90)
                    } label: {
                        Label("Rotate right", systemImage: "rotate.right")
                    }
                    .controlSize(.small)
                } else {
                    // Paste.app Rich Text Formatting Toolbar
                    HStack(spacing: 4) {
                        formatToolbarButton("bold", help: "Bold (⌘B)") { richController.toggleBold() }
                        formatToolbarButton("italic", help: "Italic (⌘I)") { richController.toggleItalic() }
                        formatToolbarButton("underline", help: "Underline (⌘U)") { richController.toggleUnderline() }
                        formatToolbarButton("strikethrough", help: "Strikethrough") { richController.toggleStrikethrough() }
                    }
                }
            }
            .padding(14)

            Divider()

            if item.type == .image {
                Group {
                    if let img = editedImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(18)
                    } else {
                        Text("Unable to load image").foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Optional title…", text: $editedTitle)
                        .textFieldStyle(.roundedBorder)

                    RichTextEditorView(controller: richController, plainText: $editedText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.12)))

                    HStack {
                        Text("\(editedText.count) characters")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Trim") {
                            richController.transformPlainText { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                        .controlSize(.mini)
                        Button("UPPER") {
                            richController.transformPlainText { $0.uppercased() }
                        }
                        .controlSize(.mini)
                        Button("lower") {
                            richController.transformPlainText { $0.lowercased() }
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(14)
            }

            Divider()

            HStack {
                Button("Discard changes") {
                    appState.activeSheet = nil
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save changes") {
                    if item.type == .image, let img = editedImage {
                        appState.updateItemImage(id: item.id, newImage: img)
                    } else {
                        let result = richController.exportContent()
                        appState.updateItemText(
                            id: item.id,
                            newText: result.plainText,
                            newTitle: editedTitle,
                            rtfData: result.rtfData
                        )
                    }
                    appState.activeSheet = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
            }
            .padding(12)
        }
        .frame(width: 560, height: 410)
        .onAppear {
            editedTitle = item.customTitle ?? ""
            editedText = item.text ?? ""
            richController.load(plainText: item.text ?? "", rtfData: item.rtfData)
            if let fn = item.imageFileName {
                editedImage = StorageManager.shared.loadImage(fileName: fn)
            }
        }
    }

    private func formatToolbarButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// Lossless full-pixel CGContext rotation (preserves Retina / exact pixel dimensions without lockFocus blur).
    private func rotateImage(byDegrees degrees: CGFloat) {
        guard let src = editedImage,
              let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        let oldW = cg.width
        let oldH = cg.height
        let newW = oldH
        let newH = oldW

        let colorSpace = cg.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return
        }

        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(newW) / 2.0, y: CGFloat(newH) / 2.0)
        ctx.rotate(by: degrees * .pi / 180.0)
        ctx.translateBy(x: -CGFloat(oldW) / 2.0, y: -CGFloat(oldH) / 2.0)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: oldW, height: oldH))

        if let rotatedCG = ctx.makeImage() {
            editedImage = NSImage(cgImage: rotatedCG, size: NSSize(width: newW, height: newH))
        }
    }
}

// MARK: - Create New Text Item Sheet

struct CreateTextItemSheet: View {
    @EnvironmentObject var appState: AppState
    @State private var title: String = ""
    @State private var text: String = ""
    @FocusState private var textFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("New Text Item")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            .padding(14)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                TextField("Title (optional)", text: $title)
                    .textFieldStyle(.roundedBorder)

                TextEditor(text: $text)
                    .font(.system(size: 13))
                    .focused($textFocused)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
            }
            .padding(14)
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    textFocused = true
                }
            }

            Divider()

            HStack {
                Button("Cancel") {
                    appState.activeSheet = nil
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create") {
                    appState.createTextItem(title: title, text: text)
                    appState.activeSheet = nil
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(12)
        }
        .frame(width: 480, height: 320)
    }
}

// MARK: - Rename Item Sheet

struct RenameItemSheet: View {
    @EnvironmentObject var appState: AppState
    let item: ClipboardItem
    @State private var name: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Item")
                .font(.system(size: 14, weight: .semibold))
            TextField("Custom title (leave empty for default)", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { appState.activeSheet = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    appState.renameItem(id: item.id, newTitle: name)
                    appState.activeSheet = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 340)
        .onAppear {
            name = item.customTitle ?? ""
        }
    }
}

// MARK: - Pinboard Create / Edit Sheet

struct PinboardEditorSheet: View {
    @EnvironmentObject var appState: AppState
    let existing: Pinboard?

    @State private var name: String = ""
    @State private var selectedColor: PinboardColor = .blue

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "Create Pinboard" : "Edit Pinboard")
                .font(.system(size: 15, weight: .semibold))

            TextField("Pinboard name", text: $name)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 8) {
                Text("Color")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)

                HStack(spacing: 10) {
                    ForEach(PinboardColor.allCases) { color in
                        Button {
                            selectedColor = color
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(color.swiftUIColor)
                                    .frame(width: 24, height: 24)
                                if selectedColor == color {
                                    Circle()
                                        .strokeBorder(Color.white, lineWidth: 2)
                                        .frame(width: 20, height: 20)
                                    Circle()
                                        .strokeBorder(color.swiftUIColor, lineWidth: 2)
                                        .frame(width: 29, height: 29)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Button("Cancel") {
                    appState.activeSheet = nil
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button(existing == nil ? "Create" : "Save") {
                    if let existing {
                        appState.updatePinboard(id: existing.id, name: name, color: selectedColor)
                    } else {
                        appState.createPinboard(name: name, color: selectedColor)
                    }
                    appState.activeSheet = nil
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            if let existing {
                name = existing.name
                selectedColor = existing.color
            }
        }
    }
}

// MARK: - Native AppKit Rich Text Editor (RTF-preserving Bold / Italic / Underline / Strikethrough)

@MainActor
final class RichTextEditorController: ObservableObject {
    weak var textView: NSTextView?
    private var pendingAttributed: NSAttributedString?
    private var hasRichFormatting = false

    func load(plainText: String, rtfData: Data?) {
        if let rtfData, let attr = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
            hasRichFormatting = true
            pendingAttributed = attr
            textView?.textStorage?.setAttributedString(attr)
        } else {
            hasRichFormatting = false
            let attr = NSAttributedString(
                string: plainText,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13),
                    .foregroundColor: NSColor.textColor
                ]
            )
            pendingAttributed = attr
            textView?.textStorage?.setAttributedString(attr)
        }
    }

    func attach(_ tv: NSTextView) {
        self.textView = tv
        if let pending = pendingAttributed {
            tv.textStorage?.setAttributedString(pending)
        }
    }

    func toggleBold() {
        toggleFontTrait(.boldFontMask)
    }

    func toggleItalic() {
        toggleFontTrait(.italicFontMask)
    }

    func toggleUnderline() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = effectiveRange(in: tv)
        guard range.length > 0 else { return }
        hasRichFormatting = true
        var isUnderlined = false
        if let val = storage.attribute(.underlineStyle, at: range.location, effectiveRange: nil) as? Int, val != 0 {
            isUnderlined = true
        }
        storage.beginEditing()
        storage.addAttribute(.underlineStyle, value: isUnderlined ? 0 : NSUnderlineStyle.single.rawValue, range: range)
        storage.endEditing()
    }

    func toggleStrikethrough() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = effectiveRange(in: tv)
        guard range.length > 0 else { return }
        hasRichFormatting = true
        var isStruck = false
        if let val = storage.attribute(.strikethroughStyle, at: range.location, effectiveRange: nil) as? Int, val != 0 {
            isStruck = true
        }
        storage.beginEditing()
        storage.addAttribute(.strikethroughStyle, value: isStruck ? 0 : NSUnderlineStyle.single.rawValue, range: range)
        storage.endEditing()
    }

    func transformPlainText(_ transform: (String) -> String) {
        guard let tv = textView else { return }
        let updated = transform(tv.string)
        let attr = NSAttributedString(
            string: updated,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.textColor
            ]
        )
        tv.textStorage?.setAttributedString(attr)
        tv.didChangeText()
    }

    func exportContent() -> (plainText: String, rtfData: Data?) {
        guard let tv = textView else {
            return (pendingAttributed?.string ?? "", nil)
        }
        let plain = tv.string
        guard hasRichFormatting, let storage = tv.textStorage else {
            return (plain, nil)
        }
        let range = NSRange(location: 0, length: storage.length)
        let rtf = try? storage.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return (plain, rtf)
    }

    private func effectiveRange(in tv: NSTextView) -> NSRange {
        let sel = tv.selectedRange()
        if sel.length > 0 { return sel }
        return NSRange(location: 0, length: tv.textStorage?.length ?? 0)
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let range = effectiveRange(in: tv)
        guard range.length > 0 else { return }
        hasRichFormatting = true
        let fm = NSFontManager.shared
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subRange, _ in
            let current = (value as? NSFont) ?? NSFont.systemFont(ofSize: 13)
            let hasTrait = fm.traits(of: current).contains(trait)
            let updated = hasTrait ? fm.convert(current, toNotHaveTrait: trait) : fm.convert(current, toHaveTrait: trait)
            storage.addAttribute(.font, value: updated, range: subRange)
        }
        storage.endEditing()
    }
}

private struct RichTextEditorView: NSViewRepresentable {
    let controller: RichTextEditorController
    @Binding var plainText: String

    func makeCoordinator() -> Coordinator {
        Coordinator(plainText: $plainText)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        if let tv = scrollView.documentView as? NSTextView {
            tv.isRichText = true
            tv.allowsUndo = true
            tv.isEditable = true
            tv.isSelectable = true
            tv.usesFontPanel = false
            tv.textContainerInset = NSSize(width: 8, height: 8)
            tv.font = NSFont.systemFont(ofSize: 13)
            tv.textColor = .textColor
            tv.delegate = context.coordinator
            controller.attach(tv)
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var plainText: String
        init(plainText: Binding<String>) { _plainText = plainText }
        func textDidChange(_ notification: Notification) {
            if let tv = notification.object as? NSTextView {
                plainText = tv.string
            }
        }
    }
}
