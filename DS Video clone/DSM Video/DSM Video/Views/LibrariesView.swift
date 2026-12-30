import SwiftUI
import os.log

private let loadLog = Logger(subsystem: "com.dsm.dsvideo", category: "LibraryLoad")

#if !os(tvOS)
// MARK: - LibrarySearchSheet

/// A self-contained search sheet scoped to a single library. Presented from the
/// magnifying-glass button in a library view's nav bar. Reuses the caller's data
/// and destinations so search results push to the same detail screens as the grid.
struct LibrarySearchSheet<Item: Identifiable, Destination: View>: View {
  let title: String
  let items: [Item]
  let filter: (Item, String) -> Bool
  let destination: (Item) -> Destination
  let rowLabel: (Item) -> AnyView

  @Environment(\.dismiss) private var dismiss
  @State private var query: String = ""
  /// Raises the keyboard on appear. Was declared and never used — dead state, so this
  /// sheet opened with an unfocused field and needed a second tap before you could type.
  @FocusState private var fieldFocused: Bool

  private var results: [Item] {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return [] }
    return items.filter { filter($0, q) }
  }

  var body: some View {
    NavigationStack {
      Group {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
          DSContentUnavailable(
            title: "Search",
            systemImage: "magnifyingglass",
            description: "Type a title to search this library."
          )
        } else if results.isEmpty {
          DSContentUnavailable(
            title: "No Results",
            systemImage: "magnifyingglass",
            description: "No matches for \"\(query)\""
          )
        } else {
          List(results) { item in
            NavigationLink {
              destination(item)
            } label: {
              rowLabel(item)
            }
            .listRowBackground(Color.dsBackground)
          }
          .listStyle(.plain)
          .scrollContentBackground(.hidden)
        }
      }
      .background(Color.dsBackground.ignoresSafeArea())
      .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: title)
      .searchFocused($fieldFocused)
      // Deferred one runloop turn: the field is installed by the navigation bar during
      // this same layout pass, and setting focus before it exists fails silently.
      .onAppear { DispatchQueue.main.async { fieldFocused = true } }
      .navigationTitle("Search")
      .navigationBarTitleDisplayMode(.inline)
      .toolbarColorScheme(.dark, for: .navigationBar)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done") { dismiss() }
        }
      }
    }
    .preferredColorScheme(.dark)
  }
}
#endif

struct LibrariesView: View {
  @Environment(AppState.self) private var appState
  /// The loaded list and the last load failure. A failed refresh never clears the list (FR-098).
  @State private var content = LibraryListContent()
  @State private var isLoading: Bool = false
  private var libraries: [Library] { content.libraries }

  /// Pass `true` when this view is embedded as the detail column of a
  /// `NavigationSplitView`. The split view itself acts as the navigation
  /// container, so wrapping in a second `NavigationStack` would produce
  /// double nav bars and broken back-navigation on iPad/macOS.
  var isEmbedded: Bool = false

