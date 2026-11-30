import AppKit
import SwiftUI

@MainActor
final class EmojiHover: ObservableObject {
    @Published var cell: EmojiCell?
}

/// The Emoji tab: categories, a grid with recently used emoji first, search, and skin tones.
struct EmojiTab: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var catalog: EmojiCatalog
    let hover: EmojiHover

    @State private var visibleSection: EmojiSection.ID?
    /// Set while a category button scrolls the grid, so the selection change doesn't scroll it again.
    @State private var jumping = false

    static let cellSize: CGFloat = 43

    var body: some View {
        let sections = model.emojiSections
        let searching = !model.query.trimmingCharacters(in: .whitespaces).isEmpty
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                categoryBar(sections, proxy: proxy)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                if catalog.groups.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if searching && (sections.first?.cells.isEmpty ?? true) {
                    VStack(spacing: 8) {
                        Image(systemName: "face.dashed")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("No emoji found")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Try a word like “happy”, “cat” or “party”.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    grid(sections, proxy: proxy)
                }

                EmojiFooter(hover: hover, selected: model.selectedEmoji)
            }
            .onChange(of: model.emojiSelection) { _, id in
                guard let id else { return }
                if jumping { jumping = false; return }
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
            }
            .onChange(of: model.openCount) {
                if let first = sections.first { proxy.scrollTo(Self.headerID(first.id), anchor: .top) }
            }
        }
    }

    private func categoryBar(_ sections: [EmojiSection], proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 2) {
            ForEach(sections.filter { $0.id != "results" }) { section in
                let active = (visibleSection ?? sections.first?.id) == section.id
                Button {
                    jumping = true
                    visibleSection = section.id
                    model.emojiSelection = section.cells.first?.id
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.headerID(section.id), anchor: .top) }
                } label: {
                    Image(systemName: section.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        .frame(width: 30, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? Color.accentColor.opacity(0.16) : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(section.title)
            }
            Spacer(minLength: 4)
            SkinTonePicker(tone: $catalog.skinTone)
        }
    }

    private func grid(_ sections: [EmojiSection], proxy: ScrollViewProxy) -> some View {
        let selectedID = model.selectedEmoji?.id
        let columns = Array(repeating: GridItem(.fixed(Self.cellSize), spacing: 2), count: PanelModel.emojiColumns)
        return ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 2) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.cells) { cell in
                            EmojiCellView(cell: cell, selected: cell.id == selectedID, hover: hover) { keepOpen in
                                model.actions.insertEmoji(cell.text, keepOpen)
                            }
                            .id(cell.id)
                        }
                    } header: {
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 6)
                            .padding(.top, 10)
                            .padding(.bottom, 2)
                            .id(Self.headerID(section.id))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .scrollTargetLayout()
        }
        .scrollIndicators(.automatic)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.2) { ids in
            // Highlight the category of the topmost visible row.
            let visible = Set(ids.map(Self.sectionID))
            if let first = sections.first(where: { visible.contains($0.id) }) { visibleSection = first.id }
        }
    }

    private static func headerID(_ section: String) -> String { "header/\(section)" }

    /// Cells are "<section>/<emoji>" and headers "header/<section>".
    private static func sectionID(_ viewID: String) -> String {
        if viewID.hasPrefix("header/") { return String(viewID.dropFirst("header/".count)) }
        return String(viewID.prefix { $0 != "/" })
    }
}

struct EmojiCellView: View {
    let cell: EmojiCell
    let selected: Bool
    let hover: EmojiHover
    let pick: (_ keepOpen: Bool) -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Text(cell.text)
            .font(.system(size: 26))
            .frame(width: EmojiTab.cellSize, height: EmojiTab.cellSize)
            .background(shape.fill(selected ? Color.accentColor.opacity(0.22)
                                   : hovering ? Color.primary.opacity(0.1) : Color.clear))
            .overlay(shape.strokeBorder(selected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1))
            .contentShape(shape)
            .onHover { inside in
                hovering = inside
                if inside {
                    hover.cell = cell
                } else if hover.cell == cell {
                    hover.cell = nil
                }
            }
            // ⇧-click inserts and keeps the panel open, to pick several.
            .onTapGesture { pick(NSEvent.modifierFlags.contains(.shift)) }
    }
}

/// The hovered (or selected) emoji with its name, and the keys.
struct EmojiFooter: View {
    @ObservedObject var hover: EmojiHover
    let selected: EmojiCell?

    var body: some View {
        HStack(spacing: 8) {
            if let cell = hover.cell ?? selected {
                Text(cell.text)
                    .font(.system(size: 20))
                Text(cell.name.prefix(1).uppercased() + cell.name.dropFirst())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            KeyHint(keys: "↩", label: "Insert")
            KeyHint(keys: "⇧↩", label: "Add more")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .frame(height: 44)
        .dragsPanel()
    }
}

/// Skin tone for people and hands, like the tone row in Windows' emoji panel.
struct SkinTonePicker: View {
    @Binding var tone: Int

    var body: some View {
        Menu {
            Picker("Skin Tone", selection: $tone) {
                ForEach(0..<EmojiCatalog.toneSamples.count, id: \.self) { index in
                    Text("\(EmojiCatalog.toneSamples[index])  \(EmojiCatalog.toneNames[index])").tag(index)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text(EmojiCatalog.toneSamples[tone])
                .font(.system(size: 16))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 32, height: 28)
        .help("Skin tone")
    }
}
