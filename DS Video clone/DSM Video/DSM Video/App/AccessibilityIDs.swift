import Foundation

/// Stable accessibility identifiers for UI testing.
///
/// WHY THIS EXISTS
/// ---------------
/// Before this file the app had ZERO accessibility identifiers across ~23K lines, so the only
/// way a UI test could find a control was by its visible label. That makes every test hostage
/// to copy edits: rewording a button breaks the suite, and — worse — a test that silently
/// stops finding its element reports success having verified nothing. Two P0s shipped in the
/// 1.3.6 cycle (every download writing a 22-byte error body; the player's error screen being
/// inescapable) precisely because no automated test could reach those controls.
///
/// RULES
/// -----
/// 1. Identifiers are API. Never rename one to match new UI copy — tests depend on it.
/// 2. `accessibilityIdentifier` is for TESTS. `accessibilityLabel` is for VOICEOVER. Setting an
///    identifier never replaces a label, and a label is never a substitute for an identifier.
/// 3. Add the identifier in the same commit as the control. A control without one cannot be
///    asserted on, which is how a dead control survives review.
/// 4. Anything a user taps on a money path — playback, downloads, login, a destructive action —
///    MUST have one.
enum A11y {

  // MARK: - Server setup / login

  enum Setup {
    static let addressField = "setup.address"
    static let usernameField = "setup.username"
    static let passwordField = "setup.password"
    static let connectButton = "setup.connect"
    static let errorText = "setup.error"
    /// The "How to install the server" link under the error, shown only when no server answered (FR-152).
    static let installLink = "setup.installLink"
    static let revealPasswordButton = "setup.revealPassword"
    /// Keyboard-accessory Done. The only way to reach Connect once the keyboard is up
    /// and the form is too short to scroll (TASK-906).
    static let keyboardDoneButton = "setup.keyboardDone"
    /// "Have a code from your Apple TV?" and its code entry (FR-117, TASK-972). iOS only.
    static let pairingCodeToggle = "setup.pairingCodeToggle"
    static let pairingCodeField = "setup.pairingCode"
    static let pairButton = "setup.pair"
  }

  // MARK: - Main navigation

  /// The five tabs in MainView's TabView, in order.
  ///
  /// THESE DO NOT REACH THE TAB BUTTONS, AND CANNOT — address a tab by its LABEL instead
  /// (`app.buttons["Home"]`). SwiftUI's system tab bar does not expose
  /// accessibilityIdentifier on the tab button on this OS. Measured on iOS 26: a captured UI
  /// hierarchy shows all five buttons rendered with correct labels and zero identifier
  /// attributes, and three placements were tried — on the Label inside .tabItem (what
  /// MainView still does), on the content view, and via the iOS 18 Tab(_:systemImage:) API —
  /// all giving identifier(tab.home)=false. It is not a placement problem. TASK-909.
  ///
  /// Kept rather than deleted because MainView applies them and they cost nothing; if a
  /// future SDK starts propagating them, the wiring is already in place. Do not write a test
  /// that looks a tab up by these — that is how testTabIdentifierMirrorIsComplete came to
  /// report success for years while addressing nothing.
  ///
  /// (Historical: `shows` was also stale — there is no Shows tab. Search moved into each
  /// library's toolbar and the fifth slot is Watchlist.)
  enum Tab {
    static let home = "tab.home"
    static let libraries = "tab.libraries"
    static let downloads = "tab.downloads"
    static let watchlist = "tab.watchlist"
    static let settings = "tab.settings"
  }

  // MARK: - Item detail

  enum ShowPage {
    static let resumeButton = "showPage.resume"
    static let fixInfoButton = "showPage.fixInfo"
    static let moreButton = "showPage.more"
    static let synopsis = "showPage.synopsis"
    static let synopsisToggle = "showPage.synopsisToggle"
    static func seasonTab(_ index: Int) -> String { "showPage.season.\(index)" }
    static func episodeCard(_ index: Int) -> String { "showPage.episode.\(index)" }
  }

  enum Detail {
    static let playButton = "detail.play"
    static let fromBeginningButton = "detail.fromBeginning"
    static let watchlistButton = "detail.watchlist"
    static let markWatchedButton = "detail.markWatched"
    static let downloadButton = "detail.download"
    static let nextEpisodeButton = "detail.nextEpisode"
    static let downloadError = "detail.downloadError"
    static let retryButton = "detail.retry"
    static let title = "detail.title"
  }

