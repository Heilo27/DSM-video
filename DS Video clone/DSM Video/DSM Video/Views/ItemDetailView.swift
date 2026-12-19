import AVKit
import SwiftUI

struct ItemDetailView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.dismiss) private var dismiss
  @Environment(\.theme) private var theme
  @State private var downloadManager = DownloadManager.shared
  let itemID: String
  let fallbackTitle: String
  var autoPlay: Bool = false
  var nextEpisode: ItemSummary? = nil
  var onNextEpisode: (() -> Void)? = nil
  var onGoToShow: (() -> Void)? = nil
  var isLastOfSeason: Bool = false
  var seasonNumber: Int? = nil
  var episodeNumber: Int? = nil
  var showArtworkID: String? = nil

  @State private var detail: ItemDetail?

  /// The More Like This shelf's titles (FR-151). Empty means the shelf is not drawn at all: that
  /// is the state before the request finishes, after an empty answer, and after any failure.
  @State private var similar: [ItemSummary] = []

  /// The name this screen shows for the item, in one place.
  ///
  /// `shownTitle` was written out at seventeen call sites, so teaching
  /// the screen to prefer an episode's real name (TASK-870) meant changing all seventeen,
  /// and missing one would name the same episode two different things on the same screen.
  /// One definition; the episode rule lives in ItemDetail.displayTitle.
  private var shownTitle: String { detail?.displayTitle ?? fallbackTitle }

  @State private var isLoading: Bool = false
  /// A load asked for while one was running (the ceiling moved mid-load): run again afterwards.
  @State private var reloadRequested: Bool = false
  @State private var error: String?
  #if DEBUG
  @State private var forcedLoadFailureServed = false
  #endif
  /// The detail request was refused as above the active profile's age ceiling (FR-262). Set from
  /// the error the server gave, cleared by every new load.
  @State private var loadWasRestricted: Bool = false
  @State private var downloadError: String?

  struct PlayerLaunch: Identifiable, Equatable {
    let id = UUID()
    let fromBeginning: Bool
  }

  @State private var playerLaunch: PlayerLaunch?
  private var showPlayer: Bool { playerLaunch != nil }

  private func openPlayer(fromBeginning: Bool) {
    guard playerLaunch == nil else { return }
    playerLaunch = PlayerLaunch(fromBeginning: fromBeginning)
  }
  @State private var savedPositionSeconds: Int = 0
  @State private var isStartingDownload: Bool = false
  @State private var showMetadataFixer: Bool = false
  // Set when the player requests the next episode. The advance must run in the
  // cover's onDismiss — firing it while the cover is still presented swaps this
  // view's identity (.id) mid-dismissal, and tvOS silently drops the next
  // episode's fullScreenCover presentation.
  @State private var advanceToNextAfterDismiss: Bool = false
  @State private var viewHeight: CGFloat = 852  // sensible default (iPhone 15 Pro)
  #if os(tvOS)
  @Namespace private var actionNamespace
  /// Which More Like This poster has focus. Every poster the shelf draws is bound to its index
  /// (the check_focus rule: a rendered tvOS cell the remote cannot reach is a bug).
  @FocusState private var focusedSimilar: Int?
  #endif

  /// A download THIS profile may play (FR-262). A title above the active profile's ceiling
  /// is not "downloaded" from its point of view: no offline badge, no offline play, and no
  /// delete of a file it is not allowed to see. Downloads stay the account's (FRD-002).
  private var isDownloaded: Bool {
    downloadManager.playableDownloadedItem(itemId: itemID) != nil
  }

  private var isDownloading: Bool {
    downloadManager.isDownloading(itemId: itemID)
  }

  /// A paused download offers Resume, not Download (TASK-964, FR-040).
  private var isPausedDownload: Bool {
    downloadManager.affordance(for: itemID) == .resume
  }

  /// Playback is impossible when the NAS is unreachable and the title isn't on disk.
  ///
  /// Browsing offline works (ItemsGridView serves cached items from LocalStore) and the
  /// offline banner is honest, but the Play button was never gated — so a user browsing
  /// cached posters with the NAS down tapped Play and got a failure overlay. The UI was
  /// showing content it could not deliver, then failing on tap. Downloaded titles play
  /// from disk and stay enabled.
  private var playUnavailableOffline: Bool {
    Self.playUnavailableOffline(
      serverUnreachable: appState.serverUnreachable,
      isOffline: appState.isOffline,
      isDownloaded: isDownloaded
    )
  }

  /// The one rule for "Play can't work right now" (FR-071, FR-133). Shared by this
  /// screen's Play buttons, its autoPlay entry, and the Home hero's Play.
  static func playUnavailableOffline(serverUnreachable: Bool, isOffline: Bool, isDownloaded: Bool) -> Bool {
    // isOffline as well as serverUnreachable: in airplane mode before any request has
    // actually failed, only isOffline is set — so Play stayed enabled on a non-downloaded
    // item and dead-ended on the playback-failed panel instead of being disabled up front.
    AppState.serverUnavailable(isOffline: isOffline, serverUnreachable: serverUnreachable) && !isDownloaded
  }

  /// Whether an autoPlay entry (Home hero Play, Continue Watching card, episode
  /// autoPlay) should open the player on appear. TASK-984: autoPlay bypassed the
  /// disabled Play button entirely, so offline a non-downloaded title opened straight
  /// into the playback-failed panel. When playback is unavailable the user lands on
  /// this screen with Play disabled and its hint instead.
  static func shouldAutoPlay(requested: Bool, playUnavailableOffline: Bool) -> Bool {
    requested && !playUnavailableOffline
  }

  /// What this screen knows about the title it is showing, as far as Play is concerned.
  enum DetailLoadState: Equatable {
    /// The request has not answered yet.
    case loading
    /// Loaded; `ageLevel` is the title's level as the server stated it (nil = unrated).
    case loaded(ageLevel: Int?)
    /// The request failed for a reason that says nothing about the title's level.
    case failed
    /// The server refused the title as above the active profile's ceiling.
    case restricted
  }

  /// The one rule for "this profile may not start this title from here" (FR-262, AC-002-43).
  /// Play and Start Over are withheld when it holds.
  ///
  /// - loaded: the title's level against the active ceiling, the same rule the lists use
  ///   (`ProfileScope.allows`). A screen opened before the ceiling was lowered, or reached by a
  ///   link, still shows a title the profile may not see until this says no.
  /// - restricted: the server said so; the server wins even for a file on disk.
  /// - failed: nothing is known about the title, so only a file already on disk (its own level
  ///   was checked against the ceiling by `isDownloaded`) may play. Offline a downloaded title
  ///   has no detail at all, which is why this is not "no detail means no Play".
  /// - loading: not restricted. The answer is a moment away, and hiding Play until it arrives
  ///   would flash the primary action on every open; the server refuses the stream regardless.
  static func playRestricted(_ load: DetailLoadState, isDownloaded: Bool, scope: ProfileScope) -> Bool {
    switch load {
    case .loading: return false
    case .loaded(let ageLevel): return !scope.allows(ageLevel: ageLevel)
    case .failed: return !isDownloaded
    case .restricted: return true
    }
  }

  private var detailLoadState: DetailLoadState {
    if loadWasRestricted { return .restricted }
    if let detail { return .loaded(ageLevel: detail.ageLevel) }
    return error == nil ? .loading : .failed
  }

  /// `playRestricted` for what this screen holds right now. Reads `profileContentVersion` so the
  /// buttons re-evaluate the moment the ceiling moves, before the reload has answered.
  private var playIsRestricted: Bool {
    _ = appState.profileContentVersion
    return Self.playRestricted(detailLoadState, isDownloaded: isDownloaded,
                               scope: appState.profileStore.activeScope)
  }

  private var showsStartOver: Bool { savedPositionSeconds > 0 && !playIsRestricted }

  /// VoiceOver hint for a Play control disabled by `playUnavailableOffline`.
  static let playUnavailableOfflineHint = "Unavailable — your NAS is unreachable and this video isn't downloaded"

  private var autoPlayOnAppear: Bool {
    Self.shouldAutoPlay(requested: autoPlay, playUnavailableOffline: playUnavailableOffline)
  }

  /// The arrival decision is taken once per presentation of this screen (TASK-1010, FR-070).
  ///
  /// onAppear is not "arrived": it fires again whenever the screen comes back into view, after
  /// the player cover closes, a pushed screen pops, or a tab switch returns to it. Gated only on
  /// `autoPlay`, every return reopened the player the user had just closed. The latch lives in
  /// @State, so a fresh presentation (a new push, or the next episode's new `.id`) auto-plays.
  @State private var autoPlayLatch = AutoPlayLatch()

  /// Auto-play is decided on the FIRST appearance only. If playback was unavailable then
  /// (offline, TASK-984), the user saw Play disabled; coming back online later and returning
  /// to the screen must not spring the player on them.
  struct AutoPlayLatch: Equatable {
    private(set) var decided = false
    mutating func shouldOpen(eligible: Bool) -> Bool {
      guard !decided else { return false }
      decided = true
      return eligible
    }
  }

  private var downloadProgress: Double {
    downloadManager.downloadProgress[itemID] ?? 0
  }

  var body: some View {
    #if os(tvOS)
    tvBody
      .navigationTitle("")
      .task(id: itemID) { await load(); loadProgress() }
      .task(id: itemID) { await loadSimilar() }
      .onChange(of: appState.profileContentVersion) { reloadForNewCeiling() }
      .onChange(of: playIsRestricted) { if playIsRestricted { playerLaunch = nil } }
      .onAppear {
        if autoPlayLatch.shouldOpen(eligible: autoPlayOnAppear) { openPlayer(fromBeginning: false) }
      }
      .task(id: "\(itemID)|\(tvLoadFailed)") {
        guard !autoPlayOnAppear else { return }
        try? await Task.sleep(for: .milliseconds(120))
        if tvLoadFailed {
          await focusRetry()
        } else {
          focusedAction = .play
        }
      }
      .fullScreenCover(item: $playerLaunch, onDismiss: {
        loadProgress()
        if advanceToNextAfterDismiss {
          advanceToNextAfterDismiss = false
          onNextEpisode?()
        }
      }) { launch in
        PlayerSheet(
          itemID: itemID,
          title: shownTitle,
          itemYear: detail?.year,
          episodeLine: episodeBadge,
          artworkImages: detail?.images,
          artworkVersion: detail?.changeSeq,
          forceFromBeginning: launch.fromBeginning,
          nextEpisode: nextEpisode,
          onPlayNextEpisode: onNextEpisode != nil ? { advanceToNextAfterDismiss = true } : nil,
          onGoToShow: onGoToShow
        )
        .environment(appState)
      }
    #else
    iOSBody
      .navigationTitle(shownTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbarBackground(.visible, for: .navigationBar)
      .toolbarBackground(Color.dsBackground.opacity(0.85), for: .navigationBar)
      .toolbarColorScheme(.dark, for: .navigationBar)
      .task(id: itemID) { await load(); loadProgress() }
      // FR-153: donate the page so Siri can suggest reopening it. Carries the title and the id only.
      .userActivity(SpotlightPolicy.viewItemActivityType, isActive: detail != nil) { activity in
        activity.title = shownTitle
        activity.isEligibleForPrediction = true
        activity.persistentIdentifier = itemID
        activity.userInfo = [SpotlightPolicy.activityItemIDKey: itemID]
        activity.requiredUserInfoKeys = [SpotlightPolicy.activityItemIDKey]
      }
      .task(id: itemID) { await loadSimilar() }
      .onChange(of: appState.profileContentVersion) { reloadForNewCeiling() }
      .onChange(of: playIsRestricted) { if playIsRestricted { playerLaunch = nil } }
      .onAppear {
        if autoPlayLatch.shouldOpen(eligible: autoPlayOnAppear) { openPlayer(fromBeginning: false) }
      }
      .fullScreenCover(item: $playerLaunch, onDismiss: {
        loadProgress()
        if advanceToNextAfterDismiss {
          advanceToNextAfterDismiss = false
          onNextEpisode?()
        }
      }) { launch in
        PlayerSheet(
          itemID: itemID,
          title: shownTitle,
          itemYear: detail?.year,
          episodeLine: episodeBadge,
          artworkImages: detail?.images,
          artworkVersion: detail?.changeSeq,
          forceFromBeginning: launch.fromBeginning,
          nextEpisode: nextEpisode,
          onPlayNextEpisode: onNextEpisode != nil ? { advanceToNextAfterDismiss = true } : nil,
          onGoToShow: onGoToShow
        )
        .environment(appState)
        .toolbarVisibility(.hidden, for: .tabBar)
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            // Watched state is derived from position, so "watched" writes position ==
            // duration and "unwatched" writes 0. Without this there was no way to clear a
            // stray resume point: an accidental tap parked a title in Continue Watching
            // permanently, since only playing it to the end could evict it.
            if let dur = detail?.durationSeconds, dur > 0 {
              let watched = PlaybackProgress.isFinished(
                positionSeconds: savedPositionSeconds, durationSeconds: dur)
              Button(
                watched ? "Mark as Unwatched" : "Mark as Watched",
                systemImage: watched ? "eye.slash" : "checkmark.circle"
              ) {
                Task {
                  await appState.setWatched(
                    itemId: itemID, durationSeconds: dur, watched: !watched)
                  savedPositionSeconds = watched ? 0 : dur
                }
              }
            }
            Button(fixInfoName, systemImage: "magnifyingglass") {
              showMetadataFixer = true
            }
          } label: {
            Image(systemName: "ellipsis.circle")
          }
          .accessibilityLabel("More options")
        }
      }
      .sheet(isPresented: $showMetadataFixer) {
        MetadataFixerSheet(title: fixInfoName, itemID: itemID, initialQuery: shownTitle) {
          detail = nil
          Task { await load() }
        }
        .environment(appState)
      }
    #endif
  }

  // MARK: - tvOS layout: full-screen backdrop, left-aligned content over a scrim

  #if os(tvOS)
  private var tvBody: some View {
    GeometryReader { geo in
      ScrollView(showsIndicators: false) {
        VStack(spacing: 0) {
          tvHero(geo)
          moreLikeThisShelf
        }
      }
    }
    .ignoresSafeArea(edges: .all)
    .privacySensitive()
  }

  private func tvHero(_ geo: GeometryProxy) -> some View {
    ZStack(alignment: .bottomLeading) {
      TVArtworkBackdrop(art: tvBackdropArt)
        .frame(width: geo.size.width, height: geo.size.height)
      tvContentPanel
    }
    .frame(width: geo.size.width, height: geo.size.height)
  }

  private var tvBackdropArt: TVBackdropArt {
    if let backdropId = detail?.images?.backdropImageID {
      return .backdrop(.remote(appState.api.imageURL(id: backdropId, width: 1200, version: detail?.changeSeq, kind: .backdrop)))
    }
    if appState.isDemoMode, let asset = DemoData.posterAssetNames[itemID] {
      return .poster(.asset(asset))
    }
    if let showArtworkID {
      return .poster(.remote(appState.api.imageURL(id: showArtworkID, width: 1000, version: nil)))
    }
    if let posterId = detail?.images?.poster?.id {
      return .poster(.remote(appState.api.imageURL(id: posterId, width: 1000, version: detail?.changeSeq)))
    }
    return .missing
  }

  private var tvContentPanel: some View {
    VStack(alignment: .leading, spacing: .dsSpaceLG) {
      tvTitleLine
      tvMetadataLine
      if tvLoadFailed {
        tvLoadErrorPanel
      }
      if let summary = detail?.summary, !summary.isEmpty {
        Text(summary)
          .font(.dsTVBodyLarge)
          .foregroundStyle(.white.opacity(0.85))
          .lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: 1200, alignment: .leading)
      }
      tvActionRow
        .padding(.top, .dsSpaceSM)
      if let cast = detail?.castList, !cast.isEmpty {
        castSection(cast: cast)
          .padding(.top, .dsSpaceLG)
      }
    }
    .focusScope(actionNamespace)
    .padding(.horizontal, .dsSpaceColossal)
    .padding(.vertical, .dsSpaceTitleSafe)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var tvTitleLine: some View {
    if let badge = episodeBadge {
      HStack(alignment: .firstTextBaseline, spacing: .dsSpaceMD) {
        Text(badge)
          .foregroundStyle(Color.white.opacity(0.65))
          .fixedSize()
        Text(shownTitle)
          .foregroundStyle(.white)
          .lineLimit(2)
      }
      .font(.dsTVLargeTitle)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(badge), \(shownTitle)")
    } else {
      Text(shownTitle)
        .font(.dsTVLargeTitle)
        .foregroundStyle(.white)
        .lineLimit(2)
    }
  }

  @ViewBuilder
  private var tvMetadataLine: some View {
    if let line = tvMetadataText {
      Text(line)
        .font(.dsTVLabel)
        .foregroundStyle(.white.opacity(0.78))
        .lineLimit(1)
        .accessibilityLabel(metadataAccessibilityLabel ?? line)
    }
  }

  private var tvMetadataText: String? {
    guard let d = detail else { return nil }
    var parts: [String] = []
    if let year = d.year { parts.append(String(year)) }
    if let seconds = d.durationSeconds, seconds > 0 { parts.append(formatDuration(seconds)) }
    if let contentRating = d.contentRating, !contentRating.isEmpty { parts.append(contentRating) }
    if let starRating = d.rating, starRating > 0 { parts.append("\u{2605} " + String(format: "%.1f", starRating)) }
    if !d.qualityBadges.isEmpty { parts.append(d.qualityBadges.joined(separator: " ")) }
    let genres = d.genres ?? []
    if !genres.isEmpty { parts.append(genres.prefix(3).joined(separator: ", ")) }
    return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
  }

  private func focusRetry() async {
    for _ in 0..<10 {
      focusedAction = .retry
      try? await Task.sleep(for: .milliseconds(100))
      if focusedAction == .retry || !tvLoadFailed { return }
    }
  }

  private var tvLoadFailed: Bool {
    detail == nil && (error != nil || tvRetrying)
  }

  private var tvLoadErrorPanel: some View {
    VStack(alignment: .leading, spacing: .dsSpaceLG) {
      Label(error ?? "Retrying\u{2026}", systemImage: "exclamationmark.triangle")
        .font(.dsTVBodyLarge)
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 1200, alignment: .leading)
      Button {
        guard !tvRetrying else { return }
        tvRetrying = true
        Task {
          await load()
          tvRetrying = false
        }
      } label: {
        Label("Retry", systemImage: "arrow.clockwise")
          .lineLimit(1)
      }
      .dsPrimaryButton(minWidth: 220)
      .focusEffectDisabled()
      .focused($focusedAction, equals: .retry)
      .accessibilityIdentifier(A11y.Detail.retryButton)
      .accessibilityLabel("Retry loading \(shownTitle)")
    }
  }

  private var tvActionRow: some View {
    HStack(spacing: .dsSpaceXXL) {
      tvPlayButton
      if showsStartOver {
        tvStartOverButton
      }
      tvNextEpisodeControl
      tvWatchlistButton
      tvWatchedButton
    }
  }
  #endif

  // MARK: - iOS layout: scrollable, image bleeds behind panel

  #if !os(tvOS)
  private var iOSBody: some View {
    // Deterministic top/bottom split (replaces the old content-height ZStack overlap
    // that let the panel grow over the artwork and overflow horizontally):
    //   • backdrop artwork fills the TOP portion
    //   • the content panel (pills, Play/Start Over, overview, cast) occupies the
    //     BOTTOM portion, frosted, with its own internal scroll for long overviews.
    // Every child is bounded to geo.size.width, so nothing can escape the screen.
    GeometryReader { geo in
      let panelHeight = max(260, geo.size.height * 0.42)  // bottom ~⅖
      ZStack(alignment: .bottom) {
        // Artwork fills the whole area; the frosted panel overlaps its lower part.
        header
          .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
          .clipped()

        ScrollView {
          contentPanel
            .frame(width: geo.size.width, alignment: .leading)
        }
        .frame(width: geo.size.width, height: panelHeight)
        .background(.ultraThinMaterial)
        .clipShape(
          .rect(topLeadingRadius: 20, bottomLeadingRadius: 0,
                bottomTrailingRadius: 0, topTrailingRadius: 20)
        )
        .mask(
          LinearGradient(
            stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06)],
            startPoint: .top, endPoint: .bottom
          )
        )
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .onAppear { viewHeight = geo.size.height }
      .onChange(of: geo.size.height) { _, h in viewHeight = h }
    }
    // DELIBERATE, and load-bearing — do not "optimise" this away.
    //
    // After a fullScreenCover dismisses, SwiftUI corrupts the horizontal offset of
    // ScrollView content: everything shifts left and the leading edge clips (the original
    // report showed "MacGyver" rendering as "Gyver"). Changing the identity forces a
    // layout rebuild that resets the geometry. Yes, it rebuilds the subtree on every Play
    // — that is the cost of the fix. The explanatory comment was lost in a later refactor,
    // which is how this came back as a suspected bug; see 3c45fc3.
    .id(showPlayer)
    .background(Color.dsBackground.ignoresSafeArea())
    .privacySensitive()
  }
  #endif

  // MARK: - Episode strings shared by both platforms

  private var fixInfoName: String {
    episodeBadge == nil ? MetadataFixText.movieAction : MetadataFixText.episodeAction
  }

  private var episodeBadge: String? {
    if let s = seasonNumber, let e = episodeNumber { return "S\(s) · E\(e)" }
    if let s = seasonNumber { return "Season \(s)" }
    if let e = episodeNumber { return "Episode \(e)" }
    return nil
  }

  private static func nextEpisodeAccessibilityLabel(_ next: ItemSummary) -> String {
    "Next Episode\(next.episodeNumber.map { ", Episode \($0)" } ?? ""): \(next.title)"
  }

  private static let nextEpisodeAccessibilityHint = "Opens episode detail"
  private static let endOfSeasonAccessibilityLabel = "End of season — no more episodes in this season"

  // MARK: - Action Buttons

  #if os(tvOS)
  @FocusState private var focusedAction: ActionButton?
  @State private var tvRetrying = false
  enum ActionButton: Hashable { case play, fromBeginning, watchlist, watched, nextEpisode, retry }

  private var tvIsWatched: Bool {
    let dur = detail?.durationSeconds ?? 0
    return dur > 0 && PlaybackProgress.isFinished(positionSeconds: savedPositionSeconds, durationSeconds: dur)
  }

  private var tvPlayTitle: String {
    showsStartOver && !tvIsWatched ? "Resume" : "Play"
  }

  private var tvPlayButton: some View {
    Button {
      openPlayer(fromBeginning: false)
    } label: {
      HStack(spacing: .dsSpaceSM) {
        Image(systemName: "play.fill")
        Text(tvPlayTitle)
        if isDownloaded {
          Image(systemName: "arrow.down.circle.fill")
            .accessibilityHidden(true)
        }
      }
      .lineLimit(1)
    }
    .dsPrimaryButton(minWidth: 220)
    .focusEffectDisabled()
    .focused($focusedAction, equals: .play)
    .prefersDefaultFocus(in: actionNamespace)
    .disabled(playUnavailableOffline || playIsRestricted)
    .opacity(playIsRestricted ? 0 : 1)
    .allowsHitTesting(!playIsRestricted)
    .accessibilityHidden(playIsRestricted)
    .accessibilityIdentifier(A11y.Detail.playButton)
    .accessibilityLabel("\(tvPlayTitle) \(shownTitle)")
    .accessibilityHint(playUnavailableOffline ? Self.playUnavailableOfflineHint : "")
  }

  private var tvStartOverButton: some View {
    Button {
      openPlayer(fromBeginning: true)
    } label: {
      Label("Start Over", systemImage: "arrow.counterclockwise")
        .lineLimit(1)
    }
    .dsTVControl()
    .focusEffectDisabled()
    .focused($focusedAction, equals: .fromBeginning)
    .accessibilityIdentifier(A11y.Detail.fromBeginningButton)
    .accessibilityLabel("Start \(shownTitle) from the beginning")
  }

  @ViewBuilder
  private var tvNextEpisodeControl: some View {
    if let next = nextEpisode, let action = onNextEpisode {
      Button {
        action()
      } label: {
        Label("Next Episode", systemImage: "forward.end.fill")
          .lineLimit(1)
      }
      .dsTVControl()
      .focusEffectDisabled()
      .focused($focusedAction, equals: .nextEpisode)
      .accessibilityIdentifier(A11y.Detail.nextEpisodeButton)
      .accessibilityLabel(Self.nextEpisodeAccessibilityLabel(next))
      .accessibilityHint(Self.nextEpisodeAccessibilityHint)
    } else if isLastOfSeason {
      Label("End of Season", systemImage: "flag.checkered")
        .font(.dsTVCaptionEmphasis)
        .foregroundStyle(.white.opacity(0.7))
        .lineLimit(1)
        .accessibilityLabel(Self.endOfSeasonAccessibilityLabel)
    }
  }

  private var tvWatchlistButton: some View {
    let inList = isInWatchlist
    return Button {
      guard let d = detail else { return }
      let summary = ItemSummary(
        id: d.id, type: d.type, title: d.displayTitle, year: d.year,
        durationSeconds: d.durationSeconds, addedAt: "",
        rating: d.rating, posterImageId: d.images?.poster?.id
      )
      Task { await appState.toggleWatchlist(item: summary) }
    } label: {
      Label(inList ? "In Watchlist" : "Watchlist", systemImage: inList ? "bookmark.fill" : "bookmark")
        .lineLimit(1)
    }
    .dsTVControl()
    .focusEffectDisabled()
    .focused($focusedAction, equals: .watchlist)
    .disabled(detail == nil)
    .accessibilityIdentifier(A11y.Detail.watchlistButton)
    .accessibilityLabel(inList ? "Remove from Watchlist" : "Add to Watchlist")
  }

  private var tvWatchedButton: some View {
    let dur = detail?.durationSeconds ?? 0
    let isWatched = tvIsWatched
    return Button {
      guard dur > 0 else { return }
      Task {
        await appState.setWatched(itemId: itemID, durationSeconds: dur, watched: !isWatched)
        savedPositionSeconds = isWatched ? 0 : dur
      }
    } label: {
      Label(isWatched ? "Watched" : "Mark Watched",
            systemImage: isWatched ? "checkmark.circle.fill" : "checkmark.circle")
        .lineLimit(1)
    }
    .dsTVControl()
    .focusEffectDisabled()
    .focused($focusedAction, equals: .watched)
    .disabled(dur <= 0)
    .accessibilityIdentifier(A11y.Detail.markWatchedButton)
    .accessibilityLabel(isWatched ? "Mark as unwatched" : "Mark as watched")
  }
  #endif

  #if !os(tvOS)
  @ViewBuilder
  private var contentPanel: some View {
    VStack(alignment: .leading, spacing: 14) {
          // Metadata pills
          if detail != nil {
            metadataPills
          }

          // iOS: action buttons row. Play + Start Over FLEX to share the available
          // width (was fixed 200pt each, which overflowed the panel); the icon
          // buttons stay fixed-size.
          HStack(spacing: .dsSpaceMD) {
            // FR-262: no Play and no Start Over for a title this profile may not start.
            if !playIsRestricted {
            Button {
              openPlayer(fromBeginning: false)
            } label: {
              HStack(spacing: 6) {
                Image(systemName: "play.fill")
                Text("Play")
                if isDownloaded {
                  Image(systemName: "arrow.down.circle.fill")
                    .font(.subheadline)
                    .accessibilityHidden(true)
                }
              }
              // Same clipping as the tvOS button (TASK-897 #1): a hard height cannot hold a
              // scaled "Play" at accessibility sizes, so the primary action showed a cropped
              // glyph. dsPrimaryButton's height is a minimum: the button grows with the text.
              .minimumScaleFactor(0.7)
              .lineLimit(1)
            }
            .dsPrimaryButton(fillsWidth: true)
            .disabled(playUnavailableOffline)
            .accessibilityIdentifier(A11y.Detail.playButton)
            .accessibilityLabel(isDownloaded ? "Play \(shownTitle), downloaded" : "Play \(shownTitle)")
            .accessibilityHint(playUnavailableOffline ? Self.playUnavailableOfflineHint : "")
            }

            if showsStartOver {
              Button {
                openPlayer(fromBeginning: true)
              } label: {
                Label("Start Over", systemImage: "arrow.counterclockwise")
                  .font(.headline.weight(.semibold))
                  .foregroundStyle(.white)
                  .frame(maxWidth: .infinity)
                  .frame(height: 44)
                  .background(Color.dsSurfaceHigh)
                  .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous))
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Start \(shownTitle) from the beginning")
            }

            downloadIconButton
            watchlistIconButton
          }

          // Download error (separate from detail-load error to avoid clobbering the header)
          if let dlErr = downloadError {
            Text(dlErr)
              .font(.footnote)
              .foregroundStyle(Color.dsError)
              .frame(maxWidth: .infinity, alignment: .leading)
              // Identified with the message as its a11y value so a test can assert the text
              // names the REAL cause. A failed fetch previously reported itself as an
              // unsupported format, sending users off to re-encode healthy files.
              .accessibilityIdentifier(A11y.Detail.downloadError)
              .accessibilityValue(dlErr)
          }

          if let next = nextEpisode, let action = onNextEpisode {
            Button {
              action()
            } label: {
              HStack(spacing: 10) {
                Image(systemName: "forward.end.fill")
                  .font(.subheadline.weight(.semibold))
                VStack(alignment: .leading, spacing: .dsSpaceXXS) {
                  Text("Next Episode")
                    .font(.subheadline.weight(.semibold))
                  Text((next.episodeNumber.map { "E\($0) · " } ?? "") + next.title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.white.opacity(0.5))
              }
              .foregroundStyle(.white)
              .padding(.horizontal, 14)
              .padding(.vertical, 10)
              .frame(maxWidth: .infinity, minHeight: 44)
              .background(Color.dsSurfaceHigh)
              .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous))
            }
            .dsPlainButton()
            .accessibilityIdentifier(A11y.Detail.nextEpisodeButton)
            .accessibilityLabel(Self.nextEpisodeAccessibilityLabel(next))
            .accessibilityHint(Self.nextEpisodeAccessibilityHint)
          } else if isLastOfSeason {
            HStack(spacing: .dsSpaceSM) {
              Image(systemName: "flag.checkered")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.45))
              Text("End of Season")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color.dsSurface)
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous))
            .accessibilityLabel(Self.endOfSeasonAccessibilityLabel)
          }

          if let badge = episodeBadge {
            // iOS 26 deprecated Text + Text concatenation. HStack keeps the
            // two-color treatment (accent badge + white title) without it.
            HStack(alignment: .firstTextBaseline, spacing: .dsSpaceSM) {
              Text(badge).foregroundStyle(Color.dsAccent)
              Text(shownTitle).foregroundStyle(.white)
            }
            .font(.title3.weight(.bold))
            .lineLimit(2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(badge), \(shownTitle)")
          }

          if let summary = detail?.summary, !summary.isEmpty {
            Text(summary)
              .font(.body)
              .foregroundStyle(.white.opacity(0.88))
              .fixedSize(horizontal: false, vertical: true)
          }

          if let cast = detail?.castList, !cast.isEmpty {
            castSection(cast: cast)
          }

          // iOS: the shelf is the last thing in the scrolling panel. On tvOS the panel is
          // height-capped and clipped, so the shelf sits below the hero instead (tvBody).
          moreLikeThisShelf

          Spacer(minLength: 32)
        }
        .padding(.horizontal, .dsSpaceLG)
        .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, .dsSpaceLG)
        .padding(.bottom, .dsSpaceXXXL)
  }
  // end contentPanel
  #endif

  // MARK: - Header

  // TASK-846: horizontalSizeClass is ALWAYS .regular on tvOS — it carries no information
  // there, so this silently took the iPad branch (420pt) on a 1080pt-tall 10-foot display.
  // Give tvOS its own constant sized for the screen it actually runs on.
  private var backdropHeight: CGFloat {
    #if os(tvOS)
    return 620
    #else
    return horizontalSizeClass == .regular ? 420 : min(300, viewHeight * 0.35)
    #endif
  }

  @ViewBuilder
  private var header: some View {
    if isLoading && detail == nil {
      Color.dsBackground
        .frame(maxWidth: .infinity, minHeight: backdropHeight)
        .overlay(ProgressView("Loading").tint(.white).accessibilityLabel("Loading, please wait"))
    } else if let error {
      Color.dsBackground
        .frame(maxWidth: .infinity, minHeight: backdropHeight)
        .overlay(
          VStack(spacing: .dsSpaceMD) {
            DSContentUnavailable(
            title: "Couldn't load details",
            systemImage: "exclamationmark.triangle",
            description: error
          )
            // FIX-18: retry button so users aren't stuck on error without navigating away
            Button("Retry") { Task { await load() } }
              .dsPrimaryButton(.card, minWidth: 200)
              #if os(tvOS)
              .focused($focusedAction, equals: .retry)
              #endif
          }
        )
    } else {
      // Artwork fills the header area; iOSBody pins header to the full height and
      // clips, and the frosted content panel overlaps its lower portion.
      backdropImage
        .frame(maxWidth: .infinity, alignment: .top)
        #if os(tvOS)
        .frame(minHeight: backdropHeight)
        #endif
        #if !os(tvOS)
        .overlay(alignment: .topTrailing) {
          if !appState.isDemoMode,
             (detail?.summary == nil || detail?.summary?.isEmpty == true),
             detail?.images?.backdrop?.id == nil {
            Button {
              showMetadataFixer = true
            } label: {
              Text("No metadata · Fix")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, .dsSpaceSM)
                .padding(.vertical, .dsSpaceXS)
                .frame(minHeight: 44)
                .background(Color.black.opacity(0.7))
                .clipShape(Capsule())
            }
            .accessibilityLabel("Fix missing metadata for \(fallbackTitle)")
            .accessibilityHint("Opens metadata search")
            .padding(10)
          }
        }
        // Cinematic-only: a scrim + display-font title over the backdrop so the Detail
        // hero speaks the same language as the Home hero. No-op on flat themes, which
        // keep the plain backdrop + nav title.
        .overlay {
          if ThemeHolder.shared.current.usesCinematicChrome {
            // Position the title/eyebrow in the visible band just above where the frosted
            // content panel starts (the panel covers the bottom ~42% of the header). A
            // GeometryReader keeps it above the panel's top edge on any screen size.
            GeometryReader { geo in
              let panelTop = geo.size.height - max(260, geo.size.height * 0.42)
              ZStack(alignment: .bottomLeading) {
                LinearGradient(
                  stops: [.init(color: .clear, location: 0.4),
                          .init(color: Color.dsBackground.opacity(0.85), location: 1.0)],
                  startPoint: .top, endPoint: .bottom
                )
                .frame(height: panelTop + 30)
                .frame(maxHeight: .infinity, alignment: .top)

                VStack(alignment: .leading, spacing: 6) {
                  Text((detail?.type ?? "") == "tvshow" ? "SERIES" : "FEATURE")
                    .font(.dsEyebrow)
                    .tracking(2)
                    .foregroundStyle(Color.dsAccent)
                  Text(shownTitle)
                    .font(.dsDisplay)
                    .foregroundStyle(Color.dsTextPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
                }
                .padding(.horizontal, .dsSpaceXL)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.bottom, geo.size.height - panelTop + 16)
              }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
          }
        }
        #endif
    }
  }

  @ViewBuilder
  private var backdropImage: some View {
    if let backdropId = detail?.images?.backdropImageID {
      AuthenticatedImage(
        url: appState.api.imageURL(id: backdropId, width: 1200, version: detail?.changeSeq,
                                    kind: .backdrop),
        token: appState.sessionToken,
        usesTunnelCookie: appState.api.usesTunnelCookie
      )
      #if !os(tvOS)
      // Fill the header area (iOSBody gives header an explicit full-height frame +
      // .clipped()), so the artwork covers the top of the screen rather than
      // letterboxing into a short band.
      .scaledToFill()
      #endif
    } else {
      // No backdrop — gradient placeholder with title overlay
      LinearGradient(
        colors: [Color.dsSurfaceRaised, Color.dsBackground],
        startPoint: .top,
        endPoint: .bottom
      )
      .overlay(alignment: .bottomLeading) {
        Text(shownTitle)
          .font(.title2.bold())
          .foregroundStyle(.white.opacity(0.7))
          .padding(.dsSpaceXXL)
          .accessibilityHidden(true)
      }
    }
  }

  // MARK: - Metadata Pills

  private var metadataAccessibilityLabel: String? {
    let genres = detail?.genres ?? []
    let label = [
      detail?.year.map { String($0) },
      detail?.durationSeconds.flatMap { $0 > 0 ? formatDuration($0) : nil },
      detail?.contentRating.flatMap { $0.isEmpty ? nil : $0 },
      detail?.rating.flatMap { $0 > 0 ? "Rating \(String(format: "%.1f", $0)) out of 10" : nil },
      { let b = detail?.qualityBadges ?? []; return b.isEmpty ? nil : b.joined(separator: ", ") }(),
      genres.isEmpty ? nil : genres.joined(separator: ", ")
    ].compactMap { $0 }.joined(separator: ", ")
    return label.isEmpty ? nil : label
  }

  #if !os(tvOS)
  @ViewBuilder
  private var metadataPills: some View {
    let year = detail?.year
    let contentRating = detail?.contentRating
    let starRating = detail?.rating
    let genres = detail?.genres ?? []
    let durationSeconds = detail?.durationSeconds

    if year != nil || contentRating != nil || starRating != nil || !genres.isEmpty || durationSeconds != nil {
      pillContainer {
        HStack(spacing: .dsSpaceSM) {
          if let year {
            MetadataPill(text: String(year))
          }
          if let secs = durationSeconds, secs > 0 {
            MetadataPill(text: formatDuration(secs))
          }
          if let contentRating, !contentRating.isEmpty {
            MetadataPill(text: contentRating)
          }
          // Guard > 0: items with no rating data come back as 0.0, which would
          // otherwise render an empty "0.0" star pill.
          if let starRating, starRating > 0 {
            HStack(spacing: 3) {
              Image(systemName: "star.fill")
                .foregroundStyle(Color.dsWarning)
                .font(.itemDetailPill)
                .accessibilityHidden(true)
              Text(String(format: "%.1f", starRating))
                .foregroundStyle(.white.opacity(0.85))
                .font(.itemDetailPill)
                .accessibilityLabel("Rating: \(String(format: "%.1f", starRating)) out of 10")
            }
            .padding(.horizontal, PillMetrics.horizontal)
            .padding(.vertical, PillMetrics.vertical)
            .background(Color.dsSurfaceRaised)
            .clipShape(Capsule())
          }
          // TASK-728: quality/format badges (4K / HEVC / 5.1 / Atmos-ready), accent-
          // tinted so they read as a distinct class from the neutral metadata pills.
          if let d = detail {
            ForEach(d.qualityBadges, id: \.self) { badge in
              QualityBadge(text: badge)
            }
          }
          ForEach(shownGenres(genres), id: \.self) { genre in
            MetadataPill(text: genre)
          }
        }
        .padding(.vertical, .dsSpaceXXS)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(metadataAccessibilityLabel ?? "")
    }
  }

  private func pillContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    ScrollView(.horizontal, showsIndicators: false) { content() }
  }

  private func shownGenres(_ genres: [String]) -> [String] {
    genres
  }
  #endif

  private func formatDuration(_ seconds: Int) -> String {
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    if hours > 0 { return "\(hours)h \(minutes)m" }
    if minutes > 0 { return "\(minutes)m" }
    return "\(seconds)s"
  }

  // MARK: - Download Icon Button

  @ViewBuilder
  private var downloadIconButton: some View {
    // focus-exempt: only used inside the #if !os(tvOS) action row (never renders on tvOS)
    Button {
      guard !appState.isDemoMode else { return }
      switch downloadManager.affordance(for: itemID) {
      case .cancel:
        Haptics.play(.light)
        downloadManager.cancelDownload(itemId: itemID)
      case .remove:
        Haptics.play(.light)
        downloadManager.deleteDownload(itemId: itemID)
      case .resume:
        // TASK-964: a paused download continues; it never opens a second transfer.
        Haptics.play(.medium)
        downloadManager.resumeDownload(itemId: itemID)
      case .download:
        Haptics.play(.medium)
        Task { await startDownload() }
      }
    } label: {
      ZStack {
        if isDownloading {
          ZStack {
            Circle()
              .stroke(Color.dsBorderStrong, lineWidth: 2)
            Circle()
              .trim(from: 0, to: min(1.0, max(0.0, downloadProgress)))
              .stroke(Color.dsAccent, lineWidth: 2)
              .rotationEffect(.degrees(-90))
          }
          .frame(width: 22, height: 22)
        } else if isStartingDownload {
          ProgressView().tint(.white).frame(width: 22, height: 22)
        } else {
          Image(systemName: isDownloaded ? "checkmark" : (isPausedDownload ? "play.fill" : "arrow.down"))
            .font(.title3.weight(.semibold))
            .foregroundStyle(isDownloaded ? Color.dsAccent : .white)
        }
      }
      .frame(width: 52, height: 52)
    }
    .background(Color.dsSurfaceHigh)
    .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous))
    .disabled(isStartingDownload && !isDownloading)
    .accessibilityLabel(isStartingDownload ? "Starting download" : (isDownloaded ? "Remove download" : (isDownloading ? "Cancel download" : (isPausedDownload ? "Resume download" : "Download"))))
    .accessibilityValue(isDownloading && downloadProgress > 0 && downloadProgress < 1 ? "\(Int(downloadProgress * 100)) percent downloaded" : "")
    .accessibilityIdentifier(A11y.Detail.downloadButton)
  }

  // MARK: - Watchlist Icon Button

  private var isInWatchlist: Bool {
    guard let d = detail else { return false }
    return appState.watchlistItems.contains(where: { $0.id == d.id })
  }

  @ViewBuilder
  private var watchlistIconButton: some View {
    // focus-exempt: only used inside the #if !os(tvOS) action row (never renders on tvOS)
    Button {
      guard let d = detail else { return }
      let summary = ItemSummary(
        id: d.id,
        type: d.type,
        title: d.displayTitle,
        year: d.year,
        durationSeconds: d.durationSeconds,
        addedAt: "",
        rating: d.rating,
        posterImageId: d.images?.poster?.id
      )
      Haptics.play(.selection)
      Task { await appState.toggleWatchlist(item: summary) }
    } label: {
      Image(systemName: isInWatchlist ? "bookmark.fill" : "bookmark")
        .font(.title3.weight(.semibold))
        .foregroundStyle(isInWatchlist ? Color.dsAccent : .white)
        .frame(width: 52, height: 52)
    }
    .background(Color.dsSurfaceHigh)
    .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous))
    .disabled(detail == nil)
    .accessibilityLabel(isInWatchlist ? "Remove from Watchlist" : "Add to Watchlist")
  }

  // MARK: - Cast Section

  @ViewBuilder
  private func castSection(cast: [ItemDetail.Person]) -> some View {
    // A9: horizontal avatar scroll. The director is folded in as the first entry
    // (role labeled "Director"); remaining cast follow in order, director de-duped.
    let director = cast.first(where: { $0.role == "Director" })
    let others = cast.filter { $0.role != "Director" }
    let ordered: [ItemDetail.Person] = {
      guard let director else { return others }
      return [ItemDetail.Person(id: director.id, name: director.name, role: "Director", imageId: director.imageId)] + others
    }()

    VStack(alignment: .leading, spacing: 10) {
      Text("Cast & Crew")
        .font(Self.castTitleFont)
        .foregroundStyle(.white)
        .accessibilityAddTraits(.isHeader)

      #if os(tvOS)
      // tvOS scrolls by FOCUS, and this row contains only non-focusable views — so a
      // horizontal ScrollView here could never be driven by the remote and everyone past
      // the visible width was unreachable. Same reasoning already applied to the summary
      // text above. Show a bounded, fully-visible subset instead of a scroller that lies.
      HStack(alignment: .top, spacing: .dsSpaceXXL) {
        ForEach(Array(ordered.prefix(6).enumerated()), id: \.offset) { _, person in
          castAvatar(person)
        }
      }
      .padding(.vertical, .dsSpaceXXS)
      #else
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 14) {
          ForEach(Array(ordered.enumerated()), id: \.offset) { _, person in
            castAvatar(person)
          }
        }
        .padding(.vertical, .dsSpaceXXS)
      }
      #endif
    }
  }

  private static var castTitleFont: Font {
    #if os(tvOS)
    return .dsTVLabel
    #else
    return .headline
    #endif
  }

  @ViewBuilder
  private func castAvatar(_ person: ItemDetail.Person) -> some View {
    #if os(tvOS)
    let avatarSize: CGFloat = 96
    let nameFont: Font = .dsTVCaptionEmphasis
    let roleFont: Font = .dsTVCaption
    let cellWidth: CGFloat = 220
    let initialsFont: Font = .dsTVHeadline
    #else
    let avatarSize: CGFloat = 64
    let nameFont: Font = .caption.weight(.medium)
    let roleFont: Font = .caption2
    let cellWidth: CGFloat = 84
    let initialsFont: Font = .title3.weight(.semibold)
    #endif
    VStack(spacing: 6) {
      Group {
        // A person with a photo id gets one request; a person without one gets none, only
        // initials (FR-150). The server serves cast photos at one size (w185, about 3x of a
        // 64pt avatar), so the width asked for here only names the cache entry.
        if showsCastPhotos, let imageId = person.photoImageID,
           let url = appState.api.imageURL(id: imageId, width: 185, version: detail?.changeSeq) {
          AuthenticatedImage(
            url: url,
            token: appState.sessionToken,
            usesTunnelCookie: appState.api.usesTunnelCookie
          )
          .scaledToFill()
        } else {
          Color.dsSurfaceHigh
            .overlay {
              if person.initials.isEmpty {
                Image(systemName: "person.fill")
                  .font(.title2)
                  .foregroundStyle(.white.opacity(0.4))
              } else {
                Text(person.initials)
                  .font(initialsFont)
                  .foregroundStyle(Color.dsTextSecondary)
                  .accessibilityHidden(true)
              }
            }
        }
      }
      .frame(width: avatarSize, height: avatarSize)
      .clipShape(Circle())
      .overlay(Circle().strokeBorder(Color.dsBorderSubtle, lineWidth: 0.5))

      Text(person.name)
        .font(nameFont)
        .foregroundStyle(.white)
        .lineLimit(1)
      if let role = person.role, !role.isEmpty {
        Text(role)
          .font(roleFont)
          .foregroundStyle(Color.dsTextSecondary)
          .lineLimit(1)
      }
    }
    .frame(width: cellWidth)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(person.role.flatMap { $0.isEmpty ? nil : "\(person.name), \($0)" } ?? person.name)
  }

  /// Photos are requested only against a server we can reach. Demo mode and an unreachable
  /// server show the names with initials, the same as a person who has no photo.
  private var showsCastPhotos: Bool { !appState.isDemoMode && !appState.isServerUnavailable }

  // MARK: - More Like This

  #if os(tvOS)
  private let similarCellWidth: CGFloat = 220
  #else
  private let similarCellWidth: CGFloat = 110
  #endif

  /// More Like This (FR-151): a row of posters under the cast. Not drawn at all while `similar`
  /// is empty, so a title with no matches, a restricted title and a failed request all leave the
  /// page exactly as it was.
  @ViewBuilder
  private var moreLikeThisShelf: some View {
    if !similar.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        Text("More Like This")
          #if os(tvOS)
          .font(.dsTVSectionTitle)
          .padding(.horizontal, .dsSpaceColossal)
          #else
          .font(.headline)
          #endif
          .foregroundStyle(.white)
          .accessibilityAddTraits(.isHeader)

        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: .dsSpaceMD) {
            ForEach(Array(similar.enumerated()), id: \.offset) { index, item in
              ItemSummaryLink(item: item)
                .frame(width: similarCellWidth)
                #if os(tvOS)
                .focused($focusedSimilar, equals: index)
                #endif
            }
          }
          #if os(tvOS)
          .padding(.horizontal, .dsSpaceColossal)
          .padding(.vertical, .dsSpaceLG)
          .focusSection()
          #else
          .padding(.vertical, .dsSpaceXXS)
          #endif
        }
      }
      #if os(tvOS)
      .padding(.top, .dsSpaceXL)
      .padding(.bottom, .dsSpaceXXL)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.dsBackground)
      #else
      .frame(maxWidth: .infinity, alignment: .leading)
      #endif
    }
  }

  // MARK: - Data

  private func loadProgress() {
    #if DEBUG
    if appState.isDemoMode, DemoData.uiTestSavedPosition > 0 {
      savedPositionSeconds = DemoData.uiTestSavedPosition
      return
    }
    #endif
    Task { savedPositionSeconds = await LocalStore.shared.getProgressSeconds(itemId: itemID) }
  }

  /// The active profile's age ceiling moved while this page stayed open (FR-262, AC-002-43).
  /// What it holds was fetched under the old ceiling: the detail, and the shelf of similar
  /// titles. Both go at once and are asked for again under the new profile header. Unstructured
  /// on purpose, like the grids: `.task(id:)` would cancel a load already in flight; `load()`
  /// queues behind a running one instead.
  private func reloadForNewCeiling() {
    detail = nil
    similar = []
    error = nil
    loadWasRestricted = false
    Task { await load(); loadProgress() }
    Task { await loadSimilar() }
  }

  private func load() async {
    // A request that arrives while one runs (the ceiling moved mid-load) is remembered and run
    // again, not dropped: the running one was sent under the previous profile header.
    if isLoading { reloadRequested = true; return }
    // Clear detail only after confirming we will actually start a load — avoids
    // a blank header flash when the guard exits early (TASK-425).
    detail = nil
    if appState.isDemoMode {
      #if DEBUG
      if UITestLaunch.detailLoadFailsOnce && !forcedLoadFailureServed {
        forcedLoadFailureServed = true
        error = "Couldn't reach the server."
        return
      }
      #endif
      error = nil
      detail = DemoData.detail(for: itemID)
      return
    }
    error = nil
    loadWasRestricted = false
    isLoading = true
    defer { isLoading = false }
    repeat {
      reloadRequested = false
      await loadOnce()
    } while reloadRequested && !Task.isCancelled
  }

  private func loadOnce() async {
    // An answer fetched under an earlier ceiling is dropped; the repeat replaces it.
    let version = appState.profileContentVersion
    do {
      let loaded = try await appState.api.itemDetail(id: itemID)
      guard version == appState.profileContentVersion else { return }
      detail = loaded
    } catch {
      guard version == appState.profileContentVersion else { return }
      // Classify the failure like every sibling load path does. Without this a 401 here
      // never cleared the session and never set serverUnreachable, so the offline banner
      // stayed hidden and the user sat on an authenticated-looking screen that could not
      // load anything.
      appState.handleConnectionFailure(error)
      self.error = (error as? APIError)?.userMessage ?? "Unknown error."
      loadWasRestricted = (error as? APIError)?.isContentRestricted ?? false
    }
  }

  /// Loads the More Like This shelf for this title (FR-151). Optional by design: nothing is
  /// requested in demo mode or while the server is unreachable, and every failure leaves the
  /// shelf hidden. Only failures the server does not give on purpose (see
  /// MoreLikeThis.isExpectedHide) are logged.
  private func loadSimilar() async {
    similar = []
    guard !appState.isDemoMode, !appState.isServerUnavailable else { return }
    let result: Result<ItemsResponse, Error>
    do {
      result = .success(try await appState.api.similar(id: itemID))
    } catch {
      result = .failure(error)
    }
    // The task is keyed on itemID: if the page moved on while this was in flight, its answer
    // belongs to a title no longer shown.
    guard !Task.isCancelled else { return }
    switch MoreLikeThis.outcome(result) {
    case .shelf(let items):
      similar = items
    case .hidden:
      similar = []
      if case .failure(let error) = result, !MoreLikeThis.isExpectedHide(error) {
        dlog.warn(.network, "more like this for \(itemID) hidden — \(error.localizedDescription)")
      }
    }
  }

  private func startDownload() async {
    guard !isStartingDownload else { return }
    isStartingDownload = true
    defer { isStartingDownload = false }

    do {
      // Get playback info to get the video URL
      let info = try await appState.playbackThroughCurrentAddress(id: itemID).info
      // The download URL is session-scoped (`/playback/{id}/stream`), so the session must
      // outlive the transfer. This used to stop it right here, on the premise that "the
      // download itself doesn't use it" — which was false, and made every download 404.
      // Ownership of the release now belongs to DownloadManager, which knows when the
      // transfer actually ends (success, failure, or cancel).
      //
      // Prefer streamUrl: it serves the original file. hlsMasterUrl is a PLAYLIST, so
      // downloading it would save a few hundred bytes of m3u8 text as the .mp4.
      guard let videoURL = info.streamUrl else {
        self.downloadError = info.hlsMasterUrl != nil
          ? "This video has to be converted to play, so it can't be downloaded yet."
          : "No playable URL available for download."
        if let sid = info.resolvedSessionID {
          await appState.api.stopPlayback(sessionID: sid)
        }
        return
      }

      // Get poster URL if available
      var posterURL: URL? = nil
      if let posterId = detail?.images?.poster?.id {
        posterURL = appState.api.imageURL(id: posterId, width: 400)
      }

      // FR-262: capture the title's level with the download, so the Downloads tab can gate
      // it with no server in reach. The server's level from this screen's detail response
      // wins; the local catalog is the fallback; nil (neither knows) is stored as unknown,
      // which fails closed on restricted profiles until DownloadManager.refreshAgeLevels
      // resolves it. DownloadManager.resolveAgeLevel owns that choice.
      let ageLevel = await downloadManager.resolveAgeLevel(
        itemId: itemID, serverLevel: detail?.ageLevel)
      downloadManager.startDownload(
        itemId: itemID,
        title: detail?.downloadTitle ?? shownTitle,
        year: detail?.year,
        videoURL: videoURL,
        posterURL: posterURL,
        token: appState.sessionToken,
        durationSeconds: detail?.durationSeconds ?? 0,
        ageLevel: ageLevel,
        playbackSessionID: info.resolvedSessionID
      )
    } catch {
      let message = (error as? APIError)?.userMessage
        ?? error.localizedDescription
      self.downloadError = message
    }
  }
}

