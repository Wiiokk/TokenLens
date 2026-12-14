import AppKit
import SwiftUI

/// A page-local search field keeps the window's title-bar layout stable during navigation.
struct PageSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.controlSize = .small
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        if field.stringValue != text { field.stringValue = text }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { text.wrappedValue = field.stringValue }
        }
    }

    final class Field: NSSearchField, PageFocusBoundary {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "f", !isHiddenOrHasHiddenAncestor, let window {
                window.makeFirstResponder(self)
                selectText(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}


/// Promotes the tool filter to a compact native menu when the inspector takes part of the viewport.
struct ClientFilterPicker: View {
    @Binding var client: Client?

    private var picker: some View {
        Picker("工具", selection: $client) {
            Text("全部工具").tag(Client?.none)
            ForEach(Client.allCases, id: \.self) { Text($0.short).tag(Client?.some($0)) }
        }
        .labelsHidden().accessibilityLabel("筛选工具")
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            GlassSegments("筛选工具", selection: $client, values: [nil] + Client.allCases.map(Optional.some)) {
                $0?.short ?? "全部工具"
            }.fixedSize()
            picker.pickerStyle(.menu).fixedSize()
        }
    }
}
