import Foundation

/// Romanize non-Latin transcripts (Devanagari → "kaise ho") via ICU transforms — stdlib, offline.
enum Transliterate {
    static func toLatin(_ text: String) -> String {
        // Devanagari first: ICU writes the letter-by-letter form ("cala raha"), not how people type it.
        let text = text.replacing(#/[\u{0900}-\u{0963}\u{0966}-\u{097F}]+/#.matchingSemantics(.unicodeScalar)) { hindiWord(String($0.output)) }
            .replacingOccurrences(of: "।", with: ".")
        // Any-Latin converts the script; Latin-ASCII strips diacritics (kaisē → kaise)
        return text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? text
    }

    /// Everyday words whose usual spelling the letter rules miss.
    private static let common = [
        "हाँ": "haan", "हां": "haan", "मैं": "main", "में": "mein", "नहीं": "nahi", "यह": "yeh", "वह": "woh", "वो": "woh",
        "क्यों": "kyun", "हूँ": "hoon", "हूं": "hoon", "और": "aur", "ये": "ye", "क्या": "kya", "बहुत": "bahut", "आप": "aap", "आज": "aaj",
    ]
    private static let consonants: [Unicode.Scalar: String] = [
        "क": "k", "ख": "kh", "ग": "g", "घ": "gh", "ङ": "n", "च": "ch", "छ": "chh", "ज": "j", "झ": "jh", "ञ": "n",
        "ट": "t", "ठ": "th", "ड": "d", "ढ": "dh", "ण": "n", "त": "t", "थ": "th", "द": "d", "ध": "dh", "न": "n",
        "प": "p", "फ": "ph", "ब": "b", "भ": "bh", "म": "m", "य": "y", "र": "r", "ल": "l", "व": "v", "ळ": "l",
        "श": "sh", "ष": "sh", "स": "s", "ह": "h",
    ]
    private static let nukta: [String: String] = ["k": "q", "j": "z", "ph": "f"] // ड़ stays "d": people type "bada", "thoda"
    private static let vowels: [Unicode.Scalar: String] = [
        "अ": "a", "आ": "aa", "इ": "i", "ई": "i", "उ": "u", "ऊ": "u", "ऋ": "ri", "ए": "e", "ऐ": "ai", "ओ": "o", "औ": "au", "ऑ": "o", "ऍ": "e",
        "ा": "a", "ि": "i", "ी": "i", "ु": "u", "ू": "u", "ृ": "ri", "े": "e", "ै": "ai", "ो": "o", "ौ": "au", "ॉ": "o", "ॅ": "e",
    ]

    /// One Devanagari word as people type it: the unspoken "a" is dropped (चल → chal, करना → karna).
    static func hindiWord(_ word: String) -> String {
        if let w = common[word.precomposedStringWithCanonicalMapping] { return w }
        // (consonant, vowel, tail): vowel nil = virama (joined), "" = the inherent "a" that may go silent.
        var units: [(c: String, v: String?, tail: String)] = []
        for u in word.decomposedStringWithCanonicalMapping.unicodeScalars {
            if let c = consonants[u] { units.append((c, "", "")) }
            else if u == "\u{093C}", let c = units.last?.c { units[units.count - 1].c = nukta[c] ?? c }
            else if u == "\u{094D}" { if !units.isEmpty { units[units.count - 1].v = nil } }
            else if u == "\u{0902}" || u == "\u{0901}" { if !units.isEmpty { units[units.count - 1].tail = "n" } }
            else if let v = vowels[u] {
                if (0x093E...0x094C).contains(u.value) || u.value == 0x0945, !units.isEmpty { units[units.count - 1].v = v }
                else { units.append(("", v, "")) }
            } else if let d = u.properties.numericValue { units.append((String(Int(d)), nil, "")) }
        }
        // Inherent vowels: silent at the end of a word, and between two voiced syllables.
        var nextVoiced = false
        for i in units.indices.reversed() {
            let inherent = units[i].v == "" && units[i].tail.isEmpty
            let last = i == units.count - 1
            let afterVowel = i > 0 && units[i - 1].v != nil
            if inherent, i > 0, last || (nextVoiced && afterVowel) { units[i].v = nil; nextVoiced = false }
            else { nextVoiced = units[i].v != nil }
        }
        return units.map { $0.c + ($0.v == "" ? "a" : $0.v ?? "") + $0.tail }.joined()
    }

    /// The Hinglish model spells by textbook rules ("yah achchha nahin hai"); this is how people type it.
    private static let everyday: [String: String] = [
        "nahin": "nahi", "yah": "yeh", "vah": "woh", "vo": "woh", "ham": "hum", "hamen": "humein", "hamne": "humne",
        "hamaara": "hamara", "hamaare": "hamare", "hamaari": "hamari", "tumhaara": "tumhara", "tumhaare": "tumhare", "tumhaari": "tumhari",
        "achchha": "accha", "achchhe": "acche", "achchhi": "acchi", "thik": "theek", "zyaada": "zyada", "kharaab": "kharab",
        "kahaan": "kahan", "yahaan": "yahan", "vahaan": "wahan", "jahaan": "jahan", "kyon": "kyun", "kyonki": "kyunki", "islie": "isliye",
        "vaala": "wala", "vaale": "wale", "vaali": "wali", "vaisa": "waisa", "vaise": "waise", "vaisi": "waisi", "vaapas": "wapas", "vakt": "waqt",
        "gae": "gaye", "gai": "gayi", "jaega": "jayega", "jaegi": "jayegi", "jaenge": "jayenge", "aaega": "aayega", "aaegi": "aayegi", "aaenge": "aayenge",
        "chaahie": "chahiye", "chaahe": "chahe", "chaahte": "chahte", "chaahta": "chahta", "chaahti": "chahti", "chiz": "cheez", "chizen": "cheezein",
        "usmen": "usmein", "ismen": "ismein", "jismen": "jismein", "kismen": "kismein", "jaata": "jata", "jaate": "jate", "jaati": "jati", "jaana": "jana", "jaane": "jane", "jaakar": "jakar",
        "baahar": "bahar", "oopar": "upar", "sirph": "sirf", "bataaya": "bataya", "bataana": "batana", "banaana": "banana", "banaani": "banani", "poora": "pura", "poori": "puri", 
        "naashta": "nashta", "laakh": "lakh", "chaay": "chai", "faayda": "fayda", "phaayda": "fayda", "saamaan": "saaman", "baazaar": "bazaar", "raaj": "raj",
        "pahle": "pehle", "pahla": "pehla", "pahli": "pehli", "kahna": "kehna", "kahne": "kehne", "kahta": "kehta", "kahte": "kehte", "kahti": "kehti",
        "rahna": "rehna", "rahne": "rehne", "rahta": "rehta", "rahte": "rehte", "rahti": "rehti", "shahar": "shehar",
        "kuchh": "kuch", "pichhe": "peeche", "pichhle": "pichle", "pichhla": "pichla", "pichhli": "pichli", "dhyaan": "dhyan", "khaana": "khana", "khaane": "khane",
        "chhah": "chhe", "tumhen": "tumhein", "unhen": "unhein", "inhen": "inhein", "jinhen": "jinhein", "karen": "karein",
        "raakshas": "rakshas", "bhejen": "bhejein", "milen": "milein",
        "shuroo": "shuru", "urdoo": "urdu", "vajah": "wajah", "vahin": "wahin", "savaal": "sawaal", "javaab": "jawaab", "kie": "kiye",
        "mainne": "maine", "samajhata": "samajhta", "samajhate": "samajhte", "dekhata": "dekhta", "dekhate": "dekhte", "karata": "karta",
    ]
    /// "Uh" and "um" as the Trelis model writes them.
    static func withoutFillers(_ text: String) -> String {
        text.split(separator: " ").filter { !["अः", "अह", "अम्म", "उम्म"].contains(String($0)) }.joined(separator: " ")
    }

    /// Any of these in the text means it is Hindi, so "ham" is "we" and not the food.
    private static let hindiMarkers: Set<String> = ["hai", "hain", "ka", "ki", "ke", "ko", "mein", "se", "ne", "nahin", "tha", "thi", "kar", "aur", "kya"]

    static func everydaySpelling(_ text: String, isRealWord: (String) -> Bool = DictionaryStore.defaultIsRealWord) -> String {
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        let hindi = words.contains(where: hindiMarkers.contains)
        return text.replacing(#/\b(ke|mere|tere|uske|iske|unke|inke|kiske|jiske|aapke|hamaare|tumhaare|apne) lie\b/#.ignoresCase()) { "\($0.output.1) liye" }
            .replacing(#/[A-Za-z]+/#) { match in
                let word = String(match.output), lower = word.lowercased()
                let typed: String
                if let known = everyday[lower] { typed = hindi || lower != "ham" ? known : lower }
                else if hindi, lower == "mommy" { typed = "mummy" }
                else { typed = bySound(lower) }
                // The rules also fit "atmosphere", "automate" and "Isaac".
                guard typed != lower, everyday[lower] != nil || lower == "mommy" || !(isRealWord(lower) || isRealWord(lower.capitalized)) else { return word }
                return word.first!.isUppercase ? typed.prefix(1).uppercased() + typed.dropFirst() : typed
            }
    }

    /// Short stems where "-ata" is a spoken vowel ("batata hai" is "tells"), not a silent one ("dekhata" → "dekhta").
    private static let spokenA: Set<String> = ["bat", "ban", "dikh", "sun", "lag", "chal", "bach", "gujar"]

    /// The textbook habits that run through every word, undone: "uthate" → "uthte", "saphar" → "safar",
    /// "puraana" → "purana", "raahul" → "rahul", "dekhie" → "dekhiye".
    private static func bySound(_ word: String) -> String {
        var s = word
        // The silent "a" inside a verb. A spoken one is written "aa" here ("bataata"), so it does not match.
        if let m = s.wholeMatch(of: #/(.*[aeiou].*[^aeiou])a(t[ae])/#), !spokenA.contains(String(m.output.1)) { s = "\(m.output.1)\(m.output.2)" }
        else if let m = s.wholeMatch(of: #/(.*[aeiou].*[ktjc]h)a(ti|kar)/#) { s = "\(m.output.1)\(m.output.2)" }
        else if let m = s.wholeMatch(of: #/(rakh|soch|poochh|likh|samajh|dekh|baith)a(n[aei])/#) { s = "\(m.output.1)\(m.output.2)" }
        s = s.replacing(#/chchh?/#, with: "cch")
            .replacing(#/(.)ph/#) { "\($0.output.1)f" }
            .replacing(#/oong([aei])$/#) { "ung\($0.output.1)" }
            .replacing(#/([^aeiou])ie$/#) { "\($0.output.1)iye" }
            .replacing(#/ae$/#, with: "aye")
            .replacing(#/(kar|lag|ban|kah)v(a|i)/#) { "\($0.output.1)w\($0.output.2)" }
        // A long "a" is typed double only in the first syllable, or before a final "n" ("insaan").
        if s != "hazaar" { s = s.replacing(#/([aeiou].*?[^aeiou])aa(?!n$)/#) { "\($0.output.1)a" } }
        return s.replacing(#/^([^aeiou]+)aa([^aeiou]h?[au][^aeiou]h?)$/#) { "\($0.output.1)a\($0.output.2)" } // raahul, shaayad, gyaarah
    }

    static func selfTest() {
        precondition(everydaySpelling("Yah achchha nahin hai, ham aapke lie vahaan jaenge.") == "Yeh accha nahi hai, hum aapke liye wahan jayenge.",
                     everydaySpelling("Yah achchha nahin hai, ham aapke lie vahaan jaenge."))
        precondition(everydaySpelling("Order a ham sandwich, do not lie.") == "Order a ham sandwich, do not lie.", "English is untouched")
        precondition(everydaySpelling("Achchha.") == "Accha.", "a lone word is respelled")
        let english: Set<String> = ["atmosphere", "automate", "update", "movie", "Isaac", "bazaar", "photo", "Gujarati"]
        for (said, want) in [("Uthate hi Raahul ne kaaphi naashta kiya.", "Uthte hi Rahul ne kaafi nashta kiya."),
                             ("Baithakar aaraam se puraana saphar dekhate hain", "Baithkar aaram se purana safar dekhte hain"),
                             ("shaayad gyaarah laakh, main kar loonga", "shayad gyarah lakh, main kar lunga"),
                             ("message aae hue hain, dekhie bachchon ko", "message aaye hue hain, dekhiye bacchon ko"),
                             ("woh bataata hai, raat ko kaam, insaan, hazaar", "woh batata hai, raat ko kaam, insaan, hazaar"),
                             ("atmosphere automate update movie Isaac bazaar photo Gujarati", "atmosphere automate update movie Isaac bazaar photo Gujarati"),
                             ("Tumhen kuchh khaana hai to pichhe dekho, kya karen", "Tumhein kuch khana hai to peeche dekho, kya karein"),
                             ("Mommy ne bola ki chaay lo", "Mummy ne bola ki chai lo"), ("My mommy", "My mommy")] {
            let got = everydaySpelling(said, isRealWord: english.contains)
            precondition(got == want, "\(said) -> \(got), want \(want)")
        }
        for (hi, want) in [("चल रहा है", "chal raha hai"), ("काम नहीं कर रहा", "kam nahi kar raha"), ("करना", "karna"),
                           ("मतलब", "matlab"), ("ठीक है।", "thik hai."), ("फ़ोन", "fon"), ("हिंदी", "hindi"), ("मुझे समझ", "mujhe samajh"),
                           ("लेकिन थोड़ा", "lekin thoda"), ("मैं हूँ", "main hoon")] {
            precondition(toLatin(hi) == want, "\(hi) -> \(toLatin(hi)), want \(want)")
        }
        precondition(withoutFillers("वो अः कुछ evil") == "वो कुछ evil", "fillers are dropped")
        let a = toLatin("कैसे हो")
        precondition(a.lowercased().contains("kaise"), "transliteration wrong: \(a)")
        let b = toLatin("hello world") // Latin input passes through
        precondition(b == "hello world", "latin passthrough wrong: \(b)")
        print("Transliterate.selfTest PASS")
    }
}
