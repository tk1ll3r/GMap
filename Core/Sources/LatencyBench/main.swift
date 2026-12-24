import BandLink
import Foundation

struct Sample: Codable {
    let variant: String
    let rttMilliseconds: Int
    let updateHz: Int
    let mapIntervalMilliseconds: Int
    let p50Milliseconds: Int
    let p95Milliseconds: Int
    let samples: Int
    let stalePositions: Int
    let deliveredMaps: Int
}

struct Report: Encodable {
    let schema: Int = 1
    let model: String = "deterministic-band-link"
    let durationMilliseconds: Int
    let runsPerCondition: Int
    let results: [Sample]
}

private struct Item {
    let kind: Kind
    let created: Int
    let due: Int
    enum Kind { case position, alert, map }
}

private func percentile(_ values: [Int], _ fraction: Double) -> Int {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let index = min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * fraction)) - 1))
    return sorted[index]
}

private func run(variant: String, policy: TransportPolicy, updateHz: Int, rtt: Int,
                 mapInterval: Int, duration: Int, seed: Int) -> Sample {
    let positionInterval = max(20, 1000 / updateHz)
    var now = 0
    var nextPosition = 0
    var nextMap = 0
    var nextAlert = 1300 + seed * 17
    var pendingPosition: Item?
    var alerts: [Item] = []
    var maps: [Item] = []
    var flights: [Item] = []
    var positionLatencies: [Int] = []
    var alertLatencies: [Int] = []
    var stale = 0
    var deliveredMaps = 0

    func mapInFlight(_ values: [Item]) -> Int { values.filter { $0.kind == .map }.count }
    func add(_ item: Item, to list: inout [Item]) { list.append(item) }

    while now <= duration {
        while now >= nextPosition {
            if pendingPosition != nil { stale += 1 }
            pendingPosition = Item(kind: .position, created: now, due: now + rtt)
            nextPosition += positionInterval
        }
        while now >= nextMap {
            add(Item(kind: .map, created: now, due: now + rtt), to: &maps)
            nextMap += mapInterval
        }
        while now >= nextAlert {
            add(Item(kind: .alert, created: now, due: now + rtt), to: &alerts)
            nextAlert += 3000
        }

        var remaining: [Item] = []
        for flight in flights {
            if flight.due > now {
                remaining.append(flight)
            } else {
                switch flight.kind {
                case .position: positionLatencies.append(now - flight.created)
                case .alert: alertLatencies.append(now - flight.created)
                case .map: deliveredMaps += 1
                }
            }
        }
        flights = remaining

        while flights.count < policy.window {
            // The old FIFO path lets pictures occupy every slot. The optimized
            // policy caps map flights and leaves a slot for latest-value control.
            if let alert = alerts.first {
                alerts.removeFirst()
                flights.append(Item(kind: alert.kind, created: alert.created, due: now + rtt))
            } else if let position = pendingPosition,
                      mapInFlight(flights) >= policy.window - policy.urgentReserve {
                pendingPosition = nil
                flights.append(Item(kind: position.kind, created: position.created, due: now + rtt))
            } else if mapInFlight(flights) < policy.window - policy.urgentReserve, let map = maps.first {
                maps.removeFirst()
                flights.append(Item(kind: map.kind, created: map.created, due: now + rtt))
            } else if let position = pendingPosition {
                pendingPosition = nil
                flights.append(Item(kind: position.kind, created: position.created, due: now + rtt))
            } else {
                break
            }
        }
        now += 10
    }

    let latencies = positionLatencies + alertLatencies
    return Sample(variant: variant, rttMilliseconds: rtt, updateHz: updateHz,
                  mapIntervalMilliseconds: mapInterval,
                  p50Milliseconds: percentile(latencies, 0.50),
                  p95Milliseconds: percentile(latencies, 0.95),
                  samples: latencies.count, stalePositions: stale, deliveredMaps: deliveredMaps)
}

func argument(_ name: String) -> String? {
    guard let index = CommandLine.arguments.firstIndex(of: name), index + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[index + 1]
}

let duration = Int(argument("--duration-ms") ?? "30000") ?? 30_000
let runs = Int(argument("--runs") ?? "30") ?? 30
let output = argument("--output")
var samples: [Sample] = []
let conditions = [(1, 80), (5, 180), (10, 300)]
for (updateHz, rtt) in conditions {
    for mapInterval in [40, 80] {
        for runNumber in 0..<max(runs, 1) {
            samples.append(run(variant: "baseline", policy: TransportPolicy(window: 4, urgentReserve: 0),
                               updateHz: updateHz, rtt: rtt, mapInterval: mapInterval,
                               duration: duration, seed: runNumber))
            samples.append(run(variant: "latest-value-reserved-slot", policy: .default,
                               updateHz: updateHz, rtt: rtt, mapInterval: mapInterval,
                               duration: duration, seed: runNumber))
        }
    }
}

let report = Report(durationMilliseconds: duration, runsPerCondition: max(runs, 1), results: samples)
let data = try JSONEncoder().encode(report)
if let output {
    try data.write(to: URL(fileURLWithPath: output))
}
print(String(decoding: data, as: UTF8.self))
