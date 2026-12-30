import SwiftUI
import os.log

private let showLog = Logger(subsystem: "com.dsm.dsvideo", category: "TVShowDetail")

struct TVShowDetailView: View {
  let show: TVShow
  let library: Library
  var highlightEpisodeID: String? = nil
  var highlightSeason: Int? = nil

  var body: some View {
    #if os(tvOS)
    TVShowPageView(show: show, library: library,
                   highlightEpisodeID: highlightEpisodeID,
                   highlightSeason: highlightSeason)
    #else
    TVShowDetailScrollView(show: show, library: library,
                           highlightEpisodeID: highlightEpisodeID,
                           highlightSeason: highlightSeason)
    #endif
  }
}

// MARK: - Show resume point (shared by the tvOS and iOS show pages)

/// A resolved resume point: the owning season's full episode list plus the index to open at.
struct ShowResumeTarget: Identifiable, Hashable {
  let seasonNumber: Int
  let seasonIndex: Int
  let episodes: [ItemSummary]
  let index: Int
  /// true = an in-progress episode (Resume); false = the next unwatched one (Play).
  let isResume: Bool
  var id: String { episodes.indices.contains(index) ? episodes[index].id : "\(seasonNumber)-\(index)" }

  /// "Resume S2·E3" / "Play S1·E1".
  var label: String {
    let verb = isResume ? "Resume" : "Play"
    let number = episodes.indices.contains(index) ? (episodes[index].episodeNumber ?? (index + 1)) : (index + 1)
    return "\(verb) S\(seasonNumber)·E\(number)"
  }

  static func == (lhs: ShowResumeTarget, rhs: ShowResumeTarget) -> Bool { lhs.id == rhs.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// ONE home for "which episode does the show page's Resume/Play button open". Before TASK-1060
/// the scan loop existed twice (tvOS `resolveResumePoint`, iOS `resolveResume`) and the tvOS
/// copy had already drifted once (it lacked the S1·E1 fallback).
///
/// Walks seasons in order, fetching sequentially and stopping at the first season that holds an
/// in-progress episode (TASK-654: worst case a handful of calls, never 20 in parallel), capped
/// at `scanLimit` seasons. The pick itself is `PlaybackProgress.showResumePick` (thresholds:
/// FRD-001 FR-016): the latest in-progress episode resumes itself; otherwise the first unwatched
/// episode after the last finished one; otherwise (everything watched, or no progress data) the
/// first episode of the first non-empty season as Play. A season whose fetch fails is skipped.
/// Returns nil when cancelled (TASK-656: no state written on a dismissed view) or when no
/// scanned season has an episode.
@MainActor
enum ShowResumeResolver {
  static let scanLimit = 5

  static func resolve(show: TVShow, library: Library, seasons: [TVSeason],
                      appState: AppState) async -> ShowResumeTarget? {
    guard !seasons.isEmpty else { return nil }

    var results: [(season: TVSeason, episodes: [ItemSummary])] = []
    for s in seasons.prefix(scanLimit) {
      guard !Task.isCancelled else { return nil }
      if appState.isDemoMode {
        results.append((s, DemoData.episodes(for: show.id, season: s.seasonNumber)))
        continue
      }
      do {
        let resp = try await appState.api.tvShowEpisodes(
          showId: show.id, season: s.seasonNumber, libraryId: library.id)
        results.append((s, resp.items))
        let hasInProgress = resp.items.contains { ep in
          guard let prog = ep.progress, prog.durationSeconds > 0 else { return false }
          return PlaybackProgress.watchState(positionSeconds: prog.positionSeconds,
                                             durationSeconds: prog.durationSeconds) == .inProgress
        }
        if hasInProgress { break }
      } catch is CancellationError {
        return nil
      } catch {
        // Non-fatal: skip this season for resume detection.
        results.append((s, []))
      }
    }
    guard !Task.isCancelled else { return nil }

    func target(_ season: TVSeason, _ episodes: [ItemSummary], _ index: Int, _ isResume: Bool) -> ShowResumeTarget {
      let sIdx = seasons.firstIndex(where: { $0.seasonNumber == season.seasonNumber }) ?? 0
      return ShowResumeTarget(seasonNumber: season.seasonNumber, seasonIndex: sIdx,
                              episodes: episodes, index: index, isResume: isResume)
    }

    let flat = results.flatMap { entry in
      entry.episodes.indices.map { (season: entry.season, episodes: entry.episodes, idx: $0) }
    }
    let track = EpisodeVersions.oneVersionOfEach(flat.map { $0.episodes[$0.idx] }).map { flat[$0] }
    if let pick = PlaybackProgress.showResumePick(progress: track.map { $0.episodes[$0.idx].progress }) {
      let at = track[pick.index]
      return target(at.season, at.episodes, at.idx, pick.isResume)
    }
    if let first = results.first(where: { !$0.episodes.isEmpty }) {
      return target(first.season, first.episodes, 0, false)
    }
    return nil
  }
}

#if os(tvOS)
private struct TVShowPageView: View {
  @Environment(AppState.self) private var appState
  let show: TVShow
  let library: Library
  var highlightEpisodeID: String? = nil
  var highlightSeason: Int? = nil

  fileprivate enum Focus: Hashable {
    case resume
    case tab(Int)
    case card(Int)
    case more
    case fixInfo
    case retry
  }

  private struct EpisodeNav: Identifiable, Hashable {
    let seasonIndex: Int
    let index: Int
    var id: String { "\(seasonIndex)-\(index)" }
  }

  @State private var seasons: [TVSeason] = []
  @State private var showSummary: String?
  @State private var isLoading = false
  @State private var reloadRequested = false
  @State private var error: String?
  @State private var showMetadataFixer = false
  @State private var metadataFixApplied = false
  @State private var resume: ShowResumeTarget?
  @State private var resumeNav: ShowResumeTarget?
  @State private var episodeNav: EpisodeNav?
  @State private var selectedSeasonIndex: Int?
  @State private var userChoseSeason = false
  @State private var episodesBySeason: [Int: [ItemSummary]] = [:]
  @State private var loadingSeasons: Set<Int> = []
  @State private var seasonErrors: [Int: String] = [:]
  @FocusState private var focus: Focus?
  @Namespace private var pageNamespace

  private var selectedEpisodes: [ItemSummary]? {
    selectedSeasonIndex.flatMap { episodesBySeason[$0] }
  }

  private var entryIndex: Int {
    guard let seasonIndex = selectedSeasonIndex, let episodes = episodesBySeason[seasonIndex],
          !episodes.isEmpty else { return 0 }
    if let id = highlightEpisodeID, let match = episodes.firstIndex(where: { $0.id == id }) {
      return match
    }
    if let resume, resume.seasonIndex == seasonIndex {
      return min(resume.index, episodes.count - 1)
    }
    return 0
  }

  var body: some View {
    ZStack {
      backdrop
      content
    }
    .focusScope(pageNamespace)
    .task { await load() }
    .task(id: selectedSeasonIndex) {
      if let index = selectedSeasonIndex { await loadEpisodes(seasonIndex: index) }
    }
    .onChange(of: appState.profileContentVersion) { reloadForNewCeiling() }
    .navigationDestination(item: $resumeNav) { target in
      TVEpisodeDetailView(
        episodes: target.episodes,
        initialIndex: target.index,
        show: show,
        library: library,
        allSeasons: seasons,
        currentSeasonIndex: target.seasonIndex,
        autoPlay: true
      )
    }
    .navigationDestination(item: $episodeNav) { nav in
      if let episodes = episodesBySeason[nav.seasonIndex], episodes.indices.contains(nav.index) {
        TVEpisodeDetailView(
          episodes: episodes,
          initialIndex: nav.index,
          show: show,
          library: library,
          allSeasons: seasons,
          currentSeasonIndex: nav.seasonIndex,
          autoPlay: episodes[nav.index].id == highlightEpisodeID
        )
      }
    }
    .fullScreenCover(isPresented: $showMetadataFixer, onDismiss: {
      let shouldReload = metadataFixApplied
      metadataFixApplied = false
      if shouldReload {
        resetForReload()
        Task { await load() }
      }
    }) {
      TVShowMetadataFixerSheet(showId: show.id, initialQuery: show.title, onApplied: {
        metadataFixApplied = true
      })
      .environment(appState)
    }
  }

  private var backdrop: some View {
    TVArtworkBackdrop(art: backdropArt)
      .ignoresSafeArea()
  }

  private var backdropArt: TVBackdropArt {
    if appState.isDemoMode, let assetName = DemoData.posterAssetNames[show.id] {
      return .poster(.asset(assetName))
    }
    if let posterId = show.posterImageId {
      return .poster(.remote(appState.api.imageURL(id: posterId, width: 1000, version: show.metadataVersion)))
    }
    return .missing
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 0) {
      Spacer(minLength: 0)
      if isLoading && seasons.isEmpty {
        HStack {
          Spacer()
          ProgressView().scaleEffect(1.5)
          Spacer()
        }
        .padding(.bottom, .dsSpaceColossal)
      } else if let error {
        ErrorRetryView(title: "Couldn't load seasons", message: error) {
          Task { await load() }
        }
        .frame(maxWidth: .infinity)
      } else if seasons.isEmpty {
        emptyState
      } else {
        pageBody
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
  }

  private var emptyState: some View {
    VStack(spacing: .dsSpaceXXL) {
      DSContentUnavailable(
        title: "No Episodes Found",
        systemImage: "tv.slash",
        description: "This show's episodes couldn't be found on the server. They may have been moved or removed."
      )
      HStack(spacing: .dsSpaceXL) {
        Button {
          Task { await load() }
        } label: {
          Label("Retry", systemImage: "arrow.clockwise")
        }
        .dsTVControl()
        .focused($focus, equals: .retry)
        .prefersDefaultFocus(in: pageNamespace)

        fixInfoButton
      }
    }
    .frame(maxWidth: .infinity)
  }

  private var pageBody: some View {
    VStack(alignment: .leading, spacing: Self.groupSpacing) {
      header
      actionRow
      VStack(alignment: .leading, spacing: Self.itemSpacing) {
        if seasons.count > 1 { seasonTabs }
        shelf
      }
    }
  }

  private static let itemSpacing: CGFloat = 24
  private static let groupSpacing: CGFloat = 48

  private var header: some View {
    VStack(alignment: .leading, spacing: Self.itemSpacing) {
      titleBlock
      synopsis
    }
  }

  @ViewBuilder
  private var synopsis: some View {
    if let text = ShowSynopsis.text(showSummary) {
      Text(text)
        .font(.dsTVBodyLarge)
        .foregroundStyle(Color.dsTextPrimary.opacity(0.85))
        .lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: Self.synopsisWidth, alignment: .leading)
        .accessibilityIdentifier(A11y.ShowPage.synopsis)
    }
  }

  private static let synopsisWidth: CGFloat = 1100

  private var titleBlock: some View {
    VStack(alignment: .leading, spacing: Self.itemSpacing) {
      Text(show.title)
        .font(.dsTVLargeTitle)
        .foregroundStyle(Color.dsTextPrimary)
        .lineLimit(2)

      HStack(spacing: .dsSpaceMD) {
        if let year = show.year {
          Text(String(year))
        }
        if show.year != nil, show.seasonCount != nil {
          Circle()
            .fill(Color.dsTextMuted)
            .frame(width: 4, height: 4)
            .accessibilityHidden(true)
        }
        if let count = show.seasonCount {
          Text("\(count) season\(count == 1 ? "" : "s")")
        }
      }
      .font(.dsTVBody)
      .foregroundStyle(Color.dsTextPrimary.opacity(0.85))
    }
    .accessibilityElement(children: .combine)
  }

  private var actionRow: some View {
    HStack(spacing: Self.itemSpacing) {
      resumeSlot
      moreMenu
    }
  }

  private var moreMenu: some View {
    Menu {
      fixInfoAction
    } label: {
      Label("More", systemImage: "ellipsis")
    }
    .dsTVControl()
    .focused($focus, equals: .more)
    .onMoveCommand { direction in
      if direction == .down, selectedEpisodes != nil { focus = .card(entryIndex) }
    }
    .accessibilityIdentifier(A11y.ShowPage.moreButton)
    .accessibilityLabel("More")
    .accessibilityHint("Fix this show's information")
  }

  private var resumeSlot: some View {
    ZStack(alignment: .leading) {
      Color.clear.frame(width: 1, height: DSTVFocusLook.controlHeight)
      if let resume {
        Button {
          resumeNav = resume
        } label: {
          HStack(spacing: .dsSpaceSM) {
            Image(systemName: resume.isResume ? "play.fill" : "play.circle.fill")
            Text(resume.label)
          }
          .minimumScaleFactor(0.7)
          .lineLimit(1)
        }
        .dsPrimaryButton(minWidth: 260)
        .focusEffectDisabled()
        .focused($focus, equals: .resume)
        .prefersDefaultFocus(in: pageNamespace)
        .onMoveCommand { direction in
          if direction == .down, selectedEpisodes != nil { focus = .card(entryIndex) }
        }
        .accessibilityIdentifier(A11y.ShowPage.resumeButton)
        .accessibilityLabel(resume.label)
        .accessibilityHint(resume.isResume ? "Resumes the episode where you left off" : "Plays the next episode")
      }
    }
  }

  private var seasonTabs: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: Self.itemSpacing) {
          ForEach(seasons.identified) { item in
            let selected = item.id == selectedSeasonIndex
            Button {
              selectSeason(item.id)
            } label: {
              Text("Season \(item.value.seasonNumber)")
                .multilineTextAlignment(.center)
            }
            .dsTVControl(minWidth: 200, selected: selected)
            .focused($focus, equals: .tab(item.id))
            .id(item.id)
            .accessibilityIdentifier(A11y.ShowPage.seasonTab(item.id))
            .accessibilityLabel("Season \(item.value.seasonNumber), \(item.value.episodeCount) episode\(item.value.episodeCount == 1 ? "" : "s")")
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
        .padding(.vertical, DSTVFocusLook.focusHeadroom / 2)
      }
      .scrollClipDisabled()
      .onChange(of: selectedSeasonIndex) { _, index in
        if let index { proxy.scrollTo(index) }
      }
    }
  }

