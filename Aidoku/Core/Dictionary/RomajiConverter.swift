//
//  RomajiConverter.swift
//  Aidoku
//
//  Created by skitty on 7/25/26.
//

enum RomajiConverter {
    private static let kana: [String: String] = [
        "a": "あ", "i": "い", "u": "う", "e": "え", "o": "お",
        "ka": "か", "ki": "き", "ku": "く", "ke": "け", "ko": "こ",
        "sa": "さ", "shi": "し", "si": "し", "su": "す", "se": "せ", "so": "そ",
        "ta": "た", "chi": "ち", "ti": "ち", "tsu": "つ", "tu": "つ", "te": "て", "to": "と",
        "na": "な", "ni": "に", "nu": "ぬ", "ne": "ね", "no": "の",
        "ha": "は", "hi": "ひ", "fu": "ふ", "hu": "ふ", "he": "へ", "ho": "ほ",
        "ma": "ま", "mi": "み", "mu": "む", "me": "め", "mo": "も",
        "ya": "や", "yu": "ゆ", "yo": "よ",
        "ra": "ら", "ri": "り", "ru": "る", "re": "れ", "ro": "ろ",
        "wa": "わ", "wo": "を",
        "ga": "が", "gi": "ぎ", "gu": "ぐ", "ge": "げ", "go": "ご",
        "za": "ざ", "ji": "じ", "zi": "じ", "zu": "ず", "ze": "ぜ", "zo": "ぞ",
        "da": "だ", "di": "ぢ", "du": "づ", "de": "で", "do": "ど",
        "ba": "ば", "bi": "び", "bu": "ぶ", "be": "べ", "bo": "ぼ",
        "pa": "ぱ", "pi": "ぴ", "pu": "ぷ", "pe": "ぺ", "po": "ぽ",
        "kya": "きゃ", "kyu": "きゅ", "kyo": "きょ",
        "sha": "しゃ", "shu": "しゅ", "sho": "しょ", "sya": "しゃ", "syu": "しゅ", "syo": "しょ",
        "cha": "ちゃ", "chu": "ちゅ", "cho": "ちょ", "tya": "ちゃ", "tyu": "ちゅ", "tyo": "ちょ",
        "nya": "にゃ", "nyu": "にゅ", "nyo": "にょ",
        "hya": "ひゃ", "hyu": "ひゅ", "hyo": "ひょ",
        "mya": "みゃ", "myu": "みゅ", "myo": "みょ",
        "rya": "りゃ", "ryu": "りゅ", "ryo": "りょ",
        "gya": "ぎゃ", "gyu": "ぎゅ", "gyo": "ぎょ",
        "ja": "じゃ", "ju": "じゅ", "jo": "じょ", "jya": "じゃ", "jyu": "じゅ", "jyo": "じょ",
        "bya": "びゃ", "byu": "びゅ", "byo": "びょ",
        "pya": "ぴゃ", "pyu": "ぴゅ", "pyo": "ぴょ"
    ]

    private static let kanaByKey: [UInt32: String] = {
        var map: [UInt32: String] = Dictionary(minimumCapacity: kana.count)
        for (key, value) in kana {
            var packed: UInt32 = 0
            for byte in key.utf8 {
                packed = (packed << 8) | UInt32(byte)
            }
            map[packed] = value
        }
        return map
    }()

    // convert romaji text to possible hiragana text (e.g. yonya -> [よんや, よにゃ])
    static func hiraganaCandidates(for text: String) -> Set<String>? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)

        for char in text {
            if char.isWhitespace || char == "-" {
                continue
            }
            guard let ascii = char.asciiValue else {
                return nil
            }
            if ascii >= 0x41 && ascii <= 0x5A { // 'A'...'Z'
                bytes.append(ascii | 0x20)
            } else if (ascii >= 0x61 && ascii <= 0x7A) || ascii == 0x27 { // 'a'...'z' or '\''
                bytes.append(ascii)
            } else {
                return nil
            }
        }

        let n = bytes.count
        guard n > 0 else { return nil }

        // Backward reachability DP eliminates O(2^N) dead-end backtracking on unparseable inputs.
        var canReachEnd = [Bool](repeating: false, count: n + 1)
        canReachEnd[n] = true

        for i in stride(from: n - 1, through: 0, by: -1) {
            let b0 = bytes[i]
            let next = i + 1
            var reachable = false

            if next < n, b0 == bytes[next], isDoubleConsonant(b0), canReachEnd[next] {
                reachable = true
            }
            if !reachable, b0 == UInt8(ascii: "n") {
                if next == n {
                    reachable = true
                } else if bytes[next] == UInt8(ascii: "'") {
                    if canReachEnd[next + 1] { reachable = true }
                } else if !isVowel(bytes[next]) || bytes[next] == UInt8(ascii: "y") {
                    if canReachEnd[next] { reachable = true }
                }
            }
            if !reachable {
                let k1 = UInt32(b0)
                if canReachEnd[i + 1], kanaByKey[k1] != nil {
                    reachable = true
                } else if i + 2 <= n, canReachEnd[i + 2], kanaByKey[(k1 << 8) | UInt32(bytes[i + 1])] != nil {
                    reachable = true
                } else if i + 3 <= n, canReachEnd[i + 3],
                          kanaByKey[(k1 << 16) | (UInt32(bytes[i + 1]) << 8) | UInt32(bytes[i + 2])] != nil {
                    reachable = true
                }
            }

            canReachEnd[i] = reachable
        }

        guard canReachEnd[0] else { return nil }

        var results = Set<String>()
        var stack: [(index: Int, current: String)] = [(0, "")]

        while let state = stack.popLast(), results.count < 32 {
            let i = state.index
            guard i < n else {
                results.insert(state.current)
                continue
            }

            let b0 = bytes[i]
            let next = i + 1
            if next < n, b0 == bytes[next], isDoubleConsonant(b0), canReachEnd[next] {
                stack.append((next, state.current + "っ"))
            }

            if b0 == UInt8(ascii: "n") {
                if next == n {
                    stack.append((next, state.current + "ん"))
                } else if bytes[next] == UInt8(ascii: "'") {
                    if canReachEnd[next + 1] {
                        stack.append((next + 1, state.current + "ん"))
                    }
                } else if (!isVowel(bytes[next]) || bytes[next] == UInt8(ascii: "y")), canReachEnd[next] {
                    stack.append((next, state.current + "ん"))
                }
            }

            let k1 = UInt32(b0)
            if i + 3 <= n, canReachEnd[i + 3] {
                let k3 = (k1 << 16) | (UInt32(bytes[i + 1]) << 8) | UInt32(bytes[i + 2])
                if let value = kanaByKey[k3] {
                    stack.append((i + 3, state.current + value))
                }
            }
            if i + 2 <= n, canReachEnd[i + 2] {
                let k2 = (k1 << 8) | UInt32(bytes[i + 1])
                if let value = kanaByKey[k2] {
                    stack.append((i + 2, state.current + value))
                }
            }
            if canReachEnd[i + 1], let value = kanaByKey[k1] {
                stack.append((i + 1, state.current + value))
            }
        }

        return results.isEmpty ? nil : results
    }

    @inline(__always)
    private static func isVowel(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "a")
            || byte == UInt8(ascii: "i")
            || byte == UInt8(ascii: "u")
            || byte == UInt8(ascii: "e")
            || byte == UInt8(ascii: "o")
    }

    @inline(__always)
    private static func isDoubleConsonant(_ byte: UInt8) -> Bool {
        !isVowel(byte) && byte != UInt8(ascii: "n") && byte != UInt8(ascii: "'")
    }
}
