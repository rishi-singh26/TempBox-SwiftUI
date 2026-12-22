//
//  MessageListQuery.swift
//  TempBox
//
//  The one definition of "the message list": which messages and in which order.
//  The list and the previous/next buttons of the detail view both use it, so they
//  always agree. Order: newest first, then by id so equal timestamps stay stable.
//

import Foundation
import SwiftData

enum MessageListQuery {
    enum Direction {
        /// The row above in the list (newer).
        case previous
        /// The row below in the list (older).
        case next
    }

    /// The list of these addresses, filtered by `search`. Callers add `fetchLimit`.
    static func descriptor(accountIds: [String], search: String) -> FetchDescriptor<Message> {
        let query = SearchKey.fold(search.trimmingCharacters(in: .whitespaces))
        let noSearch = query.isEmpty
        let predicate: Predicate<Message>
        if accountIds.count == 1, let id = accountIds.first {
            // Single equality uses the (addressId, receivedAt) index directly.
            predicate = #Predicate { $0.addressId == id && (noSearch || $0.searchKey.contains(query)) }
        } else {
            predicate = #Predicate { accountIds.contains($0.addressId) && (noSearch || $0.searchKey.contains(query)) }
        }
        return FetchDescriptor(predicate: predicate,
                               sortBy: [SortDescriptor(\Message.receivedAt, order: .reverse),
                                        SortDescriptor(\Message.remoteId, comparator: .lexical)])
    }

    /// The message next to `message` in that list, at most one row.
    static func neighbor(of message: Message, direction: Direction,
                         accountIds: [String], search: String) -> FetchDescriptor<Message> {
        neighbor(receivedAt: message.receivedAt, remoteId: message.remoteId,
                 direction: direction, accountIds: accountIds, search: search)
    }

    static func neighbor(receivedAt date: Date, remoteId id: String, direction: Direction,
                         accountIds: [String], search: String) -> FetchDescriptor<Message> {
        let query = SearchKey.fold(search.trimmingCharacters(in: .whitespaces))
        let noSearch = query.isEmpty
        let predicate: Predicate<Message>
        let sortBy: [SortDescriptor<Message>]
        let single = accountIds.count == 1 ? accountIds[0] : nil
        switch direction {
        case .next:
            sortBy = [SortDescriptor(\Message.receivedAt, order: .reverse), SortDescriptor(\Message.remoteId, comparator: .lexical)]
            if let account = single {
                predicate = #Predicate {
                    $0.addressId == account && (noSearch || $0.searchKey.contains(query))
                        && ($0.receivedAt < date || ($0.receivedAt == date && $0.remoteId > id))
                }
            } else {
                predicate = #Predicate {
                    accountIds.contains($0.addressId) && (noSearch || $0.searchKey.contains(query))
                        && ($0.receivedAt < date || ($0.receivedAt == date && $0.remoteId > id))
                }
            }
        case .previous:
            sortBy = [SortDescriptor(\Message.receivedAt), SortDescriptor(\Message.remoteId, comparator: .lexical, order: .reverse)]
            if let account = single {
                predicate = #Predicate {
                    $0.addressId == account && (noSearch || $0.searchKey.contains(query))
                        && ($0.receivedAt > date || ($0.receivedAt == date && $0.remoteId < id))
                }
            } else {
                predicate = #Predicate {
                    accountIds.contains($0.addressId) && (noSearch || $0.searchKey.contains(query))
                        && ($0.receivedAt > date || ($0.receivedAt == date && $0.remoteId < id))
                }
            }
        }
        var descriptor = FetchDescriptor(predicate: predicate, sortBy: sortBy)
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// The neighbor itself, or nil at the end of the list.
    static func neighborMessage(of message: Message, direction: Direction, accountIds: [String],
                                search: String, in context: ModelContext) -> Message? {
        let descriptor = neighbor(of: message, direction: direction, accountIds: accountIds, search: search)
        return try? context.fetch(descriptor).first
    }
}
