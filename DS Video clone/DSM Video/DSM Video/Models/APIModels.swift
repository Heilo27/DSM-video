import Foundation

// MARK: - Auth

struct LoginRequest: Encodable {
  let username: String
  let password: String
  let otp: String?
}

struct LoginResponse: Decodable {
  struct User: Decodable {
    let id: String
    let username: String
    let displayName: String
  }

  let token: String
  let user: User
}

// MARK: - Libraries

struct LibrariesResponse: Decodable {
  let libraries: [Library]
}

struct Library: Codable, Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let kind: String
}

// MARK: - Items

struct ItemsResponse: Decodable {
  /// Optional because not every endpoint that returns this shape sends it.
  ///
  /// GET /api/v1/watchlist returns ONLY {"items": [...]} — no `total`. With this declared
  /// non-optional the decode threw keyNotFound on every watchlist load, on every platform,
  /// every 30 seconds, and the list rendered permanently empty even with items saved
  /// server-side (verified live: 6 items returned, 0 shown). /items does send it and is
  /// unaffected.
  let total: Int?
  let items: [ItemSummary]

  /// Total when the server supplied one, else the count actually returned. Callers paging or
  /// displaying a count should use this rather than force-unwrapping `total`.
  var effectiveTotal: Int { total ?? items.count }
}

struct ItemProgress: Codable, Hashable, Sendable {
  let positionSeconds: Int
  let durationSeconds: Int
  let updatedAt: String
}

struct ItemSummary: Codable, Identifiable, Hashable, Sendable {
  let id: String
  let type: String
  let title: String
  let year: Int?
  let durationSeconds: Int?
  let addedAt: String
  let rating: Double?
  let posterImageId: String?
  let backdropImageId: String?
  let progress: ItemProgress?
  let showName: String?
  let showFolderId: String?
  let seasonNumber: Int?
  let episodeNumber: Int?
  // Delta sync metadata — nil when decoded from legacy API responses
  let libraryId: String?
  let changeSeq: Int?
  /// US certification, display only (FR-240). Clients never derive anything from it.
  let contentRating: String?
  /// A level on the server's ladder, computed by the server (FR-241). nil = an older server;
  /// treated as unrated (the server's unrated level, ActiveProfileStore.unratedLevel). The client
  /// check runs in LocalStore.sqlVisibleToScope (offline reads) and its Swift twin
  /// ProfileScope.allows(ageLevel:) (downloads, Top Shelf); see ProfileModels.swift.
  let ageLevel: Int?

  nonisolated init(id: String, type: String, title: String, year: Int? = nil,
                   durationSeconds: Int? = nil, addedAt: String, rating: Double? = nil,
                   posterImageId: String? = nil, backdropImageId: String? = nil,
                   progress: ItemProgress? = nil, showName: String? = nil,
                   showFolderId: String? = nil,
                   seasonNumber: Int? = nil, episodeNumber: Int? = nil,
                   libraryId: String? = nil, changeSeq: Int? = nil,
                   contentRating: String? = nil, ageLevel: Int? = nil) {
    self.id = id
    self.type = type
    self.title = title
    self.year = year
    self.durationSeconds = durationSeconds
    self.addedAt = addedAt
    self.rating = rating
    self.posterImageId = posterImageId
    self.backdropImageId = backdropImageId
    self.progress = progress
    self.showName = showName
    self.showFolderId = showFolderId
    self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber
    self.libraryId = libraryId
    self.changeSeq = changeSeq
    self.contentRating = contentRating
    self.ageLevel = ageLevel
  }
}

extension ItemSummary {
  /// The one key that says two items belong to the same show (TASK-963, FR-021): the show name
  /// when the server supplied one, else the show folder id, lowercased. nil for an item that is
  /// not part of a show. Every "one entry per show" rail (LocalStore.fetchItems, and the demo
  /// path AppState.computeHomeRails) reads this and nothing else.
  nonisolated var showDedupKey: String? {
    if let name = showName, !name.isEmpty { return name.lowercased() }
    return showFolderId?.lowercased()
  }

  /// How many titles the Just Added rail holds (FRD-001 FR-088).
  nonisolated static let justAddedLimit = 16

