import CloudCore
import SwiftUI

/// The subtitle sits over the grid; the fixed title and actions live in the navigation bar.
struct LibraryHeader: View {
    @Bindable var ui: LibraryUIState
    let itemCount: Int
    /// The server can't be reached (shown like iCloud's "Syncing Paused").
    let syncPaused: Bool
    let randomJump: () -> Void
    let canRandomJump: Bool
    let selectionMenu: () -> SelectionMenu
    @State private var showsPausedAlert = false

    var body: some View {
        subtitle
            .frame(height: 24, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
            .toolbarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if #available(iOS 26.0, *) {
                    leadingTitle.sharedBackgroundVisibility(.hidden)
                } else {
                    leadingTitle
                }
                trailingControls
            }
            .alert("Syncing with Cloud Paused", isPresented: $showsPausedAlert) {
                Button("OK", role: .cancel) {}
            }
    }

    private var leadingTitle: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Text("Library")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: Subtitle

    private enum Subtitle: Equatable {
        case range(String)
        case count(Int)
        case paused
    }

    private var subtitleKind: Subtitle {
        if syncPaused, ui.isIdleLongEnough, !ui.isInteracting { return .paused }
        // At the very end of the library the header shows the item count.
        if ui.isAtBottom, !ui.isInteracting { return .count(itemCount) }
        if let range = ui.visibleRange { return .range(Formatting.dateRange(range)) }
        return .count(itemCount)
    }

    @ViewBuilder
    private var subtitle: some View {
        switch subtitleKind {
        case .paused:
            Button {
                showsPausedAlert = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash")
                    Text("Syncing Paused")
                    Image(systemName: "chevron.right").font(.subheadline.weight(.bold))
                }
                .font(.headline)
                .foregroundStyle(.white)
            }
            .accessibilityHint("Shows why syncing is paused")
            .transition(.opacity)
        case .count(let count):
            Text(count == 1 ? String(localized: "1 Item") : String(localized: "\(count.formatted()) Items"))
                .font(.headline)
                .foregroundStyle(.white)
                .transition(.opacity)
        case .range(let text):
            Text(text)
                .font(.headline)
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        }
    }

    // MARK: Top-right controls

    @ToolbarContentBuilder
    private var trailingControls: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { filterMenu }
        if ui.isSelecting {
            ToolbarItem(placement: .topBarTrailing) { selectionMenu() }
        }
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            if ui.isSelecting {
                Button {
                    withAnimation(.snappy) { ui.endSelecting() }
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Done Selecting")
            } else {
                Button("Select") { withAnimation(.snappy) { ui.isSelecting = true } }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            if !ui.isSelecting {
                Section {
                    Button(action: randomJump) {
                        Label("Random Jump", systemImage: "shuffle")
                    }
                    .disabled(!canRandomJump)
                }
            }
            LibraryFilterMenuContent(ui: ui)
        } label: {
            Image(systemName: ui.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Filter and Sort")
    }
}

/// Added / Captured, Filter:, Media Types ▸ and View Options ▸ (the filter menu).
struct LibraryFilterMenuContent: View {
    @Bindable var ui: LibraryUIState

    var body: some View {
        ControlGroup {
            Button {
                ui.sort = .added
            } label: {
                Label("Added", systemImage: ui.sort == .added ? "clock.fill" : "clock")
            }
            Button {
                ui.sort = .captured
            } label: {
                Label("Captured", systemImage: ui.sort == .captured ? "camera.fill" : "camera")
            }
        }

        Section("Filter:") {
            Picker("Filter", selection: $ui.filter) {
                Label("All Items", systemImage: "square.grid.3x3").tag(CloudTimelineFilter.all)
                Label("Favourites", systemImage: "heart").tag(CloudTimelineFilter.favourites)
                Label("Edited", systemImage: "slider.horizontal.3").tag(CloudTimelineFilter.edited)
                Label("Shared with You", systemImage: "shared.with.you").tag(CloudTimelineFilter.sharedWithYou)
                Label("Captured by Me", systemImage: "person.fill.viewfinder").tag(CloudTimelineFilter.capturedByMe)
                Label("Not in an Album", systemImage: "rectangle.stack.slash").tag(CloudTimelineFilter.notInAlbum)
            }
            .pickerStyle(.inline)

            Menu {
                Picker("Media Types", selection: $ui.filter) {
                    Label("Photos", systemImage: "photo").tag(CloudTimelineFilter.photos)
                    Label("Videos", systemImage: "video").tag(CloudTimelineFilter.videos)
                    Label("Screenshots", systemImage: "camera.viewfinder").tag(CloudTimelineFilter.screenshots)
                }
                .pickerStyle(.inline)
            } label: {
                Label("Media Types", systemImage: "photo.stack")
            }
        }

        Menu("View Options") {
            Button {
                ui.zoomCommand = .zoomIn
            } label: {
                Label("Zoom In", systemImage: "plus.magnifyingglass")
            }
            Button {
                ui.zoomCommand = .zoomOut
            } label: {
                Label("Zoom Out", systemImage: "minus.magnifyingglass")
            }
            Toggle(isOn: $ui.options.aspectRatioGrid) {
                Label("Aspect Ratio Grid", systemImage: "rectangle.expand.vertical")
            }
            Section("Show:") {
                Toggle(isOn: $ui.options.showScreenshots) {
                    Label("Screenshots", systemImage: "camera.viewfinder")
                }
                Toggle(isOn: $ui.options.showSharedWithYou) {
                    Label("Shared with You", systemImage: "shared.with.you")
                }
            }
        }
    }
}
