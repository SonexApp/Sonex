//
//  DiscoverPostTiming.swift
//  Sonex
//
//  One wording for "when" on Discover posts (owner, Nov 20): events show
//  their date, crate drops and scouting posts show when they come down.
//

import Foundation
import SonexShared

extension DiscoverPost {
    /// "Sat, Nov 22 at 8:00 PM", "Now · until 11:00 PM" (fits a profile card),
    /// "Ends in 2 hours", or nil (venues, or no time stored).
    func timingLabel(now: Date = Date()) -> String? {
        if type.isPermanentVenue { return nil }
        if let start = startDate {
            if start > now { return Self.eventDate(start) }
            if let end = endDate, end > now {
                return "Now · until \(end.formatted(date: .omitted, time: .shortened))"
            }
            return "Ended"
        }
        if let end = endDate {
            return end > now ? "Ends \(end.formatted(.relative(presentation: .named)))" : "Ended"
        }
        return nil
    }

    /// An event that has started and not ended (list row, VIS-35 map glow).
    func isLive(at now: Date = Date()) -> Bool {
        guard let start = startDate, start <= now else { return false }
        return !isExpired(at: now)
    }

    /// SF Symbol for `timingLabel`.
    var timingIcon: String { startDate != nil ? "calendar" : "clock" }

    /// "Today at 8:00 PM", "Tomorrow at 2:00 PM", or "Sat, Nov 22 at 8:00 PM".
    static func eventDate(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return "Today at \(time)" }
        if cal.isDateInTomorrow(date) { return "Tomorrow at \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }
}