  /// The one definition of the Just Added rail (FRD-001 FR-088, TASK-1019): the newest titles by
  /// `addedAt`, one entry per show (`showDedupKey`, so a show is its newest episode), at most
  /// `justAddedLimit`, and NO progress filter. LocalStore.queryJustAdded (the offline stand-in for
  /// the server's rail) and AppState.computeHomeRails (the demo library) both call this; the SQL in
  /// the first only narrows the window it hands in. The demo path used to drop every title in
  /// Continue Watching or Recently Watched, which TASK-986 had already removed from the offline path.
  /// `addedAt` is compared as text, newest first, exactly as the server's ORDER BY does; titles with
  /// no `addedAt` are not new and are skipped.
  nonisolated static func justAddedRail(from items: [ItemSummary]) -> [ItemSummary] {
    var seenShows = Set<String>()
    var rail: [ItemSummary] = []
    let newestFirst = items
      .filter { !$0.addedAt.isEmpty }
      .sorted { $0.addedAt != $1.addedAt ? $0.addedAt > $1.addedAt : $0.id < $1.id }
    for item in newestFirst {
      if let key = item.showDedupKey, !seenShows.insert(key).inserted { continue }
      rail.append(item)
      if rail.count >= justAddedLimit { break }
    }
    return rail
  }

  // `withoutProgress` lived here; its only caller was HomeCache.save(), removed with the
  // rest of that superseded cache.

  nonisolated func withPosterImageId(_ newId: String) -> ItemSummary {
    ItemSummary(id: id, type: type, title: title, year: year,
                durationSeconds: durationSeconds, addedAt: addedAt,
                rating: rating, posterImageId: newId,
                backdropImageId: backdropImageId, progress: progress,
                showName: showName, showFolderId: showFolderId,
                seasonNumber: seasonNumber, episodeNumber: episodeNumber,
                libraryId: libraryId, changeSeq: changeSeq,
                contentRating: contentRating, ageLevel: ageLevel)
  }
}

// MARK: - TV Shows

struct TVShow: Decodable, Identifiable, Hashable {
  let id: String
  let title: String
  let year: Int?
  let seasonCount: Int?
  let episodeCount: Int?
  let posterImageId: String?
  let lastWatchedAt: String?
  let addedAt: String?
  let metadataVersion: Int?

  /// Composite of `id` and `title`.
  ///
  /// DO NOT KEY A GRID ON THIS. Kept only because it reads usefully in diagnostics.
  ///
  /// It was introduced as a grid key when two distinct shows sharing one folder
  /// collapsed into a single cell, and it fixed that shape. It does not fix the general
  /// problem: a part-matched folder produced two entries with the same id AND the same
  /// title, so this composite collided too, and four shows silently vanished from a real
  /// Apple TV. Any identity derived from server CONTENT can collide, because the server
  /// can always send two rows that agree on every field this is built from. Use
  /// `Identified` instead, whose identity comes from position and therefore cannot.
  var gridID: String { "\(id)\u{001F}\(title)" }

  init(id: String, title: String, year: Int?, seasonCount: Int?, episodeCount: Int?,
       posterImageId: String?, lastWatchedAt: String?, addedAt: String?, metadataVersion: Int? = nil) {
    self.id = id; self.title = title; self.year = year; self.seasonCount = seasonCount
    self.episodeCount = episodeCount; self.posterImageId = posterImageId
    self.lastWatchedAt = lastWatchedAt; self.addedAt = addedAt; self.metadataVersion = metadataVersion
  }
}

struct TVShowsResponse: Decodable {
  let shows: [TVShow]
}

struct TVSeason: Decodable, Hashable {
  let seasonNumber: Int
  let episodeCount: Int
}

struct TVSeasonsResponse: Decodable {
  let seasons: [TVSeason]
  let summary: String?
}

struct ItemDetail: Decodable, Identifiable {
  struct Person: Decodable, Hashable {
    let id: String?
    let name: String
    let role: String?
    let imageId: String?

    /// The image id to request for this person's photo, or nil when there is no photo and NO
    /// request may be made (FR-150). A blank id counts as none.
    var photoImageID: String? {
      guard let imageId, !imageId.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
      return imageId
    }