// MARK: - Metadata Fixer Sheet

#if !os(tvOS)
private struct MetadataFixerSheet: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss

  let title: String
  let itemID: String
  let initialQuery: String
  let onApplied: () -> Void

  @State private var searchQuery: String
  @State private var results: [TMDbCandidate] = []
  @State private var isSearching = false
  @State private var isApplying = false
  @State private var error: String?
  @State private var applied = false

  init(title: String, itemID: String, initialQuery: String, onApplied: @escaping () -> Void) {
    self.title = title
    self.itemID = itemID
    self.initialQuery = initialQuery
    self.onApplied = onApplied
    _searchQuery = State(initialValue: initialQuery)
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          TextField("Search TMDb...", text: $searchQuery)
            .onSubmit { Task { await search() } }
            .foregroundStyle(.white)
        }
        .listRowBackground(Color.dsSurfaceHigh)

        if isSearching {
          HStack {
            Spacer()
            ProgressView("Searching").tint(.white)
            Spacer()
          }
          .listRowBackground(Color.dsSurface)
        } else {
          ForEach(results) { candidate in
            Button {
              Task { await apply(candidate) }
            } label: {
              HStack(spacing: .dsSpaceMD) {
                AsyncImage(url: candidate.posterURL) { img in
                  img.resizable().scaledToFill()
                    .frame(width: 50, height: 75, alignment: .top)
                } placeholder: {
                  Color.dsSurfaceRaised
                }
                .frame(width: 50, height: 75)
                .clipShape(RoundedRectangle(cornerRadius: .dsRadiusThumb))
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: .dsSpaceXS) {
                  Text(candidate.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                  if let year = candidate.year {
                    Text(String(year))
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  if let overview = candidate.overview, !overview.isEmpty {
                    Text(overview)
                      .font(.caption)
                      .foregroundStyle(.secondary)
                      .lineLimit(3)
                  }
                }
              }
            }
            .buttonStyle(.plain)
            .disabled(isApplying)
            .listRowBackground(Color.dsSurfaceHigh)
          }
        }

        if let error {
          Text(error)
            .foregroundStyle(Color.dsError)
            .font(.caption)
            .listRowBackground(Color.dsSurface)
        }
        if applied {
          Text("Metadata updated! Pull to refresh.")
            .foregroundStyle(Color.dsSuccess)
            .font(.caption)
            .listRowBackground(Color.dsSurface)
        }
      }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Search") { Task { await search() } }
            .disabled(isSearching)
        }
      }
      .task { await search() }
      .scrollContentBackground(.hidden)
      .background(Color.dsBackground)
    }
  }

  private func search() async {
    guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    isSearching = true
    error = nil
    defer { isSearching = false }
    do {
      let resp = try await appState.api.tmdbSearch(itemId: itemID, query: searchQuery)
      results = resp.results
    } catch {
      self.error = (error as? APIError)?.userMessage ?? "Search failed."
    }
  }

  private func apply(_ candidate: TMDbCandidate) async {
    isApplying = true
    defer { isApplying = false }
    do {
      try await appState.api.tmdbFix(itemId: itemID, tmdbId: candidate.tmdbId, type: candidate.type)
      applied = true
      onApplied()
      dismiss()
    } catch {
      self.error = (error as? APIError)?.userMessage ?? "Failed to apply."
    }
  }
}
#endif

