import SwiftUI
import UIKit
import VisionKit

struct ConsoleCopySheet: View {
    @Binding var image: UIImage?
    @Binding var recognizedText: String
    @Binding var isRecognizing: Bool
    var onCopyAll: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let image {
                        LiveTextImageView(image: image)
                            .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if isRecognizing {
                        ProgressView("Reading console text…")
                    } else if recognizedText.isEmpty {
                        Text("No text was recognized on the console image.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(recognizedText)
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copy All", action: onCopyAll)
                        .disabled(recognizedText.isEmpty)
                }
            }
        }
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
            let configuration = ImageAnalyzer.Configuration([.text])
            guard let analysis = try? await analyzer.analyze(image, configuration: configuration) else { return }
            guard !Task.isCancelled else { return }
            interaction.analysis = analysis
            interaction.preferredInteractionTypes = .textSelection
        }
    }
}
