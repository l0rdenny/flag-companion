import SwiftUI

/// Keeps scroll geometry out of the document's layout, even with "Always"
/// selected for scroll bars in macOS.
extension View {
    func themedScrollbar(
        initialOffset: CGFloat = 0, onScroll: @escaping (CGFloat) -> Void = { _ in }
    ) -> some View {
        modifier(ScrollOverlay(position: ScrollPosition(y: initialOffset), onScroll: onScroll))
    }
}

private struct ScrollOverlay: ViewModifier {
    @Environment(\.appTheme) private var theme
    @State var position: ScrollPosition
    let onScroll: (CGFloat) -> Void
    @State private var metrics = Metrics()

    private struct Metrics: Equatable {
        var height: CGFloat = 0
        var viewport: CGFloat = 0
        var offset: CGFloat = 0
        var range: CGFloat { max(0, height - viewport) }
    }

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden, axes: .vertical)
            .scrollPosition($position)
            .onScrollGeometryChange(for: Metrics.self) { geometry in
                let inset = geometry.contentInsets
                return Metrics(
                    height: geometry.contentSize.height + inset.top + inset.bottom,
                    viewport: geometry.containerSize.height,
                    offset: max(0, geometry.contentOffset.y + inset.top))
            } action: { _, updated in
                metrics = updated
                onScroll(min(updated.offset, updated.range))
            }
            .overlay(alignment: .trailing) {
                if metrics.range > 0 {
                    ThemedScrollbar(
                        fraction: metrics.viewport / metrics.height,
                        progress: metrics.offset / metrics.range, color: theme.accent
                    ) {
                        position.scrollTo(y: $0 * metrics.range)
                    }
                }
            }
    }
}

nonisolated struct ScrollThumb {
    let length: CGFloat
    let travel: CGFloat
    let offset: CGFloat

    init(height: CGFloat, fraction: CGFloat, progress: CGFloat) {
        length = min(height, max(28, height * fraction))
        travel = height - length
        offset = travel * min(1, max(0, progress))
    }

    func progress(at offset: CGFloat) -> CGFloat {
        guard travel > 0 else { return 0 }
        return max(0, min(1, offset / travel))
    }
}

struct ThemedScrollbar: View {
    let fraction: CGFloat
    let progress: CGFloat
    let color: Color
    let scroll: (CGFloat) -> Void
    @State private var hovered = false
    @State private var grabOffset: CGFloat?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { proxy in
            let thumb = ScrollThumb(
                height: proxy.size.height, fraction: fraction, progress: progress)
            let active = hovered || grabOffset != nil
            if thumb.travel > 0 {
                Capsule()
                    .fill(color.opacity(active || contrast == .increased ? 0.95 : 0.52))
                    .frame(width: active ? 6 : 4, height: thumb.length)
                    .offset(y: thumb.offset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .contentShape(Rectangle())
                    .onHover { hovered = $0 }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { event in
                                let start = event.startLocation.y - thumb.offset
                                let grab =
                                    grabOffset
                                    ?? ((0...thumb.length).contains(start)
                                        ? start : thumb.length / 2)
                                grabOffset = grab
                                scroll(thumb.progress(at: event.location.y - grab))
                            }
                            .onEnded { _ in grabOffset = nil }
                    )
                    .accessibilityLabel("Scroll")
                    .accessibilityValue(
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                    )
                    .accessibilityAdjustableAction { direction in
                        scroll(min(1, max(0, progress + (direction == .increment ? 0.1 : -0.1))))
                    }
            }
        }
        .frame(width: 12)
        .padding(.vertical, 4)
    }
}