    /// Up to two capital letters for the placeholder shown where there is no photo: the first
    /// letters of the first and last words of the name. Empty when the name has no letters.
    var initials: String {
      let words = name.split(whereSeparator: { $0.isWhitespace })
      guard let first = words.first else { return "" }
      let ends = words.count > 1 ? [first, words[words.count - 1]] : [first]
      return String(ends.compactMap { $0.first(where: { $0.isLetter || $0.isNumber }) }).uppercased()
    }
  }

  /// One entry of the detail response's `castMembers` array (FR-150): billing order, with the
  /// person's TMDb id, the character played and the photo's image id (`cast-<personId>`, null
  /// when TMDb has no photo). Decoding is tolerant: a malformed entry must never stop the whole
  /// title from opening over a cast photo (the TASK-783 rule).
  struct CastMember: Decodable, Hashable, Sendable {
    let personId: Int?
    let name: String
    let character: String?
    let imageId: String?

    private enum CodingKeys: String, CodingKey { case personId, name, character, imageId }

    init(personId: Int? = nil, name: String, character: String? = nil, imageId: String? = nil) {
      self.personId = personId; self.name = name; self.character = character; self.imageId = imageId
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      personId = (try? c.decodeIfPresent(Int.self, forKey: .personId)) ?? nil
      name = ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? ""
      character = (try? c.decodeIfPresent(String.self, forKey: .character)) ?? nil
      imageId = (try? c.decodeIfPresent(String.self, forKey: .imageId)) ?? nil
    }
  }

  struct Images: Decodable {
    struct Ref: Decodable {
      let id: String?
      let mapperId: String? // Added for backdrop API (uses mapper_id)
    }

    // Optional for the same reason `images` itself is (TASK-783). Making the envelope
    // optional only covered a server that omits `images` WHOLE; a server that sends
    // `{"images": {"poster": {...}}}` with no `backdrop` key still threw keyNotFound and
    // failed the entire detail decode — the item would not open at all, over a missing
    // piece of ARTWORK. The bundled Go backend always emits both keys, so this is
    // unreachable against it; any other DSM-compatible server is where it bites.
    let poster: Ref?
    let backdrop: Ref?

    /// The id the backdrop endpoint takes: the image id, else the mapper id that older
    /// backdrop responses carry instead. The detail header and Now Playing both use it.
    var backdropImageID: String? { backdrop?.id ?? backdrop?.mapperId }
  }

  let id: String
  let type: String
  let title: String
  let originalTitle: String?
  let year: Int?
  let durationSeconds: Int?
  let contentRating: String?
  let rating: Double?
  let summary: String?
  let genres: [String]?
  let cast: [Person]?
  /// FR-150. nil from an older server that does not send it.
  let castMembers: [CastMember]?
  // TASK-783: optional so an item whose server response omits the `images`
  // envelope (freshly-scanned / not-yet-TMDb-matched item, or an older server)
  // still decodes and opens — the detail view falls back to placeholder art.
  let images: Images?
  let changeSeq: Int?

  // TASK-728: media specs (nil until the server has fully probed the file).
  let videoCodec: String?
  let audioCodec: String?
  let container: String?
  let width: Int?
  let height: Int?
  let audioChannels: Int?

  // Episode identity. The server emits all four for `type == "episode"` (main.go:2979-2983)
  // and no client decoded episodeTitle at all (TASK-870) — so the detail screen fell back to
  // `title`, which is the raw item title derived from the filename, while the episode LIST
  // for the same episode already preferred episodeTitle server-side (main.go:8682). The same
  // episode was named two different things in two places.
  let showName: String?
  let seasonNumber: Int?
  let episodeNumber: Int?
  let episodeTitle: String?

  /// The title's age level as the server computed it (FR-241; `putRating` on GET /items/{id}).
  /// nil = the field is absent or null (an older server): unknown, never a default level. A
  /// new download stamps this in preference to the local catalog's copy (FR-262).
  let ageLevel: Int?

