import Foundation

/// Bounded reconnect policy, independent of radio or UI. No command replay.
nonisolated enum NORecoveryPolicy {
    static let normalDelays = [2,5,10]
    static let updateDelays = [2,5,10,15,20,30]
    static func delay(attempt: Int, updating: Bool) -> Int? {
        guard attempt > 0 else { return nil }
        if updating { return updateDelays[min(attempt-1,updateDelays.count-1)] }
        return normalDelays.indices.contains(attempt-1) ? normalDelays[attempt-1] : nil
    }
    static func sameDevice(expected: UUID?, actual: UUID?) -> Bool {
        guard let expected,let actual else { return false }
        return expected == actual
    }
    /// Resuming a live session is distinct from optional cold-launch reconnect.
    /// Never reconnect in background or to a different remembered identity.
    static func mayReconnectForeground(active: Bool,automatic: Bool,resuming: UUID?,remembered: UUID?) -> Bool {
        active && remembered != nil && (automatic || sameDevice(expected:resuming,actual:remembered))
    }
    static func mayRecover(expected: UUID?, remembered: UUID?, now: Date, deadline: Date, enabled: Bool) -> Bool {
        enabled && sameDevice(expected:expected,actual:remembered) && now < deadline
    }
    /// Progress UI is sampled; final and phase-changing receipts always publish.
    static func publishProgress(previousPhase: UInt8?, phase: UInt8, offset: Int, size: Int, elapsed: TimeInterval) -> Bool {
        previousPhase != phase || offset == size || elapsed >= 0.1
    }
}
