import Foundation

/// The Trelis model hears better but writes no punctuation; the Oriserve model writes punctuation, capitals and
/// everyday spelling. Both hear the same audio, so their words line up: keep the first one's words and copy
/// the second one's full stops, commas and spelling onto them.
enum BorrowedPunctuation {
    /// `words` may hold Devanagari; the result is in Roman letters.
    static func merge(_ words: String, from punctuated: String) -> String {
        let heard = words.split(separator: " ").map(String.init)
        let wasHindi = heard.map { $0.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } }
        var out = heard.map(Transliterate.toLatin)
        let other = punctuated.split(separator: " ").map(String.init)
        let pairs = aligned(out.map(soundKey), other.map(soundKey))
        for (o, w) in pairs.enumerated() {
            guard let w = w.index else { continue }
            let ending = String(other[o].reversed().prefix { ".,?!".contains($0) }.reversed())
            let core = other[o].trimmingCharacters(in: .punctuationCharacters)
            if pairs[o].same, !core.isEmpty, plain(core) == plain(out[w]), wasHindi[w] || core.lowercased() == out[w].lowercased() {
                out[w] = core
            }
            if !ending.isEmpty, let last = out[w].last, !".,?!".contains(last) { out[w] += ending }
        }
        return sentenceCase(out.joined(separator: " "))
    }

    static func sentenceCase(_ text: String) -> String {
        let s = text.replacing(#/([.?!]\s+)([a-z])/#) { "\($0.output.1)\($0.output.2.uppercased())" }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// For every word of `b`, the word of `a` it lines up with (fewest edits). A word of `b` that `a` lacks
    /// points at the word before it, so its full stop still lands between the same two words.
    private static func aligned(_ a: [String], _ b: [String]) -> [(index: Int?, same: Bool)] {
        var cost = [[Int]](repeating: Array(0...b.count), count: a.count + 1)
        for i in 0..<a.count {
            cost[i + 1][0] = i + 1
            for j in 0..<b.count {
                // A substitution costs more than a match but less than a gap on both sides.
                cost[i + 1][j + 1] = min(cost[i][j] + (a[i] == b[j] ? 0 : 1), cost[i][j + 1] + 1, cost[i + 1][j] + 1)
            }
        }
        var result = [(index: Int?, same: Bool)](repeating: (nil, false), count: b.count)
        var i = a.count, j = b.count
        while j > 0 {
            if i > 0, cost[i][j] == cost[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1) {
                result[j - 1] = (i - 1, a[i - 1] == b[j - 1]); i -= 1; j -= 1
            } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 { i -= 1 }
            else { result[j - 1] = (i > 0 ? i - 1 : nil, false); j -= 1 }
        }
        return result
    }

    /// Consonants only, with the spellings people mix up folded together: "achchha" and "accha" are one key.
    static func soundKey(_ word: String) -> String {
        var s = word.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        for (from, to) in [("chh", "c"), ("ch", "c"), ("sh", "s"), ("ph", "f"), ("ck", "k"), ("q", "k"), ("w", "v"), ("z", "j"), ("x", "ks"), ("y", "i")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        s = s.replacing(#/([kgtdbjc])h/#) { $0.output.1 }.replacing(#/([aeiou])[nmh]$/#) { $0.output.1 }
        var key = String(s.prefix(1))
        for c in s.dropFirst() where !"aeiou".contains(c) && c != key.last { key.append(c) }
        return key
    }

    /// Same word, spelled another way: "dur" and "door".
    private static func plain(_ word: String) -> String {
        var s = word.lowercased()
        for (from, to) in [("aa", "a"), ("oo", "u"), ("ee", "i"), ("ph", "f"), ("w", "v"), ("z", "j"), ("chh", "ch")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return s.reduce(into: "") { if $0.last != $1 { $0.append($1) } }
    }

    static func selfTest() {
        for (words, from, want) in [
            ("हाँ तो मैंने सपने में राक्षस देखा फिर हम भागे", "Haan, to maine apne mein raakshas dekha. Phir hum bhaage.",
             "Haan, to maine sapne mein raakshas dekha. Phir ham bhaage."), // `everydaySpelling` makes it "hum" later
            ("मेरा batch दूर था क्या करे", "Mera badge door tha, kya kare?", "Mera batch door tha, kya kare?"),
            ("राहुल ने message भेजा ok", "Rahul ne Message bheja. Yes. Ok.", "Rahul ne Message bheja. Ok."),
            ("कल meeting है", "", "Kal meeting hai"), ("", "Thank you.", ""),
        ] {
            let got = merge(words, from: from)
            precondition(got == want, "\(words) -> \(got), want \(want)")
        }
        print("BorrowedPunctuation.selfTest PASS")
    }
}
