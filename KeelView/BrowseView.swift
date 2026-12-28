import SwiftUI

/// The browsing layer: folders and photos of the chosen folder, a photo opened full screen, settings.
struct BrowseLayer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        ZStack {
            NavigationStack(path: $app.browsePath) {
                Group {
                    if app.library.connection.isComplete {
                        FolderView(dir: app.library.root, isRoot: true)
                    } else {
                        ContentUnavailableView {
                            Label("No folder chosen", systemImage: "photo.on.rectangle.angled")
                        } description: {
                            Text("Scan the pairing code on the keelNAS page, or type in where your photos are.")
                        } actions: {
                            Button {
                                app.pairOpen = true
                            } label: {
                                Label("Scan a code from keelNAS", systemImage: "qrcode.viewfinder")
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Type it in") { app.settingsOpen = true }
                        }
                        .toolbar { BrowseToolbar() }
                    }
                }
                .navigationDestination(for: String.self) { FolderView(dir: $0, isRoot: false) }
            }
            if app.viewer != nil {
                ViewerView().transition(.opacity).zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.viewer != nil)
        .sheet(isPresented: $app.settingsOpen) { SettingsView() }
        .sheet(isPresented: $app.pairOpen) { PairView { app.paired($0) } }
    }
}

private struct BrowseToolbar: ToolbarContent {
    @Environment(AppModel.self) private var app

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                app.startSlideshow()
            } label: {
                Label("Play", systemImage: "play.fill")
            }
            .disabled(app.library.playlist.items.isEmpty)
            Button {
                app.settingsOpen = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        }
    }
}

struct FolderView: View {
    let dir: String
    let isRoot: Bool
    @Environment(AppModel.self) private var app

    private let folderColumns = [GridItem(.adaptive(minimum: 220, maximum: 400), spacing: 10)]
    private let photoColumns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 3)]

    var body: some View {
        let library = app.library
        let listing = library.listings[dir]
        ScrollView {
            if let listing {
                if listing.dirs.isEmpty, listing.photos.isEmpty {
                    ContentUnavailableView("No photos here", systemImage: "photo")
                        .padding(.top, 80)
                }
                if !listing.dirs.isEmpty {
                    LazyVGrid(columns: folderColumns, spacing: 10) {
                        ForEach(listing.dirs, id: \.self) { sub in
                            NavigationLink(value: sub) { FolderTile(name: (sub as NSString).lastPathComponent) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                LazyVGrid(columns: photoColumns, spacing: 3) {
                    ForEach(Array(listing.photos.enumerated()), id: \.element) { i, photo in
                        ThumbCell(photo: photo)
                            .onTapGesture { app.viewer = ViewerState(photos: listing.photos, index: i) }
                    }
                }
            } else if let message = library.listErrors[dir] {
                ContentUnavailableView {
                    Label("Could not open the folder", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") { Task { await library.load(dir, force: true) } }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.top, 80)
            } else {
                ProgressView().padding(.top, 120)
            }
        }
        .navigationTitle(isRoot ? "keelView" : (dir as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowseToolbar() }
        .refreshable { await library.load(dir, force: true) }
        .task(id: library.connection) { await library.load(dir, force: true) }
    }
}

private struct FolderTile: View {
    let name: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.title2).foregroundStyle(.tint)
            Text(name).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct ThumbCell: View {
    let photo: Photo
    @Environment(AppModel.self) private var app
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = image ?? app.library.images?.cachedThumb(photo) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(photo.name)
            .accessibilityIdentifier("thumb")
            .accessibilityAddTraits(.isButton)
            .task(id: photo) {
                if let got = await app.library.images?.thumb(photo) { image = got }
            }
    }
}

/// A photo from the grid, full screen, with its folder's other photos to the left and right.
struct ViewerView: View {
    @Environment(AppModel.self) private var app
    @State private var chrome = true

    var body: some View {
        @Bindable var app = app
        if let viewer = app.viewer {
            let index = Binding(
                get: { app.viewer?.index ?? 0 },
                set: { app.viewer?.index = $0 })
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                PhotoPager(photos: viewer.photos, index: index) {
                    withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() }
                }
                .ignoresSafeArea()
                if chrome, viewer.photos.indices.contains(viewer.index) {
                    HStack {
                        Button {
                            app.viewer = nil
                        } label: {
                            Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text("Close"))
                        .accessibilityIdentifier("close")
                        Spacer()
                        VStack(spacing: 1) {
                            Text(viewer.photos[viewer.index].name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("\(viewer.index + 1) / \(viewer.photos.count)").font(.caption).monospacedDigit()
                        }
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.45))
                    .transition(.opacity)
                }
            }
            .statusBarHidden(!chrome)
            .task(id: viewer.index) {
                // The neighbours are fetched ahead so a swipe shows them at once.
                guard let store = app.library.images else { return }
                for i in [viewer.index + 1, viewer.index - 1] where viewer.photos.indices.contains(i) {
                    _ = await store.screen(viewer.photos[i])
                }
            }
        }
    }
}
