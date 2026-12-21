//
//  SendNoteEditorSheet.swift
//  Arké
//
//  Sheet for editing the note during a payment send. The note is capped at
//  `maxCharacters` here, with a counter (DECIDED 2026-12-21: 500, the
//  one limit; `PersistentTransaction.notes` names the same figure).
//

import SwiftUI

public struct SendNoteEditorSheet: View {
    @Binding var note: String
    let onDismiss: () -> Void

    @FocusState private var isFocused: Bool

    /// The one note limit (DECIDED 2026-12-21)
    public static let maxCharacters = 500

    public init(note: Binding<String>, onDismiss: @escaping () -> Void) {
        self._note = note
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header with title and cancel button
            HStack(spacing: 10) {
                // Text field
                TextField(L10n.placeholderAddNote, text: $note, axis: .vertical)
                    .focused($isFocused)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    #if os(iOS)
                    .background(Color(.systemGray5))
                    #else
                    .background(Color(nsColor: .controlBackgroundColor))
                    #endif
                    .cornerRadius(15)
                    .lineLimit(1...5)
                    .onChange(of: note) { _, newValue in
                        // Enforce the limit as typed or pasted
                        if newValue.count > Self.maxCharacters {
                            note = String(newValue.prefix(Self.maxCharacters))
                        }
                    }
                
                // Done button
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.title2)
                        .foregroundStyle(Color.Arke.gold4)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                }
                .accessibilityLabel(Text(L10n.buttonDone))
                .buttonStyle(.glassProminent)
            }

            // Counter: quiet until the limit is near, then the remaining room
            if note.count >= Self.maxCharacters - 50 {
                Text(AttributedString(localized: "send_note_characters_left %lld", defaultValue: "^[\(Self.maxCharacters - note.count) characters](inflect: true) left", bundle: .module))
                    .font(.caption)
                    .foregroundStyle(note.count >= Self.maxCharacters ? Color.Arke.orange : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal)
        .padding(.vertical)
        #if os(iOS)
        .presentationDetents([.height(170)])
        .presentationDragIndicator(.visible)
        #endif
        .onAppear {
            // Auto-focus the text field when sheet appears
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isFocused = true
            }
        }
    }
}

#Preview("Empty Note") {
    @Previewable @State var note = ""
    
    SendNoteEditorSheet(
        note: $note,
        onDismiss: { print("Dismissed") }
    )
}

#Preview("With Note") {
    @Previewable @State var note = "Coffee at the cafe"
    
    SendNoteEditorSheet(
        note: $note,
        onDismiss: { print("Dismissed") }
    )
}

#Preview("Long Note") {
    @Previewable @State var note = String(repeating: "This is a test note. ", count: 20)
    
    SendNoteEditorSheet(
        note: $note,
        onDismiss: { print("Dismissed") }
    )
}
