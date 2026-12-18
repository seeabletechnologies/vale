import Foundation

enum Discovery {
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
            .filter { $0 != "'" && $0 != "’" }
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func withoutArticle(_ title: String) -> String {
        for article in ["the ", "an ", "a "] where title.hasPrefix(article) {
            return String(title.dropFirst(article.count))
        }
        return title
    }

    private static func interest(_ show: Show) -> Double {
        let popularity = min(1000, max(0, show.popularity ?? 0))
        let rating = min(10, max(0, show.rating ?? 0))
        return min(54, log1p(popularity) * 24) + rating * 1.6
    }

    static func popular(_ titles: [Show]) -> [Show] {
        titles.enumerated().sorted {
            let a = interest($0.element), b = interest($1.element)
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element)
    }

    private static func relevance(_ title: String, query: String, words: [String]) -> Int {
        if title == query || withoutArticle(title) == withoutArticle(query) { return 640 }
        let name = withoutArticle(title)
        if name.hasPrefix(query + " ") || title.hasPrefix(query + " ") { return 608 }
        if name.hasPrefix(query) || title.hasPrefix(query) { return 475 }
        if (" " + title + " ").contains(" " + query + " ") { return 425 }
        if title.contains(" " + query) { return 370 }
        if title.replacingOccurrences(of: " ", with: "").hasPrefix(words.joined()) { return 350 }
        // Require every significant query word, in order, allowing a partially typed last word.
        let tokens = title.components(separatedBy: " ")
        var start = 0
        for (i, word) in words.enumerated() {
            guard let match = tokens[start...].firstIndex(where: {
                $0 == word || (i == words.count - 1 && $0.hasPrefix(word))
            }) else { return 0 }
            start = match + 1
        }
        return 300
    }

    static func search(_ input: String, local: [Show], shelves: [Shelf], enriched: [Show] = []) -> [Show] {
        let query = normalized(input)
        guard !query.isEmpty else { return [] }
        let words = query.components(separatedBy: " ")
        var positions = [String: Int]()
        for shelf in shelves {
            for (index, show) in shelf.shows.enumerated() {
                positions[show.id] = min(index, positions[show.id] ?? .max)
            }
        }
        // Search responses can omit every field except ID, title, year and artwork.
        let candidates = (enriched + local + shelves.flatMap(\.shows)).unique()
        let number = words.count > 1 ? words.last.flatMap(Int.init) : nil
        let base = Array(words.dropLast())
        let currentYear = Calendar.current.component(.year, from: Date())
        var ranked = [(show: Show, score: Double, exact: Bool)]()
        for show in candidates {
            let name = normalized(show.name)
            var match = relevance(name, query: query, words: words)
            let year = String(show.year.prefix(4))
            if let number, let token = words.last, !name.components(separatedBy: " ").contains(token) {
                // A numeric suffix must match a whole number. Some sequels only have a subtitle.
                let stem = base.joined(separator: " ")
                if token == year && year.count == 4 {
                    match = relevance(name, query: stem, words: base)
                } else if show.type == "movie", (2...9).contains(number), (positions[show.id] ?? .max) < 2,
                          show.name.contains(":"), withoutArticle(name).hasPrefix(stem + " "),
                          !name.split(separator: " ").contains(where: { $0.first?.isNumber == true }) {
                    match = 270
                } else { match = 0 }
            }
            if match == 0 {
                guard query == year || (show.genres + show.credits).contains(where: {
                    (" " + normalized($0)).contains(" " + query)
                }) else { continue }
                match = 100
            }
            let source = positions[show.id].map { 48.0 / (1 + Double($0) * 0.7) } ?? 0
            let age = max(0, currentYear - (Int(year) ?? 0))
            let recent = max(0, 8 - Double(age) / 3)
            ranked.append((show, Double(match) + interest(show) + source + recent, match == 640))
        }
        ranked.sort {
            $0.score == $1.score ? $0.show.id < $1.show.id : $0.score > $1.score
        }
        // Lead with the strongest exact match, without burying popular sequels under every namesake.
        if let index = ranked.firstIndex(where: \.exact), index > 0 {
            let best = ranked.remove(at: index)
            ranked.insert(best, at: 0)
        }
        return ranked.map(\.show)
    }

    private static let common: Set<String> = [
        "about", "after", "again", "against", "along", "among", "around", "before", "being", "between",
        "comes", "could", "discovers", "during", "family", "finds", "first", "forced", "friends", "himself",
        "herself", "lives", "makes", "other", "people", "story", "their", "there", "these", "through",
        "together", "tries", "unexpected", "until", "where", "which", "while", "world", "would", "young"
    ]
    private static func keywords(_ text: String) -> Set<String> {
        Set(normalized(text).components(separatedBy: " ").filter { $0.count > 4 && !common.contains($0) })
    }

    static func genres(_ show: Show) -> [String] {
        let broad = ["Drama", "Comedy", "Action", "Adventure"]
        return show.genres.filter { !broad.contains($0) } + show.genres.filter { broad.contains($0) }
    }

    static func related(to show: Show, in titles: [Show], ratings: [String: Int] = [:],
                        seen: Set<String> = [], vary: Bool = false) -> [Show] {
        let genres = Set(show.genres.map(normalized))
        let cast = Set(show.credits.map(normalized))
        let plot = keywords(show.summary)
        let title = Set(withoutArticle(normalized(show.name)).split(separator: " ").filter { $0.count >= 4 })
        let broad: Set<String> = ["drama", "action", "adventure", "comedy"]
        var scored = [(show: Show, score: Double)]()
        for candidate in titles.unique() where candidate.id != show.id && (ratings[candidate.id] ?? 5) > 2 {
            let other = Set(candidate.genres.map(normalized))
            let shared = genres.intersection(other)
            let people = cast.intersection(candidate.credits.map(normalized)).count
            let words = title.intersection(normalized(candidate.name).split(separator: " ")).count
            let themes = plot.intersection(keywords(candidate.summary)).count
            guard !shared.isEmpty || people > 0 || words > 0 || themes >= 2 else { continue }
            var score = Double(shared.count * 10 + shared.subtracting(broad).count * 9)
            score += 24 * Double(shared.count) / Double(max(1, genres.union(other).count))
            score += Double(min(people, 3) * 14 + min(words, 3) * 18 + min(themes, 4) * 8)
            score += show.series == candidate.series ? 7 : 0
            if let a = Int(show.year.prefix(4)), let b = Int(candidate.year.prefix(4)) {
                score += max(0, 5 - Double(abs(a - b)) / 2)
            }
            score += interest(candidate) / 10
            if seen.contains(candidate.id) { score -= 22 }
            if score > 0 { scored.append((candidate, score)) }
        }
        scored.sort { $0.score == $1.score ? $0.show.id < $1.show.id : $0.score > $1.score }
        // Preserve the strongest matches. Vary the rest among similarly scored titles per visit.
        if vary && scored.count > 4 {
            var tail = Array(scored.dropFirst(4))
            for i in tail.indices { tail[i].score += Double.random(in: -6...6) }
            scored = Array(scored.prefix(4)) + tail.sorted { $0.score > $1.score }
        }
        return scored.prefix(24).map(\.show)
    }
}
