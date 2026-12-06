import SwiftUI

/// Lightweight native SwiftUI Markdown renderer tuned for watchOS readability and speed.
struct WatchMarkdownView: View {
    let markdown: String
    let isExpanded: Bool
    let textColor: Color

    init(
        _ markdown: String,
        isExpanded: Bool = true,
        textColor: Color = T3Theme.foreground
    ) {
        self.markdown = markdown
        self.isExpanded = isExpanded
        self.textColor = textColor
    }

    var body: some View {
        let blocks = MarkdownBlock.parse(markdown, maxBlocks: isExpanded ? 250 : 4)
        LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inlineAttributed(text))
                .font(level <= 2 ? .footnote.weight(.bold) : .caption.weight(.bold))
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(let text):
            Text(inlineAttributed(text))
                .font(.footnote)
                .foregroundStyle(textColor.opacity(0.92))
                .lineLimit(isExpanded ? nil : 5)
                .fixedSize(horizontal: false, vertical: true)

        case .bullet(let text):
            HStack(alignment: .top, spacing: 5) {
                Text("•")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(T3Theme.secondary)
                Text(inlineAttributed(text))
                    .font(.footnote)
                    .foregroundStyle(textColor.opacity(0.92))
                    .lineLimit(isExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .numbered(let prefix, let text):
            HStack(alignment: .top, spacing: 4) {
                Text(prefix)
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(T3Theme.secondary)
                Text(inlineAttributed(text))
                    .font(.footnote)
                    .foregroundStyle(textColor.opacity(0.92))
                    .lineLimit(isExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .code(let content):
            Text(content)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(T3Theme.foreground.opacity(0.9))
                .lineLimit(isExpanded ? nil : 6)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(T3Theme.screen, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(T3Theme.borderSubtle, lineWidth: 1)
                )
        }
    }

    private func inlineAttributed(_ raw: String) -> AttributedString {
        let cleaned = Self.cleanLinksForWatch(raw)
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if var attr = try? AttributedString(markdown: cleaned, options: options) {
            // Ensure inline links are tinted T3 blue rather than default system blue.
            for run in attr.runs where run.link != nil {
                attr[run.range].foregroundColor = T3Theme.primary
            }
            return attr
        }
        return AttributedString(cleaned)
    }

    /// Simplifies local file:// markdown links like `[Models.swift](/abs/path)` to `Models.swift`
    /// so watchOS doesn't try to open desktop file paths.
    static func cleanLinksForWatch(_ text: String) -> String {
        guard text.contains("](") else { return text }
        var result = text
        let pattern = #"\[([^\]]+)\]\((file://[^)]+|/[^)]+)\)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "`$1`")
        }
        return result
    }
}

enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullet(String)
    case numbered(String, String)
    case code(String)

    static func parse(_ input: String, maxBlocks: Int = 40) -> [MarkdownBlock] {
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var inCodeFence = false
        var codeLines: [String] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            let joined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphLines.removeAll(keepingCapacity: true)
            if !joined.isEmpty {
                blocks.append(.paragraph(joined))
            }
        }

        for rawLine in lines {
            if blocks.count >= maxBlocks { break }
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCodeFence {
                    let code = codeLines.joined(separator: "\n")
                    codeLines.removeAll(keepingCapacity: true)
                    inCodeFence = false
                    if !code.isEmpty {
                        blocks.append(.code(code))
                    }
                } else {
                    flushParagraph()
                    inCodeFence = true
                }
                continue
            }

            if inCodeFence {
                codeLines.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            // Headings: #, ##, ###
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" })
                if hashes.count >= 1 && hashes.count <= 4 {
                    let rest = trimmed.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty {
                        flushParagraph()
                        blocks.append(.heading(hashes.count, rest))
                        continue
                    }
                }
            }

            // Bullet list: - item or * item
            if (trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ")) && trimmed.count > 2 {
                flushParagraph()
                let content = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !content.isEmpty {
                    blocks.append(.bullet(content))
                }
                continue
            }

            // Numbered list: 1. item
            if let dotIndex = trimmed.firstIndex(of: "."),
               dotIndex > trimmed.startIndex,
               trimmed.distance(from: trimmed.startIndex, to: dotIndex) <= 3,
               trimmed[..<dotIndex].allSatisfy(\.isNumber) {
                let afterDot = trimmed.index(after: dotIndex)
                if afterDot < trimmed.endIndex && trimmed[afterDot] == " " {
                    flushParagraph()
                    let prefix = String(trimmed[...dotIndex])
                    let content = String(trimmed[trimmed.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
                    if !content.isEmpty {
                        blocks.append(.numbered(prefix, content))
                    }
                    continue
                }
            }

            paragraphLines.append(trimmed)
        }

        if inCodeFence && !codeLines.isEmpty && blocks.count < maxBlocks {
            blocks.append(.code(codeLines.joined(separator: "\n")))
        } else if blocks.count < maxBlocks {
            flushParagraph()
        }

        return blocks
    }
}
