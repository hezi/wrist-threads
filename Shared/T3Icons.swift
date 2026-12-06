import SwiftUI

/// Project monogram/emoji badge matching T3 Code for iOS `ProjectFavicon`.
struct ProjectBadgeView: View {
    let title: String
    let icon: ProjectIconRecord?
    var size: CGFloat = 18

    var body: some View {
        if icon?.kind == "emoji", let emoji = icon?.emoji, !emoji.isEmpty {
            Text(emoji)
                .font(.system(size: size * 0.78))
                .frame(width: size, height: size)
        } else {
            let text = Self.monogram(for: title, overrideText: icon?.text)
            let tint = Self.color(for: title, colorName: icon?.color)
            Text(text)
                .font(.system(size: text.count > 1 ? size * 0.44 : size * 0.54, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: size * 0.28))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28)
                        .stroke(tint.opacity(0.32), lineWidth: 0.75)
                )
        }
    }

    static func monogram(for title: String, overrideText: String? = nil) -> String {
        if let overrideText, !overrideText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(overrideText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2)).uppercased()
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "?" }

        // Split on separators (-, _, space) or camelCase boundaries (e.g. "ApiServer" -> "AS").
        let words = trimmed.split { $0 == " " || $0 == "-" || $0 == "_" || $0 == "/" }.map(String.init)
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return "\(a)\(b)".uppercased()
        }

        // Check camelCase capitals in a single word (e.g. "ApiServer" -> "AS", "WristThreads" -> "WT").
        let chars = Array(trimmed)
        if chars.count >= 2 {
            var capitals: [Character] = [chars[0]]
            for ch in chars.dropFirst() where ch.isUppercase {
                capitals.append(ch)
                if capitals.count == 2 { break }
            }
            if capitals.count == 2 {
                return String(capitals).uppercased()
            }
            return String(chars.prefix(2)).uppercased()
        }
        return trimmed.uppercased()
    }

    static func color(for title: String, colorName: String?) -> Color {
        switch colorName?.lowercased() {
        case "red", "rose": return Color(red: 251 / 255, green: 113 / 255, blue: 133 / 255)
        case "orange": return Color(red: 251 / 255, green: 146 / 255, blue: 60 / 255)
        case "amber", "yellow": return T3Theme.approval
        case "lime", "green", "emerald": return T3Theme.done
        case "teal", "cyan", "sky": return T3Theme.working
        case "blue": return Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255)
        case "indigo", "violet", "purple": return T3Theme.input
        case "fuchsia", "pink": return Color(red: 232 / 255, green: 121 / 255, blue: 249 / 255)
        case "gray": return T3Theme.secondary
        default:
            // Deterministic pleasant palette hash matching T3 project chips.
            let palette: [Color] = [
                Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255),  // blue
                T3Theme.done,                                              // emerald
                T3Theme.input,                                             // indigo
                Color(red: 251 / 255, green: 146 / 255, blue: 60 / 255),  // orange
                Color(red: 232 / 255, green: 121 / 255, blue: 249 / 255), // fuchsia
                T3Theme.working,                                           // sky
                T3Theme.approval,                                          // amber
                Color(red: 251 / 255, green: 113 / 255, blue: 133 / 255), // rose
            ]
            var hash = 5381
            for byte in title.lowercased().utf8 {
                hash = ((hash &<< 5) &+ hash) &+ Int(byte)
            }
            return palette[abs(hash) % palette.count]
        }
    }
}

/// Official provider/model logo matching T3 Code for iOS `ProviderIcon`.
struct ProviderModelIcon: View {
    let provider: String?
    let modelSlug: String?
    var size: CGFloat = 18

    private var assetName: String? {
        let p = (provider ?? "").lowercased()
        let m = (modelSlug ?? "").lowercased()
        if p.contains("antigravity") { return "provider-antigravity" }
        if p.contains("claude") || p.contains("anthropic") || m.contains("claude") || m.contains("opus") || m.contains("sonnet") || m.contains("haiku") {
            return "provider-claude"
        }
        if p.contains("codex") || p.contains("openai") || m.contains("gpt") || m.hasPrefix("o1") || m.hasPrefix("o3") || m.hasPrefix("o4") {
            return "provider-openai"
        }
        if p.contains("gemini") || p.contains("google") || m.contains("gemini") { return "provider-gemini" }
        if p.contains("cursor") { return "provider-cursor" }
        if p.contains("grok") || m.contains("grok") { return "provider-grok" }
        if p.contains("opencode") { return "provider-opencode" }
        if p.contains("kiro") { return "provider-kiro" }
        if p.contains("openrouter") { return "provider-openrouter" }
        return nil
    }

    var body: some View {
        if let assetName {
            Image(assetName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "cpu")
                .font(.system(size: size * 0.65, weight: .semibold))
                .foregroundStyle(T3Theme.secondary)
                .frame(width: size, height: size)
        }
    }
}
