import Foundation

/// Voice-over names that name nobody: a source's word for «a voice-over» or for its kind, in Russian whatever the
/// interface's language is. What a source sends, not words the app shows: the kind and the language the server read
/// from them are said in the interface's language instead.
enum VoiceWords {
    static let voiceOver = "Озвучка"
    static let dubbed = "Дублированный"

    private static let words: Set<String> = [
        voiceOver.lowercased(), "перевод", "по умолчанию", "дубляж", dubbed.lowercased(), "дублированная", "дублированное",
        "многоголосый", "многоголосая", "многоголосое", "одноголосый", "одноголосая", "одноголосое",
    ]

    static func sayNothing(_ name: String) -> Bool {
        words.contains(name.trimmingCharacters(in: .whitespaces).lowercased())
    }
}
