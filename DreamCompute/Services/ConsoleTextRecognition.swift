import UIKit
import Vision

enum ConsoleTextRecognition {
    static func recognize(_ image: UIImage) async -> String {
        guard let source = image.cgImage else { return "" }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let prepared = scaledForOCR(source) ?? source
                let original = recognizeSync(prepared)
                let invertedText = inverted(prepared).map(recognizeSync) ?? ""
                continuation.resume(returning: preferred(original, invertedText))
            }
        }
    }

    private static func recognizeSync(_ cgImage: CGImage) -> String {
        var recognized = ""
        let request = VNRecognizeTextRequest { request, _ in
            let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
            let fragments = observations.compactMap { observation -> ConsoleOCRText.Fragment? in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                let box = observation.boundingBox
                return ConsoleOCRText.Fragment(
                    text: text,
                    minX: box.minX,
                    midY: box.midY,
                    height: box.height
                )
            }
            recognized = ConsoleOCRText.assemble(fragments)
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return recognized
    }

    /// Light-on-dark consoles read poorly until the framebuffer is inverted.
    /// Keep whichever pass recovered more letters and digits.
    private static func preferred(_ original: String, _ inverted: String) -> String {
        score(inverted) > score(original) ? inverted : original
    }

    private static func score(_ text: String) -> Int {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
    }

    private static func scaledForOCR(_ image: CGImage) -> CGImage? {
        guard image.width < 1800 else { return image }
        return render(image, scale: 2, invert: false)
    }

    private static func inverted(_ image: CGImage) -> CGImage? {
        render(image, scale: 1, invert: true)
    }

    private static func render(_ image: CGImage, scale: Int, invert: Bool) -> CGImage? {
        let width = image.width * scale
        let height = image.height * scale
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if invert, let data = context.data {
            let count = context.bytesPerRow * height
            let pixels = data.bindMemory(to: UInt8.self, capacity: count)
            for index in stride(from: 0, to: count, by: 4) {
                pixels[index] = 255 &- pixels[index]
                pixels[index + 1] = 255 &- pixels[index + 1]
                pixels[index + 2] = 255 &- pixels[index + 2]
            }
        }
        return context.makeImage()
    }
}
