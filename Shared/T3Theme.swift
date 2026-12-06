import SwiftUI

/// Visual tokens mirrored from T3 Code for iOS (`generated-uniwind-default-theme-variables.json`).
enum T3Theme {
    // Surfaces (dark-first, matching watchOS & T3 iOS dark theme)
    static let screen = Color(red: 10 / 255, green: 10 / 255, blue: 10 / 255)          // #0a0a0a
    static let card = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)            // #111111
    static let cardElevated = Color(red: 22 / 255, green: 22 / 255, blue: 22 / 255)    // #161616
    static let cardSelected = Color(red: 26 / 255, green: 27 / 255, blue: 27 / 255)    // #1a1b1b
    static let border = Color(red: 30 / 255, green: 30 / 255, blue: 32 / 255)          // #1e1e20
    static let borderSubtle = Color(red: 25 / 255, green: 25 / 255, blue: 25 / 255)    // #191919

    // Text
    static let foreground = Color(red: 245 / 255, green: 245 / 255, blue: 245 / 255)   // #f5f5f5
    static let secondary = Color(red: 131 / 255, green: 131 / 255, blue: 131 / 255)    // #838383
    static let tertiary = Color(red: 105 / 255, green: 105 / 255, blue: 112 / 255)

    // Accents & semantic status colors (matching T3 iOS `STATUS_LABEL_BY_STATUS`)
    static let primary = Color(red: 52 / 255, green: 107 / 255, blue: 241 / 255)       // #346bf1
    static let prominent = Color(red: 245 / 255, green: 245 / 255, blue: 245 / 255)    // #f5f5f5
    static let prominentForeground = Color(red: 10 / 255, green: 10 / 255, blue: 10 / 255)

    static let approval = Color(red: 255 / 255, green: 185 / 255, blue: 0 / 255)       // #ffb900
    static let approvalSurface = Color(red: 49 / 255, green: 33 / 255, blue: 8 / 255)  // #312108

    static let input = Color(red: 165 / 255, green: 180 / 255, blue: 252 / 255)        // indigo-300
    static let working = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)       // sky-400
    static let done = Color(red: 110 / 255, green: 231 / 255, blue: 183 / 255)         // emerald-300
    static let danger = Color(red: 255 / 255, green: 100 / 255, blue: 103 / 255)       // #ff6467
    static let dangerSurface = Color(red: 48 / 255, green: 18 / 255, blue: 20 / 255)   // #301214

    static func statusColor(for kind: ThreadStatusVisual) -> Color {
        switch kind {
        case .approval: return approval
        case .input: return input
        case .working: return working
        case .done: return done
        case .failed: return danger
        case .snoozed: return input
        case .settled: return secondary
        }
    }
}
