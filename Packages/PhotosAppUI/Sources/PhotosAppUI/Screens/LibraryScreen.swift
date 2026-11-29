import CloudCore
import MediaCache
import Persistence
import SwiftUI

/// The Library: grid (or Years / Months), the header over a dark band,
/// and, in select mode, the menus and sheets for the selection.
struct LibraryScreen: View {
    let model: AppModel
    let session: LibrarySession
    @Bindable var ui: LibraryUIState
    @State private var previousAssetID: String?

    var body: some View {
        let query = CloudTimelineQuery(userID: session.account.userID, filter: ui.filter,
                                       addedOrder: ui.sort == .added, showScreenshots: ui.options.showScreenshots,
                                       showShared: ui.options.showSharedWithYou)
        NavigationStack {
            LibraryTimelineView(model: model, session: session, ui: ui, query: query, previousAssetID: $previousAssetID)
                .id(query)
                .id(session.server)
        }
    }
}

/// Owns requests and grid commands for exactly one account, server, and filtered dataset.
private struct LibraryTimelineView: View {
    let model: AppModel
    let session: LibrarySession
    @Bindable var ui: LibraryUIState
    let query: CloudTimelineQuery
    @Binding var previousAssetID: String?
    @AppStorage("library.columns") private var columns = 5
    @State private var filtered = FilteredTimeline()
    @State private var headerBottom: CGFloat = 120
    /// The bottom safe area: the tab bar (and its accessory), or just the home indicator.
    @State private var safeBottom: CGFloat = 0
    @State private var timeGroups = TimeGroupCache()
    @State private var window: CloudTimelineWindow?
    @State private var useServerWindow = false
    @State private var version = -2 // Local FilteredTimeline versions are positive; -1 is the grid's initial version.
    @State private var randomTarget: LibraryRandomTarget?
    @State private var request: Task<Void, Never>?
    @State private var sequence = 0
    @State private var loadError: String?

    private var serverGrid: Bool {
        useServerWindow || (session.photoAccess != .authorized && session.photoAccess != .limited)
    }

    private var snapshot: TimelineSnapshot {
        if serverGrid { return TimelineSnapshot(items: window?.items ?? [], version: version, isLoaded: window != nil) }
        return filtered.snapshot(for: session.timeline, ui: ui, myUserID: query.userID)
    }

    var body: some View {
        ZStack(alignment: .top) {
            content(snapshot)
            TopScrim(height: headerBottom + 44)
                .ignoresSafeArea(edges: .top)
            LibraryHeader(
                ui: ui,
                itemCount: serverGrid ? window?.count ?? snapshot.items.count : snapshot.items.count,
                syncPaused: model.isSyncPaused,
                randomJump: { browse(.random) },
                canRandomJump: request == nil && (!serverGrid || window?.count != 0),
                selectionMenu: { SelectionMenu(model: model, session: session, ui: ui, items: snapshot.items) }
            )
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).maxY
            } action: { value in
                headerBottom = value
            }
            VStack {
                Spacer()
                StatusBanner(model: model, session: session)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
        .onAppear { loadIfNeeded() }
        .onDisappear { cancelRequest() }
        .onChange(of: ui.isSelecting) { _, selecting in
            if selecting { cancelRequest() } else { loadIfNeeded() }
        }
        .onChange(of: ui.section) { _, section in
            if section == .library {
                loadIfNeeded()
                ui.scrollToBottomRequested = true
            } else {
                cancelRequest()
            }
        }
        .onChange(of: ui.timeScale) { _, scale in
            // A successful jump opens All from Years/Months; keep its pending layout command.
            if scale == .all && randomTarget?.sequence == sequence { return }
            cancelRequest()
            loadIfNeeded()
        }
        .onChange(of: ui.scrollTarget) { _, date in if date != nil { cancelRequest() } }
    }

    private enum BrowseAction { case initial, random, older, newer, groups }

    private func cancelRequest() {
        sequence += 1
        request?.cancel()
        request = nil
        randomTarget = nil
    }

    private func loadIfNeeded() {
        guard serverGrid, session.server != nil, request == nil, !ui.isSelecting, ui.section == .library else { return }
        if ui.timeScale != .all, window?.hasOlder != false || window?.hasNewer != false { browse(.groups) }
        else if window == nil { browse(.initial) }
    }

