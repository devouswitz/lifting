import SwiftUI
import LiftingCore

/// A numeric row owns its full tap target, while the native field keeps selection and paste.
struct NumberRow: View {
    let title: String
    @Binding var value: Double?
    var placeholder = "None"
    var factor: Double = 1
    var integer = false
    /// Takes a minus sign, for an assisted set's negative added weight.
    var signed = false
    /// Lines the title up with the TileLabel titles around it, for a row that belongs to the tiled row above.
    var indented = false
    @State private var focused = false

    /// `range` holds the value inside it as it is typed, as a stepper would, so a row that saves each digit never
    /// saves a value out of range.
    init(_ title: String, value: Binding<Double?>, placeholder: String = "None", factor: Double = 1, integer: Bool = false, signed: Bool = false, indented: Bool = false,
         range: ClosedRange<Double>? = nil) {
        self.title = title; self.placeholder = placeholder; self.factor = factor; self.integer = integer; self.signed = signed; self.indented = indented
        _value = range.map { range in
            Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.map { min(max($0, range.lowerBound), range.upperBound) } })
        } ?? value
    }
    init(_ title: String, value: Binding<Double>, factor: Double = 1, signed: Bool = false, range: ClosedRange<Double>? = nil) {
        self.init(title, value: Binding(get: { value.wrappedValue }, set: { if let valueToSave = $0 { value.wrappedValue = valueToSave } }), placeholder: "0", factor: factor, signed: signed,
                  range: range)
    }
    init(_ title: String, value: Binding<Int>) {
        self.init(title, value: Binding(get: { Double(value.wrappedValue) }, set: { if let valueToSave = $0 { value.wrappedValue = Int(valueToSave) } }), placeholder: "0", integer: true)
    }
    var body: some View {
        // As tall as a form's other rows: the field and the row's target keep 44 points by reaching into the row's margins.
        HStack(spacing: 12) {
            titleLabel.frame(maxWidth: .infinity, alignment: .leading)
            NumberField(title: title, value: $value, placeholder: placeholder, factor: factor, integer: integer, signed: signed, focused: $focused)
                .frame(minWidth: 88, maxWidth: 140).padding(.vertical, -11)
        }.padding(.vertical, 11).frame(minHeight: 44).contentShape(Rectangle()).onTapGesture { focused = true }.padding(.vertical, -11)
    }
    /// Indented, the title is a label with a tile's room and no tile, so the list lays it out as it does a TileLabel.
    @ViewBuilder private var titleLabel: some View {
        if indented { Label { Text(title) } icon: { Color.clear.frame(width: TileLabel.side, height: TileLabel.side) } } else { Text(title) }
    }
}

struct NumberField: View {
    let title: String
    @Binding var value: Double?
    var placeholder = "None"
    var factor: Double = 1
    var integer = false
    var signed = false
    @Binding var focused: Bool
    @State private var text = ""

    var body: some View {
        NativeNumberInput(text: $text, focused: $focused, title: title, placeholder: placeholder, integer: integer, signed: signed)
            .frame(minHeight: 44)
            .onAppear { sync() }
            .onChange(of: value) { _, _ in if !focused { sync() } }
            .onChange(of: text) { _, new in
                if new == shown { return }
                if new.isEmpty { value = nil }
                else if let parsed = Double(NumericEntry.normalized(new)), parsed.isFinite,
                        signed || parsed >= 0, (parsed * factor).isFinite, !integer || parsed.rounded() == parsed {
                    value = parsed * factor
                }
            }
            .onChange(of: focused) { _, active in if !active { sync() } }
    }
    private func sync() { text = shown }
    private var shown: String {
        value.map { NumericEntry.editableText(number($0 / factor, decimals: 3)) } ?? ""
    }
}

#if os(iOS)
import UIKit

struct NativeNumberInput: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let title: String
    let placeholder: String
    let integer: Bool
    var signed = false
    var large = false

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.textAlignment = .right
        field.font = .preferredFont(forTextStyle: large ? .largeTitle : .body)
        field.adjustsFontForContentSizeCategory = true
        // The number pads have no minus key.
        field.keyboardType = signed ? .numbersAndPunctuation : integer ? .numberPad : .decimalPad
        field.clearButtonMode = .whileEditing
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        let bar = UIToolbar()
        bar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in field?.resignFirstResponder() })]
        bar.sizeToFit()
        field.inputAccessoryView = bar
        return field
    }
    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.placeholder = placeholder
        field.accessibilityLabel = title
        if focused && !field.isFirstResponder {
            DispatchQueue.main.async { if focused && field.window != nil { field.becomeFirstResponder() } }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NativeNumberInput
        init(_ parent: NativeNumberInput) { self.parent = parent }
        @objc func changed(_ field: UITextField) { parent.text = field.text ?? "" }
        func textFieldDidBeginEditing(_ field: UITextField) {
            parent.focused = true
            DispatchQueue.main.async { if field.isFirstResponder { field.selectAll(nil) } }
        }
        func textFieldDidEndEditing(_ field: UITextField) { parent.focused = false }
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString replacement: String) -> Bool {
            guard let range = Range(range, in: field.text ?? "") else { return false }
            let proposed = (field.text ?? "").replacingCharacters(in: range, with: replacement)
            return validNumericText(proposed, integer: parent.integer, signed: parent.signed)
        }
    }
}
#else
import AppKit

struct NativeNumberInput: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let title: String
    let placeholder: String
    let integer: Bool
    var signed = false
    var large = false
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false; field.drawsBackground = false
        field.alignment = .right; field.font = .preferredFont(forTextStyle: large ? .largeTitle : .body)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = placeholder
        field.setAccessibilityLabel(title)
        if focused && field.currentEditor() == nil {
            DispatchQueue.main.async { if focused { field.window?.makeFirstResponder(field) } }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeNumberInput
        init(_ parent: NativeNumberInput) { self.parent = parent }
        func controlTextDidBeginEditing(_ notification: Notification) {
            parent.focused = true
            (notification.object as? NSTextField)?.currentEditor()?.selectAll(nil)
        }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if validNumericText(field.stringValue, integer: parent.integer, signed: parent.signed) { parent.text = field.stringValue }
            else { field.stringValue = parent.text }
        }
        func controlTextDidEndEditing(_ notification: Notification) { parent.focused = false }
    }
}
#endif

/// Digits, one decimal separator unless whole numbers, and for a signed field one leading minus. A comma is a decimal
/// separator only where the region writes decimals with one; elsewhere a pasted 1,000 is refused, not read as 1.
private func validNumericText(_ text: String, integer: Bool, signed: Bool = false) -> Bool {
    if text.contains(","), Locale.current.decimalSeparator != "," { return false }
    let text = NumericEntry.normalized(text)
    let digits = signed && text.hasPrefix("-") ? String(text.dropFirst()) : text
    return text.count <= 14 && digits.allSatisfy { "0123456789".contains($0) || (!integer && ".,".contains($0)) }
        && digits.filter { ".,".contains($0) }.count <= 1
}
