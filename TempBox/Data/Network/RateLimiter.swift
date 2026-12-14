//
//  RateLimiter.swift
//  TempBox — Core v5
//
//  mail.tm allows 8 requests/second per IP and answers 429 beyond that,
//  asking clients to wait 1s. With many addresses syncing in parallel the old
//  code could easily burst past that. Every REST call goes through here.
//
//  Implementation: spaced scheduling. Each caller reserves the next free slot
//  *before* suspending, so the actor stays correct under reentrancy.
//

import Foundation

actor RateLimiter {
    private let interval: Duration
    private var nextSlot: ContinuousClock.Instant = .now

    init(requestsPerSecond: Int = 7) {   // stay just under the documented 8 rps
        interval = .milliseconds(1000 / requestsPerSecond)
    }

    func acquire() async throws {
        let now = ContinuousClock.now
        let slot = max(now, nextSlot)
        nextSlot = slot + interval
        if slot > now {
            try await Task.sleep(until: slot, clock: .continuous)
        }
    }

    /// Called on HTTP 429: push every pending caller back by `delay`.
    func penalize(_ delay: Duration = .seconds(1)) {
        nextSlot = max(nextSlot, .now + delay)
    }
}
