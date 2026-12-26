import Charts
import SwiftUI

enum AcademicsView: String, CaseIterable { case overview = "Overview", marks = "Marks", exams = "Exams", calculator = "Calculator" }

struct AcademicsScreen: View {
    @Environment(AppGraph.self) private var graph
    @Environment(\.palette) private var p
    @State private var view: AcademicsView = .overview
    /// projected sgpa per semester, survives tab switches
    @State private var projections: [Int: Double] = [:]
    @State private var marksPick: String?
    @State private var examsPick: String?

    @State private var pager = Pager()

    var body: some View {
        let repo = graph.repo!
        // marks and exams start on whatever semester the rest of the app is on
        let start = graph.semesterSelection.selected?.code
        // Keep all four pages mounted so each retains its own scroll position.
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(AcademicsView.allCases, id: \.self) { v in
                    page(v, start: start)
                        .containerRelativeFrame(.horizontal)
                        .accessibilityHidden(v != view)
                }
            }
            .scrollTargetLayout()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { pager.row = $0; settle() }
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        // a swipe moves the picker, a tap on the picker scrolls the pages
        .scrollPosition(id: Binding(get: { view }, set: { if let v = $0 { view = v } }))
        // one header over every page, so the title and the picker never move sideways with them.
        // it keeps its full height as an inset, and the page scrolls up into the room it gives up
        .safeAreaInset(edge: .top, spacing: 0) { Header(pager: pager, view: $view) }
        .background(p.surface.ignoresSafeArea())
        // the large title is the header's own, the bar only shows the small one once that has scrolled away
        .navigationTitle("Academics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { SmallTitle(pager: pager) } }
        .sensoryFeedback(.selection, trigger: view)
        .onChange(of: view) {
            // Reconcile the picker if a tap animation was interrupted.
            settle(after: .milliseconds(800))
        }
        .task {
            await graph.refreshAcademics(force: false)
            repo.credits.refresh()
            repo.program.refresh()
        }
    }

    /// a touch that lands while a tapped jump is still moving stops the pages short, and scrollPosition
    /// never says where they stopped, so the picker would point at one page with another on screen.
    /// once the pages sit still on a page, the picker follows them
    private func settle(after delay: Duration = .milliseconds(150)) {
        pager.wait?.cancel()
        pager.wait = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let all = AcademicsView.allCases
            let width = pager.width
            guard width > 0 else { return }
            let x = -pager.row.minX
            let i = Int((x / width).rounded())
            guard abs(x - CGFloat(i) * width) < 1, all.indices.contains(i), all[i] != view else { return }
            view = all[i]
        }
    }

    @Observable final class Pager {
        /// the row of pages, in the pager's own space
        var row: CGRect = .zero
        /// how far each page is scrolled from its top
        var offsets: [AcademicsView: CGFloat] = [:]
        /// how far the header slides up before the large title is gone
        var titleHeight: CGFloat = 52
        @ObservationIgnored var wait: Task<Void, Never>?

        var width: CGFloat { row.width / CGFloat(AcademicsView.allCases.count) }

        func scrolled(_ page: AcademicsView, _ y: CGFloat) {
            // only the part that moves the header or its fade matters, so a long scroll down the page doesn't redraw it
            let y = min(max(y, 0), titleHeight + Self.fade)
            if offsets[page] != y { offsets[page] = y }
        }

        /// how far the header has slid up. it follows the page in view, and mid swipe it's part way
        /// between the two pages on screen, so it moves with the finger instead of jumping
        var lift: CGFloat { mix { min($0, self.titleHeight) } }

        /// the fade under the header, there once the page is scrolling under it, 0 to 1
        var shade: CGFloat { mix { min(max($0 - self.titleHeight, 0), Self.fade) / Self.fade } }

        static let fade: CGFloat = 12

        /// a per page value, blended between the two pages on screen by how far the swipe has got
        private func mix(_ value: (CGFloat) -> CGFloat) -> CGFloat {
            let all = AcademicsView.allCases
            func of(_ i: Int) -> CGFloat { value(offsets[all[i]] ?? 0) }
            guard width > 0 else { return of(0) }
            let at = min(max(-row.minX / width, 0), CGFloat(all.count - 1))
            let i = Int(at.rounded(.down))
            let j = min(i + 1, all.count - 1)
            return of(i) + (of(j) - of(i)) * (at - CGFloat(i))
        }
    }

    private func page(_ page: AcademicsView, start: String?) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                switch page {
                case .overview:
                    OverviewContent(projections: $projections)
                case .marks:
                    MarksContent(picked: Binding(get: { marksPick ?? start }, set: { marksPick = $0 }))
                case .exams:
                    ExamsContent(picked: Binding(get: { examsPick ?? start }, set: { examsPick = $0 }))
                case .calculator:
                    CalculatorContent()
                }
            }
            .padding(.bottom, 24)
            .background {
                ScrollTracker(showing: page == view) { [pager] y in pager.scrolled(page, y) }
            }
        }
        .background(p.surface.ignoresSafeArea())
        .refreshable { await refresh(page, force: true) }
    }

    private func refresh(_ page: AcademicsView, force: Bool) async {
        switch page {
        case .overview:
            async let a: Void = graph.refreshAcademics(force: force)
            async let b: Void = graph.repo.credits.refresh(force: force).value
            async let c: Void = graph.repo.program.refresh(force: force).value
            _ = await (a, b, c)
        case .marks: await MarksContent.refresh(graph, code: marksPick ?? graph.semesterSelection.selected?.code, force: force)
        case .exams: await ExamsContent.refresh(graph, code: examsPick ?? graph.semesterSelection.selected?.code, force: force)
        case .calculator: await graph.refreshAcademics(force: force)
        }
    }
}

