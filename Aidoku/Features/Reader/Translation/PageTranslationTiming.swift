import Foundation

/// Timing of the last successful foreground translation. No page identifiers,
/// content, or account data are retained. Intervals are in milliseconds.
@MainActor
final class PageTranslationTiming {
    static private(set) var last: PageTranslationTiming?

    private let start = ProcessInfo.processInfo.systemUptime
    private var elapsed: Int { Int(((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded()) }
    private var serviceStart = 0
    private(set) var ocr = 0
    private(set) var service: Int?
    private(set) var first: Int?
    private(set) var total = 0

    func recognized() { ocr = elapsed }
    func translating() { serviceStart = elapsed }
    func translated() { service = elapsed - serviceStart }
    func revealed() {
        if first == nil { first = elapsed }
    }

    func displayed() {
        revealed()
        total = elapsed
        if !AppSettings.general.incognitoMode.get() { Self.last = self }
    }
}
