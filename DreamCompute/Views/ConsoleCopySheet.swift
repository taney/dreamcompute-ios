import SwiftUI
import UIKit
import VisionKit

struct ConsoleCopySheet: View {
    @Binding var image: UIImage?
    @Binding var recognizedText: String
    @Binding var allRecognizedText: String
    @Binding var isRecognizing: Bool
    var onCopyScreen: () -> Void
    var onCopyAll: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showingAll = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("VNC is a framebuffer, so this text comes from OCR of captured screens. Scroll the guest console with Shift+PgUp to add earlier output to Copy All. SSH and Serial keep exact characters.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let image {
                        LiveTextImageView(image: image)
                            .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text("Long-press the screenshot to select text directly.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Copy source", selection: $showingAll) {
                        Text("Screen").tag(false)
                        Text("All cached").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if isRecognizing {
                        ProgressView("Reading console text…")
                    } else if displayedText.isEmpty {
                        Text("No text was recognized on the console image.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(displayedText)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle("Copy from Console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button("Copy Screen", action: onCopyScreen)
                        .disabled(recognizedText.isEmpty)
                    Button("Copy All", action: onCopyAll)
                        .disabled(allRecognizedText.isEmpty && recognizedText.isEmpty)
                }
            }
        }
    }

    private var displayedText: String {
        showingAll ? (allRecognizedText.isEmpty ? recognizedText : allRecognizedText) : recognizedText
    }
}

private struct LiveTextImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> LiveTextContainerView {
        LiveTextContainerView()
    }

    func updateUIView(_ uiView: LiveTextContainerView, context: Context) {
        uiView.show(image)
    }
}

private final class LiveTextContainerView: UIView {
    private let imageView = UIImageView()
    private let interaction = ImageAnalysisInteraction()
    private var analyzedImage: UIImage?
    private var analysisTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        imageView.addInteraction(interaction)
        interaction.preferredInteractionTypes = .textSelection
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ image: UIImage) {
        imageView.image = image
        guard ImageAnalyzer.isSupported, analyzedImage !== image else { return }
        analyzedImage = image
        analysisTask?.cancel()
        analysisTask = Task { @MainActor in
            let analyzer = ImageAnalyzer()
            var configuration = ImageAnalyzer.Configuration([.text])
            configuration.locales = ["en-US"]
            guard let analysis = try? await analyzer.analyze(image, configuration: configuration) else { return }
            guard !Task.isCancelled else { return }
            interaction.analysis = analysis
            interaction.preferredInteractionTypes = .textSelection
        }
    }
}