  @ViewBuilder
  private var shelf: some View {
    if let seasonIndex = selectedSeasonIndex {
      Group {
        if let episodes = episodesBySeason[seasonIndex] {
          if episodes.isEmpty {
            shelfMessage("No episodes in this season.", retry: false)
          } else {
            TVShowEpisodeShelf(
              episodes: episodes,
              entryIndex: entryIndex,
              focus: $focus,
              shelfOwnsFocus: { if case .card = focus { return true } else { return false } }(),
              resumeHasFocus: focus == .resume,
              open: { index in episodeNav = EpisodeNav(seasonIndex: seasonIndex, index: index) },
              moveUp: {
                if seasons.count > 1 { focus = .tab(seasonIndex) }
              }
            )
            .id(seasonIndex)
          }
        } else if let message = seasonErrors[seasonIndex] {
          shelfMessage(message, retry: true)
        } else {
          HStack {
            Spacer()
            ProgressView().scaleEffect(1.5)
            Spacer()
          }
          .frame(height: TVShowEpisodeShelf.height)
        }
      }
    } else {
      Color.clear.frame(height: TVShowEpisodeShelf.height)
    }
  }

  private func shelfMessage(_ text: String, retry: Bool) -> some View {
    HStack(spacing: .dsSpaceXL) {
      Text(text)
        .font(.dsTVBody)
        .foregroundStyle(Color.dsTextSecondary)
      if retry {
        Button {
          if let index = selectedSeasonIndex { Task { await loadEpisodes(seasonIndex: index) } }
        } label: {
          Label("Retry", systemImage: "arrow.clockwise")
        }
        .dsTVControl()
        .focused($focus, equals: .retry)
      }
    }
    .frame(maxWidth: .infinity, minHeight: TVShowEpisodeShelf.height, alignment: .leading)
  }

  private var fixInfoAction: some View {
    Button {
      showMetadataFixer = true
    } label: {
      Label(MetadataFixText.showAction, systemImage: "magnifyingglass")
    }
    .accessibilityIdentifier(A11y.ShowPage.fixInfoButton)
    .accessibilityHint("Search and correct this show's title, year and artwork")
  }

  private var fixInfoButton: some View {
    fixInfoAction
      .dsTVControl()
      .focused($focus, equals: .fixInfo)
  }

  private func selectSeason(_ index: Int) {
    guard seasons.indices.contains(index) else { return }
    userChoseSeason = true
    SeasonExpansionStore.setOnly(season: seasons[index].seasonNumber, showID: show.id)
    selectedSeasonIndex = index
  }

  private func chooseInitialSeason() {
    guard selectedSeasonIndex == nil else { return }
    selectedSeasonIndex = SeasonExpansionStore.initialSelectionIndex(
      showID: show.id, seasonNumbers: seasons.map(\.seasonNumber), highlightSeason: highlightSeason)
  }

