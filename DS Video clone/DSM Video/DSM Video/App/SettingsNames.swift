import Foundation

enum SettingsText {
  static let screenTitle = "Settings"

  static let appearance = "Appearance"
  static let playback = "Playback"
  static let subtitles = "Subtitles"
  static let profile = "Profile"
  static let server = "Server"

  static let theme = "Theme"
  static let videoQuality = "Video Quality"
  static let playbackSpeed = "Playback Speed"
  static let textSize = "Text Size"
  static let textColor = "Text Color"
  static let subtitleBackground = "Subtitle Background"
  static let switchProfile = "Switch Profile"
  static let manageProfiles = "Manage Profiles"
  static let diagnosticLog = "Diagnostic Log"

  static let watchingAs = "Watching as"
  static let connectedTo = "Connected to"
  static let signedInAs = "Signed in as"

  static func serverDescription(isDemo: Bool, baseURL: String) -> String {
    if isDemo { return "Demo library, no server" }
    return baseURL.isEmpty ? "No server address saved" : baseURL
  }

  static let signOut = "Sign Out"
  static let signOutConfirmTitle = "Sign out?"

  static let changeServerMessage = "This signs you out, deletes all downloads on this device, and returns to setup so you can connect to a different server."

  #if os(tvOS)
  static let signOutMessage = "You will need to sign in again to watch on this Apple TV."
  #else
  static let signOutMessage = "This deletes all downloads on this device. You will need to sign in again to watch. Progress your server has not received yet is lost if the server cannot be reached."
  #endif
}

enum MetadataFixText {
  static let showAction = "Fix Show Info"
  static let movieAction = "Fix Movie Info"
  static let episodeAction = "Fix Episode Info"
}
