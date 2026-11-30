//
//  YearInReviewClock.swift
//  Aidoku
//
//  Created by skitty on 11/29/26.
//

import Darwin
import Foundation

// get current time from https date + age headers
struct YearInReviewServerClock: Sendable {
    func now() async throws -> Date {
        let requestURL = URL(string: "https://aidoku.app?id=\(UUID().uuidString)")!
        var request = URLRequest(url: requestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw YearInReviewServerClockError.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            throw YearInReviewServerClockError.invalidStatus
        }
        var age: TimeInterval = 0
        if let header = response.value(forHTTPHeaderField: "Age") {
            guard let seconds = TimeInterval(header), seconds.isFinite, seconds >= 0 else {
                throw YearInReviewServerClockError.invalidAge
            }
            age = seconds
        }
        guard
            let header = response.value(forHTTPHeaderField: "Date"),
            let date = Self.parseHTTPDate(header)
        else {
            throw YearInReviewServerClockError.invalidDate
        }
        return date.addingTimeInterval(age)
    }

    private static func parseHTTPDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.date(from: value)
    }
}

enum YearInReviewServerClockError: Error {
    case invalidResponse
    case invalidStatus
    case invalidAge
    case invalidDate
}

// elapsed time that isn't affected by device clock changes and includes sleep time
enum YearInReviewMonotonicTime {
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()

    static func now() -> TimeInterval {
        Double(mach_continuous_time()) * secondsPerTick
    }
}