  // MARK: - Player

  enum Player {
    static let root = "player.root"
    static let errorOverlay = "player.errorOverlay"
    static let errorRetryButton = "player.error.retry"
    static let errorDismissButton = "player.error.dismiss"
    static let playPauseButton = "player.playPause"
    static let closeButton = "player.close"
    static let scrubber = "player.scrubber"
  }

  // MARK: - Downloads

  enum Downloads {
    static let list = "downloads.list"
    static let emptyState = "downloads.empty"
    /// Row for a completed download. Suffix with the item id.
    static func row(_ itemID: String) -> String { "downloads.row.\(itemID)" }
    /// Failure row carrying a retry affordance. Suffix with the item id.
    static func failedRow(_ itemID: String) -> String { "downloads.failed.\(itemID)" }
    static let retryButton = "downloads.retry"
  }

  // MARK: - Shared

  enum Shared {
    /// The empty-state container. A screen showing this when a fetch FAILED (rather than when
    /// there is genuinely nothing) is the "state that lies" defect — tests assert on which of
    /// these two is presented, so they must be distinguishable.
    static let emptyState = "shared.emptyState"
    static let errorState = "shared.errorState"
    static let retryButton = "shared.retry"
    static let offlineBanner = "shared.offlineBanner"
    /// This device's local store could not open (TASK-1012).
    static let localStoreBanner = "shared.localStoreBanner"
    /// This device's local store was damaged and rebuilt empty on this launch (TASK-1034).
    static let localStoreRecoveryBanner = "shared.localStoreRecoveryBanner"
    /// A short-lived message about a change that just failed (TASK-989).
    static let transientNotice = "shared.transientNotice"
    static let loadingIndicator = "shared.loading"
    /// The "your server is out of date" notice and its parts (FR-149).
    static let serverUpdateCard = "shared.serverUpdate.card"
    static let serverUpdateTitle = "shared.serverUpdate.title"
    static let serverUpdateDownload = "shared.serverUpdate.download"
    static let serverUpdateDismiss = "shared.serverUpdate.dismiss"
  }

  enum Diagnostics {
    static let settingsRow = "settings.diagnosticLog"
    static let entry = "diagnostics.entry"
  }

  // MARK: - Profiles (FRD-002)

  /// Every profile control's identifier. Their one home; UIID.Profile in UITestSupport.swift mirrors them.
  enum Profile {
    static let activeProfileChip = "home.activeProfile"
    static let manageProfilesRow = "settings.manageProfiles"
    static let restrictedEmptyState = "emptyState.restricted"

    enum Picker {
      static let manageButton = "profilePicker.manage"
      static let addButton = "profilePicker.add"
      static func profileTile(named name: String) -> String { "profilePicker.profile.\(name)" }
    }

    enum PinPad {
      static let message = "pinPad.message"
      static let forgotButton = "pinPad.forgot"
      static let cancelButton = "pinPad.cancel"
      static let deleteButton = "pinPad.delete"
      static func key(_ digit: String) -> String { "pinPad.key.\(digit)" }
    }

    enum Manage {
      static let addButton = "profileManage.add"
      static let doneButton = "profileManage.done"
      static func profileRow(named name: String) -> String { "profileManage.profile.\(name)" }
    }

    enum OwnerPinReset {
      static let passwordField = "ownerPinReset.password"
      static let codeField = "ownerPinReset.code"
      static let error = "ownerPinReset.error"
      static let resetButton = "ownerPinReset.reset"
      static let cancelButton = "ownerPinReset.cancel"
      static let choosePin = "ownerPinReset.choosePin"
    }

    enum Editor {
      static let nameField = "profileEditor.name"
      static let error = "profileEditor.error"
      static let saveButton = "profileEditor.save"
      static let cancelButton = "profileEditor.cancel"
      static let deleteButton = "profileEditor.delete"
      static let nameReason = "profileEditor.nameReason"
      static let nameCounter = "profileEditor.nameCounter"
      static let pinSet = "profileEditor.pinSet"
      static let pinRemove = "profileEditor.pinRemove"
      static func level(_ value: Int) -> String { "profileEditor.level.\(value)" }
    }
  }
}
