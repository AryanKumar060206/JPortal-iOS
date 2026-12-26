import SwiftUI

/// A tab keeps its large title outside the refreshable scroll view. Only the
/// content moves during a pull, and the spinner sits below any pinned controls.
struct TabScreen<Content: View, Pinned: View>: View {
    let title: String
    let refresh: () async -> Void
    let pinned: Pinned
    @ViewBuilder let content: () -> Content
    @State private var header = TabHeaderState()

    init(_ title: String, refresh: @escaping () async -> Void,
         @ViewBuilder pinned: () -> Pinned = { EmptyView() }, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.refresh = refresh
        self.pinned = pinned()
        self.content = content
    }

    var body: some View {
        TabPage(showing: true, scrolled: { [header] in header.scroll(to: $0) }, refresh: refresh, content: content)
            .tabHeader(title, state: header) { pinned }
    }
}

/// The vertical scroll view shared by single-page tabs and each Academics page.
struct TabPage<Content: View>: View {
    let showing: Bool
    let scrolled: (CGFloat) -> Void
    let refresh: () async -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.palette) private var p

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.bottom, 24)
            .background { ScrollTracker(showing: showing, scrolled: scrolled) }
        }
        .background(p.surface.ignoresSafeArea())
        .scrollIndicators(.hidden)
        .refreshable { await refresh() }
    }
}

/// Only the header observes scroll changes. Clamp before blending so two pages
/// scrolled very different distances still change the header at the finger's pace.
@Observable final class TabHeaderState {
    static let minimumHeight: CGFloat = 52
    static let fade: CGFloat = 12
    var titleHeight = minimumHeight { didSet { update() } }
    private(set) var lift: CGFloat = 0
    private(set) var shade: CGFloat = 0
    var collapsed: Bool { lift >= titleHeight - 1 }

    // Keep the actual offsets for a change of text size, without invalidating
    // the view on every scroll event past the fade.
    @ObservationIgnored private var offsets = (start: CGFloat.zero, end: CGFloat.zero, fraction: CGFloat.zero)

    func scroll(to offset: CGFloat, towards next: CGFloat = 0, fraction: CGFloat = 0) {
        offsets = (offset, next, fraction)
        update()
    }

    private func update() {
        func mix(_ value: (CGFloat) -> CGFloat) -> CGFloat {
            let a = value(offsets.start)
            return a + (value(offsets.end) - a) * offsets.fraction
        }
        let y = mix { min(max($0, 0), titleHeight) }
        let opacity = mix { min(max($0 - titleHeight, 0), Self.fade) / Self.fade }
        if lift != y { lift = y }
        if shade != opacity { shade = opacity }
    }
}

extension View {
    func tabHeader<Pinned: View>(_ title: String, state: TabHeaderState, @ViewBuilder pinned: () -> Pinned) -> some View {
        let controls = pinned()
        return self
            .safeAreaInset(edge: .top, spacing: 0) { TabHeader(title: title, state: state, pinned: controls) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { SmallTitle(title: title, state: state) } }
    }
}

/// The inset keeps its full height while the large title slides under the bar.
private struct TabHeader<Pinned: View>: View {
    let title: String
    let state: TabHeaderState
    let pinned: Pinned
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.largeTitle.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: TabHeaderState.minimumHeight, alignment: .bottomLeading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.titleHeight = $0 }
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(state.collapsed)
            pinned
        }
        .background(p.surface)
        .offset(y: -state.lift)
        // the title is cut off at the bar instead of sliding behind the small one
        .clipped()
        // a page scrolling under the header fades out instead of being cut off, like it does under the bar
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [p.surface, p.surface.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: TabHeaderState.fade)
                .offset(y: TabHeaderState.fade - state.lift)
                .opacity(state.shade)
                .allowsHitTesting(false)
        }
        // Cover the bar so scrolled content cannot show through the small title.
        .background(alignment: .top) {
            p.surface.frame(height: 400).offset(y: -400).allowsHitTesting(false)
        }
    }
}

private struct SmallTitle: View {
    let title: String
    let state: TabHeaderState

    var body: some View {
        let shown = state.collapsed
        Text(title)
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityAddTraits(.isHeader)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: shown)
            .accessibilityHidden(!shown)
    }
}

/// Read the actual vertical offset, including the safe area and refresh inset.
/// Only the visible page should respond to a status bar tap.
private struct ScrollTracker: UIViewRepresentable {
    let showing: Bool
    let scrolled: (CGFloat) -> Void

    func makeUIView(context: Context) -> Marker {
        let v = Marker()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: Marker, context: Context) {
        v.tracker = self
        v.attach()
    }

    final class Marker: UIView {
        var tracker: ScrollTracker?
        private weak var scroll: UIScrollView?
        private var watch: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        func attach() {
            guard window != nil else { return }
            var v = superview
            while let x = v, !(x is UIScrollView) { v = x.superview }
            guard let s = v as? UIScrollView else { return }
            if s !== scroll {
                scroll = s
                watch = s.observe(\.contentOffset) { [weak self] _, _ in self?.report() }
            }
            // Only the active vertical page should handle status bar taps.
            // Disable the enclosing horizontal pager when there is one.
            s.scrollsToTop = tracker?.showing ?? false
            var up = s.superview
            while let x = up, !(x is UIScrollView) { up = x.superview }
            (up as? UIScrollView)?.scrollsToTop = false
            report()
        }

        private func report() {
            guard let s = scroll else { return }
            tracker?.scrolled(s.contentOffset.y + s.adjustedContentInset.top)
        }
    }
}
