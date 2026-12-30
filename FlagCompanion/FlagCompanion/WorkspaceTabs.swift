import SwiftUI

/// Reserve space for controls before fitting a whole number of tabs.
struct TabStripLayout: Equatable {
    let overflow: Bool
    let arrows: Bool
    let capacity: Int
    let width: CGFloat
    let viewport: CGFloat
    let step: CGFloat
    let lastStart: Int
    static let gap: CGFloat = 4

    init(count: Int, available: CGFloat, control: CGFloat, minimum: CGFloat, maximum: CGFloat) {
        let gap = Self.gap
        let afterAdd = available - control - gap
        overflow = CGFloat(count) * (minimum + gap) > afterAdd + gap
        let afterMenu = afterAdd - (overflow ? control + gap : 0)
        let arrowSpace = 2 * (control * 0.75 + gap)
        // On very narrow panels the menu and trackpad still reach every tab.
        arrows = overflow && afterMenu - arrowSpace >= 2 * minimum + gap
        let room = max(0, afterMenu - (arrows ? arrowSpace : 0))
        capacity = max(1, min(count, Int((room + gap) / (minimum + gap))))
        width = min(maximum, max(0, (room + gap) / CGFloat(capacity) - gap))
        step = width + gap
        viewport = max(0, CGFloat(min(count, capacity)) * step - gap)
        lastStart = max(0, count - capacity)
    }
}

struct WorkspaceTabs<ID: Hashable & Sendable, Tab: View, Add: View>: View {
    let ids: [ID]
    let selection: ID?
    let title: (ID) -> String
    let select: (ID) -> Void
    let reorder: ([ID]) -> Void
    @ViewBuilder let tab: (ID) -> Tab
    @ViewBuilder let add: () -> Add
    @Environment(\.appTheme) private var theme
    @ScaledMetric private var height = 32
    @ScaledMetric private var minWidth = 132
    @ScaledMetric private var maxWidth = 194
    @State private var hoveringAdd = false
    @State private var firstVisible = 0

    var body: some View {
        GeometryReader { geometry in
            let layout = TabStripLayout(
                count: ids.count, available: geometry.size.width,
                control: height, minimum: minWidth, maximum: maxWidth)
            ScrollViewReader { proxy in
                HStack(spacing: TabStripLayout.gap) {
                    if layout.arrows {
                        arrow(-1, layout: layout, proxy: proxy)
                        arrow(1, layout: layout, proxy: proxy)
                    }
                    if !ids.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: TabStripLayout.gap) {
                                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                                    tab(id)
                                        .environment(\.workspaceTabNumber, index + 1)
                                        .frame(width: layout.width, height: height).id(id)
                                }
                                .reorderable()
                            }
                            .scrollTargetLayout()
                            .reorderContainer(
                                for: ID.self, itemID: \.self, isEnabled: ids.count > 1
                            ) { change in
                                let target: ID?
                                switch change.destination.position {
                                case .before(let id): target = id
                                case .end: target = nil
                                }
                                reorder(reorderedTabs(ids, moving: change.sources, before: target))
                            }
                        }
                        .scrollTargetBehavior(.viewAligned)
                        .frame(width: layout.viewport)
                        .onScrollGeometryChange(for: Int.self) { scroll in
                            let x = scroll.contentOffset.x + scroll.contentInsets.leading
                            return min(layout.lastStart, max(0, Int((x / layout.step).rounded())))
                        } action: { _, index in
                            firstVisible = index
                        }
                        .onChange(of: selection, initial: true) {
                            if let selection { proxy.scrollTo(selection) }
                        }
                        .onChange(of: ids) {
                            if let selection { proxy.scrollTo(selection) }
                        }
                        .onChange(of: layout) {
                            if let selection { proxy.scrollTo(selection) }
                        }
                    }
                    add()
                        .labelStyle(.iconOnly)
                        .buttonStyle(AddTabStyle(size: height))
                        .foregroundStyle(
                            hoveringAdd ? theme.accent : Color(rgb: theme.palette.text)
                        )
                        .tint(hoveringAdd ? theme.accent : Color(rgb: theme.palette.text))
                        .font(.title3)
                        .frame(width: height, height: height)
                        .background(theme.accent.opacity(hoveringAdd ? 0.16 : 0), in: Rectangle())
                        .contentShape(Rectangle())
                        .onHover { hoveringAdd = $0 }
                        .animation(.easeOut(duration: 0.12), value: hoveringAdd)
                    if layout.overflow {
                        Menu {
                            ForEach(ids, id: \.self) { id in
                                Button {
                                    if selection == id { proxy.scrollTo(id) } else { select(id) }
                                } label: {
                                    if selection == id {
                                        Label(title(id), systemImage: "checkmark")
                                    } else {
                                        Text(title(id))
                                    }
                                }
                            }
                        } label: {
                            Label("All tabs", systemImage: "chevron.down")
                        }
                        .labelStyle(.iconOnly)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .tint(Color(rgb: theme.palette.text))
                        .frame(width: height, height: height)
                        .help("Show all tabs (\(ids.count))")
                    }
                }
            }
        }
        .frame(height: height)
    }

    private func arrow(_ offset: Int, layout: TabStripLayout, proxy: ScrollViewProxy) -> some View {
        let target = firstVisible + offset
        let name = offset < 0 ? "Show earlier tabs" : "Show later tabs"
        return Button {
            guard ids.indices.contains(target) else { return }
            proxy.scrollTo(ids[target], anchor: .leading)
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.callout.weight(.medium))
                .frame(width: height * 0.75, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target < 0 || target > layout.lastStart)
        .accessibilityLabel(name)
        .help(name)
    }
}

