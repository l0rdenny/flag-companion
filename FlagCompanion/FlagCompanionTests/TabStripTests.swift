import Foundation
import Testing

@testable import FlagCompanion

@MainActor
private func strip(_ count: Int, _ width: CGFloat) -> TabStripLayout {
    TabStripLayout(count: count, available: width, control: 32, minimum: 110, maximum: 194)
}

@MainActor
@Test func tabsOnlyShowOverflowControlsWhenNeeded() {
    #expect(strip(0, 240).viewport == 0)
    #expect(strip(1, 800).viewport == 194)
    #expect(!strip(3, 374).overflow)
    #expect(strip(3, 373).overflow)
    #expect(!strip(3, 340).arrows)
    #expect(strip(13, 800).arrows)
}

@MainActor
@Test func overflowFitsWholeTabsAndKeepsAddReachable() {
    for width in [190, 240, 300, 340, 352, 480, 800, 1280] {
        let layout = strip(18, CGFloat(width))
        let controls: CGFloat = layout.arrows ? 128 : 72
        #expect(layout.overflow)
        #expect(layout.capacity >= 1)
        #expect(layout.lastStart + layout.capacity == 18)
        #expect(layout.width >= 110)
        #expect(layout.viewport + controls <= CGFloat(width) + 0.01)
        #expect(abs(layout.viewport - (CGFloat(layout.capacity) * layout.step - 4)) < 0.01)
    }
}

@Test func overlayScrollbarClampsBounceAndKeepsDragsProportional() {
    let top = ScrollThumb(height: 200, fraction: 0.25, progress: -0.1)
    #expect(top.offset == 0)
    #expect(top.length == 50)
    #expect(top.progress(at: 75) == 0.5)
    let end = ScrollThumb(height: 200, fraction: 0.001, progress: 1.2)
    #expect(end.length == 28)
    #expect(end.offset == 172)
    #expect(end.progress(at: 210) == 1)
    #expect(end.progress(at: -42) == 0)
    let tiny = ScrollThumb(height: 15, fraction: 0.1, progress: 0.5)
    #expect(tiny.travel == 0)
    #expect(tiny.progress(at: 10) == 0)
}