/// the large title and the page picker, drawn once above all the pages. it slides up as the page in
/// view scrolls, the title tucking under the bar like a system large title, until the picker sits
/// right under the bar
private struct Header: View {
    typealias Pager = AcademicsScreen.Pager
    let pager: Pager
    @Binding var view: AcademicsView
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Academics")
                .font(.largeTitle.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .bottomLeading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pager.titleHeight = $0 }
                .accessibilityAddTraits(.isHeader)
            Picker("View", selection: $view.animation(.snappy)) {
                ForEach(AcademicsView.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .gutter()
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .background(p.surface)
        .offset(y: -pager.lift)
        // the title is cut off at the bar instead of sliding behind the small one
        .clipped()
        // a page scrolling under the header fades out instead of being cut off, like it does under the bar
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [p.surface, p.surface.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: Pager.fade)
                .offset(y: Pager.fade - pager.lift)
                .opacity(pager.shade)
                .allowsHitTesting(false)
        }
        // and the bar above is covered, so a page scrolled up past the header doesn't show through it
        .background(alignment: .top) {
            p.surface.frame(height: 400).offset(y: -400).allowsHitTesting(false)
        }
    }
}

/// the bar's small title, there once the header's large one has scrolled out of sight
private struct SmallTitle: View {
    let pager: AcademicsScreen.Pager

    var body: some View {
        let shown = pager.lift >= pager.titleHeight - 1
        Text("Academics")
            .font(.headline)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: shown)
            .accessibilityHidden(!shown)
    }
}

/// watches a pager page's scroll view from inside it. it reports how far the page is scrolled, so
/// the pager's header can follow the page in view, and lets only that page take the status bar tap
/// that scrolls back to the top. the navigation bar is left alone: it can only follow one scroll view,
/// and handing it a new one on every swipe is what left the title half collapsed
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
            // ios ignores the status bar tap when more than one scroll view wants it, and the
            // pager holding the pages is one too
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

// MARK: overview: the jportal grades page, headline numbers and the what-if chart

private struct OverviewContent: View {
    @Binding var projections: [Int: Double]
    @Environment(AppGraph.self) private var graph
    @Environment(\.palette) private var p

