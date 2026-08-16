import Foundation

/// How much liberty Murmur may take with what you said.
enum RefineMode: String, CaseIterable, Codable, Identifiable {
    /// Vocabulary repair only. No language model, no rewording — exactly your words.
    case verbatim
    /// Punctuation, capitalisation, filler removal, self-corrections. The default.
    case light
    /// Also tightens rambling sentences. Useful for long-form writing, riskier for code.
    case polished

    var id: String { rawValue }

    var title: String {
        switch self {
        case .verbatim: return "Verbatim"
        case .light:    return "Light"
        case .polished: return "Polished"
        }
    }

    var subtitle: String {
        switch self {
        case .verbatim: return "Your exact words, with vocabulary fixed"
        case .light:    return "Punctuation, capitals, filler words removed"
        case .polished: return "Also tightens rambling sentences"
        }
    }

    var usesModel: Bool { self != .verbatim }

    /// How far the model may stray before the guard rejects its output.
    /// Polished is allowed to compress more, because that is the point of it.
    var maxDrift: Double {
        switch self {
        case .verbatim: return 0
        case .light:    return 0.28
        case .polished: return 0.45
        }
    }
}
