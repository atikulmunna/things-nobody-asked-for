import AppKit
import SwiftUI

/// The panel: a Liquid Glass sheet with Clipboard and Emoji tabs, like Windows' Win+V panel.
struct PanelView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var store: ClipStore
    @ObservedObject var catalog: EmojiCatalog
    @FocusState private var searchFocused: Bool

    private let corner: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TabSwitcher(tab: $model.tab)
                Spacer(minLength: 0)
                Button { model.actions.openSettings() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .dragsPanel()

            searchField
                .padding(.horizontal, 12)
                .padding(.top, 10)

            if !model.accessibilityTrusted {
                AccessBanner(action: model.actions.requestAccess)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
            }

            switch model.tab {
            case .clipboard: clipboardTab
            case .emoji: EmojiTab(model: model, catalog: catalog, hover: model.emojiHover)
            }
        }
        .frame(width: PanelController.size.width, height: PanelController.size.height)
        .glassEffect(.regular, in: .rect(cornerRadius: corner, style: .continuous))
        .onAppear { searchFocused = true }
        .onChange(of: model.openCount) { searchFocused = true }
        .onChange(of: model.tab) { searchFocused = true }
    }

    // MARK: Parts

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(model.tab == .emoji ? "Search emoji" : "Search clipboard", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($searchFocused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 38)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private var clipboardTab: some View {
        let items = model.visibleItems
        let selectedID = model.selectedItem?.id
        return VStack(spacing: 0) {
            titleRow
                .padding(.leading, 20)
                .padding(.trailing, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)
            if items.isEmpty {
                emptyState
            } else {
                list(items, selectedID: selectedID)
            }
            footer
        }
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text(model.pinnedOnly ? "Pinned" : "Recent")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Chip(title: "Pinned", symbol: model.pinnedOnly ? "pin.fill" : "pin", active: model.pinnedOnly) {
                model.pinnedOnly.toggle()
            }
            .help("Show only pinned items")
            Chip(title: "Clear all", symbol: nil, active: false) {
                model.actions.clearAll()
            }
            .disabled(!store.items.contains { !$0.pinned })
            .help("Remove everything except pinned items")
        }
    }

    private func list(_ items: [ClipItem], selectedID: ClipItem.ID?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ItemCard(item: item, shortcut: index < 9 ? index + 1 : nil,
                                 selected: item.id == selectedID, store: store, actions: model.actions)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.automatic)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .onChange(of: model.selectedID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
            }
            .onChange(of: model.openCount) {
                if let first = items.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private var emptyState: some View {
        let searching = !model.query.isEmpty
        return VStack(spacing: 10) {
            Image(systemName: searching ? "magnifyingglass" : (model.pinnedOnly ? "pin" : "list.clipboard"))
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(searching ? "No matches" : (model.pinnedOnly ? "Nothing pinned" : "Nothing copied yet"))
                .font(.system(size: 14, weight: .semibold))
            Text(searching ? "Try another word."
                 : model.pinnedOnly ? "Pin an item to keep it here for good."
                 : "Copy text, images or files, or take a screenshot, and they’ll show up here.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            KeyHint(keys: "↩", label: "Paste")
            KeyHint(keys: "⇧↩", label: "Plain text")
            KeyHint(keys: "⌘P", label: "Pin")
            Spacer(minLength: 0)
            KeyHint(keys: "⇥", label: "Emoji")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 42)
        .dragsPanel()
    }
}

extension View {
    /// Dragging here moves the panel (it has no title bar). Buttons inside still click.
    func dragsPanel() -> some View {
        contentShape(Rectangle())
            .gesture(WindowDragGesture())
    }
}

/// Clipboard | Emoji, as a capsule with a sliding highlight.
struct TabSwitcher: View {
    @Binding var tab: PanelTab
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PanelTab.allCases, id: \.self) { item in
                Button {
                    withAnimation(.snappy(duration: 0.22)) { tab = item }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(item.title)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tab == item ? Color.primary : Color.secondary)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background {
                        if tab == item {
                            Capsule()
                                .fill(Color.primary.opacity(0.13))
                                .matchedGeometryEffect(id: "selected", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

// MARK: - Entry card

struct ItemCard: View {
    let item: ClipItem
    let shortcut: Int?
    let selected: Bool
    let store: ClipStore
    let actions: PanelActions

    @State private var hovering = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                ItemPreview(item: item, store: store)
                meta
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Always takes its width, so text doesn't reflow when the buttons appear.
            VStack(spacing: 2) {
                if item.pinned || hovering || selected {
                    CardButton(symbol: item.pinned ? "pin.fill" : "pin", active: item.pinned,
                               help: item.pinned ? "Unpin" : "Pin (⌘P)") { actions.togglePin(item) }
                }
                if hovering || selected {
                    CardButton(symbol: "xmark", active: false, help: "Delete (⌘⌫)") { actions.delete(item) }
                }
            }
            .frame(width: 26)
        }
        .padding(.leading, 13)
        .padding(.trailing, 7)
        .padding(.vertical, 11)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(stroke, lineWidth: selected ? 1 : 0.5))
        .contentShape(shape)
        .onHover { hovering = $0 }
        .onTapGesture { actions.paste(item, false) }
        .contextMenu {
            Button("Paste") { actions.paste(item, false) }
            if item.kind != .image {
                Button(item.kind == .files ? "Paste Path" : "Paste as Plain Text") { actions.paste(item, true) }
            }
            Button("Copy") { actions.copy(item) }
            Divider()
            Button(item.pinned ? "Unpin" : "Pin") { actions.togglePin(item) }
            Button("Delete", role: .destructive) { actions.delete(item) }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.12), value: selected)
    }

    private var fill: Color {
        if selected { return Color.accentColor.opacity(0.2) }
        return Color.primary.opacity(hovering ? 0.09 : 0.045)
    }

    private var stroke: Color {
        selected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08)
    }

    private var meta: some View {
        HStack(spacing: 5) {
            if let icon = AppIcons.icon(for: item.sourceBundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 14, height: 14)
            }
            Text(metaText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let shortcut {
                Text("⌘\(shortcut)")
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private var metaText: String {
        var parts: [String] = []
        if let app = item.sourceAppName { parts.append(app) }
        if item.kind == .image, let size = item.imageSize {
            parts.append("\(Int(size.width)) × \(Int(size.height))")
        }
        parts.append(RelativeTime.string(for: item.date))
        return parts.joined(separator: " · ")
    }
}

struct ItemPreview: View {
    let item: ClipItem
    let store: ClipStore

    var body: some View {
        switch item.kind {
        case .text:
            if item.isLink {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "link")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(item.preview)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .font(.system(size: 13))
            } else {
                Text(item.preview)
                    .font(item.looksLikeCode ? .system(size: 12, design: .monospaced) : .system(size: 13))
                    .lineLimit(4)
                    .foregroundStyle(.primary)
            }
        case .image:
            Thumbnail(item: item, store: store)
        case .files:
            FilesPreview(urls: item.fileURLs ?? [])
        }
    }
}

struct Thumbnail: View {
    let item: ClipItem
    let store: ClipStore
    @State private var image: NSImage?

    private var aspect: CGFloat {
        guard let size = item.imageSize, size.height > 0 else { return 16 / 10 }
        return size.width / size.height
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                shape.fill(Color.primary.opacity(0.06))
                    .aspectRatio(aspect, contentMode: .fit)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .frame(maxWidth: .infinity, maxHeight: 118, alignment: .leading)
        .task(id: item.id) {
            image = await Thumbnails.shared.thumbnail(for: item, store: store)
        }
    }
}

struct FilesPreview: View {
    let urls: [URL]

    var body: some View {
        if let first = urls.first {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                    .resizable()
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(urls.count > 1 ? "\(first.lastPathComponent) and \(urls.count - 1) more" : first.lastPathComponent)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text((first.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
        }
    }
}

// MARK: - Small parts

struct CardButton: View {
    let symbol: String
    let active: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(hovering ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

struct Chip: View {
    let title: String
    let symbol: String?
    let active: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(title)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .foregroundStyle(active ? Color.white : Color.primary.opacity(isEnabled ? 0.75 : 0.3))
            .background(Capsule().fill(active ? Color.accentColor : Color.primary.opacity(hovering && isEnabled ? 0.12 : 0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct KeyHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 17)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
            Text(label)
        }
    }
}

struct AccessBanner: View {
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Let macToys paste for you")
                    .font(.system(size: 12, weight: .semibold))
                Text("Until you allow Device Control and Data Access for macToys, picking an item copies it and you press ⌘V.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            // Drawn by hand: system buttons dim in a panel whose app isn't active.
            Button(action: action) {
                Text("Allow")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.accentColor))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

/// Downscaled images for the cards, cached.
@MainActor
final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSUUID, NSImage>()

    func thumbnail(for item: ClipItem, store: ClipStore) async -> NSImage? {
        if let cached = cache.object(forKey: item.id as NSUUID) { return cached }
        guard let url = store.blobURL(for: item, type: NSPasteboard.PasteboardType.png.rawValue) else { return nil }
        let cgImage = await Task.detached(priority: .userInitiated) { Self.makeThumbnail(url: url) }.value
        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        cache.setObject(image, forKey: item.id as NSUUID)
        return image
    }

    private nonisolated static func makeThumbnail(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 720,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
