import AppKit
import CoreImage
import Vision

enum SmartActions {
    static func cleanURL(_ text: String) -> String? {
        guard var parts = URLComponents(string: text), ["http","https"].contains(parts.scheme?.lowercased()),
              parts.host != nil else { return nil }
        let keep = parts.percentEncodedQuery?.components(separatedBy: "&").filter {
            let name = $0.prefix { $0 != "=" }.lowercased()
            return !name.hasPrefix("utm_") && !["fbclid","gclid","msclkid","dclid","mc_eid","mc_cid"].contains(name)
        }
        parts.percentEncodedQuery = keep?.isEmpty == true ? nil : keep?.joined(separator: "&")
        return parts.string
    }

    static func digits(_ text: String, persian: Bool) -> String {
        String(text.map { c in
            guard "۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩0123456789".contains(c), let n = c.wholeNumberValue else { return c }
            return Array(persian ? "۰۱۲۳۴۵۶۷۸۹" : "0123456789")[n]
        })
    }

    static func spacing(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<!\p{L})(ن?می) +(?=[آ-ی])"#, with: "$1‌", options: .regularExpression)
            .replacingOccurrences(of: #"([آ-ی]) +(ها|های|هایی|تر|ترین)(?!\p{L})"#, with: "$1‌$2", options: .regularExpression)
    }

    static func json(_ text: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        return String(decoding: try JSONSerialization.data(withJSONObject: object,
            options: [.prettyPrinted,.sortedKeys,.fragmentsAllowed,.withoutEscapingSlashes]), as: UTF8.self)
    }

    static func color(_ input: String) -> (NSColor, String)? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let rgb: [Int]
        let hex = text.hasPrefix("#")
        if hex {
            var value = String(text.dropFirst())
            if value.count == 3 { value = value.map { String(repeating: $0, count: 2) }.joined() }
            guard value.count == 6, value.allSatisfy(\.isHexDigit), let n = Int(value, radix: 16) else { return nil }
            rgb = [n >> 16, (n >> 8) & 255, n & 255]
        } else {
            guard text.lowercased().hasPrefix("rgb("), text.hasSuffix(")") else { return nil }
            let parts = text.dropFirst(4).dropLast().components(separatedBy: ",")
            rgb = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 3, rgb.count == 3, rgb.allSatisfy({ (0...255).contains($0) }) else { return nil }
        }
        let color = NSColor(srgbRed: CGFloat(rgb[0])/255, green: CGFloat(rgb[1])/255, blue: CGFloat(rgb[2])/255, alpha: 1)
        return (color, hex ? "rgb(\(rgb[0]), \(rgb[1]), \(rgb[2]))" : String(format: "#%02X%02X%02X", rgb[0],rgb[1],rgb[2]))
    }

    static func qr(_ text: String) -> NSImage? {
        guard let code = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8)])?.outputImage else { return nil }
        let scaled = code.transformed(by: .init(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent.insetBy(dx: -40, dy: -40)) else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }

    static func recognize(_ bytes: Data) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(data: bytes, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func render(_ image: NSImage, width: Int?, jpeg: Bool) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = width ?? cg.width
        let h = Int((Double(cg.height) * Double(w) / Double(cg.width)).rounded())
        guard w > 0, h > 0, w <= 16384, h <= 16384, w*h <= 50_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        if jpeg { ctx.setFillColor(NSColor.white.cgColor); ctx.fill(rect) }
        ctx.draw(cg, in: rect)
        guard let rendered = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: rendered).representation(using: jpeg ? .jpeg : .png, properties: [.compressionFactor: 0.9])
    }

    static func highlight(_ text: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular), .foregroundColor: NSColor.textColor])
        guard text.utf8.count < 300_000 else { return result }
        let pattern = #"(//[^\n]*|/\*[\s\S]*?\*/)|("(?:[^"\\]|\\.)*"|'[^'\n]*')|\b(func|let|var|const|if|else|return|class|struct|enum|import|true|false|null|nil|def|for|while|in|async|await|throw|try|switch|case|public|private)\b|\b(\d+(?:\.\d+)?)\b"#
        let colors: [NSColor] = [.secondaryLabelColor,.systemRed,.systemPurple,.systemBlue]
        if let regex = try? NSRegularExpression(pattern: pattern) {
            regex.enumerateMatches(in: text, range: NSRange(location: 0, length: result.length)) { match,_,_ in
                guard let match else { return }
                for i in colors.indices where match.range(at: i+1).location != NSNotFound {
                    result.addAttribute(.foregroundColor, value: colors[i], range: match.range)
                }
            }
        }
        return result
    }
}

extension HistoryStore {
    func indexImage(_ id: Int64) {
        guard let payload = try? payload(for: id), payload.item.kind == .image,
              let data = payload.imageData, let text = try? SmartActions.recognize(data) else { return }
        try? annotate(.ocr, id: id, value: text)
    }
}
