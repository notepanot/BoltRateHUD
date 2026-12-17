import Foundation

/// Thresholds for classifying a Bolt job's THB/km worthiness.
public struct RateThresholds: Codable, Equatable {
    public var goodRate: Double
    public var fairRate: Double

    public init(goodRate: Double = 10.0, fairRate: Double = 7.0) {
        self.goodRate = goodRate
        self.fairRate = fairRate
    }
}

public enum RateRating: String, Codable {
    case good
    case fair
    case low
    case idle

    public var thaiLabel: String {
        switch self {
        case .good: return "คุ้มมาก"
        case .fair: return "พอใช้"
        case .low: return "เรทต่ำ"
        case .idle: return "รอใบงาน"
        }
    }
}

/// Parsed snapshot of a Bolt Driver job offer card.
public struct BoltOfferSnapshot: Codable, Equatable {
    public let fareTHB: Double
    public let pickupKm: Double
    public let dropoffKm: Double
    public let pickupMinutes: Int?
    public let dropoffMinutes: Int?
    public let updatedAt: Date

    public var totalKm: Double {
        pickupKm + dropoffKm
    }

    public var totalMinutes: Int? {
        guard let p = pickupMinutes, let d = dropoffMinutes else { return nil }
        return p + d
    }

    /// Price per kilometer rounded to 2 decimal places (standard half-up / schoolbook rounding).
    public var ratePerKm: Double {
        guard totalKm > 0 else { return 0 }
        let raw = fareTHB / totalKm
        return (raw * 100.0).rounded() / 100.0
    }

    public func rating(using thresholds: RateThresholds) -> RateRating {
        guard totalKm > 0, fareTHB > 0 else { return .idle }
        let rate = ratePerKm
        if rate >= thresholds.goodRate { return .good }
        if rate >= thresholds.fairRate { return .fair }
        return .low
    }

    public init(
        fareTHB: Double,
        pickupKm: Double,
        dropoffKm: Double,
        pickupMinutes: Int? = nil,
        dropoffMinutes: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.fareTHB = fareTHB
        self.pickupKm = pickupKm
        self.dropoffKm = dropoffKm
        self.pickupMinutes = pickupMinutes
        self.dropoffMinutes = dropoffMinutes
        self.updatedAt = updatedAt
    }
}

/// Parses OCR lines from the Bolt Driver offer card (Thai & English UI).
public enum BoltOfferParser {
    private struct DistanceMatch {
        let km: Double
        let minutes: Int?
    }

    /// Parses recognized OCR text lines into a `BoltOfferSnapshot`.
    /// Returns `nil` when either the fare or the two distance segments cannot be found reliably.
    public static func parse(lines: [String], now: Date = Date()) -> BoltOfferSnapshot? {
        let cleanedLines = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !cleanedLines.isEmpty else { return nil }

        guard let fare = extractFare(from: cleanedLines), fare > 0 else {
            return nil
        }

        let distances = extractDistances(from: cleanedLines)
        guard distances.count >= 2 else {
            return nil
        }

        // Bolt displays pickup first (top row) and dropoff second (bottom row).
        let pickup = distances[0]
        let dropoff = distances[1]
        guard (pickup.km + dropoff.km) > 0 else {
            return nil
        }

        return BoltOfferSnapshot(
            fareTHB: fare,
            pickupKm: pickup.km,
            dropoffKm: dropoff.km,
            pickupMinutes: pickup.minutes,
            dropoffMinutes: dropoff.minutes,
            updatedAt: now
        )
    }

    // MARK: - Fare Extraction