  private func resetForReload() {
    seasons = []
    showSummary = nil
    resume = nil
    episodesBySeason = [:]
    seasonErrors = [:]
    selectedSeasonIndex = nil
    userChoseSeason = false
    error = nil
  }

  private func reloadForNewCeiling() {
    resetForReload()
    if isLoading { reloadRequested = true } else { Task { await load() } }
  }

  private func load() async {
    guard !isLoading else { return }
    if appState.isDemoMode {
      seasons = DemoData.seasons(for: show.id)
      showSummary = DemoData.showSummary(for: show.id)
      chooseInitialSeason()
      await resolveResumePoint()
      return
    }
    isLoading = true
    defer { isLoading = false }
    repeat {
      reloadRequested = false
      await loadOnce()
    } while reloadRequested && !Task.isCancelled
  }

  private func loadOnce() async {
    let version = appState.profileContentVersion
    do {
      let resp = try await appState.api.tvShowSeasons(showId: show.id, libraryId: library.id)
      guard version == appState.profileContentVersion else { reloadRequested = true; return }
      seasons = resp.seasons
      showSummary = resp.summary
      error = nil
      chooseInitialSeason()
      await resolveResumePoint()
    } catch {
      guard version == appState.profileContentVersion else { reloadRequested = true; return }
      appState.handleConnectionFailure(error)
      let msg = (error as? APIError)?.userMessage ?? "Unknown error."
      if seasons.isEmpty { self.error = msg }
    }
  }

  private func resolveResumePoint() async {
    let version = appState.profileContentVersion
    guard let target = await ShowResumeResolver.resolve(
        show: show, library: library, seasons: seasons, appState: appState) else { return }
    guard version == appState.profileContentVersion else { return }
    resume = target
    if episodesBySeason[target.seasonIndex] == nil {
      episodesBySeason[target.seasonIndex] = target.episodes
    }
    if !userChoseSeason, highlightSeason == nil,
       SeasonExpansionStore.storedSelection(showID: show.id) == nil {
      selectedSeasonIndex = target.seasonIndex
    }
    if !userChoseSeason { focus = .resume }
  }

  private func loadEpisodes(seasonIndex: Int) async {
    guard seasons.indices.contains(seasonIndex), episodesBySeason[seasonIndex] == nil else { return }
    let number = seasons[seasonIndex].seasonNumber
    if appState.isDemoMode {
      episodesBySeason[seasonIndex] = DemoData.episodes(for: show.id, season: number)
      return
    }
    guard !loadingSeasons.contains(seasonIndex) else { return }
    seasonErrors[seasonIndex] = nil
    loadingSeasons.insert(seasonIndex)
    defer { loadingSeasons.remove(seasonIndex) }
    var again = true
    while again && !Task.isCancelled {
      again = false
      let version = appState.profileContentVersion
      do {
        let resp = try await appState.api.tvShowEpisodes(
          showId: show.id, season: number, libraryId: library.id)
        guard version == appState.profileContentVersion else { again = true; continue }
        episodesBySeason[seasonIndex] = resp.items
      } catch is CancellationError {
        return
      } catch {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        guard version == appState.profileContentVersion else { again = true; continue }
        appState.handleConnectionFailure(error)
        seasonErrors[seasonIndex] = (error as? APIError)?.userMessage ?? "Failed to load episodes."
      }
    }
  }
}

private struct TVShowEpisodeShelf: View {
  let episodes: [ItemSummary]
  let entryIndex: Int
  var focus: FocusState<TVShowPageView.Focus?>.Binding
  let shelfOwnsFocus: Bool
  let resumeHasFocus: Bool
  let open: (Int) -> Void
  let moveUp: () -> Void

  static let height: CGFloat = TVShowEpisodeCard.height + DSTVFocusLook.focusHeadroom * 2

  private struct ScrollTarget: Hashable {
    let count: Int
    let entry: Int
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: .dsSpaceXL) {
          ForEach(episodes.identified) { item in
            Button {
              open(item.id)
            } label: {
              TVShowEpisodeCard(episode: item.value, fallbackNumber: item.id + 1)
            }
            .dsTVCard()
            .focused(focus, equals: .card(item.id))
            .onMoveCommand { direction in
              if direction == .up { moveUp() }
            }
            .id(item.id)
            .accessibilityIdentifier(A11y.ShowPage.episodeCard(item.id))
            .accessibilityLabel(EpisodeText.accessibilityLabel(for: item.value, fallbackNumber: item.id + 1))
          }
        }
        .padding(.vertical, DSTVFocusLook.focusHeadroom)
      }
      .scrollClipDisabled()
      .frame(height: Self.height)
      .task(id: ScrollTarget(count: episodes.count, entry: entryIndex)) {
        if !shelfOwnsFocus { proxy.scrollTo(entryIndex, anchor: .leading) }
      }
      .onChange(of: resumeHasFocus) { _, hasFocus in
        if hasFocus { proxy.scrollTo(entryIndex, anchor: .leading) }
      }
    }
  }
}

private struct TVShowEpisodeCard: View {
  @Environment(\.dsTVFocused) private var focused
  let episode: ItemSummary
  let fallbackNumber: Int

  static let width: CGFloat = 400
  static let artHeight: CGFloat = 225
  static let textHeight: CGFloat = 96
  static let height: CGFloat = artHeight + textHeight

  private var number: Int { episode.episodeNumber ?? fallbackNumber }
  private var indicator: PlaybackProgress.CardIndicator {
    PlaybackProgress.cardIndicator(for: episode.progress)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      art
      VStack(alignment: .leading, spacing: 6) {
        Text(TitleEdition.split(episode.title).title)
          .font(.dsTVLabel)
          .foregroundStyle(focused ? DSTVFocusLook.ink : Color.dsTextPrimary)
          .lineLimit(1)
        if let seconds = episode.durationSeconds, seconds > 0 {
          Text(RunLength.text(seconds: seconds))
            .font(.dsTVLabel)
            .foregroundStyle(focused ? DSTVFocusLook.ink.opacity(0.75) : Color.dsTextPrimary.opacity(0.85))
        }
      }
      .padding(.horizontal, .dsSpaceMD)
      .frame(width: Self.width, height: Self.textHeight, alignment: .leading)
      .background(focused ? DSTVFocusLook.platter : Color.dsSurfaceRaised)
    }
    .frame(width: Self.width, height: Self.height)
    .accessibilityElement(children: .ignore)
  }

  private var art: some View {
    Color.dsSurfaceHigh
      .frame(width: Self.width, height: Self.artHeight)
      .overlay { EpisodeArtwork(episode: episode, placeholderSize: 36) }
      .overlay(alignment: .topLeading) {
        Text("E\(number)")
          .font(.dsTVLabel.monospacedDigit())
          .foregroundStyle(Color.white)
          .padding(.horizontal, .dsSpaceSM)
          .padding(.vertical, 4)
          .background(Capsule().fill(Color.black.opacity(0.8)))
          .padding(.dsSpaceSM)
      }
      .overlay(alignment: .topTrailing) {
        if case .watchedBadge = indicator {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 32))
            .foregroundStyle(Color.dsSuccess)
            .background(Circle().fill(Color.white).padding(4))
            .padding(.dsSpaceSM)
        }
      }
      .editionBadge(for: episode.title, alignment: .bottomLeading)
      .overlay(alignment: .bottom) {
        if case .bar(let fraction) = indicator {
          Rectangle()
            .fill(Color.dsBackground.opacity(0.7))
            .frame(height: 8)
            .overlay(alignment: .leading) {
              Rectangle()
                .fill(Color.dsProgress)
                .frame(width: Self.width * fraction)
            }
        }
      }
      .clipped()
  }
}

// MARK: - tvOS Episode Detail (with next-episode support)

