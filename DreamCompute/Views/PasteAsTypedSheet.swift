import SwiftUI
import UIKit

struct PasteAsTypedSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var pressEnter = false
    var onType: (String) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $draft)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Text to type")

                HStack {
                    Button("Paste Clipboard") {
                        draft = UIPasteboard.general.string ?? ""
                    }
                    Button("Clear") {
                        draft = ""
                    }
                    Spacer()
                    Text(countLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(countLabel)
                }
                .buttonStyle(.bordered)

                HStack {
                    Button("Trim") {
                        draft = PasteAsTypedText.trim(draft)
                    }
                    Button("Single Line") {
                        draft = PasteAsTypedText.singleLine(draft)
                    }
                    Spacer()
                }
                .buttonStyle(.bordered)

                Toggle("Press Enter at end", isOn: $pressEnter)

                Button {
                    let payload = PasteAsTypedText.textToType(draft, pressEnter: pressEnter)
                    dismiss()
                    onType(payload)
                } label: {
                    Text("Type into Console")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.isEmpty && !pressEnter)
            }
            .padding()
            .navigationTitle("Paste as Typed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear {
            if draft.isEmpty {
                draft = UIPasteboard.general.string ?? ""
            }
        }
    }

    private var countLabel: String {
        let characters = draft.count
        let lines = PasteAsTypedText.lineCount(draft)
        let characterWord = characters == 1 ? "character" : "characters"
        let lineWord = lines == 1 ? "line" : "lines"
        return "\(characters) \(characterWord) · \(lines) \(lineWord)"
    }
}
