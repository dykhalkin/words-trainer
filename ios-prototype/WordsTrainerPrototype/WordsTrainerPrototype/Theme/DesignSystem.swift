import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum Haptics {
    static func light() {
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    static func success() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    static func warning() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }

    static func error() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }
}

enum DiffTextBuilder {
    /// Highlights mismatched characters between learner's answer and the corrected target form.
    static func highlightedCorrection(learner: String, target: String) -> AttributedString {
        var result = AttributedString()
        let learnerChars = Array(learner)
        let targetChars = Array(target)

        for (idx, ch) in targetChars.enumerated() {
            var piece = AttributedString(String(ch))
            let same = idx < learnerChars.count && String(learnerChars[idx]).lowercased() == String(ch).lowercased()
            if !same {
                piece.foregroundColor = .orange
                piece.font = .title3.weight(.bold)
                piece.underlineStyle = .single
            } else {
                piece.foregroundColor = .primary
                piece.font = .title3.weight(.semibold)
            }
            result.append(piece)
        }
        return result
    }
}

struct SurfaceCardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func surfaceCard(padding: CGFloat = 16) -> some View {
        modifier(SurfaceCardModifier(padding: padding))
    }
}

struct LanguageBadge: View {
    let language: LanguageCode
    var showLevel: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            Text(language.flag)
                .font(.caption)
            Text(showLevel ? "\(language.shortCode) · \(language.cefrLevel.rawValue)" : language.shortCode)
                .font(.caption.weight(.semibold))
                .foregroundStyle(language.accentColor)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(language.accentColor.opacity(0.12))
        .clipShape(Capsule())
    }
}