private struct TVEpisodeDetailView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss

  @State private var currentEpisodes: [ItemSummary]
  @State private var currentIndex: Int
  @State private var autoPlayCurrent: Bool
  let show: TVShow
  let library: Library
  let allSeasons: [TVSeason]
  @State private var currentSeasonIndex: Int
  @State private var nextSeasonEpisodes: [ItemSummary] = []
  @State private var isFetchingNextSeason = false

  // "Are you still watching?" state
  @State private var consecutiveEpisodesWatched: Int = 0
  @State private var showStillWatching: Bool = false
  @State private var stillWatchingCountdown: Int = 20
  @State private var stillWatchingTask: Task<Void, Never>? = nil
  // Pending next-episode advance — held until user confirms or timer fires
  @State private var pendingAdvance: (() -> Void)? = nil

  private let stillWatchingThreshold = 4

  init(episodes: [ItemSummary], initialIndex: Int, show: TVShow, library: Library,
       allSeasons: [TVSeason] = [], currentSeasonIndex: Int = 0, autoPlay: Bool = false) {
    self._currentEpisodes = State(initialValue: episodes)
    self._currentIndex = State(initialValue: initialIndex)
    self._autoPlayCurrent = State(initialValue: autoPlay)
    self.show = show
    self.library = library
    self.allSeasons = allSeasons
    self._currentSeasonIndex = State(initialValue: currentSeasonIndex)
  }

  private var current: ItemSummary? {
    guard !currentEpisodes.isEmpty else { return nil }
    return currentEpisodes[min(currentIndex, currentEpisodes.count - 1)]
  }

  private var next: EpisodeVersions.Next { EpisodeVersions.next(after: currentIndex, in: currentEpisodes) }
  private var hasNextInSeason: Bool { if case .episode = next { true } else { false } }
  private var nextSeasonStart: Int? { EpisodeVersions.first(in: nextSeasonEpisodes, sameVersionAs: current) }
  private var isAtSeasonBoundary: Bool {
    !currentEpisodes.isEmpty
      && next == .seasonEnd
      && currentSeasonIndex + 1 < allSeasons.count
  }
  private var isLastOfSeason: Bool {
    !currentEpisodes.isEmpty
      && next == .seasonEnd
      && currentSeasonIndex + 1 >= allSeasons.count
  }
  private var nextEpisode: ItemSummary? {
    if case .episode(let index) = next { return currentEpisodes[index] }
    if isAtSeasonBoundary, let start = nextSeasonStart { return nextSeasonEpisodes[start] }
    return nil
  }

  var body: some View {
    ZStack {
      if let current {
        ItemDetailView(
          itemID: current.id,
          fallbackTitle: current.title,
          autoPlay: autoPlayCurrent,
          nextEpisode: nextEpisode,
          onNextEpisode: nextEpisode != nil ? { advanceToNextEpisode() } : nil,
          onGoToShow: { dismiss() },
          isLastOfSeason: isLastOfSeason,
          seasonNumber: current.seasonNumber,
          episodeNumber: current.episodeNumber,
          showArtworkID: show.posterImageId
        )
        .id(current.id)
        .task(id: currentIndex) {
          guard isAtSeasonBoundary, !isFetchingNextSeason, nextSeasonEpisodes.isEmpty else { return }
          await fetchNextSeason()
        }
      }

      if showStillWatching {
        StillWatchingOverlay(
          countdown: stillWatchingCountdown,
          onYes: {
            stillWatchingTask?.cancel()
            showStillWatching = false
            consecutiveEpisodesWatched = 0
            pendingAdvance?()
            pendingAdvance = nil
          },
          onStop: {
            stillWatchingTask?.cancel()
            showStillWatching = false
            dismiss()
          }
        )
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.3), value: showStillWatching)
      }
    }
    .onDisappear {
      stillWatchingTask?.cancel()
    }
  }

  private func advanceToNextEpisode() {
    consecutiveEpisodesWatched += 1

    // TASK-690: The advance closure re-checks live state at execution time rather than
    // capturing isAtSeasonBoundary / nextSeasonEpisodes at creation time. This matters
    // when pendingAdvance is held during a StillWatching prompt and the user confirms
    // after the fetch state may have changed.
    let advance = {
      if case .episode(let index) = self.next {
        self.currentIndex = index
        self.autoPlayCurrent = true
      } else if self.isAtSeasonBoundary {
        if let start = self.nextSeasonStart {
          self.currentEpisodes = self.nextSeasonEpisodes
          self.nextSeasonEpisodes = []
          self.currentSeasonIndex += 1
          self.currentIndex = start
          self.autoPlayCurrent = true
        } else {
          // TASK-690: nextSeasonEpisodes empty at advance time — retry fetch.
          // If the retry also fails, fetchNextSeason logs and leaves nextSeasonEpisodes
          // empty, which means the advance is a no-op rather than a blank screen.
          Task { @MainActor in
            await self.fetchNextSeason()
            if let start = self.nextSeasonStart {
              self.currentEpisodes = self.nextSeasonEpisodes
              self.nextSeasonEpisodes = []
              self.currentSeasonIndex += 1
              self.currentIndex = start
              self.autoPlayCurrent = true
            }
            // If still empty after retry, silently stay on current episode — the
            // ItemDetailView remains visible rather than showing a blank screen.
          }
        }
      }
    }

    guard consecutiveEpisodesWatched >= stillWatchingThreshold else {
      advance()
      return
    }

    // Hit the threshold — pause and ask
    pendingAdvance = advance
    stillWatchingCountdown = 20
    showStillWatching = true
    stillWatchingTask?.cancel()
    stillWatchingTask = Task { @MainActor in
      for remaining in stride(from: 20, through: 0, by: -1) {
        guard !Task.isCancelled else { return }
        stillWatchingCountdown = remaining
        if remaining == 0 {
          showStillWatching = false
          pendingAdvance = nil
          dismiss()
          return
        }
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
      }
    }
  }

  private func fetchNextSeason() async {
    guard isAtSeasonBoundary, !isFetchingNextSeason, nextSeasonEpisodes.isEmpty else { return }
    let nextSeasonNumber = allSeasons[currentSeasonIndex + 1].seasonNumber
    isFetchingNextSeason = true
    defer { isFetchingNextSeason = false }
    do {
      let resp = try await appState.api.tvShowEpisodes(
        showId: show.id, season: nextSeasonNumber, libraryId: library.id)
      nextSeasonEpisodes = resp.items
    } catch {
      showLog.error("fetchNextSeason failed for show \(show.id) season \(allSeasons[currentSeasonIndex + 1].seasonNumber): \(error)")
    }
  }
}

// MARK: - Still Watching Overlay (tvOS)

private struct StillWatchingOverlay: View {
  let countdown: Int
  let onYes: () -> Void
  let onStop: () -> Void

  @FocusState private var focused: StillWatchingButton?
  enum StillWatchingButton: Hashable { case yes, stop }

  var body: some View {
    ZStack {
      Color.black.opacity(0.75).ignoresSafeArea()

      VStack(spacing: .dsSpaceXXXL) {
        VStack(spacing: .dsSpaceMD) {
          Text("Are you still watching?")
            .font(.dsTVTitle)
            .foregroundStyle(.white)
          Text("Stopping in \(countdown)s")
            .font(.dsTVBodyLarge)
            .foregroundStyle(Color.dsTextSecondary)
            .monospacedDigit()
        }

        HStack(spacing: .dsSpaceXXL) {
          stillWatchingButton(label: "Yes, keep playing", sfSymbol: "play.fill",
                              button: .yes, isPrimary: true, action: onYes)
          stillWatchingButton(label: "Stop", sfSymbol: "stop.fill",
                              button: .stop, isPrimary: false, action: onStop)
        }
      }
      .padding(.dsSpaceTitleSafe)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))  // literal: 24pt tvOS prompt panel, larger than radiusPill
    }
    .onAppear { focused = .yes }
  }

  @ViewBuilder
  private func stillWatchingButton(label: String, sfSymbol: String,
                                   button: StillWatchingButton, isPrimary: Bool,
                                   action: @escaping () -> Void) -> some View {
    let isFocused = focused == button
    Button(action: action) {
      Label(label, systemImage: sfSymbol)
        .font(.dsTVHeadline)
        .foregroundStyle(isPrimary ? Color.dsAccentOn : .white)
        .frame(width: 280, height: 60)
        .background(
          Group {
            if isPrimary {
              Color.dsAccent.brightness(isFocused ? 0.12 : 0)
            } else {
              isFocused ? Color.dsFocusFillStrong : Color.dsFocusFill
            }
          }
        )
        .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
        .scaleEffect(isFocused ? 1.04 : 1.0)
        .animation(.easeInOut(duration: 0.15), value: isFocused)
    }
    .dsPlainButton()
    .focusEffectDisabled()
    .focused($focused, equals: button)
  }
}

#endif  // os(tvOS)

// MARK: - iOS/macOS Scroll View (non-tvOS)