// MARK: - Metadata Pill

#if !os(tvOS)
private enum PillMetrics {
  static let horizontal: CGFloat = 10
  static let vertical: CGFloat = 5
}

private extension Font {
  static var itemDetailPill: Font {
    .caption.weight(.medium)
  }
}

private struct MetadataPill: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.itemDetailPill)
      .foregroundStyle(.white.opacity(0.85))
      .padding(.horizontal, PillMetrics.horizontal)
      .padding(.vertical, PillMetrics.vertical)
      .background(Color.dsSurfaceRaised)
      .clipShape(Capsule())
  }
}

/// Accent-outlined pill for media quality/format badges (4K, HEVC, 5.1, Atmos-ready).
/// Visually distinct from the neutral MetadataPill so format capability reads at a glance.
private struct QualityBadge: View {
  let text: String

  private static var font: Font { .caption2.weight(.bold) }
  private static let horizontalPadding: CGFloat = 9
  private static let verticalPadding: CGFloat = .dsSpaceXS

  var body: some View {
    Text(text)
      .font(Self.font)
      .foregroundStyle(Color.dsAccent)
      .padding(.horizontal, Self.horizontalPadding)
      .padding(.vertical, Self.verticalPadding)
      .overlay(Capsule().stroke(Color.dsAccent.opacity(0.6), lineWidth: 1))
      .clipShape(Capsule())
  }
}
#endif

