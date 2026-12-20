import Foundation
import Testing
@testable import DSM_Video

@MainActor struct NotConvertedFilesTests {
  private func decode(_ json: String) throws -> NormalizeStatusResponse {
    try JSONDecoder().decode(NormalizeStatusResponse.self, from: Data(json.utf8))
  }

  @Test func groupsFilesByReasonAndSortsByName() throws {
    let status = try decode(#"""
      {"enabled":true,"queued":0,"retired":[
        {"itemId":"1","code":"duplicate","reason":"x","path":"/v/Episode 10.mkv"},
        {"itemId":"2","code":"picture_subtitles","reason":"x","path":"/v/Film.mkv"},
        {"itemId":"3","code":"duplicate","reason":"x","path":"/v/Episode 2.mkv"}]}
      """#)
    let groups = NotConvertedGroup.groups(from: try #require(status.retired))
    #expect(groups.map(\.reason) == [.pictureSubtitles, .duplicate])
    #expect(groups.last?.files.map(\.fileName) == ["Episode 2.mkv", "Episode 10.mkv"])
  }

  @Test func aServerWithoutReasonCodesStillListsItsFiles() throws {
    let status = try decode(#"{"enabled":true,"retired":[{"itemId":"it_1","reason":"old"},{"itemId":"it_2","code":"new_code"}]}"#)
    let groups = NotConvertedGroup.groups(from: try #require(status.retired))
    #expect(groups.map(\.reason) == [.other])
    #expect(groups.first?.files.map(\.fileName) == ["it_1", "it_2"])
  }

  @Test func aServerWithConversionOffHasNoList() throws {
    #expect(try decode(#"{"enabled":false,"reason":"off"}"#).retired == nil)
  }
}
