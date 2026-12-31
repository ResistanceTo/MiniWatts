import SwiftUI

/// How a page lays its panels out once the screen is wide enough for two columns.
enum PanelLayout {
    /// One column at any width, built eagerly: Settings, which is a form sheet on an iPad
    /// and has a text field in it that must not be dropped while it is being typed in, and
    /// Raw data under it.
    case single
    /// Panels of different heights, a handful of them: balanced into two columns by
    /// `PanelColumns`, in reading order.
    case panels
    /// A long run of similar rows — History's sessions. A lazy two-column grid, since
    /// balancing would have to build and measure all sixty of them.
    case list
}

extension DeviceForm {
    /// The width from which a page uses two columns of panels.
    ///
    /// 960 pt puts every iPad in landscape and the 13-inch in portrait (1032 pt) on two
    /// columns of 470 pt or more — about the width of an iPhone Pro Max, which is what
    /// every panel was designed at. An 11-inch in portrait (834 pt), Split View, Slide
    /// Over and every iPhone stay on one column, capped at 760 pt.
    ///
    /// The iPhone Duo's inner screen (≈670 pt wide in either orientation) goes two-column
    /// at 600 pt — its two ≈330 pt columns are about a compact iPhone's single-column
    /// width, so panels are not cramped — while its outer screen (466 pt) stays single.
    var twoColumnMinimumWidth: CGFloat { self == .duo ? 600 : 960 }
}

/// A page's scrolling column of panels: one column on a phone, two on a wide iPad.
///
/// Every page's content goes through here: four of the tabs by way of `PageScaffold`,
/// History, Settings and Raw data directly, and the session detail pushed from History, which
/// used to stretch edge to edge on an iPad because it had no cap at all.
///
/// The width is read from a `GeometryReader` outside the scroll view, never from the
/// scroll view itself. The column used to be pinned with `containerRelativeFrame`,
/// whose container is the scroll view — and a scroll view takes its width across the
/// scroll axis from its content. With a fixed cap below every screen width that loop
/// never showed. With a two-column cap it locked: turned from landscape to portrait, the
/// content kept the scroll view 1,210 pt wide, the scroll view kept the content at
/// 1,210, and the page overflowed both edges of an 834 pt screen. The reader takes what
/// its parent offers and nothing else, and it has the width on the first layout pass,
/// so a page that `TabPage` has just rebuilt starts in the right number of columns.
struct PanelScroll<Content: View, Header: View>: View {
    private let layout: PanelLayout
    private let content: () -> Content
    private let header: Header

    private static var spacing: CGFloat { 14 }

    /// `header` is shown above the panels, across both columns, and scrolled with them. A
    /// control placed above the scroll view instead cuts it off from the navigation bar:
    /// the large title then never collapses.
    init(layout: PanelLayout = .panels,
         @ViewBuilder content: @escaping () -> Content,
         @ViewBuilder header: () -> Header = { EmptyView() }) {
        self.layout = layout
        self.content = content
        self.header = header()
    }

    var body: some View {
        GeometryReader { proxy in
            let isWide = layout != .single && proxy.size.width >= DeviceForm.current.twoColumnMinimumWidth
            ScrollView {
                VStack(spacing: Self.spacing) {
                    header
                    columns(isWide: isWide)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
                // Pinned to a fixed width so nothing inside can widen the scroll
                // content. A paragraph inside an HStack reports an enormous ideal
                // width — the text unwrapped onto one line — and
                // `.frame(maxWidth: .infinity)` only expands, it does not clamp, so
                // that width propagates up and the page starts scrolling sideways.
                //
                // Capped for an iPad — 760 pt for one column, 1,280 for two — and the
                // cap has to be part of this same frame: the pin is a fixed width, so a
                // `frame(maxWidth:)` after it cannot narrow it.
                .frame(width: min(proxy.size.width, isWide ? 1280 : 760))
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func columns(isWide: Bool) -> some View {
        switch layout {
        case .single:
            VStack(spacing: Self.spacing) { PageContent(content: content) }
        case .panels where isWide:
            PanelColumns(spacing: Self.spacing) { PageContent(content: content) }
        case .list where isWide:
            let column = GridItem(.flexible(), spacing: Self.spacing, alignment: .top)
            LazyVGrid(columns: [column, column], spacing: Self.spacing) { PageContent(content: content) }
        case .panels, .list:
            // Lazy, not a plain `VStack`. History puts up to sixty session panels in
            // here, each with its own sparkline, and an eager stack builds and measures
            // every one of them.
            LazyVStack(spacing: Self.spacing) { PageContent(content: content) }
        }
    }
}

/// Calls a page's content closure, so that the monitor reads inside it are this
/// view's dependencies and not the scaffold's. A custom view's body is flattened
/// into the enclosing container, so the stack stays lazy panel by panel and
/// `PanelColumns` sees each panel as a subview of its own.
private struct PageContent<Content: View>: View {
    let content: () -> Content

    var body: some View {
        content()
    }
}