    private func browse(_ action: BrowseAction) {
        guard request == nil, !ui.isSelecting, ui.section == .library else { return }
        sequence += 1
        let ticket = sequence
        let scale = ui.timeScale
        let server = session.server
        let isCurrent = {
            !Task.isCancelled && ticket == sequence && !ui.isSelecting && ui.section == .library && ui.timeScale == scale
                && ui.filter == query.filter && (ui.sort == .added) == query.addedOrder
                && ui.options.showScreenshots == query.showScreenshots && ui.options.showSharedWithYou == query.showShared
                && model.session === session && session.server == server
        }
        if action == .random { ui.scrollTarget = nil }
        let reload = loadError != nil
        loadError = nil
        request = Task {
            defer { if ticket == sequence { request = nil } }
            do {
                var next: CloudTimelineWindow
                if let window, !reload { next = window } else {
                    guard let source = try session.connected() as? any CloudTimelineBrowsing else {
                        throw CloudError(kind: .transport, message: String(localized: "This server does not support timeline browsing."))
                    }
                    next = try await CloudTimelineWindow(source: source, query: query)
                }
                guard isCurrent() else { return }
                let index: Int?
                switch action {
                case .random: index = try await next.randomIndex(previousID: previousAssetID)
                case .groups: try await next.loadAll(); index = nil
                case .initial, .older, .newer: try await next.extend(older: action != .newer); index = nil
                }
                guard isCurrent() else { return }
                if reload || window?.revision != next.revision { version -= 1 }
                window = next
                if let index {
                    let assetID = next.items[index].id
                    // Keep an existing merged grid if it contains this verified Gallery target.
                    // The unsynced Not in an Album filter has no local membership information.
                    let localIndex = !serverGrid && query.filter != .notInAlbum ? snapshot.items.firstIndex { $0.id == assetID } : nil
                    if localIndex == nil { useServerWindow = true }
                    ui.timeScale = .all
                    previousAssetID = assetID
                    randomTarget = LibraryRandomTarget(index: localIndex ?? index, assetID: assetID,
                                                       version: snapshot.version, sequence: ticket)
                }
            } catch {
                guard isCurrent() else { return }
                loadError = CloudError.message(for: error)
                if !snapshot.items.isEmpty || !serverGrid { ui.showToast(CloudError.message(for: error)) }
            }
        }
    }

    private func browseEdges(older: Bool, newer: Bool, version reported: Int) {
        Task { @MainActor in
            guard reported == version, serverGrid, let window, request == nil, loadError == nil else { return }
            if older && window.hasOlder { browse(.older) }
            else if (newer || older && !window.hasOlder) && window.hasNewer { browse(.newer) }
        }
    }

    /// Select mode's footer replaces the tab bar; the grid clears it as before.
    private var bottomPadding: CGFloat {
        (ui.isSelecting ? max(safeBottom, 96) : safeBottom) + 12
    }

    @ViewBuilder
    private func content(_ snapshot: TimelineSnapshot) -> some View {
        switch ui.timeScale {
        case .all:
            ZStack {
                grid(snapshot)
                .ignoresSafeArea()
                .opacity(snapshot.items.isEmpty ? 0 : 1)
                if snapshot.items.isEmpty { emptyState(loaded: snapshot.isLoaded) }
            }
        case .months, .years:
            TimeScaleView(
                scale: ui.timeScale,
                groups: timeGroups.groups(for: snapshot, scale: ui.timeScale),
                pipeline: session.pipeline,
                ui: ui,
                topInset: headerBottom + 6,
                bottomInset: bottomPadding
            )
            .ignoresSafeArea()
            .background(Color(.systemBackground))
        }
    }

    private func grid(_ snapshot: TimelineSnapshot) -> PhotoGridView {
        var grid = PhotoGridView(snapshot: snapshot, session: session, columns: $columns, ui: ui)
        grid.insets = UIEdgeInsets(top: headerBottom + 6, left: 0, bottom: bottomPadding, right: 0)
        grid.randomTarget = randomTarget
        if serverGrid {
            grid.onBrowseEdges = { older, newer, version in
                browseEdges(older: older, newer: newer, version: version)
            }
        }
        return grid
    }

    @ViewBuilder
    private func emptyState(loaded: Bool) -> some View {
        if serverGrid, let loadError {
            ContentUnavailableView {
                Label("Couldn’t Load Library", systemImage: "exclamationmark.icloud")
            } description: {
                Text(loadError)
            } actions: {
                Button("Try Again") { browse(.initial) }
            }
        } else if serverGrid && !loaded {
            if case .unreachable(let reasons) = model.connection {
                ContentUnavailableView("Server Not Reachable", systemImage: "wifi.exclamationmark", description: Text(reasons.joined(separator: "\n")))
            } else { ProgressView("Loading Your Library") }
        } else if loaded {
            if ui.isFiltered {
                ContentUnavailableView("No Items", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("Nothing matches the current filter."))
            } else if serverGrid {
                ContentUnavailableView("No Photos", systemImage: "photo.on.rectangle", description: Text("Photos on your Cloud server appear here."))
            } else {
                EmptyLibraryView(session: session, connection: model.connection)
            }
        }
    }
}