    private static func extractFare(from lines: [String]) -> Double? {
        // 1. Prefer lines explicitly mentioning net fare ("ยอดสุทธิ" / "Net") or currency symbol without leading "+".
        var prioritizedCandidates: [(score: Int, value: Double)] = []

        let currencyRegex = try? NSRegularExpression(
            pattern: #"(\+)?\s*(?:฿|B|THB)?\s*(\d{2,4}(?:[.,]\d{1,2})?)\s*(?:บาท|THB)?"#,
            options: [.caseInsensitive]
        )

        for line in lines {
            let normalized = line.replacingOccurrences(of: ",", with: "")
            let lower = normalized.lowercased()

            // Skip lines that are clearly distance/time rows or ratings.
            if lower.contains("km") || lower.contains("กม") || lower.contains("นาที") || lower.contains("min") || line.contains("★") {
                continue
            }

            let isNetLine = line.contains("ยอดสุทธิ") || lower.contains("net")
            let isBonusLine = line.contains("รวม") || line.contains("+฿") || line.contains("+ ฿") || normalized.trimmingCharacters(in: .whitespaces).hasPrefix("+")
            let hasCurrency = line.contains("฿") || lower.contains("thb") || line.contains("บาท")

            guard let regex = currencyRegex else { continue }
            let nsRange = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            let matches = regex.matches(in: normalized, options: [], range: nsRange)

            for match in matches {
                // If the match itself has a leading "+", it's a surge/bonus pill like "+฿15.34".
                if match.range(at: 1).location != NSNotFound {
                    continue
                }
                guard let valueRange = Range(match.range(at: 2), in: normalized),
                      let value = Double(normalized[valueRange]),
                      value >= 10.0, value <= 9999.0 else {
                    continue
                }

                var score = 0
                if isNetLine { score += 100 }
                if hasCurrency { score += 50 }
                if isBonusLine { score -= 80 }
                // Typical Bolt fares have 2 decimal places like 45.20
                if normalized[valueRange].contains(".") { score += 10 }

                prioritizedCandidates.append((score, value))
            }
        }

        return prioritizedCandidates
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.value > rhs.value
            }
            .first?
            .value
    }

    // MARK: - Distance & Duration Extraction

    private static func extractDistances(from lines: [String]) -> [DistanceMatch] {
        // Matches patterns like:
        // "1 นาที • 0.4 km", "8 นาที · 3.2 km", "0.4 km", "400 m", "8 min • 3.2 km"
        let combinedRegex = try? NSRegularExpression(
            pattern: #"(?:(\d{1,3})\s*(?:นาที|min|mins)\s*[•·\-.,|]*\s*)?(\d{1,3}(?:[.,]\d{1,2})?)\s*(km|กม\.?|m|ม\.?)\b"#,
            options: [.caseInsensitive]
        )
        let minuteOnlyRegex = try? NSRegularExpression(
            pattern: #"(\d{1,3})\s*(?:นาที|min|mins)"#,
            options: [.caseInsensitive]
        )

        var results: [DistanceMatch] = []

        for (index, line) in lines.enumerated() {
            let normalized = line.replacingOccurrences(of: ",", with: ".")
            guard let regex = combinedRegex else { continue }
            let nsRange = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            let matches = regex.matches(in: normalized, options: [], range: nsRange)

            for match in matches {
                guard let distRange = Range(match.range(at: 2), in: normalized),
                      let unitRange = Range(match.range(at: 3), in: normalized),
                      let rawDist = Double(normalized[distRange]) else {
                    continue
                }

                let unit = normalized[unitRange].lowercased()
                let km: Double
                if unit.hasPrefix("m") || unit.hasPrefix("ม") {
                    km = rawDist / 1000.0
                } else {
                    km = rawDist
                }

                // Filter out implausible distances (e.g. postal code 10110 or street numbers).
                guard km > 0, km <= 250.0 else { continue }

                var minutes: Int? = nil
                if match.range(at: 1).location != NSNotFound,
                   let minRange = Range(match.range(at: 1), in: normalized) {
                    minutes = Int(normalized[minRange])
                } else if index > 0, let minRegex = minuteOnlyRegex {
                    // Sometimes OCR splits "1 นาที" and "0.4 km" onto adjacent lines.
                    let prev = lines[index - 1]
                    let prevRange = NSRange(prev.startIndex..<prev.endIndex, in: prev)
                    if let minMatch = minRegex.firstMatch(in: prev, options: [], range: prevRange),
                       let r = Range(minMatch.range(at: 1), in: prev) {
                        minutes = Int(prev[r])
                    }
                }

                results.append(DistanceMatch(km: km, minutes: minutes))
            }
        }

        return results
    }
}