    var body: some View {
        let repo = graph.repo!
        let data = graph.academics
        let results = data.results
        let credits = repo.credits.state.data
        StaleNotice(res: results) { Task { await graph.refreshAcademics(force: true) } }
        ResourceGate(res: results, retry: { Task { await graph.refreshAcademics(force: true) } }, empty: { $0.isEmpty },
                     emptyTitle: "No results yet, first semester?") { real in
            let maxSem = max(courseLength(repo.program.state.data), real.map(\.semester).max() ?? 0)
            let lastReal = real.map(\.semester).max() ?? 0
            // what-ifs only go on semesters whose credits the portal gives us, today that's the one you're in
            let known = data.whatIfCredits(credits, after: lastReal).filter { $0.key <= maxSem }
            let points = Gpa.points(real, projections: projections, credits: known, maxSemesters: maxSem)
            let future = known.keys.sorted()
            let hint: String? = !projections.isEmpty ? "Dashed lines are what-ifs, not results"
                : future.isEmpty ? nil
                : future.count == 1 ? "Tap S\(future[0]), then drag to see where your CGPA lands"
                : "Tap a future semester, then drag to see where your CGPA lands"
            let latest = real.max { $0.semester < $1.semester }
            Headline(cgpa: latest?.cgpa, sgpa: latest?.sgpa, projected: points.last.flatMap { $0.projected ? $0.cgpa : nil },
                     earned: credits?.earned, required: credits?.required)
            // the chart runs to the latest result, plus the semester you're in when it has a what-if slot
            let lastShown = max(lastReal, future.last ?? 0)
            VStack(alignment: .leading, spacing: 8) {
                GpaChart(points: points, future: future, maxSem: lastShown) { s, v in projections[s] = v }
                if let hint {
                    HStack {
                        Text(hint).font(.caption).foregroundStyle(p.onSurfaceVariant)
                        Spacer()
                        if !projections.isEmpty { Button("Reset") { withAnimation { projections = [:] } }.font(.subheadline.weight(.semibold)) }
                    }
                    .padding(.horizontal, 8)
                }
            }
            .card(p.containerLow, radius: Radius.extraLarge, padding: 12)
            .gutter()
            .padding(.vertical, 8)
            // one row per semester opens its grade card
            let graded = data.semesters.filter { $0.result != nil }
            if !graded.isEmpty {
                SectionHeader("Semesters")
                CardGroup {
                    ForEach(graded) { s in
                        NavigationLink(value: Route.gradeCard(s.code)) { SemesterRowView(s: s) }
                            .buttonStyle(.plain)
                            .groupRow(p.containerLow)
                    }
                }
            }
        }
    }
}

private struct Headline: View {
    let cgpa: Double?
    let sgpa: Double?
    let projected: Double?
    let earned: Int?
    let required: Int?
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: projected == nil ? 28 : 20) {
                big("CGPA", cgpa, p.cgpa)
                big("SGPA", sgpa, p.sgpa)
                if let projected { big("Projected", projected, p.tertiary) }
            }
            .animation(.snappy, value: projected == nil)
            if let earned, let required, required > 0 {
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    Text("\(earned)").font(.number(52)).foregroundStyle(p.cgpa)
                    Text(" / \(required) credits").font(.headline)
                }
                .padding(.top, 16)
                ProgressView(value: min(1, Double(earned) / Double(required)))
                    .tint(p.cgpa)
                    .scaleEffect(x: 1, y: 2.2, anchor: .center)
                    .padding(.top, 8)
                    .accessibilityLabel("\(earned) of \(required) credits")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func big(_ label: String, _ v: Double?, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(p.onSurfaceVariant)
            Text(v.map { String(format: "%.2f", $0) } ?? "–")
                .font(.number(projected == nil ? 52 : 40))
                .foregroundStyle(c)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SemesterRowView: View {
    let s: SemesterInfo
    @Environment(\.palette) private var p

    var body: some View {
        if let r = s.result {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.number.map { "Semester \($0)" } ?? prettySemester(s.code)).font(.headline)
                    Text("\(prettySemester(s.code)) · \(fmt(r.earnedCredits)) credits").font(.caption).foregroundStyle(p.onSurfaceVariant)
                }
                Spacer()
                Figure(value: String(format: "%.1f", r.sgpa), label: "SGPA", color: p.sgpa)
                Figure(value: String(format: "%.2f", r.cgpa), label: "CGPA", color: p.cgpa)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(p.onSurfaceVariant)
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
    }
}