#if !os(tvOS)
private struct TVShowDetailScrollView: View {
  @Environment(AppState.self) private var appState
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.theme) private var theme
  let show: TVShow
  let library: Library
  var highlightEpisodeID: String? = nil
  var highlightSeason: Int? = nil

  @State private var seasons: [TVSeason] = []
  @State private var showSummary: String?
  @State private var selectedSeasonIndex: Int?
  @State private var isLoading = false
  /// A load asked for while one was running (the ceiling moved mid-load): run again afterwards.
  @State private var reloadRequested = false
  @State private var error: String?
  @State private var showMetadataFixer = false
  @State private var metadataFixApplied = false

  // A7: resume resolution mirroring the tvOS path. Resolves a "Resume S2·E3" /
  // "Play S1·E1" target so iOS gets a top-level Play/Resume button under the header.
  @State private var resume: ShowResumeTarget?
  @State private var resumeNav: ShowResumeTarget?
  @State private var isResolvingResume = false
  /// The arrival scroll to the highlighted season happens once per visit, not on every reload.
  @State private var didInitialScroll = false

  private var resumeLabel: String { resume?.label ?? "" }

  private var headerHeight: CGFloat {
    horizontalSizeClass == .regular ? 320 : 220
  }

  private var usesShelf: Bool { horizontalSizeClass == .regular }

  private var shownSeasonIndex: Int? {
    if let selectedSeasonIndex, seasons.indices.contains(selectedSeasonIndex) { return selectedSeasonIndex }
    return SeasonExpansionStore.initialSelectionIndex(
      showID: show.id, seasonNumbers: seasons.map(\.seasonNumber), highlightSeason: highlightSeason)
  }

  private func selectSeason(_ index: Int) {
    guard seasons.indices.contains(index) else { return }
    SeasonExpansionStore.setOnly(season: seasons[index].seasonNumber, showID: show.id)
    selectedSeasonIndex = index
  }

  @ViewBuilder
  private var seasonShelf: some View {
    if let index = shownSeasonIndex {
      VStack(alignment: .leading, spacing: .dsSpaceSM) {
        if seasons.count > 1 { seasonTabs(selected: index) }
        iOSSeasonSection(show: show, season: seasons[index], library: library,
                         highlightEpisodeID: highlightEpisodeID,
                         highlightSeason: highlightSeason,
                         allSeasons: seasons,
                         layout: .shelf)
          .id(index)
      }
      .padding(.top, .dsSpaceMD)
    }
  }

  private func seasonTabs(selected: Int) -> some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: .dsSpaceSM) {
          ForEach(seasons.identified) { item in
            let isSelected = item.id == selected
            let count = item.value.episodeCount
            Button {
              selectSeason(item.id)
            } label: {
              Text("Season \(item.value.seasonNumber)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.dsAccentOn : Color.dsTextPrimary)
                .padding(.horizontal, .dsSpaceMD)
                .frame(minHeight: 44)
                .background(Capsule().fill(isSelected ? Color.dsAccent : Color.dsSurfaceRaised))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .id(item.id)
            .accessibilityIdentifier(A11y.ShowPage.seasonTab(item.id))
            .accessibilityLabel("Season \(item.value.seasonNumber), \(count) episode\(count == 1 ? "" : "s")")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
          }
        }
        .padding(.horizontal, .dsSpaceLG)
      }
      .onAppear { proxy.scrollTo(selected, anchor: .center) }
    }
  }

  /// Scroll anchor for the season at `index` in `seasons`. Position-keyed, like the ForEach
  /// below, because two merged folders can both report a "Season 1".
  private static func seasonAnchor(_ index: Int) -> String { "season-\(index)" }

  /// Keyed on position — see the tvOS branch. Two merged folders can both report a "Season 1".
  @ViewBuilder
  private func seasonList(proxy: ScrollViewProxy) -> some View {
    ForEach(seasons.identified) { seasonItem in
      let anchor = Self.seasonAnchor(seasonItem.id)
      // FIX-2: pass allSeasons so EpisodeDetailView can navigate cross-season
      iOSSeasonSection(show: show, season: seasonItem.value, library: library,
                       highlightEpisodeID: highlightEpisodeID,
                       highlightSeason: highlightSeason,
                       allSeasons: seasons,
                       onExpand: { scrollTo(anchor, proxy: proxy) })
        .id(anchor)
    }
  }

  private func scrollTo(_ anchor: String, proxy: ScrollViewProxy) {
    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(anchor, anchor: .top) }
  }

  /// First arrival only: the decision of WHICH season is `SeasonExpansionStore.initialScrollSeason`.
  private func scrollToInitialSeason(_ proxy: ScrollViewProxy, seasonCount: Int) {
    guard seasonCount > 0, !didInitialScroll else { return }
    didInitialScroll = true
    let numbers = seasons.map(\.seasonNumber)
    guard let target = SeasonExpansionStore.initialScrollSeason(
            showID: show.id, allSeasons: numbers, highlightSeason: highlightSeason),
          let index = numbers.firstIndex(of: target) else { return }
    Task { @MainActor in
      // One layout pass so the anchor exists before scrolling to it.
      try? await Task.sleep(for: .milliseconds(150))
      scrollTo(Self.seasonAnchor(index), proxy: proxy)
    }
  }

  var body: some View {
    // TASK-757: the highlighted / user-expanded season is opened but sat wherever the list
    // happened to put it, so on a show with many seasons it was off-screen below the fold.
    ScrollViewReader { proxy in
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        showHeader

        if let text = ShowSynopsis.text(showSummary) {
          iOSShowSynopsis(text: text)
            .padding(.horizontal, .dsSpaceLG)
            .padding(.top, .dsSpaceMD)
            .frame(maxWidth: usesShelf ? 720 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        resumeButton

        VStack(alignment: .leading, spacing: 0) {
          if isLoading && seasons.isEmpty {
            ProgressView("Loading").padding(.top, .dsSpaceXXXL).frame(maxWidth: .infinity)
              .accessibilityLabel("Loading seasons, please wait")
          } else if let error {
            ErrorRetryView(title: "Couldn't load seasons", message: error) {
              isLoading = false; Task { await load() }
            }
            .padding(.top, .dsSpaceXXXL)
          } else if seasons.isEmpty {
            ErrorRetryView(title: "No seasons found",
                           message: "Couldn't load episodes for this show.") {
              isLoading = false; Task { await load() }
            }
            .padding(.top, .dsSpaceXXXL)
            .frame(maxWidth: .infinity)
          } else if usesShelf {
            seasonShelf
          } else {
            seasonList(proxy: proxy)
          }
        }
        .frame(maxWidth: .infinity, alignment: .center)
      }
    }
    // Once the season list arrives, bring the highlighted season (or the one the user left
    // expanded) into view.
    .onChange(of: seasons.count) { _, count in
      scrollToInitialSeason(proxy, seasonCount: count)
    }
    }
    .background(Color.dsBackground.ignoresSafeArea())
    .navigationTitle(show.title)
    .task { await load() }
    .onChange(of: appState.profileContentVersion) { reloadForNewCeiling() }
    .navigationDestination(item: $resumeNav) { target in
      EpisodeDetailView(
        episodes: target.episodes,
        initialIndex: target.index,
        show: show,
        library: library,
        allSeasons: seasons,
        currentSeasonIndex: target.seasonIndex,
        autoPlay: true
      )
    }
    #if !os(tvOS)
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackground(.visible, for: .navigationBar)
    .toolbarBackground(Color.dsBackground.opacity(0.85), for: .navigationBar)
    .toolbarColorScheme(.dark, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button(MetadataFixText.showAction, systemImage: "magnifyingglass") {
            showMetadataFixer = true
          }
        } label: {
          Image(systemName: "ellipsis.circle")
              .dsToolbarIcon()
        }
        .accessibilityLabel("More options")
      }
    }
    .sheet(isPresented: $showMetadataFixer, onDismiss: {
      let shouldReload = metadataFixApplied
      metadataFixApplied = false
      if shouldReload {
        Task { await load() }
      }
    }) {
      TVShowMetadataFixerSheet(showId: show.id, initialQuery: show.title, onApplied: {
        metadataFixApplied = true
      })
      .environment(appState)
    }
    #endif
  }

  @ViewBuilder
  private var showHeader: some View {
    ZStack(alignment: .bottomLeading) {
      showPoster(whole: false)
        .frame(maxWidth: .infinity, minHeight: headerHeight, maxHeight: headerHeight)
        .clipped()
        .blur(radius: 40)
        .clipped()
        .accessibilityHidden(true)

      LinearGradient(
        stops: [
          .init(color: .clear, location: 0.0),
          .init(color: Color.dsBackground.opacity(0.8), location: 0.55),
          .init(color: Color.dsBackground, location: 1.0)
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .frame(maxWidth: .infinity, minHeight: headerHeight, maxHeight: headerHeight)

      HStack(alignment: .bottom, spacing: .dsSpaceLG) {
        showPoster(whole: true)
          .frame(width: (headerHeight - 28) * 2 / 3, height: headerHeight - 28)
          .clipShape(RoundedRectangle(cornerRadius: .dsRadiusPoster, style: .continuous))
          .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: .dsSpaceXS) {
          Text(show.title)
            .font(.title2.weight(.bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 3, x: 0, y: 1)
          HStack(spacing: .dsSpaceSM) {
            if let year = show.year {
              Text(String(year)).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
            if show.year != nil { Text("·").foregroundStyle(.white.opacity(0.5)).accessibilityHidden(true) }
            if let sc = show.seasonCount {
              Text("\(sc) season\(sc == 1 ? "" : "s")")
                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
          }
        }
        .accessibilityElement(children: .combine)
      }
      .padding(.horizontal, .dsSpaceLG)
      .padding(.bottom, 14)
    }
  }

  @ViewBuilder
  private func showPoster(whole: Bool) -> some View {
    if appState.isDemoMode, let assetName = DemoData.posterAssetNames[show.id] {
      Image(assetName)
        .resizable()
        .aspectRatio(contentMode: whole ? .fit : .fill)
    } else if let posterId = show.posterImageId {
      let poster = AuthenticatedImage(
        url: appState.api.imageURL(id: posterId, width: 1200, version: show.metadataVersion),
        token: appState.sessionToken,
        usesTunnelCookie: appState.api.usesTunnelCookie,
        showsWholeImage: whole
      )
      if whole {
        poster
      } else {
        poster.scaledToFill()
      }
    } else {
      Color.dsSurface
        .overlay {
          if whole {
            Image(systemName: "tv.fill")
              .font(.system(size: 48))
              .foregroundStyle(.white.opacity(0.2))
          }
        }
    }
  }

  @ViewBuilder
  private var resumeButton: some View {
    if let resume {
      Button {
        resumeNav = resume
      } label: {
        HStack(spacing: .dsSpaceSM) {
          Image(systemName: resume.isResume ? "play.fill" : "play.circle.fill")
            .font(.headline)
          Text(resumeLabel)
            .font(.headline)
        }
      }
      .dsPrimaryButton(fillsWidth: true)
      .padding(.horizontal, .dsSpaceLG)
      .padding(.top, .dsSpaceMD)
      .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityLabel(resumeLabel)
      .accessibilityHint(resume.isResume ? "Resumes the episode where you left off" : "Plays the first episode")
    }
  }

  /// The active profile's age ceiling moved while this page stayed open (FR-262, AC-002-43).
  /// See the tvOS page: seasons, counts and the resume target are re-read, not trusted.
  private func reloadForNewCeiling() {
    seasons = []
    showSummary = nil
    selectedSeasonIndex = nil
    resume = nil
    error = nil
    if isLoading { reloadRequested = true } else { Task { await load() } }
  }

  private func load() async {
    guard !isLoading else { return }
    if appState.isDemoMode {
      seasons = DemoData.seasons(for: show.id)
      showSummary = DemoData.showSummary(for: show.id)
      await resolveResume()
      return
    }
    isLoading = true
    defer { isLoading = false }
    repeat {
      reloadRequested = false
      await loadOnce()
    } while reloadRequested && !Task.isCancelled
  }

  private func loadOnce() async {
    let version = appState.profileContentVersion
    do {
      showLog.info("load: showId=\(show.id, privacy: .public) libraryId=\(library.id, privacy: .public)")
      let resp = try await appState.api.tvShowSeasons(showId: show.id, libraryId: library.id)
      showLog.info("load: got \(resp.seasons.count) seasons")
      guard version == appState.profileContentVersion else { reloadRequested = true; return }
      seasons = resp.seasons
      showSummary = resp.summary
      error = nil
      await resolveResume()
    } catch {
      guard version == appState.profileContentVersion else { reloadRequested = true; return }
      appState.handleConnectionFailure(error)
      let msg = (error as? APIError)?.userMessage ?? "Unknown error."
      showLog.error("load: failed — \(msg, privacy: .public)")
      if seasons.isEmpty { self.error = msg }
    }
  }

  /// Resolve the resume point for the top-level button. The scan and the pick live in
  /// `ShowResumeResolver`, shared with the tvOS page (one home for the rule).
  private func resolveResume() async {
    guard !seasons.isEmpty, !isResolvingResume else { return }
    isResolvingResume = true
    let version = appState.profileContentVersion
    let target = await ShowResumeResolver.resolve(
        show: show, library: library, seasons: seasons, appState: appState)
    isResolvingResume = false
    // The scan read episodes under the previous ceiling. Scan again for the current one (a
    // second call made while this one ran returned early on `isResolvingResume`).
    guard version == appState.profileContentVersion else { await resolveResume(); return }
    if let target { resume = target }
  }
}
#endif  // !os(tvOS)

// MARK: - iOS Season + Episode (non-tvOS)

#if !os(tvOS)
private struct iOSSeasonSection: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  enum Layout { case rows, shelf }

  @Environment(AppState.self) private var appState
  let show: TVShow
  let season: TVSeason
  let library: Library
  var highlightEpisodeID: String? = nil
  var highlightSeason: Int? = nil
  // FIX-2: pass full seasons list so EpisodeDetailView can navigate across seasons
  var allSeasons: [TVSeason] = []
  /// Called when the USER expands this season, so the page can scroll it into view.
  var onExpand: (() -> Void)? = nil
  var layout: Layout = .rows

  @State private var episodes: [ItemSummary] = []
  @State private var isLoading = false
  /// A load asked for while one was running (the ceiling moved mid-load): run again afterwards.
  @State private var reloadRequested = false
  @State private var isExpanded: Bool
  @State private var error: String?
  @State private var episodeLoadTask: Task<Void, Never>?

  init(show: TVShow, season: TVSeason, library: Library,
       highlightEpisodeID: String? = nil, highlightSeason: Int? = nil,
       allSeasons: [TVSeason] = [], onExpand: (() -> Void)? = nil, layout: Layout = .rows) {
    self.layout = layout
    self.show = show
    self.season = season
    self.library = library
    self.highlightEpisodeID = highlightEpisodeID
    self.highlightSeason = highlightSeason
    self.allSeasons = allSeasons
    self.onExpand = onExpand
    // Same shared rule as the tvOS section — see SeasonExpansionStore.
    //
    // This initialiser previously read `highlightSeason == nil || highlightSeason ==
    // season.seasonNumber`, so with no highlight EVERY season started expanded and each
    // one's .task fired its own episode request: 20 simultaneous fetches on a 20-season
    // show. tvOS had the correct form and the fix never reached here — which is precisely
    // why the rule now has exactly one definition rather than two.
    self._isExpanded = State(initialValue: layout == .shelf || SeasonExpansionStore.isExpanded(
      season: season.seasonNumber,
      showID: show.id,
      allSeasons: allSeasons.map(\.seasonNumber),
      highlightSeason: highlightSeason))
  }

  private func episodeDestination(index: Int, isHighlighted: Bool) -> some View {
    let seasonIdx = allSeasons.firstIndex(where: { $0.seasonNumber == season.seasonNumber }) ?? 0
    return EpisodeDetailView(
      episodes: episodes,
      initialIndex: index,
      show: show,
      library: library,
      allSeasons: allSeasons,
      currentSeasonIndex: seasonIdx,
      autoPlay: isHighlighted
    )
  }

  private var shelfBody: some View {
    VStack(alignment: .leading, spacing: 0) {
      if isLoading && episodes.isEmpty {
        ProgressView("Loading").padding(.vertical, .dsSpaceLG).frame(maxWidth: .infinity)
          .accessibilityLabel("Loading episodes, please wait")
      } else {
        if let error, episodes.isEmpty { errorRow(error) }
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: .dsSpaceMD) {
            ForEach(Array(episodes.enumerated()), id: \.offset) { index, ep in
              let isHighlighted = ep.id == highlightEpisodeID
              NavigationLink {
                episodeDestination(index: index, isHighlighted: isHighlighted)
              } label: {
                iOSEpisodeShelfCard(ep: ep, fallbackNumber: index + 1, isHighlighted: isHighlighted)
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier(A11y.ShowPage.episodeCard(index))
            }
          }
          .padding(.horizontal, .dsSpaceLG)
          .padding(.vertical, .dsSpaceXS)
        }
      }
    }
  }

  private func errorRow(_ message: String) -> some View {
    HStack {
      Text(message)
        .font(.footnote)
        .foregroundStyle(Color.dsTextMuted)
      Spacer()
      Button("Retry") {
        episodeLoadTask?.cancel()
        episodeLoadTask = Task { await load() }
      }
      .font(.footnote)
      .foregroundStyle(Color.dsAccentText)
    }
    .padding(.horizontal, .dsSpaceLG)
    .padding(.vertical, .dsSpaceMD)
  }

  var body: some View {
    if layout == .shelf {
      shelfBody
        .task { await load() }
        .onChange(of: appState.profileContentVersion) {
          episodes = []
          error = nil
          if isLoading { reloadRequested = true } else { Task { await load() } }
        }
    } else {
      rowsBody
    }
  }

  private var rowsBody: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        if isExpanded { onExpand?() }
        // Persist the choice. An expansion the user made explicitly should outlive the
        // screen — previously every visit re-derived it, so watching season 6 meant
        // collapsing 1-5 and expanding 6 again on every single visit.
        SeasonExpansionStore.setExpanded(isExpanded,
                                         season: season.seasonNumber,
                                         showID: show.id,
                                         allSeasons: allSeasons.map(\.seasonNumber),
                                         highlightSeason: highlightSeason)
      } label: {
        HStack {
          VStack(alignment: .leading, spacing: .dsSpaceXS) {
            Text("Season \(season.seasonNumber)")
              .font(.headline)
              .foregroundStyle(.white)
              .fixedSize(horizontal: false, vertical: true)
            if typeSize.isAccessibilitySize {
              Text("\(season.episodeCount) ep\(season.episodeCount == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
            }
          }
          Spacer()
          if !typeSize.isAccessibilitySize {
            Text("\(season.episodeCount) ep\(season.episodeCount == 1 ? "" : "s")")
              .font(.caption)
              .foregroundStyle(.white.opacity(0.75))
          }
          Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.75))
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .padding(.horizontal, .dsSpaceLG)
        .padding(.vertical, .dsSpaceMD)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Season \(season.seasonNumber), \(season.episodeCount) episode\(season.episodeCount == 1 ? "" : "s"), \(isExpanded ? "expanded" : "collapsed")")

      Divider().background(Color.white.opacity(0.1))

      if isExpanded {
        if isLoading && episodes.isEmpty {
          ProgressView("Loading").padding(.vertical, .dsSpaceLG).frame(maxWidth: .infinity)
            .accessibilityLabel("Loading episodes, please wait")
        } else {
          if let error, episodes.isEmpty { errorRow(error) }
          // Keyed on position, not ep.id — see the tvOS episode list. A duplicate id
          // hides an episode without any visible error.
          ForEach(Array(episodes.enumerated()), id: \.offset) { index, ep in
            let isHighlighted = ep.id == highlightEpisodeID
            NavigationLink {
              episodeDestination(index: index, isHighlighted: isHighlighted)
            } label: {
              iOSEpisodeRow(ep: ep, fallbackNumber: index + 1, isHighlighted: isHighlighted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().background(Color.white.opacity(0.07)).padding(.leading, .dsSpaceLG)
          }
        }
      }
    }
    .task { await load() }
    // FR-262: the episodes were read under the previous ceiling.
    .onChange(of: appState.profileContentVersion) {
      episodes = []
      error = nil
      if isLoading { reloadRequested = true } else { Task { await load() } }
    }
    // TASK-704: load episodes when a collapsed section is expanded (the .task load()
    // no-ops while collapsed, so this drives the deferred fetch).
    .onChange(of: isExpanded) { _, expanded in
      if expanded { Task { await load() } }
    }
  }

  private func load() async {
    // FIX-17: removed `episodes.isEmpty` guard — allows reload after metadata update.
    // Previously, once episodes were loaded, retapping would no-op even after a metadata
    // fix was applied. isLoading guard still prevents concurrent fetches.
    guard !isLoading else { return }
    // TASK-704: skip fetching episodes for collapsed sections (deferred to expand).
    guard isExpanded else { return }
    if appState.isDemoMode {
      episodes = DemoData.episodes(for: show.id, season: season.seasonNumber)
      return
    }
    error = nil
    isLoading = true
    defer { isLoading = false }
    repeat {
      reloadRequested = false
      await loadOnce()
    } while reloadRequested && !Task.isCancelled
  }

  private func loadOnce() async {
    // An answer read under an earlier ceiling is dropped; the repeat replaces it.
    let version = appState.profileContentVersion
    do {
      let resp = try await appState.api.tvShowEpisodes(
        showId: show.id, season: season.seasonNumber, libraryId: library.id)
      guard version == appState.profileContentVersion else { reloadRequested = true; return }
      episodes = resp.items
    } catch is CancellationError {
      self.error = nil
    } catch {
      guard version == appState.profileContentVersion else { reloadRequested = true; return }
      appState.handleConnectionFailure(error)
      self.error = (error as? APIError)?.userMessage ?? "Failed to load episodes."
    }
  }
}
#endif  // !os(tvOS)

#if !os(tvOS)
private struct iOSEpisodeRow: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  let ep: ItemSummary
  let fallbackNumber: Int
  var isHighlighted: Bool = false

  private var thumbnail: some View {
    EpisodeThumbnail(episode: ep, fallbackNumber: fallbackNumber)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        ["Episode \(EpisodeText.number(for: ep, fallback: fallbackNumber))", EpisodeText.progressDescription(for: ep)]
          .compactMap { $0 }
          .joined(separator: ", "))
  }

  private var texts: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Text(ep.title)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(isHighlighted ? Color.dsAccentText : .white)
          .fixedSize(horizontal: false, vertical: true)
        if isHighlighted {
          Image(systemName: "play.circle.fill")
            .font(.caption)
            .foregroundStyle(Color.dsAccentText)
            .accessibilityLabel("Resume here")
        }
      }

      if let dur = ep.durationSeconds, dur > 0 {
        Text(RunLength.text(seconds: dur))
          .font(.caption)
          .foregroundStyle(.white.opacity(0.75))
      }
    }
  }

  var body: some View {
    Group {
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: .dsSpaceSM) {
          thumbnail
          HStack(alignment: .top, spacing: .dsSpaceSM) {
            texts
            Spacer(minLength: 0)
            DownloadedRowGlyph(itemID: ep.id)
          }
        }
      } else {
        HStack(spacing: .dsSpaceMD) {
          thumbnail
            .frame(width: 128)
          texts
          Spacer(minLength: 0)
          DownloadedRowGlyph(itemID: ep.id)
          Image(systemName: "chevron.right")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.3))
            .accessibilityHidden(true)
        }
      }
    }
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
    .padding(.horizontal, .dsSpaceLG)
    .padding(.vertical, 10)
    .downloadStatus(itemID: ep.id, showsBadge: false)
  }
}