  var body: some View {
    let content = Group {
      if isLoading && libraries.isEmpty {
        ProgressView("Loading libraries")
          .accessibilityLabel("Loading libraries, please wait")
          .accessibilityAddTraits(.updatesFrequently)
      } else if let error = content.blockingError {
        // FIX-18: retry button for transient network failures on the libraries screen.
        // Blocking only when there is no list to keep (FR-098, TASK-975).
        VStack(spacing: .dsSpaceMD) {
          DSContentUnavailable(
            title: "Couldn't load libraries",
            systemImage: "exclamationmark.triangle",
            description: error
          )
          Button("Retry") { Task { await load() } }
            .dsPrimaryButton(.card, minWidth: 200)
            .accessibilityLabel("Retry loading libraries")
        }
      } else if libraries.isEmpty {
        DSContentUnavailable(
            title: "No Libraries",
            systemImage: "square.grid.2x2",
            description: "No video libraries found on your server."
          )
      } else {
        // Each library is a labeled, clearly-bounded artwork card: a section
        // title above ("Movies" / "TV Shows"), then a bordered box with a small
        // poster collage and the item count.
        ScrollView {
          VStack(alignment: .leading, spacing: 28) {
            if let notice = content.noticeMessage {
              RefreshFailedNotice(message: notice) { Task { await load(force: true) } }
                .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd))
            }
            ForEach(libraries) { lib in
              VStack(alignment: .leading, spacing: 10) {
                Text(lib.title)
                  .font(.title.weight(.bold))
                  .foregroundStyle(.white)
                  .accessibilityAddTraits(.isHeader)

                NavigationLink {
                  if lib.kind == "tv" {
                    TVShowsView(library: lib)
                  } else {
                    ItemsGridView(library: lib)
                  }
                } label: {
                  LibraryCard(library: lib, height: 170)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(lib.title)
                .accessibilityHint("Opens \(lib.title)")
              }
            }
          }
          .padding(.horizontal, .dsSpaceLG)
          .padding(.vertical, .dsSpaceXL)
        }
      }
    }
    .navigationTitle("Libraries")
    .background(Color.dsBackground.ignoresSafeArea())
    .task { await load() }
    .refreshable { await load(force: true) }
    .onChange(of: appState.homeLibraries) { _, libs in
      // Only update if the set of library IDs changed — updating when content is
      // already loaded pops any pushed NavigationLink destination (e.g. TVShowsView)
      // and cancels its in-flight .task, preventing TV shows from loading.
      if !libs.isEmpty && libs.map(\.id) != libraries.map(\.id) {
        content.finish(.success(libs))
      }
    }
    .onChange(of: appState.sessionToken) { _, token in
      if token == nil {
        content = LibraryListContent()
      }
    }

    if isEmbedded {
      content
    } else {
      NavigationStack { content }
    }
  }

  private func load(force: Bool = false) async {
    guard !isLoading else { return }
    if appState.isDemoMode {
      content.finish(.success(DemoData.libraries))
      return
    }
    // Use already-fetched libraries from AppState to avoid redundant network call (TASK-410).
    // Skip the cache when force=true (e.g. pull-to-refresh — TASK-518).
    if !force && !appState.homeLibraries.isEmpty {
      content.finish(.success(appState.homeLibraries))
      return
    }
    content.failure = nil
    isLoading = true
    defer { isLoading = false }

    do {
      let response = try await appState.api.libraries()
      content.finish(.success(response.libraries))
    } catch {
      appState.handleConnectionFailure(error)
      // Keeps the loaded list and sets a notice; the full-screen error is only for an empty list.
      content.finish(.failure(error))
    }
  }
}

// MARK: - LibraryCard

/// A tall artwork card for a single library. Loads a few recent posters to build
/// a collage backdrop and shows the library's item count. Tapping it (via the
/// enclosing NavigationLink) opens the library.
private struct LibraryCard: View {
  @Environment(AppState.self) private var appState
  let library: Library
  let height: CGFloat

  @State private var posterIDs: [String] = []
  @State private var demoAssets: [String] = []
  @State private var itemCount: Int?
  @State private var didLoad = false
  /// Set when the artwork fetch threw. Distinguishes "failed" from "still loading" —
  /// which rendered identically before, so a server outage looked like a slow network
  /// forever and never retried (TASK-815).
  @State private var loadFailed = false

  private var icon: String {
    switch library.kind {
    case "tv": return "tv"
    case "movies", "movie": return "film"
    case "home", "homevideo": return "house"
    default: return "play.rectangle"
    }
  }

  private var countLabel: String? {
    guard let n = itemCount, n > 0 else { return nil }
    let noun: String
    switch library.kind {
    case "tv": noun = n == 1 ? "show" : "shows"
    default: noun = n == 1 ? "title" : "titles"
    }
    return "\(n) \(noun)"
  }

  /// Spoken description of the card, including the artwork-failure state.
  private var accessibilityDescription: String {
    if loadFailed {
      return "\(library.title). Couldn't load contents. Opening the library will try again."
    }
    if let countLabel { return "\(library.title), \(countLabel)" }
    return library.title
  }

