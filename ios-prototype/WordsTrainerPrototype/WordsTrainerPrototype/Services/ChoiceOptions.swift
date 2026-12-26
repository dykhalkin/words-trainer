import Foundation

/// Wrong options from the learner's own cards, for a card without a prepared set.
enum ChoiceOptions {
    /// Words that look alike are the ones people mix up. A card that shares a translation may be a
    /// second right answer, so it is only used when there are too few others.
    static func similar(
        to card: Card, among cards: [Card], option: (Card) -> String, count: Int = 3
    ) -> [String] {
        let own = meanings(card)
        let ranked = cards
            .filter { $0.id != card.id && $0.language == card.language && $0.status == .active }
            .map { other in
                let suits = (own.isDisjoint(with: meanings(other)) ? 2 : 0) + (other.kind == card.kind ? 1 : 0)
                return (card: other, suits: suits, likeness: likeness(headword(card), headword(other)))
            }
            .sorted { ($0.suits, $0.likeness) > ($1.suits, $1.likeness) }
        var seen: Set<String> = [option(card)]
        let nearest = ranked.filter { seen.insert(option($0.card)).inserted }.prefix(count * 2)
        let best = nearest.filter { $0.suits == 3 }
        // The nearest ones, not always the same three; less suitable ones only fill empty places.
        let pool = best.count >= count ? best.shuffled() : Array(nearest)
        return pool.prefix(count).map { option($0.card) }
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

    private static func headword(_ card: Card) -> [Character] {
        Array((card.singularBare ?? card.visibleForm).lowercased())
    }

    /// Shared letter pairs, from 0 to 1.
    private static func likeness(_ left: [Character], _ right: [Character]) -> Double {
        func pairs(_ word: [Character]) -> Set<String> {
            Set(zip(word, word.dropFirst()).map { String([$0, $1]) })
        }
        let (a, b) = (pairs(left), pairs(right))
        return a.isEmpty || b.isEmpty ? 0 : 2 * Double(a.intersection(b).count) / Double(a.count + b.count)
    }
}
