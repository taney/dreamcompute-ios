import UIKit
import Vision

enum ConsoleTextRecognition {
    static func recognize(_ image: UIImage) async -> String {
        guard let source = image.cgImage else { return "" }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let prepared = preparedForOCR(source) ?? source
                let original = recognizeSync(prepared)
                let invertedText = inverted(prepared).map(recognizeSync) ?? ""
                let best = preferred(original, invertedText)
                continuation.resume(returning: ConsoleOCRCleanup.cleanup(best))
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
        request.recognitionLanguages = ["en-US"]
        request.automaticallyDetectsLanguage = false
        request.customWords = [
            "drwxr-xr-x", "drwxr-xr-x", "-rw-r--r--", "root", "ubuntu",
            "config.configurable", "hostkey.ser", "lastbackup.dat"
        ]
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

    private static func preparedForOCR(_ image: CGImage) -> CGImage? {
        let scale = image.width < 2200 ? 2 : 1
        return render(image, scale: scale, invert: false, contrast: true)
    }

    private static func inverted(_ image: CGImage) -> CGImage? {
        render(image, scale: 1, invert: true, contrast: true)
    }

    private static func render(_ image: CGImage, scale: Int, invert: Bool, contrast: Bool) -> CGImage? {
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
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if (invert || contrast), let data = context.data {
            let count = context.bytesPerRow * height
            let pixels = data.bindMemory(to: UInt8.self, capacity: count)
            for index in stride(from: 0, to: count, by: 4) {
                var r = pixels[index]
                var g = pixels[index + 1]
                var b = pixels[index + 2]
                if invert {
                    r = 255 &- r
                    g = 255 &- g
                    b = 255 &- b
                }
                if contrast {
                    r = stretch(r)
                    g = stretch(g)
                    b = stretch(b)
                }
                pixels[index] = r
                pixels[index + 1] = g
                pixels[index + 2] = b
            }
        }
        return context.makeImage()
    }

    private static func stretch(_ value: UInt8) -> UInt8 {
        if value < 48 { return 0 }
        if value > 208 { return 255 }
        return value
    }
}