  var body: some View {
    ZStack(alignment: .bottomLeading) {
      // Artwork collage backdrop
      collage
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()

      // Strong bottom gradient anchoring the footer so the count row stays
      // legible over any artwork.
      LinearGradient(
        stops: [
          .init(color: .clear, location: 0.45),
          .init(color: .black.opacity(0.75), location: 0.8),
          .init(color: .black.opacity(0.95), location: 1.0),
        ],
        startPoint: .top, endPoint: .bottom
      )

      // Footer: icon + item count, with a chevron affordance.
      HStack(alignment: .center, spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(Color.dsTextPrimary)
          .accessibilityHidden(true)
        if let countLabel {
          Text(countLabel)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
        }
        Spacer()
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.white.opacity(0.7))
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, .dsSpaceMD)
    }
    .frame(height: height)
    .clipShape(RoundedRectangle(cornerRadius: .dsRadiusLg, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: .dsRadiusLg, style: .continuous)
        .strokeBorder(Color.dsBorderStrong, lineWidth: 1)
    )
    // Make the ENTIRE card a single tap target. Without this, only the opaque
    // rendered pixels (text/icons) register taps, so transparent gaps between
    // collage tiles aren't tappable — which made parts of the card dead.
    .contentShape(RoundedRectangle(cornerRadius: .dsRadiusLg, style: .continuous))
    // One element with a spoken state. The failed case shows a refresh glyph a sighted
    // user can read; without this, VoiceOver announced only the library name and count
    // (and on failure there IS no count), so the state was invisible to it (TASK-815).
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityDescription)
    .accessibilityHint("Opens this library")
    // TASK-693/698: redact in app switcher / screen recordings.
    .privacySensitive()
    #if os(iOS)
    .hoverEffect(.lift)
    #endif
    .task { await loadArtwork() }
    // FR-262: the poster collage and the count were read under the previous ceiling, so a
    // title above the new one would stay on the card. Clear them and read again.
    .onChange(of: appState.profileContentVersion) {
      posterIDs = []
      demoAssets = []
      itemCount = nil
      didLoad = false
      Task { await loadArtwork() }
    }
  }

  // MARK: Collage

  @ViewBuilder
  private var collage: some View {
    if appState.isDemoMode {
      tileGrid(demoAssets.map { CollageTile.asset($0) })
    } else if !posterIDs.isEmpty {
      tileGrid(posterIDs.map { CollageTile.remote($0) })
    } else {
      placeholderFill
    }
  }

  private enum CollageTile {
    case asset(String)
    case remote(String)
  }

  /// Lay tiles out edge-to-edge. 1 tile fills; 2 split horizontally; 3–4 form a 2×2.
  @ViewBuilder
  private func tileGrid(_ tiles: [CollageTile]) -> some View {
    if tiles.isEmpty {
      placeholderFill
    } else if tiles.count == 1 {
      tileView(tiles[0])
    } else if tiles.count <= 3 {
      HStack(spacing: .dsSpaceXXS) {
        ForEach(Array(tiles.prefix(2).enumerated()), id: \.offset) { _, t in tileView(t) }
      }
    } else {
      let four = Array(tiles.prefix(4))
      VStack(spacing: .dsSpaceXXS) {
        HStack(spacing: .dsSpaceXXS) { tileView(four[0]); tileView(four[1]) }
        HStack(spacing: .dsSpaceXXS) { tileView(four[2]); tileView(four[3]) }
      }
    }
  }

  @ViewBuilder
  private func tileView(_ tile: CollageTile) -> some View {
    Group {
      switch tile {
      case .asset(let name):
        Image(name).resizable().scaledToFill()
      case .remote(let id):
        AuthenticatedImage(
          url: appState.api.imageURL(id: id, width: 400),
          token: appState.sessionToken,
          usesTunnelCookie: appState.api.usesTunnelCookie
        )
        .scaledToFill()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
  }

  private var placeholderFill: some View {
    Rectangle()
      .fill(Color.dsSurfaceHigh)
      .overlay(
        Image(systemName: loadFailed ? "arrow.clockwise" : icon)
          .font(.system(size: 56, weight: .regular))
          // Brighter when failed: the dim library glyph reads as "loading", and the two
          // states looked identical before (TASK-815). This is a state, not decoration.
          .foregroundStyle(.white.opacity(loadFailed ? 0.38 : 0.18))
          .accessibilityHidden(true)
      )
  }

  // MARK: Load

  private func loadArtwork() async {
    guard !didLoad else { return }
    didLoad = true
    // A retry must not keep showing the failed state while it is in flight.
    loadFailed = false
    let version = appState.profileContentVersion

    if appState.isDemoMode {
      let items = library.kind == "tv" ? DemoData.tvItems : DemoData.movieItems
      demoAssets = items.compactMap { DemoData.posterAssetNames[$0.id] }.prefix(4).map { $0 }
      itemCount = items.count
      return
    }

    do {
      if library.kind == "tv" {
        // TV: the shows endpoint gives one entry per show — an accurate show count
        // (not episodes) and clean per-show posters, so no episode-dedup needed.
        let resp = try await appState.api.tvShows(libraryId: library.id)
        // Read under an earlier ceiling: dropped. The reload the change started replaces it.
        guard version == appState.profileContentVersion else { return }
        posterIDs = resp.shows.compactMap { $0.posterImageId }.prefix(4).map { $0 }
        itemCount = resp.shows.count
      } else {
        // Movies: one entry per film. Dedup by item id defensively and take four.
        let resp = try await appState.api.items(libraryId: library.id, limit: 40)
        guard version == appState.profileContentVersion else { return }
        var seen = Set<String>()
        var unique: [String] = []
        for item in resp.items where seen.insert(item.id).inserted {
          if let img = item.posterImageId ?? item.backdropImageId {
            unique.append(img)
            if unique.count == 4 { break }
          }
        }
        posterIDs = unique
        itemCount = resp.effectiveTotal
      }
    } catch {
      loadLog.warning("LibraryCard: artwork load failed for \(library.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
      // The card still works as a navigation target, but say so visually and allow another
      // attempt. Clearing didLoad is what makes the retry possible at all: it is set BEFORE
      // the await (so concurrent .task invocations don't double-fetch), which also meant a
      // failure latched permanently — every later appearance hit the `guard !didLoad` and
      // returned instantly, so the card could never recover without an app restart.
      loadFailed = true
      didLoad = false
    }
  }
}

// MARK: - LibraryHomeView

struct LibraryHomeView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  // TASK-787: scenePhase handling moved to the app-level owner; no longer needed here.

  /// Bottom inset that keeps the last rail clear of the floating tab bar (TASK-884).
  /// The bar grows with Dynamic Type, so a fixed height that clears it at medium does not
  /// clear it at the accessibility sizes — where the defect was worst (the whole
  /// "Recently Watched" header was hidden behind the bar).
  private var tabBarClearance: CGFloat {
    dynamicTypeSize.isAccessibilitySize ? 132 : 76
  }

  /// Pass `true` when this view is embedded inside an existing NavigationStack
  /// (e.g. the iPad split-view detail column) to avoid nesting stacks.
  var isEmbedded: Bool = false

  // Fires once per session when the first content rail appears — VoiceOver announcement
  @State private var hasAnnouncedContent: Bool = false

  // MARK: - Body

  var body: some View {
    let content = Group {
      if (appState.homeIsLoading || appState.homeIsCacheDecoding) && appState.homeAllRailsEmpty {
        ProgressView("Loading content")
          .tint(Color.dsTextPrimary)
          .accessibilityLabel("Loading content, please wait")
          .accessibilityAddTraits(.updatesFrequently)
      } else if let error = appState.homeError {
        VStack(spacing: .dsSpaceLG) {
          DSContentUnavailable(
            title: "Couldn't load content",
            systemImage: "exclamationmark.triangle",
            description: error
          )
          Button("Retry") { Task { await appState.homeLoad() } }
            .buttonStyle(.bordered)
            .accessibilityLabel("Retry loading content")
        }
      } else if appState.homeAllRailsEmpty && !appState.homeIsLoading && !appState.homeIsCacheDecoding {
        if let profile = appState.activeProfile, profile.isRestricted {
          // FR-265: on an age-limited profile the rails are filtered by the server, so empty
          // rails are about the profile's level, not an empty NAS ("Add videos" would be false).
          RestrictedEmptyState(profile: profile, place: ProfileText.homeEmptyPlace)
        } else {
          DSContentUnavailable(
            title: "Nothing here yet",
            systemImage: "play.rectangle",
            description: "Add videos to your NAS to get started."
          )
        }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 28) {
            // Cinematic hero (full-bleed). Renders only on the Cinematic theme — on
            // Classic / Nitrate HomeHero is an EmptyView, so the layout below is
            // exactly the prior top-rail arrangement. Featured from Just Added.
            HomeHero(items: appState.homeJustAdded)

            // TASK-742: these are curated, finite, mixed-library lists — a "See All"
            // that dumps the user into a single library grid is misleading, so they
            // carry no See-All. Full browsing lives in the Libraries tab.
            if !appState.homeContinueWatching.isEmpty {
              HomeRail(
                title: "Continue Watching",
                items: appState.homeContinueWatching,
                seeAllLibrary: nil,
                useLandscapeCards: true
              )
            }
            if !appState.homeJustAdded.isEmpty {
              HomeRail(
                title: "Just Added",
                items: appState.homeJustAdded,
                seeAllLibrary: nil
              )
            }
            // Suggested replaces Recently Watched. That rail required an item past 95%
            // complete (isFinished), so anything stopped partway went to Continue Watching
            // and could never appear here — the two rails competed for the same data and
            // this one always lost, showing two finished shows while an evening of
            // half-watched films sat in the rail above.
            if !appState.homeSuggested.isEmpty {
              HomeRail(
                title: appState.homeSuggestedGenre.isEmpty
                  ? "Suggested"
                  : "Suggested · \(appState.homeSuggestedGenre)",
                items: appState.homeSuggested,
                seeAllLibrary: nil
              )
            }
            // Collections (FRD-002 §9): a kids' profile's browse (in place of the genre
            // filter), an extra row for Teens, never shown for Adult (FR-274). Renders what
            // GET /collections returned; hidden offline.
            CollectionsRail()
          }
          .padding(.top, ThemeHolder.shared.current.usesCinematicChrome ? 0 : 16)
          .padding(.bottom, .dsSpaceLG)
        }
        .background(alignment: .top) {
          // Atmospheric light streaks sit behind all content (no-op on flat themes).
          ZStack(alignment: .top) {
            Color.dsBackground
            AtmosphereBackground().frame(height: 560)
          }
          .ignoresSafeArea()
        }
        // Bottom clearance for the floating tab bar, on EVERY theme (was gated on
        // usesCinematicChrome — TASK-789 — but iOS 26's tab bar floats on all of them), and
        // scaled with Dynamic Type because the bar grows with it.
        //
        // TASK-884 RESOLVED. Do not inflate this number chasing a screenshot.
        //
        // A pixel probe kept reporting lit pixels behind the bar at AX5 and four separate
        // attempts were made to widen clearance here. The probe was measuring the wrong thing:
        // at AX5 the app opens at the TOP of the list, so what sits behind the bar is simply
        // the NEXT rail's header passing under translucent glass mid-scroll — which is iOS 26's
        // intended edge-to-edge scrolling, not an occlusion defect. This inset governs the END
        // of the scrollable content, which is the part that actually has to clear the bar, and
        // it does: card titles and years are clear at every Dynamic Type size.
        //
        // The real structural bug that surfaced during that hunt was in MainView, where the
        // offline banner was a ZStack sibling with a full-height Spacer(); it is now an
        // .overlay so it cannot distort the container's sizing.
        .safeAreaInset(edge: .bottom, spacing: 0) {
          Color.clear.frame(height: tabBarClearance)
        }
      }
    }
    .preferredColorScheme(.dark)
    .navigationTitle("Home")
    // On Cinematic the hero owns the top edge — hide the nav bar so the backdrop runs
    // full-bleed under the status bar. Flat themes keep the standard "Home" title.
    .toolbar(ThemeHolder.shared.current.usesCinematicChrome ? .hidden : .automatic, for: .navigationBar)
    // Keyed on sessionToken — the iOS counterpart of the tvOS fix in 0d240c8.
    //
    // RootView swaps the login screen for this view when a token appears. A bare `.task` is
    // not guaranteed to re-fire across that swap if SwiftUI reuses the container's identity,
    // which on tvOS left the home rails permanently empty after pairing — a bug that shipped
    // to a real device. Keying on the token also re-runs the load after a session expiry and
    // re-login, instead of leaving the previous session's (or an empty) rail set on screen.
    .task(id: appState.sessionToken) { await appState.homeLoad() }
    .refreshable { await appState.homeForceRefresh() }
    // TASK-302: announce to VoiceOver once when content rails first appear
    .onChange(of: appState.homeJustAdded) { _, new in
      guard !new.isEmpty, !hasAnnouncedContent else { return }
      hasAnnouncedContent = true
      AccessibilityNotification.ScreenChanged(nil).post()
    }
    .onReceive(NotificationCenter.default.publisher(for: .playerDidDismiss)) { _ in
      loadLog.info("LibraryHomeView: playerDidDismiss — refreshing progress from local store")
      guard !appState.homeAllRailsEmpty || !appState.homeLibraries.isEmpty else { return }
      // Call refreshProgressFromLocal directly instead of routing through homeRefreshProgress()
      // (which is a no-op when homeIsBackgroundRefreshing is true). This ensures Continue
      // Watching updates immediately after playback rather than waiting up to 30s (TASK-435).
      Task { await appState.refreshProgressFromLocal() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .networkDidReconnect)) { _ in
      loadLog.info("LibraryHomeView: networkDidReconnect — triggering homeLoad")
      Task { await appState.homeLoad() }
    }
    // TASK-787: foreground revalidate+refresh is now owned solely by the app-level
    // scenePhase handler (DS_Video_cloneApp → appState.foregroundReconnectAndRefresh()).
    // The duplicate handler that lived here raced the same home-* flags on the same
    // .active event; it has been removed. networkDidReconnect (above) still drives a
    // homeLoad when the coordinator switches address.
    .background(Color.dsBackground.ignoresSafeArea())
    // Global search entry point.
    //
    // iPhone dropped the Search TAB to stay at five and avoid the system "More" collapse,
    // which left SearchView — a debounced, server-backed search with recent-search history
    // — instantiated ONLY in the iPad sidebar. On iPhone the sole search was a per-library
    // sheet filtering the already-loaded page in memory, so answering "do I have this film?"
    // required knowing whether it was a movie or a show first. The screen shipped in the
    // binary and could not be opened.
    //
    // A toolbar item is not enough on its own: Cinematic hides the nav bar entirely
    // (see .toolbar above), so the button is ALSO rendered as a floating overlay on that
    // theme. Exactly one of the two is live for any given theme.
    .toolbar {
      if !ThemeHolder.shared.current.usesCinematicChrome {
        // The active profile; tapping it opens the picker (FR-260). Hidden for a
        // single-profile account (FR-205).
        ToolbarItem(placement: .topBarLeading) {
          ActiveProfileBadge(size: 30)
        }
        ToolbarItem(placement: .topBarTrailing) {
          NavigationLink { SearchView(isEmbedded: true) } label: {
            Image(systemName: "magnifyingglass")
              .dsToolbarIcon()
          }
          .accessibilityLabel("Search")
          .accessibilityHint("Search all movies and TV shows")
        }
      }
    }
    .overlay(alignment: .topTrailing) {
      if ThemeHolder.shared.current.usesCinematicChrome {
        NavigationLink { SearchView(isEmbedded: true) } label: {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Search")
        .accessibilityHint("Search all movies and TV shows")
        .padding(.trailing, .dsSpaceLG)
        .padding(.top, .dsSpaceSM)
      }
    }
    .overlay(alignment: .topLeading) {
      if ThemeHolder.shared.current.usesCinematicChrome {
        ActiveProfileBadge(size: 32)
          .padding(.leading, .dsSpaceLG)
          .padding(.top, .dsSpaceSM)
      }
    }

    if isEmbedded {
      content
    } else {
      NavigationStack { content }
    }
  }
}

