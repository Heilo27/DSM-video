import Foundation

nonisolated enum ChapterSkip {
    static let boundaryTolerance: Double = 1
    static let endMargin: Double = 3

    static func hasNextChapter(starts: [Double], currentTime: Double, duration: Double) -> Bool {
        nextStart(starts: starts, currentTime: currentTime, duration: duration) != nil
    }

    static func target(starts: [Double], currentTime: Double, duration: Double) -> Double {
        nextStart(starts: starts, currentTime: currentTime, duration: duration)
            ?? max(0, duration - endMargin)
    }

    private static func nextStart(starts: [Double], currentTime: Double, duration: Double) -> Double? {
        starts.filter { $0 > currentTime + boundaryTolerance && $0 < duration }.min()
    }
}
