import Foundation

nonisolated enum StreamReach {
    static let longestKeyframeGap: Double = 30

    static func needsNewStream(target: Double, streamStart: Double, seekableEnd: Double?,
                               isComplete: Bool, isConverted: Bool) -> Bool {
        guard isConverted else { return false }
        let local = target - streamStart
        if local < 0 { return true }
        if isComplete { return false }
        return local > (seekableEnd ?? 0)
    }

    static func coldStart(opening: Double, requested: Double, isConverted: Bool,
                          reportedStart: Double?) -> Double? {
        guard isConverted, reportedStart != nil, requested == 0, opening > 0 else { return nil }
        return opening
    }

    static func canReopen(isConverted: Bool, requested: Double, reportedStart: Double?) -> Bool {
        guard isConverted, let reportedStart else { return false }
        return requested - reportedStart <= longestKeyframeGap
    }
}