// MARK: - ContinueWatchingCard (landscape 200×120)

private struct ContinueWatchingCard: View {
  @Environment(AppState.self) private var appState
  let item: ItemSummary

  private var indicator: PlaybackProgress.CardIndicator {
    PlaybackProgress.cardIndicator(for: item.progress)
  }

  var body: some View {
    ZStack(alignment: .bottomLeading) {
      Group {
        if appState.isDemoMode, let assetName = DemoData.posterAssetNames[item.id] {
          Image(assetName)
            .resizable()
            .scaledToFill()
        } else if let backdropId = item.backdropImageId ?? item.posterImageId {
          // 200x120 card @3x wants 600px. TASK-913 added w780 as a backdrop rung, so
          // this now lands on a real 16:9 backdrop at 780 rather than a 2:3 poster
          // upscaled from 500 and centre-cropped.
          AuthenticatedImage(
            url: appState.api.imageURL(id: backdropId, width: 780,
                                        kind: item.backdropImageId != nil ? .backdrop : .poster),
            token: appState.sessionToken,
            usesTunnelCookie: appState.api.usesTunnelCookie
          )
          .scaledToFill()
          // Same rule as TVLandscapeCard: a real backdrop fills this 16:9 box with
          // nothing to crop, but the poster fallback overflows vertically and the
          // alignment picks the surviving band. Centre lands on torsos; top keeps the
          // faces and title treatment posters put up there.
          .frame(width: 200, height: 120,
                 alignment: item.backdropImageId != nil ? .center : .top)
        } else {
          Rectangle()
            .fill(Color.dsSurfaceHigh)
            .overlay(
              Image(systemName: "play.rectangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.3))
                .accessibilityHidden(true)
            )
        }
      }
      .frame(width: 200, height: 120)
      .clipped()

      // Gradient + title overlay
      LinearGradient(
        stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.8), location: 1.0)],
        startPoint: .top, endPoint: .bottom
      )
      .frame(width: 200, height: 120)

