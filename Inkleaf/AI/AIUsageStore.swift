import Foundation

/// Persists only local estimates and timestamps, never request text or credentials.
final class AIUsageStore: @unchecked Sendable {
    private struct Day: Codable {
        var requests = 0
        var estimatedInputTokens = 0
        var estimatedOutputTokens = 0
        var lastUpdatedAt: Date
    }

    private static let storageKey = "stats.aiDailyUsage"
    // Protect read-modify-write even when multiple stores use the same defaults suite.
    private static let lock = NSLock()

    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: @Sendable () -> Date

    init(
        defaults: UserDefaults = .standard,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
    }

    func summary() -> AIUsageSummary {
        Self.lock.withLock {
            let date = now()
            let stored = load()
            let retained = recentDays(from: stored, on: date)
            if retained.count != stored.count { save(retained) }
            return makeSummary(retained, today: dayKey(for: date))
        }
    }

    func record(inputTokens: Int, outputTokens: Int) -> AIUsageSummary {
        Self.lock.withLock {
            let date = now()
            let today = dayKey(for: date)
            var days = recentDays(from: load(), on: date)
            var bucket = days[today] ?? Day(lastUpdatedAt: date)
            bucket.requests += 1
            bucket.estimatedInputTokens += max(0, inputTokens)
            bucket.estimatedOutputTokens += max(0, outputTokens)
            bucket.lastUpdatedAt = date
            days[today] = bucket
            save(days)
            return makeSummary(days, today: today)
        }
    }

    func reset() {
        Self.lock.withLock { defaults.removeObject(forKey: Self.storageKey) }
    }

    static func estimateTokens(for text: String) -> Int {
        var ascii = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                ascii += 1
            } else {
                other += 1
            }
        }
        return (ascii + 3) / 4 + other
    }

    static func estimateInputTokens(messages: [AIMessage], hasImage: Bool) -> Int {
        messages.reduce(hasImage ? 258 : 0) { count, message in
            count + estimateTokens(for: message.content) + estimateTokens(for: message.quote?.text ?? "")
        }
    }

    private func load() -> [String: Day] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Day].self, from: data)) ?? [:]
    }

    private func save(_ days: [String: Day]) {
        if days.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(days) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func recentDays(from days: [String: Day], on date: Date) -> [String: Day] {
        let today = calendar.startOfDay(for: date)
        let retained = Set((0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map(dayKey(for:))
        })
        return days.filter { retained.contains($0.key) }
    }

    private func dayKey(for date: Date) -> String {
        let day = calendar.dateComponents([.era, .year, .month, .day, .isLeapMonth], from: date)
        return "\(day.era ?? 0)/\(day.year ?? 0)/\(day.month ?? 0)/\(day.day ?? 0)/\(day.isLeapMonth == true)"
    }

    private func makeSummary(_ days: [String: Day], today: String) -> AIUsageSummary {
        var summary = AIUsageSummary.empty
        summary.requestsToday = days[today]?.requests ?? 0
        for day in days.values {
            summary.requestsThisWeek += day.requests
            summary.estimatedInputTokensWeek += day.estimatedInputTokens
            summary.estimatedOutputTokensWeek += day.estimatedOutputTokens
        }
        summary.lastUpdatedAt = days.values.map(\.lastUpdatedAt).max()
        return summary
    }
}