/// Recomputes the filtered timeline only when the data or the filter changes.
@MainActor
final class FilteredTimeline {
    private struct Key: Equatable {
        let version: Int
        let sort: LibrarySort
        let filter: CloudTimelineFilter
        let options: LibraryViewOptions
    }
    private var key: Key?
    private var cached = TimelineSnapshot()
    private var counter = 0

    func snapshot(for timeline: TimelineSnapshot, ui: LibraryUIState, myUserID: String) -> TimelineSnapshot {
        let key = Key(version: timeline.version, sort: ui.sort, filter: ui.filter, options: ui.options)
        if key == self.key { return cached }
        self.key = key
        counter += 1
        let unfiltered = ui.filter == .all && ui.sort == .captured && ui.options.showScreenshots && ui.options.showSharedWithYou
        let items = unfiltered ? timeline.items : ui.apply(to: timeline.items, myUserID: myUserID, albumAssetIDs: [])
        cached = TimelineSnapshot(items: items, version: counter, isLoaded: timeline.isLoaded)
        return cached
    }
}

/// Year and month groups, recomputed when the snapshot changes.
@MainActor
final class TimeGroupCache {
    private var version = -1
    private var scale = TimeScale.all
    private var cached: [TimeGroup] = []

    func groups(for snapshot: TimelineSnapshot, scale: TimeScale) -> [TimeGroup] {
        if snapshot.version != version || scale != self.scale {
            version = snapshot.version
            self.scale = scale
            cached = TimeGroup.make(snapshot.items, scale: scale)
        }
        return cached
    }
}

struct EmptyLibraryView: View {
    let session: LibrarySession
    let connection: ConnectionStatus

    var body: some View {
        switch session.syncStatus {
        case .syncing(let applied):
            ContentUnavailableView {
                Label("Loading Your Library", systemImage: "arrow.triangle.2.circlepath")
            } description: {
                Text(applied > 0 ? "\(applied.formatted()) items received" : "Talking to the server…")
            }
        case .failed(let message, _):
            ContentUnavailableView {
                Label("Couldn’t Load Library", systemImage: "exclamationmark.icloud")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { session.syncNow() }
            }
        default:
            if case .unreachable(let reasons) = connection {
                ContentUnavailableView("Server Not Reachable", systemImage: "wifi.exclamationmark", description: Text(reasons.joined(separator: "\n")))
            } else {
                ContentUnavailableView("No Photos", systemImage: "photo.on.rectangle", description: Text("Photos on your Cloud server appear here."))
            }
        }
    }
}

/// Small, dismissible status line over the grid: version warning or sync errors.
struct StatusBanner: View {
    let model: AppModel
    let session: LibrarySession
    @State private var dismissedWarning: String?

    var body: some View {
        if let warning = model.versionWarning, warning != dismissedWarning {
            banner(warning, systemImage: "exclamationmark.triangle.fill") { dismissedWarning = warning }
        } else if session.needsSignIn {
            banner(String(localized: "The server no longer accepts this sign-in. Open Settings to sign in again."), systemImage: "person.crop.circle.badge.exclamationmark", onClose: nil)
        } else if case .failed(let message, _) = session.syncStatus, !session.timeline.items.isEmpty {
            banner(message, systemImage: "exclamationmark.icloud") { session.syncNow() }
        }
    }

