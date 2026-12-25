import SwiftUI
import UIKit

/// The field for answers in the language being learned. It opens with that language's keyboard
/// and without suggestions, so the learner has to know the word and its spelling.
struct AnswerField: View {
    let placeholder: String
    let language: LanguageCode
    @Binding var text: String
    var minLines = 1
    var isFocusedAtStart = false
    /// Return sends the answer when this is set, otherwise it starts a new line.
    var onSubmit: (() -> Void)?

    var body: some View {
        AnswerTextView(field: self)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// iOS lets an app choose only among the keyboards added in Settings, so this asks for a missing one.
struct MissingKeyboardTip: View {
    let language: LanguageCode
    @AppStorage("missingKeyboardTipHidden") private var isHidden = false
    /// Read so that the tip is checked again when the learner comes back from Settings.
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if scenePhase != .background && !isHidden && UITextInputMode.keyboard(for: language) == nil {
            HStack(alignment: .top, spacing: 8) {
                Text("To type in \(language.displayName), add its keyboard in iOS Settings → General → Keyboard → Keyboards. AiLang then opens it by itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Hide", systemImage: "xmark") { isHidden = true }
                    .labelStyle(.iconOnly)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private extension UITextInputMode {
    static func keyboard(for language: LanguageCode) -> UITextInputMode? {
        activeInputModes.first { $0.primaryLanguage?.hasPrefix(language.rawValue) == true }
    }
}

private struct AnswerTextView: UIViewRepresentable {
    let field: AnswerField

    func makeCoordinator() -> Coordinator { Coordinator(field) }

    func makeUIView(context: Context) -> LanguageTextView {
        let view = LanguageTextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.inlinePredictionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.returnKeyType = field.onSubmit == nil ? .default : .send
        view.isFocusedAtStart = field.isFocusedAtStart
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: LanguageTextView, context: Context) {
        context.coordinator.field = field
        view.language = field.language
        view.accessibilityLabel = field.placeholder
        if view.text != field.text { view.text = field.text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LanguageTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let line = uiView.font?.lineHeight ?? 20
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: min(max(height, line * CGFloat(field.minLines)), line * 6))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var field: AnswerField

        init(_ field: AnswerField) { self.field = field }

        func textViewDidChange(_ textView: UITextView) {
            field.text = textView.text
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n", let onSubmit = field.onSubmit else { return true }
            onSubmit()
            return false
        }
    }
}

private final class LanguageTextView: UITextView {
    var language = LanguageCode.de
    var isFocusedAtStart = false

    /// iOS reads this when the keyboard opens. The learner can still switch keyboards.
    override var textInputMode: UITextInputMode? {
        .keyboard(for: language) ?? super.textInputMode
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, isFocusedAtStart else { return }
        isFocusedAtStart = false
        DispatchQueue.main.async { self.becomeFirstResponder() }
    }
}
