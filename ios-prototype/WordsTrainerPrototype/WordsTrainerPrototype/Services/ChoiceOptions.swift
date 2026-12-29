import Foundation

/// Wrong options from the learner's own cards, for a card without a prepared set.
enum ChoiceOptions {
    /// The learner's active cards with what comparing them needs, worked out once for many questions.
    struct Pool {
        fileprivate struct Entry {
            let card: Card
            let meanings: Set<String>
            let pairs: Set<UInt64>
        }

        private let entries: [Entry]

        init(_ cards: [Card]) {
            entries = cards.filter { $0.status == .active }.map(ChoiceOptions.entry)
        }

        /// Words that look alike are the ones people mix up. A card that shares a translation may be
        /// a second right answer: it is used only when there are too few others, or never if the
        /// answer can't be checked for that.
        func similar(
            to card: Card, option: (Card) -> String, count: Int = 3, mayShareMeaning: Bool = true
        ) -> [String] {
            let own = ChoiceOptions.entry(card)
            let ranked = entries
                .filter { $0.card.id != card.id && $0.card.language == card.language }
                .compactMap { other -> (card: Card, suits: Int, likeness: Double)? in
                    let differs = own.meanings.isDisjoint(with: other.meanings)
                    guard differs || mayShareMeaning else { return nil }
                    return (other.card, (differs ? 2 : 0) + (other.card.kind == card.kind ? 1 : 0),
                            ChoiceOptions.likeness(own.pairs, other.pairs))
                }
                .sorted { ($0.suits, $0.likeness) > ($1.suits, $1.likeness) }
            var seen: Set<String> = [option(card)]
            var nearest: [(text: String, suits: Int)] = []
            for other in ranked where nearest.count < count * 2 {
                let text = option(other.card)
                if seen.insert(text).inserted { nearest.append((text, other.suits)) }
            }
            let best = nearest.filter { $0.suits == 3 }
            // The nearest ones, not always the same three; less suitable ones only fill empty places.
            return (best.count >= count ? best.shuffled() : nearest).prefix(count).map(\.text)
        }
    }

    static func similar(to card: Card, among cards: [Card], option: (Card) -> String) -> [String] {
        Pool(cards).similar(to: card, option: option)
    }

    /// The same preposition with the other case is the real trap, then other common pairs.
    static func government(_ answer: String) -> [String] {
        let parts = answer.components(separatedBy: " + ")
        var options = [answer]
        let twoWay = ["an", "auf", "in", "über", "unter", "vor", "hinter", "neben", "zwischen"]
        if parts.count == 2, twoWay.contains(parts[0]) {
            let isDative = parts[1].hasPrefix("Dat")
            options.append("\(parts[0]) + \(isDative ? "Akk" : "Dat")")
        }
        let common = ["an + Akk", "auf + Akk", "über + Akk", "um + Akk", "für + Akk", "von + Dat",
                      "mit + Dat", "nach + Dat", "vor + Dat", "zu + Dat", "bei + Dat", "aus + Dat"]
        options += common.filter { !options.contains($0) && !answer.hasPrefix($0) }.shuffled()
        return options.prefix(4).shuffled()
    }

    /// Cards write cases in two ways; mixed among the options, the long one would stand out.
    static func shortCase(_ government: String) -> String {
        [("Akkusativ", "Akk"), ("Dativ", "Dat"), ("Genitiv", "Gen"), ("Nominativ", "Nom")]
            .reduce(government) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    static func meanings(_ card: Card) -> Set<String> {
        Set(card.translation.lowercased().components(separatedBy: CharacterSet(charactersIn: ";,/"))
            .map { $0.trimmingCharacters(in: .whitespaces) })
    }

    fileprivate static func entry(_ card: Card) -> Pool.Entry {
        let letters = (card.singularBare ?? card.visibleForm).lowercased().unicodeScalars.map { UInt64($0.value) }
        return Pool.Entry(
            card: card, meanings: meanings(card), pairs: Set(zip(letters, letters.dropFirst()).map { $0 << 32 | $1 })
        )
    }

    /// Shared letter pairs, from 0 to 1.
    fileprivate static func likeness(_ a: Set<UInt64>, _ b: Set<UInt64>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return 2 * Double(a.count { b.contains($0) }) / Double(a.count + b.count)
    }
}