/// sgpa and cgpa over the semesters. tap or drag on a future semester with known credits to set a what-if sgpa
private struct GpaChart: View {
    let points: [GpaPoint]
    let future: [Int]
    let maxSem: Int
    let onProject: (Int, Double) -> Void
    @Environment(\.palette) private var p
    /// the future semester being dragged up and down
    @State private var dragging: (semester: Int, scale: ClosedRange<Double>)?
    /// a drag that began on a real semester, it only reads values
    @State private var scrubbing = false
    /// the semester the marker sits on while a finger is down
    @State private var marked: Int?

    private struct Mark: Identifiable {
        let id: String
        let series: String
        let semester: Int
        let value: Double
    }

    /// Leave space around both lines and show at least two GPA units, even for a flat series.
    private var gradeScale: ClosedRange<Double> {
        let low = points.map { min($0.sgpa, $0.cgpa) }.min() ?? 8
        let high = points.map { max($0.sgpa, $0.cgpa) }.max() ?? 8
        let center = min(9, max(1, ((low + high) / 2).rounded()))
        let bottom = max(0, min(center - 1, floor(low - 0.25)))
        let top = min(10, max(center + 1, ceil(high + 0.25)))
        return bottom...top
    }

    var body: some View {
        let lastReal = points.last { !$0.projected } ?? points.first
        let firstProjected = points.firstIndex { $0.projected }
        // real lines, then what-if lines that start from the last real point so they join up
        var marks: [Mark] = []
        for (i, pt) in points.enumerated() {
            let real = firstProjected.map { i < $0 } ?? true
            if real {
                marks.append(Mark(id: "s\(i)", series: "SGPA", semester: pt.semester, value: pt.sgpa))
                marks.append(Mark(id: "c\(i)", series: "CGPA", semester: pt.semester, value: pt.cgpa))
            }
        }
        if let f = firstProjected {
            let from = f > 0 ? Array(points[(f - 1)...]) : Array(points[f...])
            for (j, pt) in from.enumerated() {
                marks.append(Mark(id: "ps\(j)", series: "SGPA what-if", semester: pt.semester, value: pt.sgpa))
                marks.append(Mark(id: "pc\(j)", series: "CGPA what-if", semester: pt.semester, value: pt.cgpa))
            }
        }
        let taken = Set(points.map(\.semester))
        let ghosts = future.filter { !taken.contains($0) }
        let scale = gradeScale
        let span = scale.upperBound - scale.lowerBound
        let tick: Double = span <= 6 ? 1 : 2

        return Chart {
            ForEach(marks) { m in
                LineMark(x: .value("Semester", m.semester), y: .value("GPA", m.value), series: .value("Series", m.series))
                    .foregroundStyle(m.series.hasPrefix("SGPA") ? p.sgpa : p.cgpa)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, dash: m.series.hasSuffix("what-if") ? [5, 5] : []))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Semester", m.semester), y: .value("GPA", m.value))
                    .foregroundStyle(m.series.hasPrefix("SGPA") ? p.sgpa : p.cgpa)
                    .symbolSize(m.series.hasSuffix("what-if") && dragging?.semester == m.semester ? 140 : 50)
            }
            ForEach(ghosts, id: \.self) { s in
                PointMark(x: .value("Semester", s), y: .value("GPA", lastReal?.cgpa ?? 8))
                    .symbol { Circle().strokeBorder(p.onSurfaceVariant.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])).frame(width: 14, height: 14) }
            }
            if let s = marked, let pt = points.first(where: { $0.semester == s }) {
                RuleMark(x: .value("Semester", s))
                    .foregroundStyle(p.onSurfaceVariant.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(x: .value("Semester", s), y: .value("GPA", pt.cgpa)).foregroundStyle(p.cgpa).symbolSize(170)
                PointMark(x: .value("Semester", s), y: .value("GPA", pt.sgpa)).foregroundStyle(p.sgpa).symbolSize(170)
                // Place the readout on the side with more room.
                let below = min(pt.sgpa, pt.cgpa) - scale.lowerBound > scale.upperBound - max(pt.sgpa, pt.cgpa)
                PointMark(x: .value("Semester", s), y: .value("GPA", below ? min(pt.sgpa, pt.cgpa) : max(pt.sgpa, pt.cgpa)))
                    .symbolSize(0)
                    .annotation(position: below ? .bottom : .top, spacing: 12,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Readout(point: pt)
                    }
            }
        }
        .chartXScale(domain: 0.6...(Double(maxSem) + 0.4))
        .chartYScale(domain: scale)
        // the semester labels are drawn in the overlay, right under each point
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .stride(by: tick)) { v in
                AxisGridLine().foregroundStyle(p.outlineVariant.opacity(0.5))
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        Text("\(Int(d))").font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let frame = proxy.plotFrame {
                    let plot = geo[frame]
                    ForEach(1...max(1, maxSem), id: \.self) { s in
                        Text("S\(s)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(p.onSurfaceVariant)
                            .position(x: plot.minX + (proxy.position(forX: Double(s)) ?? 0), y: plot.maxY + 14)
                    }
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            guard let frame = proxy.plotFrame, let xv = proxy.value(atX: g.location.x - geo[frame].origin.x, as: Double.self) else { return }
                            // the first touch decides: a future semester gets dragged up and down, anywhere else reads values
                            if dragging == nil && !scrubbing {
                                let s = Int(xv.rounded())
                                if future.contains(s) {
                                    dragging = (s, scale)
                                } else { scrubbing = true }
                            }
                            if let dragging {
                                // Project against the original plot so a rescale can't move the grade under a stationary finger.
                                let plot = geo[frame]
                                guard plot.height > 0 else { return }
                                let fraction = Double((plot.maxY - g.location.y) / plot.height)
                                // Beyond the plot, allow the full 0–10 range within one more plot height.
                                let inside = min(1, max(0, fraction))
                                let v = dragging.scale.lowerBound + inside * (dragging.scale.upperBound - dragging.scale.lowerBound)
                                    + (fraction - inside) * 10
                                onProject(dragging.semester, (min(10, max(0, v)) * 10).rounded() / 10)
                                marked = dragging.semester
                            } else {
                                // snap to the nearest semester that has a point
                                marked = points.min { abs(Double($0.semester) - xv) < abs(Double($1.semester) - xv) }?.semester
                            }
                        }
                        .onEnded { _ in
                            dragging = nil
                            scrubbing = false
                            marked = nil
                        })
            }
        }
        .sensoryFeedback(.selection, trigger: marked)
        .frame(height: 180)
        .padding(.top, 8)
        .padding(.bottom, 26)
        .accessibilityLabel("SGPA and CGPA by semester")
        .accessibilityValue(points.filter { !$0.projected }.map { "semester \($0.semester): SGPA \(String(format: "%.2f", $0.sgpa))" }.joined(separator: ", "))
    }

    /// the little card that follows the finger
    private struct Readout: View {
        let point: GpaPoint
        @Environment(\.palette) private var p

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(point.projected ? "Semester \(point.semester) · what-if" : "Semester \(point.semester)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(p.onSurfaceVariant)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    value("SGPA", point.sgpa, p.sgpa)
                    value("CGPA", point.cgpa, p.cgpa)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(p.outlineVariant))
            .shadow(color: .black.opacity(p.dark ? 0.4 : 0.12), radius: 8, y: 3)
        }

        private func value(_ label: String, _ v: Double, _ c: Color) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(String(format: "%.2f", v)).font(.number(20)).foregroundStyle(c)
                Text(label).font(.caption2.weight(.medium)).foregroundStyle(p.onSurfaceVariant)
            }
        }
    }
}