// MARK: - Player Sheet

private struct PlayerSheet: View {
  /// The "Playback failed" screen's Retry and Dismiss; `dsPrimaryButton` draws the focus look,
  /// this binds it.
  @FocusState private var loadFailureFocus: LoadFailureControl?
  private enum LoadFailureControl: Hashable { case retry, dismiss }
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.theme) private var theme
  let itemID: String
  let title: String
  var itemYear: Int? = nil
  var episodeLine: String? = nil
  /// Lock-screen / Control Center artwork (FR-058): the title's images, resolved through
  /// APIClient.nowPlayingArtworkURL, the one artwork rule.
  var artworkImages: ItemDetail.Images? = nil
  var artworkVersion: Int? = nil
  var forceFromBeginning: Bool = false
  var nextEpisode: ItemSummary? = nil
  var onPlayNextEpisode: (() -> Void)? = nil
  var onGoToShow: (() -> Void)? = nil

  @State private var playbackURL: URL?
  /// The API base `playbackURL` was resolved through. The server builds stream URLs from the
  /// address a request arrived on, so a reconnect to a different base strands the stream
  /// (TASK-991).
  @State private var streamResolvedThrough: URL?
  /// The last load failed on the network, so the next reconnect retries it (TASK-991).
  @State private var loadFailedOnConnection = false
  /// The open stream stopped mid-playback on a network failure, so the network returning
  /// retries it even at the same address (TASK-1008, FR-052).
  @State private var playbackFailedOnConnection = false
  /// The one in-flight stream rebuild, whichever signal started it (TASK-991).
  @State private var recovery = StreamRecovery()
  /// Server playback session backing `playbackURL`, so it can be released when the sheet
  /// closes or when a re-fetch supersedes it. Nothing released these before: each play,
  /// each retry, and every subtitle-offset nudge opened a fresh transcode that lived on
  /// until the server's idle reaper.
  @State private var activeSessionID: String?
  @State private var error: String?
  @State private var resumePosition: Double = 0
  // Full runtime handed to the player so its scrubber is correct even while the HLS
  // transcode is still generating (a live-window playlist under-reports duration).
  // From the playback response's durationSeconds, falling back to the item's own.
  @State private var playbackDuration: Double = 0
  @State private var isOffline: Bool = false
  /// The poster saved with the download being played, so its artwork shows offline
  /// (TASK-1011). Nil when streaming.
  @State private var downloadedPoster: URL?
  /// The profile that opened the local file (FR-233). Every offline position save names it,
  /// so a profile change while the player is up cannot hand the save to someone else.
  @State private var offlineProfileID: String = ""
  /// The profile active when playback started, online or offline (FR-233). Every progress
  /// save passes it, so a save after a switch or a delete elsewhere is dropped rather than
  /// filed under whoever is active by then.
  @State private var playbackProfileID: String?
  @State private var chapters: [Chapter] = []
  // TASK-828: semantic subtitle metadata (full/forced/image + autoEnable) from the
  // playback response, handed to the player so it can auto-enable the forced
  // translation track and label the picker correctly.
  @State private var subtitles: [Subtitle] = []
  @State private var subtitleOffset: Double = 0
  @State private var subtitleOffsetRestartTask: Task<Void, Never>? = nil
  /// The stream re-fetch started by a Retry, held so closing the player cancels it (TASK-991).
  @State private var retryTask: Task<Void, Never>?

  // Progress sync debouncing
  @State private var lastSyncTime: Date = .distantPast
  @State private var lastSyncedPosition: Int = 0
  /// The most recent position reported by the player (~every 0.5s), NOT gated by the sync
  /// throttle. This is what the dismiss and background-flush paths must persist —
  /// `lastSyncedPosition` is only the last value that survived throttling. See TASK-838.
  @State private var livePosition: Int = 0
  @State private var lastKnownDuration: Int = 0
  private let syncInterval: TimeInterval = 10  // Sync at most every 10 seconds
  private let seekThreshold: Int = 15  // Or if position changes by 15+ seconds (seek)
  // TASK-719: when a mid-playback failure forces a stream refresh, carry the
  // last-known position/duration across start()'s reset so (a) the refreshed
  // stream resumes where the user was rather than the up-to-10s-stale server
  // position, and (b) an immediate dismiss after recovery still flushes progress
  // instead of being suppressed by the 0/0 guard.
  @State private var resumeOverrideSeconds: Int = 0
  /// Seconds between the HLS playlist's timeline and real media time.
  ///
  /// Non-zero only when the server started this transcode mid-file at our request; the
  /// playlist always starts at 0 regardless, so every position reported by the player must
  /// have this added before it is stored or displayed.
  @State private var playlistTimeOffset: Double = 0
  @State private var resumeOverrideDuration: Int = 0

  // Autoplay next episode
  @State private var showNextEpisodeOverlay: Bool = false
  @State private var nextEpisodeCountdown: Int = 5
  @State private var countdownTask: Task<Void, Never>?

  var body: some View {
    ZStack {
      // Video letterbox: black on every theme by design, not a theme ground.
      Color.black.ignoresSafeArea()

      if let url = playbackURL {
        GestureVideoPlayer(
          url: url,
          title: title,
          resumePosition: resumePosition,
          serverDuration: playbackDuration,
          chapters: chapters,
          subtitles: subtitles,
          itemID: itemID,
          itemTitle: title,
          itemYear: itemYear,
          episodeLine: episodeLine,
          artworkURL: appState.api.nowPlayingArtworkURL(
            images: artworkImages, version: artworkVersion, downloadedPoster: downloadedPoster),
          trickplayBaseURL: isOffline ? nil : appState.api.trickplayBaseURL(itemID: itemID),
          authToken: appState.sessionToken,
          usesTunnelCookie: appState.api.usesTunnelCookie,
          onDismiss: {
            // Guard: if user dismissed before video started or position/duration are
            // unknown, skip setProgress entirely — must not overwrite real saved progress
            // with 0/0 on instant dismiss (P2-3).
            // TASK-838: persist the LIVE position, not the throttled one. Falls back to
            // lastSyncedPosition if the player never reported a tick, so the "watched under
            // ~5s → write nothing" behaviour below is preserved exactly.
            let exitPosition = livePosition > 0 ? livePosition : lastSyncedPosition
            guard exitPosition > 0 && lastKnownDuration > 0 else {
              dismiss()
              return
            }
            if isOffline {
              // Persist final position locally for resume-on-reopen
              DownloadManager.shared.updateResumePosition(
                itemId: itemID,
                positionSeconds: exitPosition,
                profileID: offlineProfileID
              )
            }
            // Route through appState.recordProgress so LocalStore is updated (TASK-361).
            // Task is unavoidable here since onDismiss is a sync closure.
            let positionAtDismiss = exitPosition
            let durationAtDismiss = lastKnownDuration
            Task {
              await appState.recordProgress(
                itemId: itemID,
                positionSeconds: positionAtDismiss,
                durationSeconds: durationAtDismiss,
                asProfile: playbackProfileID
              )
            }
            dismiss()
          },
          onProgressUpdate: { position, duration in
            // Map PLAYLIST time back to MEDIA time.
            //
            // When the server starts a transcode mid-file (?start=), the resulting HLS
            // timeline still begins at 0 — so the player reports 0 at the moment playback
            // begins 45 minutes into the film. Recording that verbatim would overwrite a
            // good resume point with a near-zero one and report a finished film as
            // unwatched. Everything downstream of this closure deals in media time.
            let positionInt = Int(position) + Int(playlistTimeOffset)
            let durationInt = Int(duration) + Int(playlistTimeOffset)
            guard durationInt > 0 else { return }
            lastKnownDuration = durationInt

            // Record the LIVE position on every tick (~0.5s), before the throttle below.
            // `lastSyncedPosition` only advances when the throttle lets a sync through
            // (10s elapsed, 15s seek delta, or first sync), so using it at dismiss threw
            // away up to 10 seconds of watched content on every exit — and, near the end
            // of a title, could flip the 90s-remaining finish rule on a stale value so a
            // finished item was recorded as unfinished. The player has the true position
            // the whole time; this just stops discarding it.
            livePosition = positionInt

            let now = Date()
            let timeSinceLastSync = now.timeIntervalSince(lastSyncTime)
            let positionDelta = abs(positionInt - lastSyncedPosition)

            // Fire an immediate first sync if we haven't synced yet and playback
            // has progressed past 5 seconds — covers fast-exit before the 10s timer fires.
            let isFirstSync = lastSyncedPosition == 0 && positionInt > 5

            // Only sync if: enough time has passed OR user seeked significantly OR first sync
            guard timeSinceLastSync >= syncInterval || positionDelta >= seekThreshold || isFirstSync else {
              return
            }

            lastSyncTime = now
            lastSyncedPosition = positionInt

            if isOffline {
              // Persist position locally for resume-on-reopen
              DownloadManager.shared.updateResumePosition(
                itemId: itemID,
                positionSeconds: positionInt,
                profileID: offlineProfileID
              )
            }
            // Route through appState.recordProgress so LocalStore is updated (TASK-361).
            Task {
              await appState.recordProgress(
                itemId: itemID,
                positionSeconds: positionInt,
                durationSeconds: durationInt,
                asProfile: playbackProfileID
              )
            }
          },
          onPlaybackFailed: {
            // Reset and re-fetch a fresh playback URL. Handles stale HLS sessions
            // (e.g. server restart clears in-memory sessions, causing 404 on stream).
            retryPlayback()
          },
          onPlaybackError: { failedOnNetwork in
            // Sticky for this stream: AVPlayer can report one drop twice (failedToPlayToEnd,
            // then the item's .failed status with no underlying error), and the second report
            // must not clear the first. start() resets it for the next stream.
            if failedOnNetwork { playbackFailedOnConnection = true }
            // TASK-991: the player can notice the drop before the app notices the address
            // change. Re-resolve now instead of leaving the error up until a reconnect signal.
            reresolveStreamIfNeeded(.playbackFailed(onNetwork: failedOnNetwork))
          },
          onPlaybackFinished: {
            guard nextEpisode != nil, onPlayNextEpisode != nil else { return }
            showNextEpisodeOverlay = true
            nextEpisodeCountdown = 5
            countdownTask?.cancel()
            countdownTask = Task { @MainActor in
              for remaining in stride(from: 5, through: 0, by: -1) {
                guard !Task.isCancelled else { return }
                nextEpisodeCountdown = remaining
                if remaining == 0 {
                  showNextEpisodeOverlay = false
                  onPlayNextEpisode?()
                  dismiss()
                  return
                }
                do {
                  try await Task.sleep(for: .seconds(1))
                } catch {
                  return // Task cancelled — don't fire onPlayNextEpisode
                }
              }
            }
          },
          onSubtitleOffsetChange: { offset in
            subtitleOffset = offset
            subtitleOffsetRestartTask?.cancel()
            subtitleOffsetRestartTask = Task {
              try? await Task.sleep(for: .milliseconds(500))
              guard !Task.isCancelled else { return }
              // TASK-722: the stream is rebuilt with the new subtitle offset. Carry the
              // live position across the restart so playback resumes where the user was,
              // not at the up-to-10s-stale server heartbeat position.
              snapshotResumePoint()
              playbackURL = nil
              await start()
            }
          },
          onGoToShow: onGoToShow,
          blockDpadSeek: showNextEpisodeOverlay,
          reconnecting: recovery.isRecovering
        )
        .ignoresSafeArea()

        if showNextEpisodeOverlay, let next = nextEpisode {
          nextEpisodeOverlay(next: next)
        }
      } else if let error {
        VStack(spacing: .dsSpaceXL) {
          DSContentUnavailable(
            title: "Playback failed",
            systemImage: "exclamationmark.triangle",
            description: error
          )
            .foregroundStyle(.white)
          // FR-052: the user can retry a load that failed, not only leave (TASK-991).
          HStack(spacing: .dsSpaceMD) {
            if GestureVideoPlayer.retryCanHelp(error) {
              Button("Retry") { retryPlayback() }
                .dsPrimaryButton(.card, minWidth: 200)
                .focused($loadFailureFocus, equals: .retry)
            }
            Button("Dismiss") { dismiss() }
              .dsPrimaryButton(.card, minWidth: 200)
              .focused($loadFailureFocus, equals: .dismiss)
          }
        }
      } else {
        VStack(spacing: .dsSpaceXL) {
          ProgressView(recovery.isRecovering ? StreamRecovery.reconnectingLabel : "Loading video")
            .tint(.white)
          Button("Cancel") { dismiss() }
            .foregroundStyle(.white.opacity(0.7))
        }
      }
    }
    // Keyed on itemID, not bare .task. On autoplay-next-episode this view is reused with a
    // NEW itemID; an unkeyed .task does not re-fire, so start() never ran again and the
    // trackers it resets — livePosition in particular — still held the PREVIOUS episode's
    // position. That value could then be written against the new episode. The two sibling
    // .task modifiers in this file are already keyed this way.
    .task(id: itemID) { await start() }
    // TASK-991 (FR-052, M5): leaving the house mid-episode moves the app from the LAN to the
    // WAN address, but the open stream still points at the LAN host and AVPlayer stalls on
    // segments it can no longer reach. Re-resolve through the new address and resume in place.
    // A load that failed on the network is retried the same way once the network is back.
    .onReceive(NotificationCenter.default.publisher(for: .networkDidReconnect)) { _ in
      reresolveStreamIfNeeded(.networkReturned)
    }
    // TASK-1008: the server coming back at the SAME address posts no networkDidReconnect (that
    // fires on an address switch or the device going offline and back). The heartbeat or the
    // background retry clears serverUnreachable instead, so that is the other "network is back".
    .onChange(of: appState.serverUnreachable) { wasUnreachable, isUnreachable in
      if wasUnreachable && !isUnreachable { reresolveStreamIfNeeded(.networkReturned) }
    }
    .onDisappear {
      // FIX-12: Cancel countdown when player is dismissed via system back gesture or swipe-to-dismiss.
      // Without this, the Task continues running against a deallocated binding and fires
      // onPlayNextEpisode into a dismissed view, causing a navigation no-op and potential crash.
      countdownTask?.cancel()
      countdownTask = nil
      subtitleOffsetRestartTask?.cancel()
      subtitleOffsetRestartTask = nil
      retryTask?.cancel()
      retryTask = nil
      // TASK-991: a reconnect still probing must not rebuild a stream for a closed player.
      recovery.cancel()
      // Release the server's transcode session now that playback is over. Detached from
      // this view's lifetime on purpose: onDisappear is synchronous and the view is going
      // away, so the request must outlive it. Best-effort — the idle reaper remains the
      // backstop if the app is killed before this lands.
      if let sid = activeSessionID {
        activeSessionID = nil
        let api = appState.api
        Task.detached { await api.stopPlayback(sessionID: sid) }
      }
    }
    .onChange(of: scenePhase) { _, newPhase in
      // TASK-270: flush pending progress when app goes to background so force-kill
      // doesn't lose the last known position.
      // TASK-838: same live-position fix as onDismiss. Using the throttled value here
      // undercut the very force-kill protection this flush was added for — it saved a
      // position up to 10s stale at the moment the app was about to be killed.
      if newPhase == .background, max(livePosition, lastSyncedPosition) > 0, lastKnownDuration > 0 {
        let pos = max(livePosition, lastSyncedPosition)
        let dur = lastKnownDuration
        if isOffline {
          DownloadManager.shared.updateResumePosition(itemId: itemID, positionSeconds: pos, profileID: offlineProfileID)
        }
        // TASK-719 / TASK-270: flush progress when backgrounding so a force-kill
        // doesn't lose position. recordProgress writes LocalStore first (the
        // durability guarantee) and then fires the network sync. Wrap in a UIKit
        // background-task assertion so iOS grants extra runtime to finish the local
        // write + sync before suspending, rather than killing us mid-flush.
        let itemSnapshot = itemID
        Task { @MainActor in
          let bgID = UIApplication.shared.beginBackgroundTask(withName: "FlushProgress")
          await appState.recordProgress(itemId: itemSnapshot, positionSeconds: pos, durationSeconds: dur,
                                       asProfile: playbackProfileID)
          if bgID != .invalid { UIApplication.shared.endBackgroundTask(bgID) }
        }
      }
    }
  }

  @ViewBuilder
  private func nextEpisodeOverlay(next: ItemSummary) -> some View {
    #if os(tvOS)
    _NextEpisodeOverlayView(
      next: next,
      countdown: nextEpisodeCountdown,
      onPlayNow: {
        countdownTask?.cancel()
        showNextEpisodeOverlay = false
        onPlayNextEpisode?()
        dismiss()
      },
      onStay: {
        countdownTask?.cancel()
        showNextEpisodeOverlay = false
      }
    )
    #else
    VStack(spacing: .dsSpaceXL) {
      Spacer()
      VStack(spacing: .dsSpaceMD) {
        Text("Up Next")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.white.opacity(0.7))
          .textCase(.uppercase)
        Text(next.title)
          .font(.title3.weight(.semibold))
          .foregroundStyle(.white)
          .multilineTextAlignment(.center)
          .lineLimit(2)
        Text("Playing in \(nextEpisodeCountdown)s")
          .font(.subheadline)
          .foregroundStyle(.white.opacity(0.7))
          .monospacedDigit()
        HStack(spacing: .dsSpaceLG) {
          Button {
            countdownTask?.cancel()
            showNextEpisodeOverlay = false
            onPlayNextEpisode?()
            dismiss()
          } label: {
            Text("Play Now")
          }
          .dsPrimaryButton(.pill)
          Button {
            countdownTask?.cancel()
            showNextEpisodeOverlay = false
          } label: {
            Text("Cancel")
              .font(.headline)
              .foregroundStyle(.white)
              .padding(.horizontal, .dsSpaceXXL)
              .padding(.vertical, 10)
              .background(Color.white.opacity(0.2), in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(28)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: theme.radiusLg))
      .padding(.horizontal, .dsSpaceXXXL)
      .padding(.bottom, .dsSpaceTitleSafe)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.black.opacity(0.45).ignoresSafeArea())
    .transition(.opacity)
    .animation(.easeInOut(duration: 0.25), value: showNextEpisodeOverlay)
    #endif
  }

  /// Releases the currently-tracked playback session, if any.
  ///
  /// Called before adopting a new one so a retry or a subtitle-offset restart doesn't
  /// strand the previous transcode. Awaited (unlike the teardown path) because the view
  /// is staying alive and a few hundred milliseconds before the replacement stream starts
  /// is cheaper than a stranded ffmpeg process on the NAS.
  private func releaseActiveSession() async {
    guard let sid = activeSessionID else { return }
    activeSessionID = nil
    await appState.api.stopPlayback(sessionID: sid)
  }

  /// `reconnectOnFailure` false: the caller has just re-resolved the address itself (a stream
  /// rebuild, TASK-991), so a failed request reports at once instead of probing a second time.
  ///
  /// A cancelled start() changes nothing on screen: the player closed, the item changed, or a
  /// rebuild hit its deadline and already showed its own message.
  private func start(reconnectOnFailure: Bool = true) async {
    // Reset state for retry — ensures stale duration/position from a prior attempt
    // can't suppress the final progress write on the next dismiss (TASK-401).
    lastKnownDuration = 0
    lastSyncedPosition = 0
    // Same reason as the two above (TASK-401): a live position left over from a previous
    // item or a previous attempt must not be written against this one.
    livePosition = 0
    // Same reason again: only the streaming path sets this, so a retry that falls through
    // to a downloaded file (or demo) would otherwise keep the PREVIOUS attempt's offset
    // and shift every recorded position by it.
    playlistTimeOffset = 0
    isOffline = false
    downloadedPoster = nil
    streamResolvedThrough = nil
    loadFailedOnConnection = false
    playbackFailedOnConnection = false
    playbackProfileID = await LocalStore.shared.activeScope.id

    // TASK-719: if a failure-recovery snapshot exists, seed the trackers so an
    // immediate dismiss after recovery still flushes (vs. the 0/0 guard eating it).
    // Consumed once — cleared after use so a later legitimate reset isn't overridden.
    if resumeOverrideSeconds > 0 && resumeOverrideDuration > 0 {
      lastSyncedPosition = resumeOverrideSeconds
      lastKnownDuration = resumeOverrideDuration
    }

    // Demo mode — play the bundled royalty-free sample video (Big Buck Bunny,
    // Blender Foundation, CC BY 3.0) instead of hitting the server.
    if appState.isDemoMode {
      if let demoURL = Bundle.main.url(forResource: "demo_video", withExtension: "mp4") {
        #if DEBUG
        resumePosition = forceFromBeginning ? 0 : Double(DemoData.uiTestSavedPosition)
        #endif
        playbackURL = demoURL
      } else {
        error = "Demo video not found."
      }
      return
    }

    // Check if we have a downloaded version first — one THIS profile may play (FR-262). A
    // download above the ceiling falls through to streaming, where the server refuses it.
    // A legacy download with no stored level is resolved from the catalog first, so a title
    // the profile is allowed is not refused just for predating FR-262.
    let downloads = DownloadManager.shared
    if downloads.getDownloadedItem(itemId: itemID) != nil,
       downloads.playableDownloadedItem(itemId: itemID) == nil {
      await downloads.refreshAgeLevels()
    }
    if let downloaded = downloads.playableDownloadedItem(itemId: itemID) {
      let localURL = URL(fileURLWithPath: downloaded.videoPath)
      if FileManager.default.fileExists(atPath: downloaded.videoPath) {
        isOffline = true
        downloadedPoster = downloaded.posterFileURL
        // FR-233: progress is the profile's. Saves go to the profile that opened the file.
        offlineProfileID = downloads.activeResumeProfileID
        resumePosition = openingPosition(
          saved: downloads.resumePosition(of: downloaded, profileID: offlineProfileID),
          duration: downloaded.durationSeconds)
        resumeOverrideSeconds = 0
        resumeOverrideDuration = 0
        playbackDuration = Double(downloaded.durationSeconds)
        playbackURL = localURL
        return
      }
    }

    // Fall back to streaming
    //
    // Ask the server to BEGIN the transcode at the position we intend to resume to.
    //
    // Transcodes start at zero and progress at roughly realtime, so resuming 45 minutes
    // into a film used to seek into a region the playlist did not contain yet — the
    // player simply stalled. Starting the transcode there instead means the stream opens
    // exactly where the user wants it, with no seek at all. Ignored by the server for
    // direct play and remux (already byte-range seekable), so this costs nothing for the
    // ~99% of this library that direct-plays.
    //
    // Only the retry / subtitle-restart / reconnect paths know a position before the
    // request; a cold open learns it from the response and is handled by the normal resume
    // path in play(_:resolvedThrough:).
    let requestedStart = Double(resumeOverrideSeconds)
    do {
      let (info, base) = try await appState.playbackThroughCurrentAddress(
        id: itemID, quality: appState.qualityCap, subtitleOffset: subtitleOffset,
        startSeconds: requestedStart)
      guard !Task.isCancelled else { return }
      await play(info, resolvedThrough: base)
    } catch APIError.converting {
      // Server is auto-normalizing this title (TASK-755). Show the informational
      // message; the server was reached, so don't treat it as a connection failure
      // or attempt a reconnect. The user can retry in a few minutes.
      self.error = APIError.converting.userMessage
      return
    } catch {
      // Cancellation surfaces here as a cancelled request; it is not a server failure.
      if Task.isCancelled { return }
      // TASK-848: route through handlePlaybackFailure so an expired/revoked token is
      // recognised as auth expiry rather than surfacing a generic "Playback Failed" whose
      // Retry re-fetches with the same dead token forever. It tears the session down
      // identically to handleConnectionFailure and reports whether auth was the cause.
      if appState.handlePlaybackFailure(error) {
        self.error = "Your session expired. Please sign in again."
        return
      }
      // The error the user sees is the LAST one: when the retry below fails, its reason
      // (e.g. the WAN address refusing) is the true one, not the LAN timeout that led to it
      // (TASK-991).
      var failure: Error = error
      // If this was a network failure and the server is a QuickConnect ID,
      // try re-resolving candidates (network context may have changed since login).
      if reconnectOnFailure, appState.serverUnreachable, await appState.reconnect() {
        do {
          // Same start position as the first attempt: this retry used to drop it, so a
          // mid-file transcode restarted from zero on the new address (TASK-991).
          let (info, base) = try await appState.playbackThroughCurrentAddress(
            id: itemID, quality: appState.qualityCap, subtitleOffset: subtitleOffset,
            startSeconds: requestedStart)
          guard !Task.isCancelled else { return }
          await play(info, resolvedThrough: base)
          appState.clearNetworkError()
          return
        } catch {
          if Task.isCancelled { return }
          appState.handleConnectionFailure(error)
          failure = error
        }
      }
      switch failure as? APIError {
      case .connection?, .network?: loadFailedOnConnection = true
      default: loadFailedOnConnection = false
      }
      guard !Task.isCancelled else { return }
      self.error = (failure as? APIError)?.userMessage ?? "Couldn't connect to server."
    }
  }

  /// Puts a resolved stream on screen. Shared by the first request and the post-reconnect
  /// retry so both honour the server's start offset (the retry used to skip it).
  private func play(_ info: PlaybackInfo, resolvedThrough base: URL) async {
    await releaseActiveSession()
    activeSessionID = info.resolvedSessionID
    guard let url = info.streamUrl ?? info.hlsMasterUrl else {
      error = "No playable URL."
      return
    }
    // If the server started the transcode at our requested offset, the stream already
    // BEGINS there — seeking again would jump an extra `startSeconds` into the film.
    let serverStart = info.startSeconds ?? 0
    playlistTimeOffset = serverStart
    if serverStart > 0 {
      resumePosition = 0
    } else {
      resumePosition = openingPosition(
        saved: info.resumePositionSeconds, duration: info.durationSeconds ?? 0)
    }
    resumeOverrideSeconds = 0
    resumeOverrideDuration = 0
    chapters = info.chapters ?? []
    subtitles = info.subtitles ?? []
    playbackDuration = Double(info.durationSeconds ?? 0)
    streamResolvedThrough = base
    playbackURL = url
  }

  /// Rebuilds the stream when StreamReresolution says the open one is stranded or failed on the
  /// network (TASK-991, TASK-1008). The one path for every trigger: the network returning, or
  /// the player failing on the network first. StreamRecovery runs one rebuild at a time, so a
  /// failure and a reconnect signal arriving together rebuild once.
  private func reresolveStreamIfNeeded(_ trigger: StreamRecovery.Trigger) {
    let needed = StreamReresolution.isNeeded(playing: playbackURL,
                                             resolvedThrough: streamResolvedThrough,
                                             currentBase: appState.api.baseURL,
                                             lastLoadFailedOnConnection: loadFailedOnConnection,
                                             playbackFailedOnConnection: playbackFailedOnConnection)
    recovery.begin(trigger, isNeeded: needed) { trigger in
      await rebuildStream(after: trigger)
    } onDeadline: {
      recoveryGaveUp()
    }
  }

  /// The rebuild ran out of time (StreamRecovery.overallDeadline). If the old stream is still
  /// up, the player's own error (the real cause) returns with Retry by itself once
  /// `isRecovering` drops. If the rebuild had already cleared it, nothing would say what went
  /// wrong, so the load-failure screen says it, with Retry. Either way the network returning
  /// still rebuilds the stream.
  private func recoveryGaveUp() {
    guard playbackURL == nil, error == nil else { return }
    loadFailedOnConnection = true
    error = StreamRecovery.gaveUpMessage
  }

  /// The user's Retry, from the player's failure screen or the load-failure screen (FR-052).
  /// Replaces any rebuild in flight, so the two never fetch side by side.
  private func retryPlayback() {
    recovery.cancel()
    // TASK-719: snapshot the position BEFORE start() wipes the sync trackers, so the retry
    // resumes where the user was and a quick dismiss afterward still records progress.
    snapshotResumePoint()
    playbackURL = nil
    error = nil
    retryTask?.cancel()
    retryTask = Task { await start() }
  }

  private func rebuildStream(after trigger: StreamRecovery.Trigger) async {
    if case .playbackFailed = trigger {
      // The network returning has already re-resolved the address; a failure has not. The
      // path monitor may be probing right now (the walk out of Wi-Fi range fires both), and
      // reconnect() refuses a second caller, so wait for that probe instead of racing it.
      // Its own probe timeouts end it; the cap only guards against a flag left stuck.
      var polls = 0
      while appState.isReconnecting, polls < 240, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        polls += 1
      }
      guard !Task.isCancelled else { return }
      let addressMoved = streamResolvedThrough.map {
        $0.absoluteString != appState.api.baseURL.absoluteString
      } ?? false
      // One probe of LAN, then the remote address, then QuickConnect. Nothing answers: stop.
      // The player's own error (the real cause) comes back with Retry, and the network-failure
      // flag stays set so the network returning still rebuilds the stream.
      if !addressMoved {
        guard await appState.reconnect() else { return }
      }
      guard !Task.isCancelled else { return }
    }
    loadFailedOnConnection = false
    playbackFailedOnConnection = false
    snapshotResumePoint()
    playbackURL = nil
    error = nil
    // One attempt: the address was re-resolved just above (or by the signal that started
    // this), so a failure here must not open a second probe inside the same reconnect.
    await start(reconnectOnFailure: false)
  }

  /// Carries the position across a stream rebuild so playback resumes where the user was
  /// (TASK-719, TASK-722, TASK-991). The live tick, not only the throttled sync value,
  /// which can be 10s stale (TASK-838).
  private func snapshotResumePoint() {
    let position = max(livePosition, lastSyncedPosition)
    if position > 0 && lastKnownDuration > 0 {
      resumeOverrideSeconds = position
      resumeOverrideDuration = lastKnownDuration
    }
  }

  private func openingPosition(saved: Int, duration: Int) -> Double {
    Double(PlaybackProgress.openingPosition(
      savedSeconds: saved, recoveredSeconds: resumeOverrideSeconds,
      fromBeginning: forceFromBeginning, durationSeconds: duration))
  }
}

