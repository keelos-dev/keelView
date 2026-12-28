import SwiftUI

/// One photo at a time, filling the space. Swipe left or right for the neighbours.
/// A change of `index` made inside `withAnimation` from outside cross-fades.
struct PhotoPager: View {
    let photos: [Photo]
    @Binding var index: Int
    var onTap: () -> Void = {}

    @State private var drag: CGFloat = 0
    @State private var settling = false
    private let gap: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                if drag > 0, photos.indices.contains(index - 1) {
                    PhotoPage(photo: photos[index - 1]).offset(x: drag - width - gap)
                }
                if drag < 0, photos.indices.contains(index + 1) {
                    PhotoPage(photo: photos[index + 1]).offset(x: drag + width + gap)
                }
                if photos.indices.contains(index) {
                    PhotoPage(photo: photos[index])
                        .id("\(index)|\(photos[index].path)")
                        .transition(.opacity)
                        .offset(x: drag)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard !settling else { return }
                        let x = value.translation.width
                        let hasNeighbour = photos.indices.contains(x > 0 ? index - 1 : index + 1)
                        drag = hasNeighbour ? x : x / 3
                    }
                    .onEnded { value in
                        guard !settling else { return }
                        let x = value.translation.width
                        // Far enough, or a flick: a short quick swipe turns the page too.
                        let speed = value.velocity.width
                        if (x < -width / 3 || (x < -30 && speed < -500)), photos.indices.contains(index + 1) {
                            move(1, width: width)
                        } else if (x > width / 3 || (x > 30 && speed > 500)), photos.indices.contains(index - 1) {
                            move(-1, width: width)
                        } else {
                            withAnimation(.easeOut(duration: 0.2)) { drag = 0 }
                        }
                    }
            )
        }
    }

    private func move(_ step: Int, width: CGFloat) {
        settling = true
        withAnimation(.easeOut(duration: 0.22)) {
            drag = CGFloat(-step) * (width + gap)
        } completion: {
            var now = Transaction()
            now.disablesAnimations = true
            withTransaction(now) {
                index += step
                drag = 0
            }
            settling = false
        }
    }
}

/// One photo, fitted. While the full one loads, the grid's small one stands in.
struct PhotoPage: View {
    let photo: Photo
    @Environment(AppModel.self) private var app
    @State private var loaded: UIImage?
    @State private var failed = false

    var body: some View {
        let store = app.library.images
        ZStack {
            if let image = loaded ?? store?.cachedScreen(photo) {
                Image(uiImage: image).resizable().scaledToFit()
            } else if let small = store?.cachedThumb(photo) {
                Image(uiImage: small).resizable().scaledToFit()
                if !failed { ProgressView().tint(.white) }
            } else if failed {
                Label("This photo could not be loaded.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.name)
        .accessibilityIdentifier("photo")
        .task(id: photo) {
            guard let store else { return }
            if let image = await store.screen(photo) {
                loaded = image
            } else if !Task.isCancelled {
                failed = true
            }
        }
    }
}
