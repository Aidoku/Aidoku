import Foundation

/// Delays are measured from the last reader event. A change to the leading
/// visible image provides the pace signal, independent of scroll callbacks.
struct TranslationWorkPolicy {
    let automaticDelay: UInt64?
    let warmupDelay: UInt64?
    let nextDelay: UInt64?

    init(interval: TimeInterval, thermal: ProcessInfo.ThermalState, lowPower: Bool) {
        let rapid = interval < 0.65
        let reduced = lowPower || thermal != .nominal
        automaticDelay = thermal == .critical ? nil : (reduced ? 650 : rapid ? 460 : 200)
        warmupDelay = reduced ? nil : (rapid ? 420 : 170)
        nextDelay = reduced ? nil : (rapid ? 1400 : interval < 2 ? 450 : 800)
    }
}