/// Runs one stream rebuild at a time and decides which signals may start one (FR-052, M5,
/// TASK-991). The signals overlap: leaving the house can fail the player, flip the path
/// monitor and clear serverUnreachable within the same second, and each used to be able to
/// start its own rebuild.
///
/// Refuses a rebuild when one is already running, when StreamReresolution says none is needed,
/// for a failure that was not a network failure (that waits for the user's Retry), and for a
/// network failure within `failureWindow` of the last failure-started rebuild, so a stream that
/// fails again straight after a rebuild shows its error instead of looping. The network
/// returning is never refused by that window: it is new information.
///
/// Every rebuild has one hard overall deadline (`overallDeadline`). Its steps each carry their
/// own timeouts (waiting out a probe already running, reconnect()'s LAN/remote/QuickConnect
/// probe, the playback request), and chained they could hold "Reconnecting…" on screen for two
/// minutes. When the deadline passes the rebuild is cancelled and `onDeadline` runs, so the
/// user sees the real failure and Retry instead of a spinner.
@MainActor @Observable
final class StreamRecovery {
  enum Trigger: Equatable {
    /// The app reached the server again: an address switch, or the server answering again.
    case networkReturned
    /// The player put a failure on screen; `onNetwork` says whether the network caused it.
    case playbackFailed(onNetwork: Bool)
  }

