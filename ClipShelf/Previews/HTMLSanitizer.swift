import Foundation

/// Removes everything from copied HTML that would make the system's HTML
/// importer touch the network or run code.
///
/// Showing a preview must never fetch remote images, style sheets or frames:
/// it would be slow, and it would tell a remote server what was copied.
enum HTMLSanitizer {
    /// Elements removed together with their content.
    private static let removedContainers = [
        "script", "noscript", "iframe", "object", "embed", "applet",
        "video", "audio", "picture", "svg", "canvas", "template",
    ]

    /// Self-contained tags that load a resource or redirect.
    private static let removedTags = [
        "img", "image", "source", "track", "link", "base", "meta", "frame", "input",
    ]

    private static let rules: [(NSRegularExpression, String)] = {
        var patterns: [(String, String)] = []
        for name in removedContainers {
            patterns.append(("<\(name)\\b[^>]*>.*?</\(name)\\s*>", ""))
            // An unclosed opening tag still has to go.
            patterns.append(("</?\(name)\\b[^>]*>", ""))
        }
        for name in removedTags {
            patterns.append(("</?\(name)\\b[^>]*>", ""))
        }
        patterns += [
            // CSS that loads resources.
            ("@import\\b[^;]*;?", ""),
            ("url\\s*\\([^)]*\\)", "none"),
            // The legacy attribute for a background image.
            ("\\sbackground\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", ""),
            // Inline event handlers.
            ("\\son[a-z]+\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", ""),
        ]
        return patterns.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) else { return nil }
            return (regex, replacement)
        }
    }()

    static func strippingExternalResources(_ html: String) -> String {
        var result = html
        for (regex, replacement) in rules {
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: replacement
            )
        }
        return result
    }

    /// Cuts HTML to at most `maxBytes`, ending after a complete tag so the
    /// parser is not handed half an element.
    static func truncated(_ html: Data, maxBytes: Int) -> Data {
        guard html.count > maxBytes else { return html }
        let prefix = html.prefix(maxBytes)
        if let lastTagEnd = prefix.lastIndex(of: UInt8(ascii: ">")) {
            return Data(prefix[...lastTagEnd])
        }
        return Data(prefix)
    }
}
