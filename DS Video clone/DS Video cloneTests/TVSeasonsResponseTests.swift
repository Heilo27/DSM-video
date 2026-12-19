import Foundation
import Testing
@testable import DSM_Video

@MainActor
@Suite("Show seasons response")
struct TVSeasonsResponseTests {
  private func decode(_ json: String) throws -> TVSeasonsResponse {
    try JSONDecoder().decode(TVSeasonsResponse.self, from: Data(json.utf8))
  }

  @Test func decodesTheSummaryWhenTheServerSendsOne() throws {
    let response = try decode("""
    { "seasons": [ {"seasonNumber": 1, "episodeCount": 6} ], "summary": "Two sentences. Right here." }
    """)
    #expect(response.summary == "Two sentences. Right here.")
    #expect(response.seasons == [TVSeason(seasonNumber: 1, episodeCount: 6)])
  }

  @Test func decodesANullSummaryAsNil() throws {
    let response = try decode("""
    { "seasons": [ {"seasonNumber": 1, "episodeCount": 6} ], "summary": null }
    """)
    #expect(response.summary == nil)
    #expect(response.seasons.count == 1)
  }

  @Test func decodesAnOlderServerThatOmitsTheKey() throws {
    let response = try decode("""
    { "seasons": [ {"seasonNumber": 2, "episodeCount": 4} ] }
    """)
    #expect(response.summary == nil)
    #expect(response.seasons == [TVSeason(seasonNumber: 2, episodeCount: 4)])
  }
}
