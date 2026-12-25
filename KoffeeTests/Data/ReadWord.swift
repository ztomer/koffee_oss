import AppKit
import Vision
import XCTest

/// A line of text as it can be read back off a render, with how far its ink stands from its ground.
struct ReadWord {
    let text: String
    /// The strongest WCAG contrast of its pixels with the colour most of its box has.
    let contrast: Double
    /// Its box, in points from the top left.
    let box: CGRect

    static func all(in picture: NSBitmapImageRep) throws -> [ReadWord] {
        let request = VNRecognizeTextRequest()
        // Milliseconds; the accurate one loads a model first, 38 s on a new build of the app.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: XCTUnwrap(picture.cgImage)).perform([request])

        let wide = CGFloat(picture.pixelsWide), high = CGFloat(picture.pixelsHigh)
        let bytes = try XCTUnwrap(picture.bitmapData)
        return (request.results ?? []).compactMap { found in
            guard let text = found.topCandidates(1).first?.string else { return nil }
            let part = found.boundingBox
            let box = CGRect(
                x: part.minX * wide, y: (1 - part.maxY) * high, width: part.width * wide, height: part.height * high
            ).integral.intersection(CGRect(x: 0, y: 0, width: wide, height: high))
            var counts: [[UInt8]: Int] = [:]
            for y in Int(box.minY)..<Int(box.maxY) {
                for x in Int(box.minX)..<Int(box.maxX) {
                    let pixel = bytes + y * picture.bytesPerRow + x * picture.samplesPerPixel
                    counts[[pixel[0], pixel[1], pixel[2]], default: 0] += 1
                }
            }
            guard let ground = counts.max(by: { $0.value < $1.value })?.key else { return nil }
            let scale = picture.size.width / wide
            return ReadWord(
                text: text.replacingOccurrences(of: "\u{2019}", with: "'"),
                contrast: counts.keys.map { contrast($0, ground) }.max() ?? 1,
                box: box.applying(CGAffineTransform(scaleX: scale, y: scale))
            )
        }
    }

    static func contrast(_ one: [UInt8], _ other: [UInt8]) -> Double {
        func luminance(_ colour: [UInt8]) -> Double {
            let linear = colour.map { channel -> Double in
                let part = Double(channel) / 255
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (a, b) = (luminance(one), luminance(other))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