  /// Shown by the player and the loading screen while a rebuild runs.
  static let reconnectingLabel = "Reconnecting…"
  /// The longest "Reconnecting…" stays on screen, from the first signal to a playing stream.
  static let overallDeadline: Duration = .seconds(20)
  /// Shown when the deadline passes with no stream on screen to carry the player's own error.
  static let gaveUpMessage = "Couldn't reconnect to the server. Check that your NAS is reachable, then try again."

  private(set) var isRecovering = false
  /// The running rebuild, if any. Exposed so tests can await it.
  @ObservationIgnored private(set) var task: Task<Void, Never>?
  /// The running rebuild's deadline timer. Exposed so tests can await it.
  @ObservationIgnored private(set) var deadlineTask: Task<Void, Never>?
  @ObservationIgnored private var lastFailureRecovery: Date?
  /// Bumped on every start, finish, deadline and cancel, so a rebuild or timer that ends late
  /// cannot clear the state of the one that replaced it.
  @ObservationIgnored private var generation = 0
  let failureWindow: TimeInterval
  let deadline: Duration

  init(failureWindow: TimeInterval = 30, deadline: Duration = StreamRecovery.overallDeadline) {
    self.failureWindow = failureWindow
    self.deadline = deadline
  }

  /// Starts `operation` unless a rule above refuses it. Returns whether it started.
  /// `onDeadline` runs if `deadline` passes first; the operation is cancelled at that moment
  /// and must not change the screen after it (check `Task.isCancelled` after each await).
  @discardableResult
  func begin(_ trigger: Trigger, isNeeded: Bool, now: Date = .now,
             operation: @escaping @MainActor (Trigger) async -> Void,
             onDeadline: (@MainActor () -> Void)? = nil) -> Bool {
    guard !isRecovering, isNeeded else { return false }
    if case .playbackFailed(let onNetwork) = trigger {
      guard onNetwork else { return false }
      if let last = lastFailureRecovery, now.timeIntervalSince(last) < failureWindow { return false }
      lastFailureRecovery = now
    }
    generation += 1
    let current = generation
    isRecovering = true
    task = Task { [weak self] in
      await operation(trigger)
      guard let self, self.generation == current else { return }
      self.finish()
    }
    let limit = deadline
    deadlineTask = Task { [weak self] in
      try? await Task.sleep(for: limit)
      guard !Task.isCancelled, let self, self.generation == current else { return }
      self.cancel()
      onDeadline?()
    }
    return true
  }