      // TASK-883: the title must stay legible at accessibility text sizes.
      //
      // The card is a fixed 200x120 and this title is a ZStack overlay pinned to the bottom.
      // At AX5 two lines of .caption grew far taller than the gradient behind them, so white
      // text landed directly on bare poster art — on a light poster (The Thin Man Goes Home)
      // it was unreadable. That is a contrast failure, not just overflow.
      //
      // Two guards: cap Dynamic Type growth for this label (the card cannot grow with it),
      // and give the text its own opaque backing sized to the text itself, so whatever the
      // final height, the title is always drawn on a dark surface rather than on artwork.
      VStack(alignment: .leading, spacing: .dsSpaceXXS) {
        if let edition = TitleEdition.split(item.title).edition {
          EditionBadge(edition: edition)
        }
        Text(TitleEdition.split(item.title).title)
          .lineLimit(2)
      }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, .dsSpaceSM)
        .padding(.vertical, .dsSpaceXS)
        .frame(width: 200, alignment: .leading)
        .background(Color.black.opacity(0.75))
        .padding(.bottom, .dsSpaceXXS)

      // Progress bar
      // The shared card rule (PlaybackProgress.cardIndicator, FR-020), not a fraction of its own.
      if case .bar(let frac) = indicator {
        GeometryReader { geo in
          ZStack(alignment: .leading) {
            Rectangle().fill(Color.dsBorderStrong).frame(height: 3)
            Rectangle().fill(Color.dsProgress).frame(width: geo.size.width * frac, height: 3)
          }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
      }
    }
    .frame(width: 200, height: 120)
    .clipShape(RoundedRectangle(cornerRadius: .dsRadiusPoster, style: .continuous))
    // The same watched badge as the poster cards and the tvOS landscape card.
    .cardWatchedBadge(indicator)
    // Ambient elevation on the Cinematic theme; no-op on flat themes.
    .dsCardDepth()
    // TASK-693/698: redact in app switcher / screen recordings.
    .privacySensitive()
    #if !os(tvOS)
    .downloadStatus(itemID: item.id)   // TASK-983 · FR-041/FR-133
    #endif
    #if os(iOS)
    .hoverEffect(.highlight)
    #endif
  }
}

