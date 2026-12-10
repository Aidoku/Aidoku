//
//  MangaBakaModelsTests.swift
//  Aidoku
//
//  Created by Eira on 12/10/26.
//

@testable import Aidoku
import Foundation
import Testing

struct MangaBakaModelsTests {
    private func encodedObject(_ entry: MangaBakaLibraryEntry) throws -> [String: Any] {
        let data = try JSONEncoder().encode(entry)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func testEncodesFinishDateUnderFinishDateKey() throws {
        let entry = MangaBakaLibraryEntry(
            startDate: "2026-01-02",
            finishDate: "2026-03-04"
        )
        let object = try encodedObject(entry)
        #expect(object["start_date"] as? String == "2026-01-02")
        #expect(object["finish_date"] as? String == "2026-03-04")
    }

    @Test func testFinishDateDoesNotOverwriteStartDate() throws {
        let entry = MangaBakaLibraryEntry(finishDate: "2026-03-04")
        let object = try encodedObject(entry)
        #expect(object["start_date"] == nil)
        #expect(object["finish_date"] as? String == "2026-03-04")
    }

    @Test func testClearedFinishDateEncodesNullFinishDate() throws {
        let entry = MangaBakaLibraryEntry(finishDate: "1970-01-01")
        let object = try encodedObject(entry)
        #expect(object["start_date"] == nil)
        #expect(object["finish_date"] is NSNull)
    }

    @Test func testClearedStartDateEncodesNullStartDate() throws {
        let entry = MangaBakaLibraryEntry(startDate: "1969-12-31")
        let object = try encodedObject(entry)
        #expect(object["start_date"] is NSNull)
        #expect(object["finish_date"] == nil)
    }
}
