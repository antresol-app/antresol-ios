#if os(iOS)
import SwiftUI
import UIKit

/// The password input on iOS: a UITextField as large as the grey box it is
/// drawn in. A SwiftUI SecureField stays one text line tall (21 pt of the
/// 50 pt box) whatever frame it gets, and the padding around it belongs to
/// the scroll view: a tap or a long press there neither focuses the field
/// nor brings up «Вставить», so pasting a password failed for any touch
/// that landed off the line. Here the whole box is the text input; the
/// horizontal inset is the field's own text rect.
///
/// Focus is a plain binding (a UIKit field does not take part in
/// @FocusState); the field becomes first responder once it is in a window.
struct SecureInput: UIViewRepresentable {
    var placeholder: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var onSubmit: () -> Void

    func makeUIView(context: Context) -> BoxTextField {
        let field = BoxTextField()
        field.isSecureTextEntry = true
        field.textContentType = .password
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.returnKeyType = .go
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = UIColor(Tokens.Colors.label)
        field.attributedPlaceholder = NSAttributedString(string: placeholder,
                                                         attributes: [.foregroundColor: UIColor(Tokens.Colors.label3)])
        field.accessibilityLabel = placeholder
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: BoxTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.wantsFocus = isFocused
        if isFocused, !field.isFirstResponder {
            DispatchQueue.main.async { field.focusIfWanted() }
        } else if !isFocused, field.isFirstResponder {
            DispatchQueue.main.async { if !field.wantsFocus { field.resignFirstResponder() } }
        }
    }

    /// The full proposed width; the box's height, or the line plus a margin
    /// once Dynamic Type makes the line taller.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: BoxTextField, context: Context) -> CGSize? {
        let line = (field.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        return CGSize(width: proposal.width ?? 200,
                      height: max(Tokens.Control.height, ceil(line) + 2 * Tokens.Spacing.s3))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SecureInput

        init(parent: SecureInput) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            (textField as? BoxTextField)?.wantsFocus = false
            if parent.isFocused { parent.isFocused = false }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}

/// A text field whose text sits inset in its own bounds, so the whole
/// bounds (the visible box) take touches.
final class BoxTextField: UITextField {
    var wantsFocus = false

    private var inset: CGFloat { Tokens.Spacing.s4 }

    override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: inset, dy: 0) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: inset, dy: 0) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: inset, dy: 0) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        focusIfWanted()
    }

    func focusIfWanted() {
        if wantsFocus, window != nil, !isFirstResponder { becomeFirstResponder() }
    }
}
#endif
