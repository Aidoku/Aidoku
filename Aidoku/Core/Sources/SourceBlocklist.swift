//
//  SourceBlocklist.swift
//  Aidoku
//
//  Sources this build never shows, never installs, and removes from the device.
//

import AidokuRunner
import Foundation

enum SourceBlocklist {
    /// Matched against the source id (with and without its language prefix) and its name,
    /// normalized to lowercase letters and numbers only.
    private static let blockedIdentifiers: Set<String> = [
        "nhentai",
        "ehentai",
        "hitomi",
        "comix"
    ]

    static func isBlocked(sourceId: String, name: String? = nil) -> Bool {
        let normalizedId = normalize(sourceId)
        if matches(normalizedId) {
            return true
        }
        // external source ids look like "en.nhentai"
        if let component = sourceId.split(separator: ".").last, matches(normalize(String(component))) {
            return true
        }
        if let name, matches(normalize(name)) {
            return true
        }
        return false
    }

    static func isBlocked(_ info: ExternalSourceInfo) -> Bool {
        isBlocked(sourceId: info.id, name: info.name)
    }

    static func isBlocked(_ info: SourceInfo) -> Bool {
        isBlocked(sourceId: info.sourceId, name: info.name)
    }

    static func filter(_ sources: [ExternalSourceInfo]) -> [ExternalSourceInfo] {
        sources.filter { !isBlocked($0) }
    }

    static func filter(_ sources: [SourceInfo]) -> [SourceInfo] {
        sources.filter { !isBlocked($0) }
    }

    private static func matches(_ normalizedValue: String) -> Bool {
        guard !normalizedValue.isEmpty else { return false }
        return blockedIdentifiers.contains { blocked in
            normalizedValue == blocked || normalizedValue.hasPrefix(blocked)
        }
    }

    private static func normalize(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

extension SourceManager {
    /// Deletes the blocked sources from the device. Safe to run on every launch.
    func removeBlockedSources() async {
        let blockedKeys: [String] = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getSources(context: context)
                .compactMap(\.id)
                .filter { SourceBlocklist.isBlocked(sourceId: $0) }
        }
        guard !blockedKeys.isEmpty else { return }
        for key in blockedKeys {
            LogManager.logger.info("Removing blocked source \(key)")
            await remove(sourceKey: key)
        }
    }
}
