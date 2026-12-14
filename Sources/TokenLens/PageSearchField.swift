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
    @Environment(UsageStore.self) private var store

    private var choices: [Client] {
        let available = store.snapshot.availableClients
        return Client.allCases.filter { available.contains($0) || $0 == client }
    }

    private var picker: some View {
        Picker(tr("工具"), selection: $client) {
            Text(tr("全部工具")).tag(Client?.none)
            ForEach(choices, id: \.self) { Text($0.short).tag(Client?.some($0)) }
        }
        .labelsHidden().accessibilityLabel(tr("筛选工具"))
    }

    var body: some View {
        if let fixed = store.scope.client ?? (choices.count == 1 && client == nil ? choices.first : nil) {
            Label(fixed.short, systemImage: fixed.symbol).foregroundStyle(.secondary)
        } else if choices.isEmpty {
            Text(tr("全部工具")).foregroundStyle(.secondary)
        } else {
            ViewThatFits(in: .horizontal) {
                GlassSegments(tr("筛选工具"), selection: $client, values: [nil] + choices.map(Optional.some)) {
                    $0?.short ?? tr("全部工具")
                }.fixedSize()
                picker.pickerStyle(.menu).fixedSize()
            }
        }
    }
}
