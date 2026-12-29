import QuartzCore
import SwiftUI

/// The slideshow as a moving strip: the photos stand side by side, each as tall as the screen, and drift slowly
/// from left to right. Nothing is letterboxed. Drag to look back or hurry ahead, tap to leave.
struct StripView: View {
    @Environment(AppModel.self) private var app
    @State private var strip = Strip()
    @State private var lastDrag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .bottomLeading) {
                ZStack(alignment: .topLeading) {
                    Color.black
                    ForEach(strip.placed(in: size)) { place in
                        StripCell(photo: place.cell.photo)
                            .frame(width: place.width, height: size.height)
                            .clipped()
                            .offset(x: place.x)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipped()
                if app.settings.showCaption, let photo = strip.middle {
                    Caption(photo: photo, root: app.library.root)
                        .id(photo)
                        .transition(.opacity)
                        .padding(.leading, 24 + geo.safeAreaInsets.leading)
                        .padding(.bottom, 24 + geo.safeAreaInsets.bottom)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.8), value: strip.middle)
            .opacity(strip.ready ? 1 : 0)
            .animation(.easeInOut(duration: 1.0), value: strip.ready)
            .contentShape(Rectangle())
            .onTapGesture { app.stopSlideshow() }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        strip.dragging = true
                        strip.shift(by: value.translation.width - lastDrag, in: size)
                        lastDrag = value.translation.width
                    }
                    .onEnded { _ in
                        lastDrag = 0
                        strip.dragging = false
                    }
            )
            .onAppear { strip.start(app: app, size: size) }
            .onChange(of: size) { _, new in strip.size = new }
            .onDisappear { strip.stop() }
        }
    }
}

/// What the strip is made of and where it stands.
@MainActor @Observable
final class Strip {
    struct Cell: Identifiable {
        let id: Int
        let photo: Photo
        /// Width over height, as the picture came.
        let aspect: CGFloat
    }

    struct Place: Identifiable {
        let cell: Cell
        let x: CGFloat
        let width: CGFloat
        var id: Int { cell.id }
    }

    /// Oldest first. A later photo stands to the left of the one before it and comes into view after it.
    private(set) var cells: [Cell] = []
    /// The cell `edge` belongs to.
    private(set) var lead = 0
    /// Where the lead cell's right edge is, from the screen's left edge.
    private(set) var edge: CGFloat = 0
    /// Enough is loaded to fill the screen.
    private(set) var ready = false
    /// The photo in the middle of the screen.
    private(set) var middle: Photo?
    var dragging = false
    @ObservationIgnored var size = CGSize.zero

    @ObservationIgnored private var app: AppModel?
    @ObservationIgnored private var ticker: Ticker?
    @ObservationIgnored private var feeder: Task<Void, Never>?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var lastTick: CFTimeInterval = 0

    func start(app: AppModel, size: CGSize) {
        guard ticker == nil else { return }
        self.app = app
        self.size = size
        let ticker = Ticker { [weak self] now in self?.tick(now) }
        self.ticker = ticker
        feeder = Task { [weak self] in await self?.feed() }
    }

    func stop() {
        ticker?.stop()
        ticker = nil
        feeder?.cancel()
        feeder = nil
    }

    private func width(_ cell: Cell) -> CGFloat {
        (size.height * cell.aspect).rounded()
    }

    /// The cells that are on screen (and one beyond on either side), with where they go.
    func placed(in size: CGSize) -> [Place] {
        guard cells.indices.contains(lead) else { return [] }
        var out: [Place] = []
        var right = edge
        var i = lead
        while i < cells.count, right > -size.width / 2 {
            let w = (size.height * cells[i].aspect).rounded()
            out.append(Place(cell: cells[i], x: right - w, width: w))
            right -= w
            i += 1
        }
        var left = edge
        i = lead - 1
        while i >= 0, left < size.width * 1.5 {
            let w = (size.height * cells[i].aspect).rounded()
            out.append(Place(cell: cells[i], x: left, width: w))
            left += w
            i -= 1
        }
        return out
    }

    /// Width from the lead cell's right edge to the left end of what is loaded.
    private var loadedAhead: CGFloat {
        cells[lead...].reduce(0) { $0 + width($1) }
    }

