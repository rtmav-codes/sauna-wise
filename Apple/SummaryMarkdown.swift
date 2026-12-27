import Foundation

enum SummaryTopic: CaseIterable {
    case overview, heart, zones, recovery, thermal, venue, hydration, contrast, respiratory, hypertrophy, comfort, next, other

    init(heading: String?) {
        guard let heading else { self = .overview; return }
        let title = heading.lowercased().filter { !"*_`".contains($0) }
        let words = Set(title.split { !$0.isLetter }.map(String.init))
        func mentions(_ topics: String...) -> Bool { !words.isDisjoint(with: topics) }
        // Match recovery before "heart rate recovery" and hydration before
        // "hydration & next session" so combined headings have one clear topic.
        if mentions("recovery", "hrr", "cooldown", "cool") { self = .recovery }
        else if mentions("heart", "heartrate", "hr", "pulse", "bpm") { self = .heart }
        else if mentions("zone", "zones") { self = .zones }
        else if mentions("hydration", "rehydration", "electrolytes", "electrolyte", "fluid", "fluids") { self = .hydration }
        else if mentions("hypertrophy", "guardrail", "guardrails") { self = .hypertrophy }
        else if mentions("contrast", "round", "rounds") { self = .contrast }
        else if mentions("respiratory", "respiration", "breathing", "breath", "breaths") { self = .respiratory }
        else if mentions("comfort", "readiness") { self = .comfort }
        else if mentions("thermal") { self = .thermal }
        else if mentions("venue", "environment", "environmental", "humidity") { self = .venue }
        else if mentions("strain", "temperature", "heat", "cold", "exposure") { self = .thermal }
        else if mentions("next", "takeaway", "takeaways") || (mentions("take") && mentions("away", "aways")) { self = .next }
        else if mentions("overview", "summary") { self = .overview }
        else { self = .other }
    }

    var symbol: String {
        switch self {
        case .overview: "sparkles"
        case .heart: "heart.fill"
        case .zones: "chart.bar.fill"
        case .recovery: "arrow.down.heart.fill"
        case .thermal: "flame.fill"
        case .venue: "mappin.circle.fill"
        case .hydration: "drop.fill"
        case .contrast: "arrow.triangle.2.circlepath"
        case .respiratory: "lungs.fill"
        case .hypertrophy: "figure.strengthtraining.traditional"
        case .comfort: "face.smiling"
        case .next: "arrow.right.circle.fill"
        case .other: "text.alignleft"
        }
    }
}

struct SummarySection: Equatable {
    let heading: String?
    let text: String
    let topic: SummaryTopic
    let symbol: String
    var title: AttributedString { Self.inline(heading ?? "Overview") }

    // Keep these separate from topic icons so later headings retain their preferred symbol.
    private static let alternatives = [
        SummaryTopic.other.symbol, "lightbulb.fill", "chart.line.uptrend.xyaxis", "clock.fill", "target",
        "star.fill", "flag.fill", "bookmark.fill", "bolt.fill", "leaf.fill"
    ]

    // The service also rejects links and HTML. Keep brackets and tags
    // literal here so cached text can't create an image or a link.
    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard text.contains(where: { "*_`".contains($0) }),
              !text.contains(where: { "[<>".contains($0) }),
              var parsed = try? AttributedString(markdown: text, options: options)
        else { return AttributedString(text) }
        parsed.link = nil
        return parsed
    }

    struct Block: Equatable {
        let isBullet: Bool
        let content: AttributedString

        init(_ text: String, isBullet: Bool = false) {
            self.isBullet = isBullet
            content = SummarySection.inline(text)
        }
    }

    var blocks: [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty else { return }
            blocks.append(Block(paragraph.joined(separator: "\n")))
            paragraph.removeAll()
        }
        for line in text.components(separatedBy: "\n") {
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush()
                blocks.append(Block(line.dropFirst(2).trimmingCharacters(in: .whitespaces), isBullet: true))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    private static func markdownHeading(_ line: String) -> String? {
        let hashes = line.prefix { $0 == "#" }
        let marked = (1...6).contains(hashes.count) && line[hashes.endIndex...].first?.isWhitespace == true
        guard marked || line.hasPrefix("**") else { return nil }
        let raw = marked ? String(line[hashes.endIndex...])
            .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression) : line
        let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":"))
        let title = raw.trimmingCharacters(in: trim)
        // Only unwrap one full-line bold span. Separate inline spans stay in the body.
        if title.hasPrefix("**"), title.hasSuffix("**") {
            let bold = title.dropFirst(2).dropLast(2).trimmingCharacters(in: trim)
            if !bold.isEmpty && !bold.contains("*") { return bold }
        }
        return marked && !title.isEmpty ? title : nil
    }

    // Legacy responses use a short, unpunctuated title directly above a
    // paragraph. Only infer those titles in responses without Markdown headers.
    static func parse(_ response: String) -> [Self] {
        let lines = response.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let headings = lines.map(markdownHeading)
        let legacy = headings.allSatisfy { $0 == nil }
        func isLabel(_ line: String) -> Bool {
            line.hasSuffix(":") && line.count <= 64 && line.first?.isLetter == true
        }
        var result: [Self] = []
        var usedSymbols = Set<String>()
        var fallback = alternatives.makeIterator()
        var heading: String?
        var body: [String] = []
        func flush() {
            let text = body.joined(separator: "\n").trimmingCharacters(in: .newlines)
            body.removeAll()
            guard heading != nil || !text.isEmpty else { return }
            let topic = SummaryTopic(heading: heading)
            let symbol: String
            if topic != .other && !usedSymbols.contains(topic.symbol) {
                symbol = topic.symbol
            } else if let alternate = fallback.next() {
                symbol = alternate
            } else {
                // Numbered SF Symbols end at 50. Draw larger numbers as text.
                let position = result.count + 1
                symbol = position <= 50 ? "\(position).circle" : String(position)
            }
            usedSymbols.insert(symbol)
            result.append(Self(heading: heading, text: text, topic: topic, symbol: symbol))
        }
        for (index, line) in lines.enumerated() {
            let bare = legacy && (index == 0 || lines[index - 1].isEmpty)
                && index + 1 < lines.count && !lines[index + 1].isEmpty && !isLabel(lines[index + 1])
                && line.count <= 64 && line.first?.isLetter == true
                && line.allSatisfy { $0.isLetter || $0.isNumber || " -–/&()".contains($0) }
            if headings[index] != nil || isLabel(line) || bare {
                flush()
                heading = headings[index] ?? line.trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            } else {
                body.append(line)
            }
        }
        flush()
        return result
    }
}
