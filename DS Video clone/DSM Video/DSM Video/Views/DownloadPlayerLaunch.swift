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