// MARK: - HomeRail

private struct HomeRail: View {
  @Environment(AppState.self) private var appState
  let title: String
  let items: [ItemSummary]
  let seeAllLibrary: Library?
  var useLandscapeCards: Bool = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      // Header row
      HStack {
        Text(title)
          .font(.title3.weight(.bold))
          .foregroundStyle(.white)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        if let lib = seeAllLibrary {
          NavigationLink("See All") {
            ItemsGridView(library: lib)
          }
          .font(.subheadline.weight(.medium))
          .foregroundStyle(Color.dsTextSecondary)
          .padding(.vertical, .dsSpaceMD)
          .padding(.horizontal, .dsSpaceSM)
          .contentShape(Rectangle())
          .accessibilityLabel("See all in \(title)")
        }
      }
      .padding(.horizontal, .dsSpaceLG)

      // Horizontal scroll of poster/landscape cards
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 10) {
          ForEach(items) { item in
            // Determine whether this item is a TV episode
            let showId = item.showFolderId ?? item.showName
            let isEpisode = showId != nil && !showId!.isEmpty
            let tvLibrary = appState.homeFirstTVLibrary

            if useLandscapeCards {
              if isEpisode, let showId, let tvLibrary {
                // Continue Watching — TV episode: go to show detail page with the episode's
                // season pre-selected so the user can play the next episode or browse.
                let displayTitle = item.showName ?? showId
                let stub = TVShow(
                  id: showId, title: displayTitle, year: item.year,
                  seasonCount: nil, episodeCount: nil,
                  posterImageId: item.posterImageId,
                  lastWatchedAt: nil, addedAt: nil
                )
                NavigationLink {
                  TVShowDetailView(show: stub, library: tvLibrary,
                                   highlightEpisodeID: item.id,
                                   highlightSeason: item.seasonNumber)
                } label: {
                  ContinueWatchingCard(item: item)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel((item.showName ?? showId) + (item.year.map { ", \($0)" } ?? ""))
                .accessibilityHint("Opens TV show")
              } else {
                // Continue Watching — movie: go directly to playback
                NavigationLink {
                  ItemDetailView(itemID: item.id, fallbackTitle: item.title, autoPlay: true)
                } label: {
                  ContinueWatchingCard(item: item)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title + (item.year.map { ", \($0)" } ?? ""))
                .accessibilityHint("Plays video")
              }
            } else if isEpisode, let showId, let tvLibrary {
              // Recently Watched / Just Added rail — episode: navigate to show page
              let displayTitle = item.showName ?? showId
              let displayItem = ItemSummary(
                id: item.id, type: item.type, title: displayTitle, year: item.year,
                durationSeconds: item.durationSeconds, addedAt: item.addedAt,
                rating: item.rating, posterImageId: item.posterImageId,
                backdropImageId: item.backdropImageId
              )
              let stub = TVShow(
                id: showId, title: displayTitle, year: item.year,
                seasonCount: nil, episodeCount: nil,
                posterImageId: item.posterImageId,
                lastWatchedAt: nil, addedAt: nil
              )
              NavigationLink {
                TVShowDetailView(show: stub, library: tvLibrary)
              } label: {
                ItemPosterCell(item: displayItem)
                  .frame(width: 110)
                  .contentShape(RoundedRectangle(cornerRadius: .dsRadiusPoster, style: .continuous))
              }
              .buttonStyle(.plain)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel(displayTitle + (item.year.map { ", \($0)" } ?? ""))
              .accessibilityHint("Opens TV show")
            } else {
              NavigationLink {
                ItemDetailView(itemID: item.id, fallbackTitle: item.title)
              } label: {
                ItemPosterCell(item: item)
                  .frame(width: 110)
                  .contentShape(RoundedRectangle(cornerRadius: .dsRadiusPoster, style: .continuous))
              }
              .buttonStyle(.plain)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel(item.title + (item.year.map { ", \($0)" } ?? ""))
              .accessibilityHint("Opens video details")
            }
          }
        }
        .scrollTargetLayout()
      }
      .contentMargins(.horizontal, .dsSpaceLG, for: .scrollContent)
      .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
    }
    // Warm the cache for this rail's posters as soon as the rail exists, so the cards
    // beyond the initial visible two or three are already decoded by the time they
    // scroll in. Keyed on item IDs: re-fires when the rail's contents change (sync
    // landing new items), not on every re-render.
    .task(id: items.map(\.id).joined(separator: ",")) {
      ImagePrefetcher.prefetch(
        urls: items.map { item in
          if useLandscapeCards {
            let backdropId = item.backdropImageId ?? item.posterImageId
            // Must match TVLandscapeCard/ItemBackdropCell exactly — same width AND
            // same kind — or the prefetched bytes land under a different cache key.
            return backdropId.flatMap {
              appState.api.imageURL(id: $0, width: 780,
                                    kind: item.backdropImageId != nil ? .backdrop : .poster)
            }
          }
          // Must match ItemPosterCell's request exactly (342 = 110pt @3x on the
          // server's ladder) or the prefetched bytes land under a different cache
          // key and the cell still starts grey.
          return item.posterImageId.flatMap {
            appState.api.imageURL(id: $0, width: 342, version: item.changeSeq)
          }
        },
        token: appState.sessionToken,
        usesTunnelCookie: appState.api.usesTunnelCookie
      )
    }
  }
}
