import SwiftUI
import UIKit

struct ConsoleLogView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let server: CloudServer

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(model.consoleLogText.isEmpty ? "Loading console output…" : model.consoleLogText)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .textSelection(.enabled)
            }
            .background(Color(red: 0.05, green: 0.07, blue: 0.09))
            .foregroundStyle(.green)
            .navigationTitle("\(server.name) log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Copy All") {
                        UIPasteboard.general.string = model.consoleLogText
                    }
                    .disabled(model.consoleLogText.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
