import Testing
@testable import DSM_Video

@Suite("A scrub reaches any point of a converting title (FR-320)")
struct StreamReachTests {
  private func needs(_ target: Double, start: Double = 0, end: Double? = 150,
                     complete: Bool = false, converted: Bool = true) -> Bool {
    StreamReach.needsNewStream(target: target, streamStart: start, seekableEnd: end,
                               isComplete: complete, isConverted: converted)
  }

  @Test("a point past the converted part opens a new stream; a point inside does not")
  func growingStream() {
    #expect(needs(1200))
    #expect(needs(10, end: nil))
    #expect(!needs(150))
    #expect(!needs(20))
  }

  @Test("limits are measured from where the stream starts in the film")
  func midFilmStream() {
    #expect(needs(1199, start: 1200))
    #expect(needs(0, start: 1200, complete: true))
    #expect(!needs(1300, start: 1200))
    #expect(needs(1351, start: 1200))
  }

  @Test("a finished conversion or a file that plays directly seeks in place")
  func seeksInPlace() {
    #expect(!needs(5000, complete: true))
    #expect(!needs(5000, end: nil, converted: false))
  }

  @Test("a saved place opens the stream there, once, on a server that can")
  func coldStart() {
    #expect(StreamReach.coldStart(opening: 900, requested: 0, isConverted: true, reportedStart: 0) == 900)
    #expect(StreamReach.coldStart(opening: 900, requested: 900, isConverted: true, reportedStart: 0) == nil)
    #expect(StreamReach.coldStart(opening: 900, requested: 0, isConverted: true, reportedStart: nil) == nil)
    #expect(StreamReach.coldStart(opening: 900, requested: 0, isConverted: false, reportedStart: 0) == nil)
    #expect(StreamReach.coldStart(opening: 0, requested: 0, isConverted: true, reportedStart: 0) == nil)
  }

  @Test("a server that ignored the requested start is not asked again")
  func noLoopOnOldServers() {
    #expect(StreamReach.canReopen(isConverted: true, requested: 0, reportedStart: 0))
    #expect(StreamReach.canReopen(isConverted: true, requested: 900, reportedStart: 893))
    #expect(StreamReach.canReopen(isConverted: true, requested: 5, reportedStart: 0))
    #expect(!StreamReach.canReopen(isConverted: true, requested: 900, reportedStart: 0))
    #expect(!StreamReach.canReopen(isConverted: true, requested: 0, reportedStart: nil))
    #expect(!StreamReach.canReopen(isConverted: false, requested: 0, reportedStart: 0))
  }
}
