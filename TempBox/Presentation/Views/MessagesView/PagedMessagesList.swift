//
//  PagedMessagesList.swift
//  TempBox
//
//  The message list of one or many addresses. Filtering, sorting and the row
//  limit all happen in the database.
//

import SwiftUI
import SwiftData

struct PagedMessagesList: View {
    static let pageSize = 100

    let accountIds: [String]
    let searchText: String
    let selection: Binding<Message?>

    @State private var debouncedSearch = ""
    @State private var limit = PagedMessagesList.pageSize

    var body: some View {
        MessagesQueryList(accountIds: accountIds, search: debouncedSearch, limit: limit,
                          selection: selection) { limit += Self.pageSize }
            .task(id: searchText) {
                if !searchText.isEmpty {
                    try? await Task.sleep(for: .milliseconds(250))     // debounce keystrokes
                    guard !Task.isCancelled else { return }
                }
                guard debouncedSearch != searchText else { return }
                debouncedSearch = searchText
                limit = Self.pageSize
            }
    }
}

private struct MessagesQueryList: View {
    @Query private var messages: [Message]

    private let limit: Int
    private let searchText: String
    private let selection: Binding<Message?>
    private let onReachEnd: () -> Void

    init(accountIds: [String], search: String, limit: Int, selection: Binding<Message?>,
         onReachEnd: @escaping () -> Void) {
        self.limit = limit
        self.searchText = search.trimmingCharacters(in: .whitespaces)
        self.selection = selection
        self.onReachEnd = onReachEnd

        let query = SearchKey.fold(search.trimmingCharacters(in: .whitespaces))
        let noSearch = query.isEmpty
        let predicate: Predicate<Message>
        if accountIds.count == 1, let id = accountIds.first {
            // Single equality uses the (addressId, receivedAt) index directly.
            predicate = #Predicate { $0.addressId == id && (noSearch || $0.searchKey.contains(query)) }
        } else {
            predicate = #Predicate { accountIds.contains($0.addressId) && (noSearch || $0.searchKey.contains(query)) }
        }
        var descriptor = FetchDescriptor(predicate: predicate,
                                         sortBy: [SortDescriptor(\Message.receivedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        _messages = Query(descriptor, animation: .default)
    }

    var body: some View {
        Group {
            if messages.isEmpty {
                // Still a List, so pull to refresh works on an empty inbox.
                List {}
                    .overlay { emptyState }
            } else {
#if os(iOS)
                List(messages) { message in
                    row(message)
                }
#elseif os(macOS)
                List(messages, selection: selection) { message in
                    NavigationLink(value: message) {
                        row(message)
                    }
                }
#endif
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private var emptyState: some View {
        if searchText.isEmpty {
            ContentUnavailableView(
                "No Messages",
                systemImage: "envelope",
                description: Text("New messages appear here.")
            )
        } else {
            ContentUnavailableView.search(text: searchText)
        }
    }

    private func row(_ message: Message) -> some View {
        MessageItemView(message: message)
            .onAppear {
                if messages.count >= limit && message.persistentModelID == messages.last?.persistentModelID {
                    onReachEnd()
                }
            }
    }
}
