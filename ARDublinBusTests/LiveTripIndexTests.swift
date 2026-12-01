import Foundation
import Testing
@testable import ARDublinBus

/// The live feeds can use a newer timetable version than the static timetable (`6086_24819` live,
/// `6070_24819` in the timetable): the same trip is then found by its number, route and start.
struct LiveTripIndexTests {
    let monday = GTFSDate(year: 2026, month: 11, day: 16)
    /// 07:50, when the trip leaves its first stop.
    let start = 7 * 3600 + 50 * 60

    private func feed(_ entities: String) throws -> GTFSRFeedMessage {
        try GTFSRFeedMessage.decode(from: Data(#"{"header":{"timestamp":"1763280000"},"entity":[\#(entities)]}"#.utf8))
    }

    private func tripUpdate(_ id: String, trip: String) -> String {
        #"{"id":"\#(id)","trip_update":{"trip":\#(trip),"delay":60}}"#
    }

    @Test func tripNumberAndRoute() {
        #expect(LiveTripIndex<Int>.tripNumber("6086_24819") == "24819")
        #expect(LiveTripIndex<Int>.tripNumber("T1") == nil)
        #expect(LiveTripIndex<Int>.tripNumber("6086_") == nil)
        #expect(LiveTripIndex<Int>.normalizedRouteID("1 13 c a#1") == "1_13_c_a")
        #expect(LiveTripIndex<Int>.normalizedRouteID("1_13_c_a") == "1_13_c_a")
    }

    @Test func findsTheTripUnderANewerTimetableVersion() throws {
        let snapshot = RealtimeSnapshot(feed: try feed(tripUpdate("1", trip: """
            {"trip_id":"6086_101","route_id":"1_27_a","start_time":"07:50:00","start_date":"20261116"}
            """)))
        let trip = TimetableTrip(tripID: "6070_101", routeID: "1_27_a", start: start)

        #expect(snapshot.update(for: trip, serviceDate: monday)?.trip.tripID == "6086_101")
        // Still one trip per service day.
        #expect(snapshot.update(for: trip, serviceDate: monday.adding(days: 1)) == nil)
    }

    @Test func needsTheSameRouteAndStart() throws {
        let snapshot = RealtimeSnapshot(feed: try feed([
            // Another operator's trip with the same number and start.
            tripUpdate("1", trip: #"{"trip_id":"6067_101","route_id":"2_101_a","start_time":"07:50:00"}"#),
            // The same route, but another start.
            tripUpdate("2", trip: #"{"trip_id":"6086_101","route_id":"1_27_a","start_time":"08:50:00"}"#),
        ].joined(separator: ",")))

        #expect(snapshot.update(for: TimetableTrip(tripID: "6070_101", routeID: "1_27_a", start: start), serviceDate: monday) == nil)
        // Without a route and start (e.g. a trip the timetable doesn't describe), only the exact ID counts.
        #expect(snapshot.update(for: TimetableTrip(tripID: "6070_101"), serviceDate: monday) == nil)
        #expect(snapshot.update(for: TimetableTrip(tripID: "6086_101"), serviceDate: monday) != nil)
    }

    @Test func toleratesAMisspelledRoute() throws {
        let snapshot = RealtimeSnapshot(feed: try feed(tripUpdate("1", trip: """
            {"trip_id":"6086_2366","route_id":"1 13 c a#1","start_time":"07:50:00"}
            """)))
        let trip = TimetableTrip(tripID: "6070_2366", routeID: "1_13_c_a", start: start)
        #expect(snapshot.update(for: trip, serviceDate: monday) != nil)
    }

    @Test func prefersTheExactTrip() throws {
        let snapshot = RealtimeSnapshot(feed: try feed([
            tripUpdate("1", trip: #"{"trip_id":"6086_101","route_id":"1_27_a","start_time":"07:50:00"}"#),
            tripUpdate("2", trip: #"{"trip_id":"6070_101","route_id":"1_27_a","start_time":"07:50:00"}"#),
        ].joined(separator: ",")))
        let trip = TimetableTrip(tripID: "6070_101", routeID: "1_27_a", start: start)
        #expect(snapshot.update(for: trip, serviceDate: monday)?.trip.tripID == "6070_101")
    }

    @Test func findsBusesUnderANewerTimetableVersion() throws {
        let snapshot = VehicleSnapshot(feed: try feed("""
            {"id":"v1","vehicle":{"trip":{"trip_id":"6086_101","route_id":"1_27_a","start_time":"07:50:00","start_date":"20261116"},
              "position":{"latitude":53.35,"longitude":-6.26},"vehicle":{"id":"42"}}}
            """))
        // The same trip number in two timetable versions (e.g. different calendars).
        let trips = [
            TimetableTrip(tripID: "6056_101", routeID: "1_27_a", start: start),
            TimetableTrip(tripID: "6070_101", routeID: "1_27_a", start: start),
        ]

        #expect(snapshot.position(for: trips[1], serviceDate: monday)?.vehicleID == "42")
        // The bus is shown once.
        #expect(snapshot.positions(for: trips).map(\.vehicleID) == ["42"])
    }

    // MARK: From the timetable

    static let routes = """
    route_id,agency_id,route_short_name,route_long_name,route_type
    1_27_a,1,27,Jobstown - Clare Hall,3
    """

    static let trips = """
    route_id,service_id,trip_id,trip_headsign,direction_id
    1_27_a,WK,6070_101,Clare Hall,0
    1_27_a,WK,6070_102,Clare Hall,0
    """

    static let stopTimes = """
    trip_id,arrival_time,departure_time,stop_id,stop_sequence
    6070_101,07:50:00,07:50:00,8220DB000115,1
    6070_101,08:10:00,08:10:00,8220DB000271,10
    6070_101,08:25:00,08:25:00,8220DB0002711,20
    6070_102,08:00:00,08:00:00,8220DB000115,1
    6070_102,08:20:00,08:20:00,8220DB000271,10
    6070_102,08:35:00,08:35:00,8220DB0002711,20
    """

    @Test func timetableTripsCarryTheirRouteAndStart() throws {
        let timetable = try GTFSFixture(routes: Self.routes, trips: Self.trips, stopTimes: Self.stopTimes).load()
        let expected = TimetableTrip(tripID: "6070_101", routeID: "1_27_a", start: start)

        let call = try #require(try timetable.calls(atStopIDs: [GTFSFixture.stopID]).first { $0.tripID == "6070_101" })
        #expect(call.timetableTrip == expected)
        #expect(try timetable.tripDetails(tripID: "6070_101")?.timetableTrip == expected)

        for stopCode in ["271", nil] {
            let line = try #require(try timetable.lineDetails(routeID: "1_27_a", stopCode: stopCode))
            #expect(line.directions.first?.timetableTrips(routeID: line.route.id).contains(expected) == true)
        }
    }

    @Test func departuresAreLiveUnderANewerTimetableVersion() throws {
        let timetable = try GTFSFixture(routes: Self.routes, trips: Self.trips, stopTimes: Self.stopTimes).load()
        let stopIDs: Set<String> = [GTFSFixture.stopID]
        let realtime = RealtimeSnapshot(feed: try feed("""
            {"id":"1","trip_update":{"trip":{"trip_id":"6086_101","route_id":"1_27_a","start_time":"07:50:00","start_date":"20261116"},
              "stop_time_update":[{"stop_sequence":5,"departure":{"delay":120}}]}}
            """))

        let departures = DepartureCalculator().departures(
            calls: try timetable.calls(atStopIDs: stopIDs), stopIDs: stopIDs, timetable: timetable,
            realtime: realtime, now: .dublin(2026, 11, 16, 8, 0)
        )
        let byID = Dictionary(uniqueKeysWithValues: departures.map { ($0.id, $0) })
        #expect(byID["6070_101@20261116"]?.isRealtime == true)
        #expect(byID["6070_101@20261116"]?.expected == .dublin(2026, 11, 16, 8, 12))
        #expect(byID["6070_102@20261116"]?.isRealtime == false)
    }
}