    private func banner(_ text: String, systemImage: String, onClose: (() -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.yellow)
            Text(text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                }
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Bridges the UIKit grid into SwiftUI.
struct PhotoGridView: UIViewControllerRepresentable {
    let snapshot: TimelineSnapshot
    let session: LibrarySession
    var mode: ViewerViewController.Mode = .library
    /// Set when the grid is an album's (the viewer offers Remove from Album).
    var album: ViewerViewController.AlbumContext?
    @Binding var columns: Int
    var ui: LibraryUIState?
    var insets: UIEdgeInsets = .zero
    var randomTarget: LibraryRandomTarget? = nil
    var onBrowseEdges: ((Bool, Bool, Int) -> Void)? = nil
    /// The Library's own grid: reports scrolling to the chrome and takes its commands
    /// (zoom, share, scroll). False for secondary grids such as Show Selected.
    var isPrimary = true
    /// Takes the screen's own commands (share the selection, zoom) without being the Library
    /// (Hidden, Recently Deleted). Defaults to `isPrimary`.
    var takesCommands: Bool?
    /// Text centred at the bottom of each tile (Recently Deleted's days left).
    var caption: ((TimelineItem) -> TileCaption?)?
    /// Fetches another batch for a grid whose server-side result is not finite in memory.
    var onNearBottom: (() -> Void)?
    /// Keeps the grid anchored when that batch is appended behind the current tile.
    var preservesPositionWhenAppending = false
    /// Appends another batch to the viewer while preserving its current page.
    var viewerNearEnd: ((ViewerViewController) -> Void)?
    @AppStorage(PhotosSettings.showTileStatus) private var showsStatus = true

    func makeUIViewController(context: Context) -> PhotoGridViewController {
        let controller = PhotoGridViewController(pipeline: session.pipeline, columns: columns)
        controller.phoneImages = session.phoneImages
        controller.showsStatus = showsStatus && mode == .library
        controller.caption = caption
        controller.onColumnsChanged = { newValue in columns = newValue }
        let mode = mode
        let album = album
        let viewerNearEnd = viewerNearEnd
        controller.makeViewer = { [weak session] items, index, source, placeholder in
            guard let session else { return nil }
            let viewer = ViewerViewController(items: items, index: index, session: session, source: source, mode: mode, placeholder: placeholder)
            viewer.album = album
            viewer.onNearEnd = { viewer in viewerNearEnd?(viewer) }
            return viewer
        }
        controller.makeShare = { [weak session, weak ui] items, index, selection, origin, placeholder in
            guard let session else { return nil }
            let screen = ShareScreenViewController(items: items, startIndex: index, selection: selection, session: session, origin: origin, placeholder: placeholder)
            screen.onClose = { _ in
                withAnimation(.snappy) { ui?.endSelecting() }
            }
            return screen
        }
        if ui != nil || onNearBottom != nil {
            controller.onScrollInfo = { [weak ui] range, interacting, atBottom, userScrolled in
                if isPrimary {
                    ui?.gridScrolled(range: range, interacting: interacting, atBottom: atBottom, userScrolled: userScrolled)
                }
                if atBottom { onNearBottom?() }
            }
        }
        if let ui {
            controller.isSelected = { [weak ui] id in ui?.isSelected(id) ?? false }
            controller.onSelectionChange = { [weak ui] ids, selected in
                for id in ids { ui?.setSelected(id, selected) }
            }
        }
        controller.contentInsets = insets
        controller.preservesPositionWhenAppending = preservesPositionWhenAppending
        controller.apply(items: snapshot.items, version: snapshot.version)
        return controller
    }

    func updateUIViewController(_ controller: PhotoGridViewController, context: Context) {
        controller.onBrowseEdges = onBrowseEdges
        controller.setRandomTarget(isPrimary ? randomTarget : nil,
                                   allowed: randomTarget?.version == snapshot.version && ui?.isSelecting == false && ui?.scrollTarget == nil)
        controller.apply(items: snapshot.items, version: snapshot.version)
        controller.contentInsets = insets
        controller.preservesPositionWhenAppending = preservesPositionWhenAppending
        controller.showsStatus = showsStatus && mode == .library
        if let caption { controller.caption = caption }
        guard let ui else { return }
        controller.aspectRatioGrid = ui.options.aspectRatioGrid
        controller.isSelecting = ui.isSelecting
        _ = ui.selection.count // re-run when the selection changes elsewhere (Deselect All)
        controller.refreshSelection()
        guard takesCommands ?? isPrimary else { return }
        if let command = ui.zoomCommand {
            DispatchQueue.main.async {
                controller.stepZoom(in: command == .zoomIn)
                ui.zoomCommand = nil
            }
        }
        if ui.shareRequested {
            let selection = ui.selection
            DispatchQueue.main.async {
                ui.shareRequested = false
                controller.presentShare(selection: selection)
            }
        }
        if let target = ui.scrollTarget {
            DispatchQueue.main.async {
                guard ui.scrollTarget == target else { return }
                controller.scroll(to: target)
                ui.scrollTarget = nil
            }
        }
        if isPrimary, ui.scrollToBottomRequested {
            DispatchQueue.main.async {
                controller.scrollToBottom()
                ui.scrollToBottomRequested = false
            }
        }
    }
}