  /// Stops the running rebuild: the player closed, or the deadline passed.
  func cancel() {
    task?.cancel()
    finish()
  }

  private func finish() {
    deadlineTask?.cancel()
    deadlineTask = nil
    task = nil
    generation += 1
    isRecovering = false
  }
}

/// Whether an open player must re-resolve its stream after the app reconnects
/// (FR-052, M5, TASK-991).
///
/// Compared against the base URL the stream was RESOLVED THROUGH, not the stream's own host:
/// a server with an operator-set public URL hands out a stream host that never equals the
/// client's address, and comparing hosts would rebuild the stream on every reconnect.
enum StreamReresolution {
  ///
  /// `playbackFailedOnConnection` (TASK-1008): the open stream stopped mid-playback on a
  /// network failure. It is retried on any reconnect, the same address included; a local file
  /// never is.
  nonisolated static func isNeeded(playing: URL?, resolvedThrough: URL?, currentBase: URL,
                                   lastLoadFailedOnConnection: Bool,
                                   playbackFailedOnConnection: Bool = false) -> Bool {
    guard let playing else { return lastLoadFailedOnConnection }
    guard !playing.isFileURL else { return false }
    if playbackFailedOnConnection { return true }
    guard let resolvedThrough else { return false }
    return resolvedThrough.absoluteString != currentBase.absoluteString
  }

