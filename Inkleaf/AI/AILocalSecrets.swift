import Foundation

enum AILocalSecrets {
    static let geminiAPIKeyInfoPlistKey = "InkleafGeminiAPIKey"

    static func sanitize(_ raw: String?) -> String? {
        guard let key = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty, !key.contains("$(") else { return nil }
        switch key.uppercased() {
        case "YOUR_GEMINI_API_KEY", "AIZA...", "AIZA…":
            return nil
        default:
            return key
        }
    }

    static func geminiAPIKey(bundle: Bundle = .main) -> String? {
        sanitize(bundle.object(forInfoDictionaryKey: geminiAPIKeyInfoPlistKey) as? String)
    }
}
