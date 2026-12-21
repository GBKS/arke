//
//  TransactionNotesSection.swift
//  Arké
//
//  Created by Christoph on 11/16/25.
//

import SwiftUI
import ArkeUI

struct TransactionNotesSection: View {
    let transaction: TransactionModel
    /// Reports focus changes of the note field so containers can react to the
    /// keyboard appearing (the focus state itself is private to this view).
    var onFocusChange: ((Bool) -> Void)? = nil

    @Environment(WalletManager.self) private var walletManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var notesText: String = ""
    @State private var currentTransactionId: String = ""
    @State private var lastSavedText: String = ""
    @FocusState private var isNotesFocused: Bool
    @State private var showError: Bool = false
    @State private var errorMessage: String = ""
    @State private var saveTask: Task<Void, Never>?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L10n.placeholderAddNote, text: $notesText, axis: .vertical)
                .lineLimit(1...10)
                .textFieldStyle(.plain)
                .font(.body)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(Color.systemControlBackground)
                .cornerRadius(15)
                .focused($isNotesFocused)
            
            // Counter: quiet until the limit is near (same cap as the send
            // note editor, DECIDED 2026-12-21)
            if notesText.count >= SendNoteEditorSheet.maxCharacters - 50 {
                Text(AttributedString(localized: "send_note_characters_left %lld", defaultValue: "^[\(SendNoteEditorSheet.maxCharacters - notesText.count) characters](inflect: true) left"))
                    .font(.caption)
                    .foregroundStyle(notesText.count >= SendNoteEditorSheet.maxCharacters ? Color.Arke.orange : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isNotesFocused {
                isNotesFocused = false
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L10n.buttonDone) {
                    isNotesFocused = false
                }
            }
        }
        .onAppear {
            notesText = transaction.notes ?? ""
            currentTransactionId = transaction.txid
            lastSavedText = transaction.notes ?? ""
        }
        .onChange(of: transaction.id) { oldValue, newValue in
            // Cancel any pending save
            saveTask?.cancel()
            
            // Save the previous transaction's notes immediately before loading new one
            Task {
                await saveNotesImmediately(for: currentTransactionId)
            }
            
            // Load the new transaction's notes
            notesText = transaction.notes ?? ""
            currentTransactionId = transaction.txid
            lastSavedText = transaction.notes ?? ""
            isNotesFocused = false
        }
        .onChange(of: notesText) { oldValue, newValue in
            // The one note limit, enforced as typed or pasted
            if newValue.count > SendNoteEditorSheet.maxCharacters {
                notesText = String(newValue.prefix(SendNoteEditorSheet.maxCharacters))
                return
            }
            // Debounced auto-save while typing
            debouncedSave()
        }
        .onChange(of: isNotesFocused) { oldValue, newValue in
            onFocusChange?(newValue)
            if oldValue == true && newValue == false {
                // Lost focus - save immediately if changed
                saveTask?.cancel()
                Task {
                    await saveNotesImmediately(for: currentTransactionId)
                }
            }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // Save when app is backgrounding
            if newPhase == .background || newPhase == .inactive {
                saveTask?.cancel()
                Task {
                    await saveNotesImmediately(for: currentTransactionId)
                }
            }
        }
        .onDisappear {
            // Save when view is removed
            saveTask?.cancel()
            Task {
                await saveNotesImmediately(for: currentTransactionId)
            }
        }
        .alert(String(localized: "error_save_notes", defaultValue: "Failed to Save Notes"), isPresented: $showError) {
            Button(L10n.buttonOk, role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
    }
    
    /// Debounced save - waits 800ms after user stops typing
    private func debouncedSave() {
        // Cancel any existing save task
        saveTask?.cancel()
        
        // Create new save task with delay
        saveTask = Task {
            // Wait for 800ms
            try? await Task.sleep(for: .milliseconds(800))
            
            // Check if task was cancelled
            guard !Task.isCancelled else { return }
            
            // Save the notes
            await saveNotesImmediately(for: currentTransactionId)
        }
    }
    
    /// Immediately saves notes if they've changed
    private func saveNotesImmediately(for txid: String) async {
        let trimmedText = notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Only save if there are actual changes from what was last saved
        guard trimmedText != lastSavedText else { return }
        
        do {
            let finalNotes = trimmedText.isEmpty ? nil : trimmedText
            
            try await walletManager.updateTransactionNotes(for: txid, notes: finalNotes)
            
            // Update the last saved text to prevent duplicate saves
            lastSavedText = trimmedText
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}