  init(id: String, type: String, title: String, originalTitle: String? = nil,
       year: Int? = nil, durationSeconds: Int? = nil, contentRating: String? = nil,
       rating: Double? = nil, summary: String? = nil, genres: [String]? = nil,
       cast: [Person]? = nil, castMembers: [CastMember]? = nil,
       images: Images? = nil, changeSeq: Int? = nil,
       videoCodec: String? = nil, audioCodec: String? = nil, container: String? = nil,
       width: Int? = nil, height: Int? = nil, audioChannels: Int? = nil,
       showName: String? = nil, seasonNumber: Int? = nil, episodeNumber: Int? = nil,
       episodeTitle: String? = nil, ageLevel: Int? = nil) {
    self.ageLevel = ageLevel
    self.id = id; self.type = type; self.title = title; self.originalTitle = originalTitle
    self.year = year; self.durationSeconds = durationSeconds; self.contentRating = contentRating
    self.rating = rating; self.summary = summary; self.genres = genres
    self.cast = cast; self.castMembers = castMembers
    self.images = images; self.changeSeq = changeSeq
    self.videoCodec = videoCodec; self.audioCodec = audioCodec; self.container = container
    self.width = width; self.height = height; self.audioChannels = audioChannels
    self.showName = showName; self.seasonNumber = seasonNumber
    self.episodeNumber = episodeNumber; self.episodeTitle = episodeTitle
  }

  /// The people to show in Cast & Crew (FR-150): `castMembers` when the server sent any, else the
  /// legacy `cast` array of an older server. Entries with no name are dropped.
  var castList: [Person] {
    if let members = castMembers, !members.isEmpty {
      return members.compactMap { m in
        let name = m.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return Person(id: m.personId.map(String.init), name: name,
                      role: m.character, imageId: m.imageId)
      }
    }
    return cast ?? []
  }

  /// The name to show for this item.
  ///
  /// For an episode, the real episode name when the server has one — `title` is
  /// filename-derived and often reads like "Show.S02E04.1080p". Falls back to `title`
  /// for everything else, and for an episode the scanner could not name (TASK-870).
  var displayTitle: String {
    if type == "episode", let episodeTitle, !episodeTitle.trimmingCharacters(in: .whitespaces).isEmpty {
      return episodeTitle
    }
    return title
  }

  /// The name a DOWNLOAD carries (FR-042, TASK-980). An episode's own title is not an identity
  /// ("Pilot" exists in every show), so an episode reads "Show · S1 · E2 · Title". Parts the
  /// server did not supply are left out rather than guessed, and a title that merely repeats the
  /// show name (or is blank) is not shown twice. Anything that is not an episode is `displayTitle`.
  var downloadTitle: String {
    guard type == "episode" else { return displayTitle }
    func clean(_ text: String?) -> String? {
      let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return trimmed.isEmpty ? nil : trimmed
    }
    let show = clean(showName)
    var parts: [String] = []
    if let show { parts.append(show) }
    if let seasonNumber { parts.append("S\(seasonNumber)") }
    if let episodeNumber { parts.append("E\(episodeNumber)") }
    // A blank episode title falls back to the raw (filename-derived) title only when there is no
    // show name to identify the episode by; otherwise the show and S/E are the label.
    let name = clean(episodeTitle) ?? (show == nil ? clean(title) : nil)
    if let name, name.caseInsensitiveCompare(show ?? "") != .orderedSame { parts.append(name) }
    return parts.isEmpty ? displayTitle : parts.joined(separator: " \u{00B7} ")
  }

  // MARK: - Derived format badges

  /// Short, capitalised quality/format badges for display, e.g. ["4K", "HDR-ready", "5.1"].
  /// Derived from resolution, codec, and channel count. Empty when specs are unknown.
  var qualityBadges: [String] {
    var badges: [String] = []
    if let w = width, let h = height {
      let longEdge = max(w, h)
      switch longEdge {
      case 3840...:        badges.append("4K")
      case 2560..<3840:    badges.append("1440p")
      case 1900..<2560:    badges.append("1080p")
      case 1200..<1900:    badges.append("720p")
      default: break
      }
    }
    // HEVC/AV1 commonly carry HDR; without color metadata we label the codec instead.
    switch (videoCodec ?? "").lowercased() {
    case "hevc", "h265": badges.append("HEVC")
    case "av1":          badges.append("AV1")
    default: break
    }
    if let ch = audioChannels {
      switch ch {
      case 8...:  badges.append("7.1")
      case 6, 7:  badges.append("5.1")
      default: break
      }
    }
    switch (audioCodec ?? "").lowercased() {
    case "truehd", "eac3": badges.append("Atmos-ready")
    case "dts":            badges.append("DTS")
    default: break
    }
    return badges
  }
}

