import SwiftUI

/// The slideshow layer: the playlist, one photo after another. Swipe to go back or ahead, tap to leave.
struct SlideshowView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let playlist = app.library.playlist
        ZStack(alignment: .bottomLeading) {
            Color.black.ignoresSafeArea()
            if app.resting {
                Color.black.ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { app.stopSlideshow() }
                    .accessibilityElement()
                    .accessibilityIdentifier("resting")
                    .transition(.opacity)
            } else if playlist.items.isEmpty {
                Text("No photos").foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { app.stopSlideshow() }
            } else if app.settings.strip {
                StripView().ignoresSafeArea()
            } else {
                PhotoPager(photos: playlist.items, index: Bindable(playlist).index) { app.stopSlideshow() }
                    .ignoresSafeArea()
                if app.settings.showCaption, let photo = playlist.current {
                    Caption(photo: photo, root: app.library.root)
                        .id(photo)
                        .transition(.opacity)
                        .padding(24)
                        .allowsHitTesting(false)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slideshow")
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Starts again whenever the photo changes, so a swipe gives the new photo its full time.
        .task(id: [playlist.index, app.resting ? 1 : 0]) { await advance() }
        .animation(.easeInOut(duration: 1.5), value: app.resting)
    }

    private func advance() async {
        guard !app.resting, !app.settings.strip else { return }
        let playlist = app.library.playlist
        playlist.extend()
        guard let store = app.library.images else { return }
        // The next one is fetched while this one is on screen.
        let coming = Task { [next = playlist.index + 1] in
            if playlist.items.indices.contains(next) { _ = await store.screen(playlist.items[next]) }
        }
        defer { coming.cancel() }
        do {
            try await Task.sleep(for: .seconds(app.settings.slideSeconds))
            try await handsOff()
            var misses = 0
            while true {
                let next = playlist.index + 1
                guard playlist.items.indices.contains(next) else { return }
                if await store.screen(playlist.items[next]) != nil {
                    try await handsOff()
                    withAnimation(.easeInOut(duration: 1.2)) { playlist.index = next }
                    return
                }
                try Task.checkCancellation()
                misses += 1
                if misses < 4 {
                    playlist.drop(at: next)  // gone or unreadable: on to the one after
                } else {
                    // Several in a row: more likely the network. Wait, then try again.
                    misses = 0
                    try await Task.sleep(for: .seconds(10))
                }
            }
        } catch {}
    }
}

extension SlideshowView {
    /// Waits until nobody has touched the screen for as long as a photo stays: while someone swipes through
    /// the photos by hand, the slideshow does not turn pages under their finger.
    private func handsOff() async throws {
        while true {
            try Task.checkCancellation()
            let wait = Double(app.settings.slideSeconds) - app.sinceTouch
            if wait <= 0 { return }
            try await Task.sleep(for: .seconds(wait))
        }
    }
}

struct Caption: View {
    let photo: Photo
    let root: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(photo.date, format: .dateTime.year().month().day())
                .font(.headline)
            if !place.isEmpty {
                Text(place).font(.subheadline)
            }
        }
        .foregroundStyle(.white.opacity(0.85))
        .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
    }

    /// The photo's folder below the chosen one.
    private var place: String {
        var folder = photo.folder
        if !root.isEmpty, folder.hasPrefix(root) { folder.removeFirst(root.count) }
        return folder.trimmingCharacters(in: CharacterSet(charactersIn: "/")).replacingOccurrences(of: "/", with: " › ")
    }
}
