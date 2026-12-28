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

struct WorkspaceTabs<ID: Hashable, Tab: View, Add: View>: View {
    let ids: [ID]
    let selection: ID?
    let title: (ID) -> String
    let select: (ID) -> Void
    @ViewBuilder let tab: (ID) -> Tab
    @ViewBuilder let add: () -> Add
    @Environment(\.appTheme) private var theme
    @ScaledMetric private var height = 32
    @ScaledMetric private var minWidth = 110
    @ScaledMetric private var maxWidth = 194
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
                                ForEach(ids, id: \.self) { id in
                                    tab(id).frame(width: layout.width, height: height).id(id)
                                }
                            }
                            .scrollTargetLayout()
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
                        .buttonStyle(.plain)
                        .tint(Color(rgb: theme.palette.text))
                        .font(.title3)
                        .frame(width: height, height: height)
                        .contentShape(Rectangle())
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
                .lineLimit(1)
                .help(name)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(hoveringClose ? 0.14 : 0), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringClose = $0 }
            .accessibilityLabel("Close \(name)")
            .help("Close \(name)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(
            Color(rgb: selected || hovering ? theme.palette.text : theme.palette.secondary)
        )
        .background(Color.primary.opacity(selected ? 0.16 : hovering ? 0.07 : 0), in: Capsule())
        .background(theme.accent.opacity(flashing ? 0.4 : 0), in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color.primary.opacity(selected ? 0.09 : 0)).allowsHitTesting(
                false)
        )
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