// MARK: - Playback

struct Chapter: Decodable, Sendable {
  let id: Int
  let title: String
  let startSecs: Double
  let endSecs: Double
}

struct PlaybackInfo: Decodable {
  let kind: String
  /// Server-side playback session id. Needed to RELEASE the session when playback ends
  /// (POST /playback/{id}/stop) — without it, every play held an ffmpeg transcode and its
  /// temp directory until the server's idle reaper caught it. Optional: servers older
  /// than 0.3.5 only embed the id inside streamUrl/hlsMasterUrl, so the client falls back
  /// to parsing it from those (see PlaybackInfo.resolvedSessionID).
  let sessionId: String?
  /// Where this transcode BEGINS in the source, in seconds.
  ///
  /// The HLS playlist's own timeline always starts at 0, so when a session was started
  /// mid-file (via `?start=`) every position must be offset by this to get real media
  /// time. 0 or absent means the transcode starts at the beginning — the normal case, and
  /// what older servers always did.
  let startSeconds: Double?
  let streamUrl: URL?
  let hlsMasterUrl: URL?
  let resumePositionSeconds: Int
  // Authoritative full runtime from the server's scan-time probe. A live-window HLS
  // playlist only reports the duration transcoded so far (the file transcodes at ~5x
  // realtime, so most isn't written at playback start), which makes AVPlayer's scrubber
  // pin to the end. The player falls back to this when it's larger than the item's
  // reported duration. Optional for backward compatibility with older servers.
  let durationSeconds: Int?
  let chapters: [Chapter]?
  let quality: String?
  // TASK-828: semantic subtitle metadata from the server's /playback response.
  // Additive — older servers omit it, so it's optional. The player still discovers
  // the actual text renditions from the HLS manifest; this array supplies the
  // "full vs forced vs image" semantics AVFoundation can't infer, plus which single
  // forced track should auto-enable (translation of foreign scenes).
  let subtitles: [Subtitle]?

  var isConverted: Bool { kind == "hls" }

  /// The session id, falling back to parsing it out of the stream URL for older servers.
  ///
  /// Both URL shapes are `/api/v1/playback/{sessionId}/...`, so the id is the path
  /// component immediately after "playback".
  var resolvedSessionID: String? {
    if let sessionId, !sessionId.isEmpty { return sessionId }
    guard let url = hlsMasterUrl ?? streamUrl else { return nil }
    let parts = url.pathComponents
    guard let idx = parts.firstIndex(of: "playback"), parts.index(after: idx) < parts.endIndex else {
      return nil
    }
    return parts[parts.index(after: idx)]
  }
}

/// A single subtitle track as described by the frozen `/playback subtitles[]` contract
/// (TASK-826). Matched to the player's AVMediaSelectionOptions by `language` (and `forced`
/// characteristic), not by array index — image subs occupy a slot but produce no rendition.
/// A subtitle track.
///
/// Every field decodes defensively. `PlaybackInfo.subtitles` is deliberately `[Subtitle]?`
/// so an older server that omits the key still plays — but that tolerance was defeated by
/// declaring all seven fields non-optional here: a server sending `subtitles` with any
/// subset of keys failed the whole PlaybackInfo decode, blanking the player screen rather
/// than degrading to "no subtitles". Missing fields now fall back to their neutral value.
struct Subtitle: Decodable, Hashable {
  /// HLS subtitle rendition playlist URL. `""` for image subs and direct/remux responses.
  let url: String
  /// BCP-47-ish lowercased tag (`"en"`, `"de"`); `"und"` when unknown.
  let language: String
  /// Human display label; already carries a `(Forced)` suffix for forced tracks.
  let name: String
  /// `"full"` | `"forced"` | `"image"`.
  let type: String
  /// True for translation-only/forced tracks.
  let forced: Bool
  /// Source-flagged default. Advisory.
  let `default`: Bool
  /// At most one track per item. When true, the client turns this track ON at
  /// playback start with no user action (foreign-scene translation case).
  let autoEnable: Bool

