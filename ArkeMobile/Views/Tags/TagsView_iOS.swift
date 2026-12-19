//
//  TagsView_iOS.swift
//  Arké
//
//  Created by Christoph on 11/27/25.
//

import SwiftUI
import SwiftData
import ArkeUI

// MARK: - iOS Tag Management

struct TagsView_iOS: View {
    @Environment(WalletManager.self) private var walletManager
    
    let onNavigateToActivity: (TagModel) -> Void
    
    @State private var viewModel: TagsViewModel?
    
    var body: some View {
        Group {
            if let viewModel {
                contentView(viewModel: viewModel)
            } else {
                ProgressView()
                    .task {
                        viewModel = TagsViewModel(walletManager: walletManager)
                        await viewModel?.loadTagStatistics()
                    }
            }
        }
    }
    
    @ViewBuilder
    private func contentView(viewModel: TagsViewModel) -> some View {
        List {
            if viewModel.hasTags {
                tagsSection(viewModel: viewModel)
            } else {
                emptyStateSection(viewModel: viewModel)
            }
        }
        .navigationTitle(L10n.tagsTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.showNewTagEditor()
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable {
            await viewModel.loadTagStatistics()
        }
        // Sheet presentation for new tag
        .sheet(isPresented: Binding(
            get: { viewModel.showingNewTagEditor },
            set: { if !$0 { viewModel.hideNewTagEditor() } }
        )) {
            TagEditor(
                onSave: { tag in
                    Task {
                        await viewModel.createNewTag(tag)
                    }
                    viewModel.hideNewTagEditor()
                },
                onCancel: {
                    viewModel.hideNewTagEditor()
                }
            )
            .environment(walletManager)
            .environment(walletManager.tagServiceForEnvironment)
            .presentationDetents([.large])
        }
        // Sheet presentation for editing tag
        .sheet(item: Binding(
            get: { viewModel.editingTag },
            set: { viewModel.editingTag = $0 }
        )) { tag in
            TagEditor(
                editingTag: tag,
                onSave: { updatedTag in
                    Task {
                        await viewModel.updateTag(updatedTag)
                    }
                    viewModel.hideEditTagEditor()
                },
                onCancel: {
                    viewModel.hideEditTagEditor()
                }
            )
            .environment(walletManager)
            .environment(walletManager.tagServiceForEnvironment)
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(String(localized: "button_delete_tag", defaultValue: "Delete Tag"),
            isPresented: Binding(
                get: { viewModel.tagToDelete != nil },
                set: { if !$0 { viewModel.hideDeleteConfirmation() } }
            ),
            presenting: viewModel.tagToDelete
        ) { tag in
            Button(String(localized: "button_delete_item", defaultValue: "Delete \"\(tag.name)\""), role: .destructive) {
                Task {
                    await viewModel.deleteTag(tag)
                    viewModel.hideDeleteConfirmation()
                }
            }
            Button(L10n.buttonCancel, role: .cancel) {
                viewModel.hideDeleteConfirmation()
            }
        } message: { tag in
            Text(String(localized: "alert_confirm_delete_tag", defaultValue: "Are you sure you want to delete this tag? This action cannot be undone."))
        }
    }
    
    // MARK: - View Components
    
    @ViewBuilder
    private func tagsSection(viewModel: TagsViewModel) -> some View {
        let items = viewModel.sortedTagsWithStatistics
        
        if items.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "status_loading_tags", defaultValue: "Loading Tags"), systemImage: "tag.circle")
            } description: {
                Text(String(localized: "status_please_wait", defaultValue: "Please wait..."))
            }
        } else {
            Section {
                ForEach(items, id: \.tag.id) { item in
                    Button {
                        onNavigateToActivity(item.tag)
                    } label: {
                        TagRow(
                            tag: item.tag,
                            statistic: item.statistic
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowSpacing(0)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !item.tag.isSystemTag {
                            Button(role: .destructive) {
                                viewModel.showDeleteConfirmation(for: item.tag)
                            } label: {
                                Label(L10n.buttonDelete, systemImage: "trash")
                            }
                            
                            Button {
                                viewModel.showEditTagEditor(for: item.tag)
                            } label: {
                                Label(L10n.buttonEdit, systemImage: "pencil")
                            }
                            .tint(.Arke.blue)
                        }
                    }
                    .contextMenu {
                        if !item.tag.isSystemTag {
                            Button {
                                viewModel.showEditTagEditor(for: item.tag)
                            } label: {
                                Label(L10n.buttonEdit, systemImage: "pencil")
                            }
                        }
                        
                        if item.statistic.transactionCount > 0 {
                            Button {
                                onNavigateToActivity(item.tag)
                            } label: {
                                Label(String(localized: "button_view_transactions", defaultValue: "View Transactions"), systemImage: "list.bullet")
                            }
                        }
                        
                        if !item.tag.isSystemTag {
                            Divider()
                            
                            Button(role: .destructive) {
                                viewModel.showDeleteConfirmation(for: item.tag)
                            } label: {
                                Label(L10n.buttonDelete, systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
    }
    
    @ViewBuilder
    private func emptyStateSection(viewModel: TagsViewModel) -> some View {
        Section {
            ContentUnavailableView {
                Label(String(localized: "tags_empty_title", defaultValue: "No Tags Yet"), systemImage: "tag.circle")
            } description: {
                Text(String(localized: "tags_empty_help", defaultValue: "Create tags to organize and categorize your transactions"))
            } actions: {
                Button(String(localized: "tags_create_first", defaultValue: "Create Your First Tag")) {
                    viewModel.showNewTagEditor()
                }
                .buttonStyle(.borderedProminent)
                
                if viewModel.canAddDefaultTags {
                    Button(String(localized: "button_add_default_tags", defaultValue: "Add Default Tags")) {
                        Task {
                            await viewModel.createDefaultTags()
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .listRowBackground(Color.clear)
    }
}

// MARK: - Tag Row Component

/// iOS-specific row component for displaying tag information
private struct TagRow: View {
    let tag: TagModel
    let statistic: TagStatistic
    
    var body: some View {
        HStack(spacing: 12) {
            // Tag chip
            TagChip(tag: tag.appearance, size: .large)
            
            
            // Statistics
            if statistic.transactionCount > 0 {
                // For system tags (Balance tag for internal transfers), only show fees
                if tag.isSystemTag {
                    Spacer()

                    if statistic.totalFees > 0 {
                        Text(L10n.activityFeesPaid)
                            .font(.body)
                            .foregroundColor(.secondary)

                        Text(statistic.formattedTotalFees)
                            .font(.body)
                            .fontWeight(.semibold)
                            .foregroundColor(.Arke.red)
                    } else {
                        // Free transfers so far: say so instead of "-0 B fees paid"
                        Text(String(localized: "tags_no_fees_paid", defaultValue: "No fees paid"))
                            .font(.body)
                            .foregroundColor(.secondary)
                    }
                } else {
                    // AttributedString, not String: only it applies the inflect markup
                    Text(AttributedString(localized: "tags_transaction_count", defaultValue: "^[\(statistic.transactionCount) transaction](inflect: true)"))
                        .font(.body)
                        .foregroundColor(.secondary)
                    
                    Spacer()
                    
                    Text(statistic.formattedTotalAmountIncludingFees)
                        .font(.body)
                        .fontWeight(.semibold)
                        .foregroundColor(statistic.totalAmountIncludingFees >= 0 ? .Arke.green : .Arke.red)
                }
            } else {
                Spacer()
                
                Text(L10n.symbolEmDash)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
