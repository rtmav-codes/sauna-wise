import Foundation

enum SummaryTopic: CaseIterable {
    case overview, heart, recovery, thermal, hydration, hypertrophy, next, other

    init(heading: String?) {
        guard let heading else { self = .overview; return }
        let title = heading.lowercased().filter { !"*_`".contains($0) }
        let words = Set(title.split { !$0.isLetter }.map(String.init))
        func mentions(_ topics: String...) -> Bool { !words.isDisjoint(with: topics) }
        // Match recovery before "heart rate recovery" and hydration before
        // "hydration & next session" so combined headings have one clear topic.
        if mentions("recovery", "hrr", "cooldown", "cool") { self = .recovery }
        else if mentions("heart", "heartrate", "hr", "pulse", "bpm", "zone", "zones") { self = .heart }
        else if mentions("hydration", "rehydration", "electrolytes", "electrolyte", "fluid", "fluids") { self = .hydration }
        else if mentions("hypertrophy", "guardrail", "guardrails") { self = .hypertrophy }
        else if mentions("thermal", "strain", "venue", "temperature", "humidity", "heat", "cold") { self = .thermal }
        else if mentions("next", "takeaway", "takeaways") || (mentions("take") && mentions("away", "aways")) { self = .next }
        else if mentions("overview", "summary") { self = .overview }
        else { self = .other }
    }

    var symbol: String {
        switch self {
        case .overview: "sparkles"
        case .heart: "heart.fill"
        case .recovery: "arrow.down.heart.fill"
        case .thermal: "flame.fill"
        case .hydration: "drop.fill"
        case .hypertrophy: "figure.strengthtraining.traditional"
        case .next: "arrow.right.circle.fill"
        case .other: "text.alignleft"
        }
    }
}

struct SummarySection: Equatable {
    let heading: String?
    let text: String
    var topic: SummaryTopic { SummaryTopic(heading: heading) }
    var title: AttributedString { Self.inline(heading ?? "Overview") }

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

    // Legacy responses use a short, unpunctuated title directly above a
    // paragraph. Only infer those titles in responses without Markdown headers.
    static func parse(_ response: String) -> [Self] {
        let lines = response.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let headings = lines.map { line -> String? in
            let hashes = line.prefix { $0 == "#" }
            guard (1...6).contains(hashes.count), line[hashes.endIndex...].first?.isWhitespace == true
            else { return nil }
            return String(line[hashes.endIndex...])
                .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
        }
        let legacy = headings.allSatisfy { $0 == nil }
        var result: [Self] = []
        var heading: String?
        var body: [String] = []
        func flush() {
            let text = body.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if heading != nil || !text.isEmpty { result.append(Self(heading: heading, text: text)) }
            body.removeAll()
        }
        for (index, line) in lines.enumerated() {
            let bare = legacy && (index == 0 || lines[index - 1].isEmpty)
                && index + 1 < lines.count && !lines[index + 1].isEmpty
                && line.allSatisfy { $0.isLetter || $0.isNumber || " -–/&()".contains($0) }
            let label = line.count <= 64 && line.first?.isLetter == true && (line.hasSuffix(":") || bare)
            if headings[index] != nil || label {
                var title = (headings[index] ?? line).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
                if title.hasPrefix("*") && title.hasSuffix("*") {
                    title = title.trimmingCharacters(in: CharacterSet(charactersIn: "* :"))
                }
                if !title.isEmpty {
                    flush()
                    heading = title
                    continue
                }
            }
            body.append(line)
        }
        flush()
        return result
    }
}