private struct iOSEpisodeShelfCard: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  let ep: ItemSummary
  let fallbackNumber: Int
  var isHighlighted: Bool = false

  static let width: CGFloat = 280

  var body: some View {
    VStack(alignment: .leading, spacing: .dsSpaceXS) {
      EpisodeThumbnail(episode: ep, fallbackNumber: fallbackNumber)
      Text(ep.title)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(isHighlighted ? Color.dsAccentText : .white)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)
      if let dur = ep.durationSeconds, dur > 0 {
        Text(RunLength.text(seconds: dur))
          .font(.caption)
          .foregroundStyle(.white.opacity(0.75))
      }
    }
    .frame(width: Self.width, alignment: .topLeading)
    .frame(minHeight: 44, alignment: .top)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(EpisodeText.accessibilityLabel(for: ep, fallbackNumber: fallbackNumber))
    .downloadStatus(itemID: ep.id, showsBadge: false)
  }
}

private struct iOSShowSynopsis: View {
  let text: String
  @State private var expanded = false
  @State private var fullHeight: CGFloat = 0
  @State private var shownHeight: CGFloat = 0

  private var canExpand: Bool { expanded || fullHeight > shownHeight + 1 }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(text)
        .font(.subheadline)
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(expanded ? nil : 3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
        .background(
          Text(text)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
        )
        .accessibilityIdentifier(A11y.ShowPage.synopsis)
      if canExpand {
        Button {
          withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
        } label: {
          Text(expanded ? "Less" : "More")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.dsAccentText)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Show less of the synopsis" : "Show more of the synopsis")
        .accessibilityIdentifier(A11y.ShowPage.synopsisToggle)
      }
    }
  }
}
#endif  // !os(tvOS)