  enum CodingKeys: String, CodingKey {
    case url, language, name, type, forced, `default`, autoEnable
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    url = (try? c.decode(String.self, forKey: .url)) ?? ""
    language = (try? c.decode(String.self, forKey: .language)) ?? "und"
    type = (try? c.decode(String.self, forKey: .type)) ?? "full"
    forced = (try? c.decode(Bool.self, forKey: .forced)) ?? false
    `default` = (try? c.decode(Bool.self, forKey: .default)) ?? false
    autoEnable = (try? c.decode(Bool.self, forKey: .autoEnable)) ?? false
    // Name last: falls back to the language tag so a track is never unlabelled in the picker.
    name = (try? c.decode(String.self, forKey: .name)) ?? language.uppercased()
  }

  enum Kind: String { case full, forced, image, unknown }
  var kind: Kind { Kind(rawValue: type) ?? .unknown }
  /// Image subs are surfaced but never fetched/selectable.
  var isImage: Bool { kind == .image }
}

// MARK: - Progress

/// Response of GET /api/v1/suggested — the Suggested rail, resolved server-side.
struct SuggestedResponse: Decodable {
  /// The genre the items were chosen from, for the rail's subtitle. Empty when the server
  /// had nothing to seed from (no progress yet), which is the ordinary first-run case.
  let genre: String
  let items: [ItemSummary]
}

struct ProgressRequest: Encodable {
  let positionSeconds: Int
  let durationSeconds: Int
  let state: String?
  /// When the viewer was actually at this position (RFC3339), not when this is uploaded.
  ///
  /// The server orders writes by this time (FRD-001 FR-014): the later watch wins, so an
  /// offline backlog replayed after a reconnect cannot overwrite a newer position from another
  /// device. A time later than the server's receive time counts as the receive time. Nil
  /// falls back to the receive time; optional so an older server ignores it harmlessly.
  let watchedAt: String?

  /// Defaulted so a live write reads as it always did — `watchedAt` is only meaningful when
  /// replaying a queued row, and requiring it at every call site would be noise.
  init(positionSeconds: Int, durationSeconds: Int, state: String?, watchedAt: String? = nil) {
    self.positionSeconds = positionSeconds
    self.durationSeconds = durationSeconds
    self.state = state
    self.watchedAt = watchedAt
  }
}

struct ProgressResponse: Decodable {
  let ok: Bool
  /// Whether the server actually STORED this write, or discarded it as superseded by a
  /// write that happened later (ordered by `watchedAt`, ties by arrival; FRD-001 FR-014).
  /// The server added this field specifically so a discarded write stops looking like a
  /// successful one — a flat 200 is how "Mark Unwatched" appeared to work while changing
  /// nothing. Optional so older servers that omit it still decode.
  let applied: Bool?
}

struct ProgressBatchResponse: Decodable {
  let progress: [String: ItemProgress]
}

// MARK: - TMDb Manual Fix

struct TMDbCandidate: Decodable, Identifiable {
  let tmdbId: Int
  let title: String
  let year: Int?
  let overview: String?
  let posterPath: String?
  let type: String

  var id: Int { tmdbId }

  var posterURL: URL? {
    guard let path = posterPath, !path.isEmpty else { return nil }
    return URL(string: "https://image.tmdb.org/t/p/w342\(path)")
  }
}

struct TMDbSearchResponse: Decodable {
  let results: [TMDbCandidate]
}

// MARK: - Pairing

struct PairingCodeResponse: Decodable {
  let code: String
  let expiresInSeconds: Int

