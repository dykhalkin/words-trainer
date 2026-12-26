import Foundation
import Security

/// One multiple-choice question for the Lock Screen: a notification or the widget.
struct QuizQuestion: Codable, Identifiable, Hashable {
    let id: String
    let cardId: UUID
    let type: String        // the exercise type the server records
    let ask: String         // "der, die or das?"
    let prompt: String      // "Vertrag"
    let hint: String?       // "договор", when it does not give the answer away
    let options: [String]
    let answer: String
    let solution: String    // "der Vertrag = договор"
    let example: String
    var notes: [String: String]? = nil // why each option is right or wrong

    /// Carries the whole question, because the prepared list changes when the app opens.
    var url: URL? {
        var parts = URLComponents(string: "ailang://quiz")
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        parts?.queryItems = [URLQueryItem(name: "q", value: data.base64EncodedString())]
        return parts?.url
    }
}

extension QuizQuestion {
    init?(url: URL) {
        guard url.scheme == "ailang", url.host == "quiz",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
              let data = Data(base64Encoded: value),
              let question = try? JSONDecoder().decode(QuizQuestion.self, from: data) else { return nil }
        self = question
    }
}

/// Questions the app prepares for the widget. A shared Keychain item, because it needs no App
/// Group registration; it can be read on a locked phone and never leaves the device.
enum SharedQuizStore {
    private static var query: [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "words_trainer.quiz_questions",
            kSecAttrAccount: "default"
        ]
        if let group = Bundle.main.object(forInfoDictionaryKey: "SharedKeychainGroup") as? String {
            query[kSecAttrAccessGroup] = group
        }
        return query
    }

    static func load() -> [QuizQuestion] {
        var item: CFTypeRef?
        let request = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return [] }
        return (try? JSONDecoder().decode([QuizQuestion].self, from: data)) ?? []
    }

    @discardableResult
    static func save(_ questions: [QuizQuestion]) -> Bool {
        guard let data = try? JSONEncoder().encode(questions) else { return false }
        SecItemDelete(query as CFDictionary)
        let item = query.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