// MARK: - Episode Detail View (iOS/macOS — with Next Episode nav)

#if !os(tvOS)
private struct EpisodeDetailView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppState.self) private var appState
  // FIX-2: mutable episodes list — starts as the initial season, can be swapped when
  // crossing into the next season.
  @State private var currentEpisodes: [ItemSummary]
  @State private var currentIndex: Int
  @State private var autoPlayCurrent: Bool
  let show: TVShow
  let library: Library
  // FIX-2: all seasons for this show so we can cross season boundaries
  let allSeasons: [TVSeason]
  // FIX-2: mutable season cursor — advances when crossing into the next season
  @State private var currentSeasonIndex: Int

  // FIX-2: next season's episodes, fetched lazily when approaching season boundary
  @State private var nextSeasonEpisodes: [ItemSummary] = []
  @State private var isFetchingNextSeason: Bool = false

  init(episodes: [ItemSummary], initialIndex: Int, show: TVShow, library: Library,
       allSeasons: [TVSeason] = [], currentSeasonIndex: Int = 0,
       autoPlay: Bool = false) {
    self._currentEpisodes = State(initialValue: episodes)
    self._currentIndex = State(initialValue: initialIndex)
    self._autoPlayCurrent = State(initialValue: autoPlay)
    self.show = show
    self.library = library
    self.allSeasons = allSeasons
    self._currentSeasonIndex = State(initialValue: currentSeasonIndex)
  }

  private var current: ItemSummary? {
    guard !currentEpisodes.isEmpty else { return nil }
    let index = min(currentIndex, currentEpisodes.count - 1)
    return currentEpisodes[index]
  }

  // True if there is a same-season next episode
  private var next: EpisodeVersions.Next { EpisodeVersions.next(after: currentIndex, in: currentEpisodes) }
  private var hasNextInSeason: Bool { if case .episode = next { true } else { false } }
  private var nextSeasonStart: Int? { EpisodeVersions.first(in: nextSeasonEpisodes, sameVersionAs: current) }
  // True if we're on the last episode of this season AND there is a subsequent season
  private var isAtSeasonBoundary: Bool {
    !currentEpisodes.isEmpty
      && next == .seasonEnd
      && currentSeasonIndex + 1 < allSeasons.count
  }
  // True if this is the last episode with no further seasons to cross into
  private var isLastOfSeason: Bool {
    !currentEpisodes.isEmpty
      && next == .seasonEnd
      && currentSeasonIndex + 1 >= allSeasons.count
  }

  // The next episode: same-season takes priority, then first of next season
  private var nextEpisode: ItemSummary? {
    if case .episode(let index) = next { return currentEpisodes[index] }
    if isAtSeasonBoundary, let start = nextSeasonStart { return nextSeasonEpisodes[start] }
    return nil
  }

  var body: some View {
    if let current {
      ItemDetailView(
        itemID: current.id,
        fallbackTitle: current.title,
        autoPlay: autoPlayCurrent,
        nextEpisode: nextEpisode,
        onNextEpisode: nextEpisode != nil ? {
          if case .episode(let index) = next {
            currentIndex = index
            autoPlayCurrent = true
          } else if isAtSeasonBoundary, let start = nextSeasonStart {
            // The .id(current.id) modifier forces ItemDetailView to fully recreate.
            currentEpisodes = nextSeasonEpisodes
            nextSeasonEpisodes = []
            currentSeasonIndex += 1
            currentIndex = start
            autoPlayCurrent = true
          }
        } : nil,
        onGoToShow: { dismiss() },
        isLastOfSeason: isLastOfSeason,
        seasonNumber: current.seasonNumber,
        episodeNumber: current.episodeNumber
      )
      .id(current.id)  // force view recreation when episode changes
      .task(id: currentIndex) {
        // FIX-2: Prefetch next season's episodes when the user reaches the last episode
        // of the current season, so the "Next Episode" button appears without delay.
        guard isAtSeasonBoundary,
              !isFetchingNextSeason,
              nextSeasonEpisodes.isEmpty else { return }
        await fetchNextSeasonIfNeeded()
      }
    }
  }

  private func fetchNextSeasonIfNeeded() async {
    guard isAtSeasonBoundary, !isFetchingNextSeason, nextSeasonEpisodes.isEmpty else { return }
    let nextSeasonNumber = allSeasons[currentSeasonIndex + 1].seasonNumber
    isFetchingNextSeason = true
    defer { isFetchingNextSeason = false }
    do {
      let resp = try await appState.api.tvShowEpisodes(
        showId: show.id, season: nextSeasonNumber, libraryId: library.id)
      nextSeasonEpisodes = resp.items
    } catch {
      // Non-fatal: "Next Episode" cross-season button simply won't appear if fetch fails.
      // User can still navigate manually via the season list. (TASK-767: log for diagnosis.)
      showLog.debug("prefetchNextSeason: failed — \(error.localizedDescription)")
    }
  }
}
#endif

