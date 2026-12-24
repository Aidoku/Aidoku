import AidokuRunner

extension AidokuRunner.Chapter {
    struct DuplicateKey: Hashable {
        let language: String?
        let chapterNumber: Float?
        let volumeNumber: Float?
        let title: String?
    }

    var duplicateKey: DuplicateKey {
        .init(
            language: language,
            chapterNumber: chapterNumber,
            volumeNumber: volumeNumber,
            title: chapterNumber == nil ? title ?? key : nil
        )
    }

    var scanlatorNames: [String] {
        if let scanlators, !scanlators.isEmpty {
            scanlators
        } else {
            [""]
        }
    }

    var formattedScanlators: String {
        scanlatorNames
            .map { $0.isEmpty ? NSLocalizedString("NO_SCANLATOR") : $0 }
            .joined(separator: ", ")
    }
}

extension [String] {
    func sortedByFrequency() -> [String] {
        reduce(into: [:]) { counts, name in counts[name, default: 0] += 1 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
    }
}