  /// Fetches through the current address and returns the reply with the address it came
  /// through (TASK-1009). The server builds stream URLs from the address a request arrived on,
  /// so a reply that was in flight while the app switched address names the old host. The
  /// reconnect for that switch has already been handled, with nothing yet on screen to rebuild,
  /// so the stale reply is released (`discard`) and the request repeated through the new
  /// address. An address that changes on every request stops after `maxAttempts`; the last
  /// reply is used with the address it came through, so a later reconnect still sees it stale.
  static func fetchThroughCurrentBase<Info>(
    currentBase: () -> URL,
    fetch: () async throws -> Info,
    discard: (Info) async -> Void,
    maxAttempts: Int = 3
  ) async throws -> (info: Info, base: URL) {
    var attempt = 1
    while true {
      let base = currentBase()
      let info = try await fetch()
      if currentBase().absoluteString == base.absoluteString || attempt >= maxAttempts {
        return (info, base)
      }
      await discard(info)
      attempt += 1
    }
  }
}

extension AppState {
  /// The one way to ask for playback info (TASK-1009): the player, its reconnect retry, a
  /// download and a download restart all need a stream URL on an address this device can
  /// still reach. A reply that came through an address no longer current is released and
  /// asked for again.
  func playbackThroughCurrentAddress(id: String, quality: String = "auto",
                                     subtitleOffset: Double = 0,
                                     startSeconds: Double = 0) async throws
    -> (info: PlaybackInfo, base: URL) {
    try await StreamReresolution.fetchThroughCurrentBase(
      currentBase: { api.baseURL },
      fetch: {
        try await api.playback(id: id, quality: quality, subtitleOffset: subtitleOffset,
                               startSeconds: startSeconds)
      },
      discard: { stale in
        if let sid = stale.resolvedSessionID { await api.stopPlayback(sessionID: sid) }
      })
  }
}

#if os(tvOS)
private struct _NextEpisodeOverlayView: View {
  @Environment(\.theme) private var theme
  let next: ItemSummary
  let countdown: Int
  let onPlayNow: () -> Void
  let onStay: () -> Void

  @Namespace private var ns
  @FocusState private var focused: OverlayButton?
  enum OverlayButton: Hashable { case playNow, stay }

  var body: some View {
    VStack(spacing: .dsSpaceXL) {
      Spacer()
      VStack(spacing: .dsSpaceMD) {
        Text("UP NEXT")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.white.opacity(0.7))
        Text(next.title)
          .font(.title3.weight(.semibold))
          .foregroundStyle(.white)
          .multilineTextAlignment(.center)
          .lineLimit(2)
        Text("Playing in \(countdown)s")
          .font(.subheadline)
          .foregroundStyle(.white.opacity(0.7))
          .monospacedDigit()
        HStack(spacing: .dsSpaceXXL) {
          Button(action: onPlayNow) {
            Text("Play Now")
          }
          .dsPrimaryButton(.pill)
          .focusEffectDisabled()
          .focused($focused, equals: .playNow)
          .prefersDefaultFocus(in: ns)

          Button(action: onStay) {
            Text("Stay")
              .font(.headline)
              .foregroundStyle(.white)
              .padding(.horizontal, 28)
              .padding(.vertical, 14)
              .background(Color.white.opacity(focused == .stay ? 0.3 : 0.18), in: Capsule())
          }
          .dsPlainButton()
          .focusEffectDisabled()
          .scaleEffect(focused == .stay ? 1.05 : 1.0)
          .animation(.easeInOut(duration: 0.15), value: focused)
          .focused($focused, equals: .stay)
        }
        .focusScope(ns)
      }
      .padding(28)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: theme.radiusLg))
      // 60 matches the title-safe inset used everywhere else on tvOS; 32 sat inside it.
      .padding(.horizontal, .dsSpaceTitleSafe)
      .padding(.bottom, .dsSpaceTitleSafe)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.black.opacity(0.45).ignoresSafeArea())
    .transition(.opacity)
    .animation(.easeInOut(duration: 0.25), value: countdown)
    .onAppear {
      // This overlay is a ZStack layer over the player, not a sheet/cover, so tvOS
      // does not automatically move focus into its focusScope — prefersDefaultFocus
      // alone won't fire. Claim focus explicitly so a Select press during the
      // countdown hits "Play Now" instead of falling through to the player beneath.
      DispatchQueue.main.async { focused = .playNow }
    }
    // Menu had the same fall-through problem as Select, with a worse outcome. Because
    // this is a ZStack sibling rather than a sheet, Menu was not intercepted here: it
    // reached the player and dismissed it, while showNextEpisodeOverlay stayed true and
    // the countdown task kept running — so it could still reach zero and fire
    // onPlayNextEpisode, auto-advancing to the next episode AFTER the user pressed Menu
    // to leave. Treating Menu as "Stay" cancels the countdown, which is what the user
    // meant: dismiss the prompt, do not start the next episode.
    .onExitCommand { onStay() }
  }
}
#endif
