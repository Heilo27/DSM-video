import Foundation

struct DownloadPlayerLaunch: Identifiable {
  let id = UUID()
  let item: DownloadedItem
  let profileID: String
  let resumeSeconds: Int

  @MainActor
  static func open(
    itemID: String,
    current: DownloadPlayerLaunch?,
    manager: DownloadManager
  ) -> DownloadPlayerLaunch? {
    guard current == nil,
          let playable = manager.playableDownloadedItem(itemId: itemID) else { return nil }
    let profileID = manager.activeResumeProfileID
    return DownloadPlayerLaunch(
      item: playable,
      profileID: profileID,
      resumeSeconds: manager.resumePosition(of: playable, profileID: profileID))
  }
}

struct DownloadProgressTracker {
  static let syncInterval: TimeInterval = 10
  static let seekThreshold = 15

  private var lastSyncTime: Date = .distantPast
  private var lastSyncedPosition = 0
  private var livePosition = 0
  private var liveDuration = 0

  mutating func record(position: Int, duration: Int, now: Date = Date()) -> Bool {
    livePosition = position
    liveDuration = duration
    let isFirstSync = lastSyncedPosition == 0 && position > 5
    guard now.timeIntervalSince(lastSyncTime) >= Self.syncInterval
            || abs(position - lastSyncedPosition) >= Self.seekThreshold
            || isFirstSync else { return false }
    lastSyncTime = now
    lastSyncedPosition = position
    return true
  }

  var exitSave: (position: Int, duration: Int)? {
    guard livePosition > 0, liveDuration > 0 else { return nil }
    return (livePosition, liveDuration)
  }
}