  /// The server sends `expires_in_seconds` in snake_case — the ONLY snake_case key in an
  /// otherwise camelCase API (backend main.go, handlePairingGenerate).
  ///
  /// Without this mapping the decode threw `keyNotFound` on every call, so
  /// `generatePairingCode()` always failed and the Apple TV pairing screen could never
  /// display a code. It failed silently: AppState catches the error into `pairingError`,
  /// so the UI showed a generic failure rather than anything pointing at a decode problem.
  ///
  /// Fixed here rather than by renaming the server key (which would break already-deployed
  /// clients) or by setting a global `.convertFromSnakeCase` strategy (which would break
  /// every other response, all of which are camelCase). Same defect class as the
  /// `ItemsResponse.total` bug that silently broke Watchlist on every platform.
  enum CodingKeys: String, CodingKey {
    case code
    case expiresInSeconds = "expires_in_seconds"
  }
}

struct PairingCodeExchangeRequest: Encodable {
  let code: String
}

/// How the device that generated a pairing code reaches the server (TASK-972, FR-117). Sent
/// with the generate request and handed back by the exchange, so a device that found the
/// server on its local network can still reach it from anywhere else. Every field is
/// optional: the server drops anything that is not a plain address, and an older server
/// ignores the body and answers with no `server` at all.
struct PairingServerInfo: Codable, Equatable {
  var quickConnectId: String?
  var lanAddress: String?
  var wanAddress: String?

  var isEmpty: Bool { quickConnectId == nil && lanAddress == nil && wanAddress == nil }
}

/// The pairing exchange's answer: a session, plus the generating device's connection details
/// when it sent any.
struct PairingExchangeResponse: Decodable {
  let token: String
  let user: LoginResponse.User
  let server: PairingServerInfo?
}

// MARK: - Delta Sync

struct ServerVersion: Decodable {
  let serverVersion: String
  let minClientVersion: String
  let capabilities: [String]
}

struct NormalizeStatusResponse: Decodable {
  struct Entry: Decodable, Identifiable, Equatable {
    let itemId: String
    let code: String?
    let path: String?

    var id: String { itemId }
    var fileName: String { path.map { ($0 as NSString).lastPathComponent } ?? itemId }
  }

  let enabled: Bool
  let retired: [Entry]?
}

struct SyncStatusResponse: Decodable {
  let itemSeq: Int
  let progressSeq: Int
  /// Optional because the server already calls this a placeholder it intends to remove
  /// (`"totalItems": 0`, main.go — the COUNT(*) behind it was dropped as a full table scan).
  ///
  /// This is the worst possible field to leave non-optional: syncStatus() is the SECOND
  /// reconnect probe, so the day the server stops emitting the placeholder, every reconnect
  /// would throw a DecodingError and the app would go permanently unreachable — with a
  /// connection error pointing at a server that was answering fine.
  let totalItems: Int?
  var effectiveTotalItems: Int { totalItems ?? 0 }
}

struct SyncHeartbeatResponse: Decodable {
  let itemSeq: Int
  let progressSeq: Int
  let serverTimeMs: Int64
}

struct SyncItemsResponse: Decodable {
  let items: [ItemSummary]
  let nextSeq: Int
  let hasMore: Bool
  let nextAfterRowid: Int?
}

struct SyncDeletedResponse: Decodable {
  let deletedIds: [String]
  let asOf: Int
}

// MARK: - Genres

struct GenreCount: Decodable, Hashable, Identifiable {
  let name: String
  let count: Int
  var id: String { name }
}

struct GenresResponse: Decodable {
  let genres: [GenreCount]
}


// MARK: - Collections (FRD-002 §9)

/// One browse collection from GET /collections (FR-270–FR-276). Every field is server data:
/// which collections a profile gets, their titles and their order are decided by the server's
/// one definition (FR-271), so the client renders this list as-is and never re-derives it.
struct MediaCollection: Decodable, Hashable, Identifiable, Sendable {
  let id: String
  let title: String
  /// `studio` | `theme` | `genre`. Display only.
  let kind: String
  /// Titles visible to the active profile, counted by the server.
  let itemCount: Int
  /// Artwork for the tile: the poster of a member title, nil when none has one.
  let posterImageId: String?
}

struct CollectionsResponse: Decodable, Sendable {
  let collections: [MediaCollection]
}