    /// Moves the strip by `dx` points (to the right when positive) as far as there are photos.
    func shift(by dx: CGFloat, in size: CGSize) {
        guard cells.indices.contains(lead) else { return }
        self.size = size
        var e = edge + dx
        // Not past the newest loaded photo on the left ...
        e = min(e, loadedAhead)
        // ... nor past the oldest kept one on the right.
        let behind = cells[..<lead].reduce(0) { $0 + width($1) }
        e = max(e, size.width - behind)
        // Keep `lead` near the screen so the sums stay short.
        var l = lead
        while e - width(cells[l]) >= size.width, l + 1 < cells.count {
            e -= width(cells[l])
            l += 1
        }
        while e < 0, l > 0 {
            l -= 1
            e += width(cells[l])
        }
        // Old photos far behind are let go.
        if l > 40 {
            cells.removeFirst(l - 40)
            l = 40
        }
        if l != lead { lead = l }
        if e != edge { edge = e }

        // Which photo is in the middle, for the caption.
        var right = e
        var found: Photo?
        for cell in cells[l...] {
            let w = width(cell)
            if right - w <= size.width / 2 { found = cell.photo; break }
            right -= w
        }
        if found == nil, l > 0 {
            var left = e
            for cell in cells[..<l].reversed() {
                let w = width(cell)
                if left + w >= size.width / 2 { found = cell.photo; break }
                left += w
            }
        }
        if found != middle { middle = found }
    }

    private func tick(_ now: CFTimeInterval) {
        let dt = lastTick == 0 ? 0 : min(now - lastTick, 0.1)
        lastTick = now
        guard ready, !dragging, let app, size.width > 0 else { return }
        shift(by: CGFloat(dt) * CGFloat(app.settings.stripSpeed), in: size)
    }

    /// Keeps photos loaded ahead of what is on screen, in the playlist's order.
    private func feed() async {
        guard let app else { return }
        let playlist = app.library.playlist
        var first = true
        var misses = 0
        while !Task.isCancelled {
            let ahead = cells.indices.contains(lead) ? loadedAhead - edge : 0
            guard size.width > 0, ahead < size.width * 1.5, let store = app.library.images else {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            playlist.extend()
            let at = first ? playlist.index : playlist.index + 1
            guard playlist.items.indices.contains(at) else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            let photo = playlist.items[at]
            if let image = await store.screen(photo), image.size.height > 0 {
                if Task.isCancelled { return }
                misses = 0
                first = false
                // The list may have changed while this one loaded.
                if let now = playlist.items.firstIndex(of: photo), now >= playlist.index { playlist.index = now }
                serial += 1
                let aspect = min(3, max(0.4, image.size.width / image.size.height))
                cells.append(Cell(id: serial, photo: photo, aspect: aspect))
                if !ready, loadedAhead >= size.width {
                    edge = size.width  // the first photo's right edge on the screen's right edge
                    shift(by: 0, in: size)
                    ready = true
                }
            } else {
                if Task.isCancelled { return }
                misses += 1
                if misses < 4 {
                    // Gone or unreadable: on to the one after.
                    if first { first = false } else { playlist.drop(at: at) }
                } else {
                    // Several in a row: more likely the network.
                    misses = 0
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
    }
}

/// One photo of the strip. The frame it is given has the picture's own shape.
private struct StripCell: View {
    let photo: Photo
    @Environment(AppModel.self) private var app
    @State private var loaded: UIImage?

    var body: some View {
        let store = app.library.images
        ZStack {
            if let image = loaded ?? store?.cachedScreen(photo) ?? store?.cachedThumb(photo) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.black
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.name)
        .accessibilityIdentifier("photo")
        .task(id: photo) {
            if let image = await store?.screen(photo) { loaded = image }
        }
    }
}

/// Calls back once per screen refresh.
@MainActor
private final class Ticker: NSObject {
    private var link: CADisplayLink?
    private let onTick: (CFTimeInterval) -> Void

    init(_ onTick: @escaping (CFTimeInterval) -> Void) {
        self.onTick = onTick
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(fire(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func fire(_ link: CADisplayLink) {
        onTick(link.timestamp)
    }
}
