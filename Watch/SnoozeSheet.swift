import SwiftUI
import WatchKit

struct SnoozeSheet: View {
    let thread: WatchThread
    let onSelect: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            Text("Snooze")
                .font(.headline)

            HStack(spacing: 6) {
                ForEach(SnoozePreset.allCases) { preset in
                    Button {
                        onSelect(preset.targetDate())
                        dismiss()
                    } label: {
                        Text(preset.rawValue)
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                }
            }

            Button("Cancel", role: .cancel) {
                dismiss()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 4)
    }
}