struct WorkspaceTabNumber: View {
    let selected: Bool
    @Environment(\.appTheme) private var theme
    @Environment(\.workspaceTabNumber) private var number

    var body: some View {
        Text("[\(number)]")
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(
                selected
                    ? (theme.solidTabs ? theme.base : theme.accent)
                    : Color(rgb: theme.palette.secondary)
            )
            .accessibilityHidden(true)
    }
}

struct WorkspaceTab<Title: View>: View {
    let name: String
    let selected: Bool
    var flashing = false
    let close: () -> Void
    @ViewBuilder let title: () -> Title
    @Environment(\.appTheme) private var theme
    @State private var hovering = false
    @State private var hoveringClose = false

    var body: some View {
        HStack(spacing: 4) {
            title()
                .font(
                    .system(.callout, design: .monospaced, weight: selected ? .semibold : .regular)
                )
                .lineLimit(1)
                .help(name)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(hoveringClose ? 0.14 : 0), in: Rectangle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringClose = $0 }
            .accessibilityLabel("Close \(name)")
            .help("Close \(name)")
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(
            selected && theme.solidTabs
                ? theme.base
                : Color(rgb: selected || hovering ? theme.palette.text : theme.palette.secondary)
        )
        .background(
            theme.accent.opacity(
                selected && theme.solidTabs
                    ? (flashing ? 0.75 : 1) : flashing ? 0.4 : selected ? 0.12 : hovering ? 0.06 : 0
            )
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(selected ? theme.accent : Color(rgb: theme.palette.edge))
                .frame(height: selected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AddTabStyle: ButtonStyle {
    let size: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: size, height: size).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

nonisolated func reorderedTabs<ID: Hashable>(_ ids: [ID], moving sources: [ID], before target: ID?)
    -> [ID]
{
    let moving = Set(sources)
    let selected = ids.filter { moving.contains($0) }
    var rest = ids.filter { !moving.contains($0) }
    let index: Int
    if let target {
        guard let destination = rest.firstIndex(of: target) else { return ids }
        index = destination
    } else {
        index = rest.endIndex
    }
    rest.insert(contentsOf: selected, at: index)
    return rest
}
