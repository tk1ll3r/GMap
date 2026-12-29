import Foundation
import NavCore
import XCTest

/// How near the search comes to addresses that were kept out of the data. HOUSES=folder that scripts/data/build_numbers.sh --test has made.
final class HouseBench: XCTestCase {
    private struct Held: Decodable { let text: String, path: [String], street: String, lon: Double, lat: Double, area: String?, source: String }

    func testHeldOutAddresses() throws {
        guard let folder = ProcessInfo.processInfo.environment["HOUSES"] else { throw XCTSkip("set HOUSES") }
        let url = URL(fileURLWithPath: folder), began = Date()
        let numbers = try XCTUnwrap(HouseNumbers(Data(contentsOf: url.appendingPathComponent("numbers.bin"))))
        print(String(format: "HOUSE read in %.0f ms, %d streets", Date().timeIntervalSince(began) * 1000, numbers.count))
        let held = try JSONDecoder().decode([Held].self, from: Data(contentsOf: url.appendingPathComponent("held.json")))
        var different = 0
        for (title, list) in ["overture", "osm"].flatMap({ source in
            [("in alleys, \(source)", held.filter { $0.source == source && $0.path.count > 1 }), ("at the street, \(source)", held.filter { $0.source == source && $0.path.count == 1 })]
        }) {
            for withArea in [false, true] {
                var first: [Double] = [], best: [Double] = [], sure: [Double] = [], guessed: [Double] = [], none = 0, time = 0.0
                for (i, h) in list.enumerated() {
                    guard var address = HouseAddress(h.text) else { different += 1; continue }
                    if address.path != h.path || !address.street.hasPrefix(h.street.split(separator: " ").prefix(2).joined(separator: " ")) {
                        different += 1
                        if different < 12, !withArea { print("HOUSE read differently:", h.text, address.path, address.street, "|", h.path, h.street) }
                    }
                    address.area = withArea ? HouseAddress.key(h.area ?? "") : ""
                    let truth = Coord(h.lat, h.lon)
                    // A rider somewhere 4 km away.
                    let rider = Geo.move(truth, bearing: Double(i * 137 % 360), meters: 4000), asked = Date()
                    let spots = numbers.find(address, near: rider)
                    time += Date().timeIntervalSince(asked)
                    guard let top = spots.first else { none += 1; continue }
                    first.append(Geo.distance(top.coord, truth))
                    best.append(spots.map { Geo.distance($0.coord, truth) }.min()!)
                    if top.isSure { sure.append(first.last!) } else { guessed.append(first.last!) }
                    if first.last! > 100, !withArea, ProcessInfo.processInfo.environment["HOUSES_FAR"] != nil {
                        print("HOUSE FAR", h.text, "|", h.area ?? "", "|", spots.map { "\(Int(Geo.distance($0.coord, truth))) m \($0.name) \($0.area) \($0.known)/\($0.all)" })
                    }
                }
                func line(_ v: [Double]) -> String {
                    let s = v.sorted()
                    guard !s.isEmpty else { return "-" }
                    return String(format: "%.0f / %.0f / %.0f m, within 50 m %.0f%%, 100 m %.0f%% of all", s[s.count / 2], s[s.count * 3 / 4], s[s.count * 9 / 10],
                                  100 * Double(s.filter { $0 <= 50 }.count) / Double(list.count), 100 * Double(s.filter { $0 <= 100 }.count) / Double(list.count))
                }
                print("HOUSE \(title), \(withArea ? "with" : "without") the district: \(list.count), nothing found \(none), \(String(format: "%.2f", time / Double(list.count) * 1000)) ms each")
                print("HOUSE    first result", line(first)); print("HOUSE    best of three", line(best))
                print("HOUSE    sure (\(sure.count))", line(sure)); print("HOUSE    guessed (\(guessed.count))", line(guessed))
            }
        }
        print("HOUSE read differently from the script:", different / 2)
    }

    private struct Pass: Decodable { let text: String, source: String, number: Int, lon: Double, lat: Double, from: Double, right: Bool, at: [Double], before: [Double]? }

    /// The number beside the rider, and the side of the house they look for.
    func testPassingHeldOutHouses() throws {
        guard let folder = ProcessInfo.processInfo.environment["HOUSES"] else { throw XCTSkip("set HOUSES") }
        let url = URL(fileURLWithPath: folder)
        let numbers = try XCTUnwrap(HouseNumbers(Data(contentsOf: url.appendingPathComponent("numbers.bin"))))
        let all = try JSONDecoder().decode([Pass].self, from: Data(contentsOf: url.appendingPathComponent("passing.json")))
        for source in ["overture", "osm"] {
            var off: [Int] = [], silent = 0, asked = 0, sides = (right: 0, wrong: 0, unknown: 0), wayOff = 0
            for c in all where c.source == source {
                guard var address = HouseAddress(c.text) else { continue }
                asked += 1
                // Beside the house: any other number is asked for, so that the answer is not simply repeated.
                address.path = [String(c.number + 40)]
                if let p = numbers.passing(Coord(c.at[1], c.at[0]), heading: c.at[2], to: address, at: Coord(c.lat, c.lon)) {
                    off.append(abs(p.number - c.number))
                    if off.last! > 20 { wayOff += 1 }
                } else { silent += 1 }
                guard let b = c.before, c.from >= 5 else { continue }
                address.path = [String(c.number)]
                guard let p = numbers.passing(Coord(b[1], b[0]), heading: b[2], to: address, at: Coord(c.lat, c.lon)) else { continue }
                switch p.side { case nil: sides.unknown += 1; case .right?: if c.right { sides.right += 1 } else { sides.wrong += 1 }; case .left?: if c.right { sides.wrong += 1 } else { sides.right += 1 } }
            }
            let s = off.sorted()
            print("HOUSE passing, \(source): asked \(asked), nothing to say \(silent), numbers off \(s[s.count / 2]) / \(s[s.count * 3 / 4]) / \(s[s.count * 9 / 10]), more than 20 off \(wayOff)")
            print("HOUSE    side right \(sides.right), wrong \(sides.wrong), unknown \(sides.unknown)")
        }
    }
}
