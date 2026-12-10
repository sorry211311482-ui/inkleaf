import Foundation
import Network

enum WebURLCleaner {
    private static let trackingNames: Set<String> = [
        "fbclid", "gclid", "dclid", "yclid", "msclkid", "twclid", "ttclid", "gbraid", "wbraid",
        "mc_cid", "mc_eid", "ref", "spm", "_hsenc", "_hsmi", "igshid", "si", "feature"
    ]

    static func clean(_ rawURL: String) throws -> URL {
        let input = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw WebImportError.invalidURL }

        let urlString: String
        if let separator = input.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) {
            let scheme = input[separator].dropLast().lowercased()
            let afterColon = input[separator.upperBound...]
            // A pasted hostname and numeric port can look like a scheme to URLComponents.
            let isHostWithPort = (scheme.contains(".") || scheme == "localhost")
                && afterColon.range(of: "^[0-9]+(?:[/?#]|$)", options: .regularExpression) != nil
            if isHostWithPort {
                urlString = "https://" + input
            } else {
                guard scheme == "http" || scheme == "https" else {
                    throw WebImportError.unsupportedScheme(scheme)
                }
                urlString = input
            }
        } else {
            urlString = input.hasPrefix("//") ? "https:" + input : "https://" + input
        }

        let invalidCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard urlString.rangeOfCharacter(from: invalidCharacters) == nil,
              !urlString.contains("\\"),
              var components = URLComponents(string: urlString),
              let host = components.host, isValidHost(host),
              components.port.map({ (0...65535).contains($0) }) ?? true else {
            throw WebImportError.invalidURL
        }

        if let query = components.percentEncodedQuery, !query.isEmpty {
            // Keep the bytes, order and multiplicity of business parameters, including signed values.
            let parameters = query.split(separator: "&", omittingEmptySubsequences: false)
            let retained = parameters.filter { parameter in
                let name = parameter.prefix { $0 != "=" }
                let decodedName = (name.removingPercentEncoding ?? String(name)).lowercased()
                return !decodedName.hasPrefix("utm_") && !trackingNames.contains(decodedName)
            }
            if retained.count != parameters.count {
                components.percentEncodedQuery = retained.isEmpty ? nil : retained.joined(separator: "&")
            }
        }

        guard let url = components.url else { throw WebImportError.invalidURL }
        return url
    }

    private static func isValidHost(_ host: String) -> Bool {
        if host.hasPrefix("["), host.hasSuffix("]") {
            let address = host.dropFirst().dropLast().prefix { $0 != "%" }
            return IPv6Address(String(address)) != nil
        }
        let hostname = host.hasSuffix(".") ? host.dropLast() : host[...]
        return !hostname.isEmpty && hostname.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.first != "-" && label.last != "-" && label.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
            }
        }
    }
}
