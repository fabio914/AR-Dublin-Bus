import Foundation

/// A trip of the static timetable, as the live feeds are searched for it.
struct TimetableTrip: Hashable, Sendable {
    let tripID: String
    let routeID: String?
    /// When the trip leaves its first stop, in seconds after the start of the service day.
    let start: Int?

    init(tripID: String, routeID: String? = nil, start: Int? = nil) {
        self.tripID = tripID
        self.routeID = routeID
        self.start = start
    }
}

/// A live feed's entries (trip updates or bus positions), by the trip they're for.
///
/// The NTA prefixes trip IDs with a timetable version (`6086_24819`), and the live feeds can move
/// to a new version before the static timetable is published with it: the same trip is still
/// `6070_24819` in the timetable. So when no entry has a trip's exact ID, the entries with the
/// same trip number (the part after the version), route and start time are used. The route and
/// start time keep another operator's trip with the same number from being matched.
struct LiveTripIndex<Entry: Sendable>: Sendable {
    private struct Candidate: Sendable {
        let entry: Entry
        let routeID: String
        let start: Int
    }

    private var byTripID: [String: [Entry]] = [:]
    private var byTripNumber: [String: [Candidate]] = [:]

    mutating func add(_ entry: Entry, trip: GTFSRTripUpdate.TripDescriptor?) {
        guard let tripID = trip?.tripID else { return }
        byTripID[tripID, default: []].append(entry)
        if let number = Self.tripNumber(tripID), let routeID = trip?.routeID,
           let start = trip?.startTime.flatMap({ GTFSTime.seconds(from: $0) }) {
            byTripNumber[number, default: []].append(Candidate(entry: entry, routeID: Self.normalizedRouteID(routeID), start: start))
        }
    }

    /// The entries for `trip`: those with its exact ID, else those for the same trip under
    /// another timetable version.
    func entries(for trip: TimetableTrip) -> [Entry] {
        if let exact = byTripID[trip.tripID] { return exact }
        guard let routeID = trip.routeID, let start = trip.start,
              let number = Self.tripNumber(trip.tripID), let candidates = byTripNumber[number] else { return [] }
        let route = Self.normalizedRouteID(routeID)
        return candidates.filter { $0.routeID == route && $0.start == start }.map(\.entry)
    }

    /// How many trip IDs have entries.
    var tripCount: Int { byTripID.count }

    /// How many entries there are.
    var entryCount: Int { byTripID.values.reduce(0) { $0 + $1.count } }

    /// `24819` for `6086_24819`; `nil` when the ID has no version prefix.
    static func tripNumber(_ tripID: String) -> String? {
        guard let separator = tripID.firstIndex(of: "_") else { return nil }
        let number = tripID[tripID.index(after: separator)...]
        return number.isEmpty ? nil : String(number)
    }

    /// Some entries spell a route differently from the timetable: `1 13 c a#1` for `1_13_c_a`.
    static func normalizedRouteID(_ routeID: String) -> String {
        String(routeID.prefix { $0 != "#" }).replacingOccurrences(of: " ", with: "_")
    }
}