// MARK: - TV Show Metadata Fixer Sheet

// TASK-716: available on tvOS too (List/TextField/Button all work with the focus
// engine); iOS-only navigation-bar modifiers below are guarded individually.
private struct TVShowMetadataFixerSheet: View {
  @Environment(AppState.self) private var appState
  @Environment(\.dismiss) private var dismiss

  let showId: String
  let initialQuery: String
  var onApplied: (() -> Void)?

  @State private var searchQuery: String
  @State private var results: [TMDbCandidate] = []
  @State private var isSearching = false
  @State private var isApplying = false
  @State private var error: String?

  init(showId: String, initialQuery: String, onApplied: (() -> Void)? = nil) {
    self.showId = showId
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
          // Pre-compute which title+year keys appear more than once so the
          // ForEach body avoids an O(n²) filter on every render pass.
          let duplicateKeys: Set<String> = {
            var counts: [String: Int] = [:]
            for r in results {
              let key = "\(r.title)|\(r.year.map(String.init) ?? "")"
              counts[key, default: 0] += 1
            }
            return Set(counts.filter { $0.value > 1 }.keys)
          }()
          ForEach(results) { candidate in
            let isDuplicate = duplicateKeys.contains("\(candidate.title)|\(candidate.year.map(String.init) ?? "")")
            // focus-exempt: row in the metadata-match results List; the List grants it focus
            Button {
              Task { await apply(candidate) }
            } label: {
              HStack(spacing: .dsSpaceMD) {
                AuthenticatedImage(url: candidate.posterURL, token: nil)
                  .scaledToFill()
                  .frame(width: 50, height: 75, alignment: .top)
                  .clipShape(RoundedRectangle(cornerRadius: .dsRadiusThumb))
                  .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: .dsSpaceXS) {
                  Text(candidate.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                  HStack(spacing: 6) {
                    if let year = candidate.year {
                      Text(String(year))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    if isDuplicate {
                      Text("ID \(candidate.tmdbId)")
                        .font(.caption)
                        .foregroundStyle(Color.dsWarning)
                    }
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
            .accessibilityLabel({
              let base = "\(candidate.title)\(candidate.year.map { ", \($0)" } ?? "")"
              return isDuplicate ? "\(base), TMDb ID \(candidate.tmdbId)" : base
            }())
            .dsPlainButton(focusFill: true)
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

        #if os(tvOS)
        // The toolbar below is compiled out on tvOS, which removed this sheet's ONLY two
        // actions — not just their styling. Search was reachable only via keyboard submit
        // and Cancel not at all (Menu was the sole undocumented way out). Put them in the
        // content, where tvOS can actually focus them.
        Section {
          Button("Search Again") { Task { await search() } }
            .disabled(isSearching)
          Button("Cancel") { dismiss() }
        }
        .listRowBackground(Color.dsSurfaceHigh)
        #endif
      }
      .navigationTitle(MetadataFixText.showAction)
      #if !os(tvOS)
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
      #endif
      .task { await search() }
      #if !os(tvOS)
      .scrollContentBackground(.hidden)
      #endif
      .background(Color.dsBackground)
      .onChange(of: error) { _, msg in
        if let msg { AccessibilityNotification.Announcement(msg).post() }
      }
    }
  }

  private func search() async {
    guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    isSearching = true
    error = nil
    defer { isSearching = false }
    do {
      let resp = try await appState.api.tvShowTMDbSearch(showId: showId, query: searchQuery)
      results = resp.results
    } catch {
      self.error = (error as? APIError)?.userMessage ?? "Search failed."
    }
  }

  private func apply(_ candidate: TMDbCandidate) async {
    isApplying = true
    defer { isApplying = false }
    do {
      try await appState.api.tvShowTMDbFix(showId: showId, tmdbId: candidate.tmdbId)
      AccessibilityNotification.Announcement("Metadata updated successfully.").post()
      onApplied?()
      dismiss()
    } catch {
      self.error = (error as? APIError)?.userMessage ?? "Failed to apply."
    }
  }
}
