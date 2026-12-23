import BandLink
import Foundation
import NavCore

/// One square of the OpenMapTiles world, reduced to what the Band's map draws.
public struct VectorTile: Sendable {
    public struct Place: Hashable, Sendable {
        public let zoom: Int, x: Int, y: Int
        public init(zoom: Int, x: Int, y: Int) { self.zoom = zoom; self.x = x; self.y = y }
        /// The most detailed tile around a place.
        public init(at c: Coord) {
            let p = MapFrame.flat(c) * Double(1 << MapCell.tileZoom)
            self.init(zoom: MapCell.tileZoom, x: Int(p.x), y: Int(p.y))
        }
    }
    /// In drawing order.
    enum Kind: Int, CaseIterable, Sendable {
        case green, water, river, stream, building, rail, service, minor, medium, major, highway
        var isArea: Bool { self == .green || self == .water || self == .building }
    }
    struct Shape: Sendable {
        let kind: Kind
        /// Rings of an area, or lines. The square is 0...1 on both axes, y down.
        let parts: [[SIMD2<Float>]]
        let low: SIMD2<Float>, high: SIMD2<Float>
        /// Of a road: 1 when traffic goes the way the points do, -1 when it goes against them, 0 for both ways.
        var oneWay = 0
    }
    struct Street: Sendable {
        let name: String
        /// 0 for motorways, 4 for small streets, 5 for service roads and paths.
        let rank: Int
        let parts: [[SIMD2<Float>]]
        let low: SIMD2<Float>, high: SIMD2<Float>
    }
    let shapes: [Shape]
    let streets: [Street]

    /// nil when the data is not a vector tile.
    public init?(_ bytes: Bytes) {
        guard let tile = ProtoReader(bytes) else { return nil }
        var shapes: [Shape] = []
        var streets: [Street] = []
        for slice in tile.slices(3) {
            guard let layer = ProtoReader(slice), let name = layer.text(1), Self.layers.contains(name) else { continue }
            let tags = Tags(layer)
            let scale = 1 / Float(max(layer.int(5) ?? 4096, 1))
            for slice in layer.slices(2) {
                guard let feature = ProtoReader(slice), let type = feature.int(3), type == 2 || type == 3, let geometry = feature.slice(4) else { continue }
                let about = tags.read(feature.slice(2))
                if name == "transportation_name" {
                    guard type == 2, let street = about["name:vi"] ?? about["name"] ?? about["ref"],
                          let (parts, low, high) = Self.lines(geometry, scale, closed: false) else { continue }
                    streets.append(Street(name: StreetName.clean(street), rank: Self.rank(about["class"]), parts: parts, low: low, high: high))
                } else if let kind = Self.kind(name, about), kind.isArea == (type == 3),
                          let (parts, low, high) = Self.lines(geometry, scale, closed: kind.isArea) {
                    shapes.append(Shape(kind: kind, parts: parts, low: low, high: high, oneWay: about["oneway"].flatMap(Int.init) ?? 0))
                }
            }
        }
        self.shapes = shapes
        // The important ones first: they get the room for their names.
        func size(_ s: Street) -> Float { ((s.high - s.low) * (s.high - s.low)).sum() }
        self.streets = streets.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : size($0) != size($1) ? size($0) > size($1) : $0.name < $1.name }
    }

    /// Everything with a name that somebody may look for, with its kind and its place on the tile's own square.
    static func names(_ bytes: Bytes) -> [(name: String, kind: String, spot: SIMD2<Float>)] {
        guard let tile = ProtoReader(bytes) else { return [] }
        var out: [(String, String, SIMD2<Float>)] = []
        for slice in tile.slices(3) {
            guard let layer = ProtoReader(slice), let title = layer.text(1), ["poi", "place", "transportation_name", "aerodrome_label"].contains(title) else { continue }
            let tags = Tags(layer), scale = 1 / Float(max(layer.int(5) ?? 4096, 1))
            for slice in layer.slices(2) {
                guard let feature = ProtoReader(slice), let type = feature.int(3), type == 1 || type == 2, let geometry = feature.slice(4) else { continue }
                let about = tags.read(feature.slice(2))
                guard let name = about["name:vi"] ?? about["name"], let (parts, _, _) = lines(geometry, scale, closed: false, single: type == 1),
                      let line = parts.first else { continue }
                let spot = line[line.count / 2]
                // Tiles overlap a little: what lies outside belongs to the neighbour.
                guard all(spot .>= 0), all(spot .< 1) else { continue }
                let street = title == "transportation_name"
                out.append((street ? StreetName.clean(name) : name, street ? PlaceIndex.street : title == "aerodrome_label" ? "Sân bay" : word(about["class"], about["subclass"]), spot))
            }
        }
        return out
    }
    private static func word(_ kind: String?, _ detail: String?) -> String { kinds[detail ?? ""] ?? kinds[kind ?? ""] ?? "" }
    private static let kinds = [
        "fuel": "Trạm xăng", "charging_station": "Trạm sạc", "restaurant": "Nhà hàng", "fast_food": "Đồ ăn nhanh", "cafe": "Quán cà phê", "bar": "Quán bar", "beer": "Quán bia",
        "hospital": "Bệnh viện", "clinic": "Phòng khám", "doctors": "Phòng khám", "dentist": "Nha khoa", "pharmacy": "Nhà thuốc", "school": "Trường học", "kindergarten": "Trường mầm non", "college": "Trường học",
        "university": "Trường đại học", "bank": "Ngân hàng", "atm": "ATM", "lodging": "Chỗ nghỉ", "hotel": "Khách sạn", "guest_house": "Nhà nghỉ", "hostel": "Nhà nghỉ", "grocery": "Cửa hàng", "supermarket": "Siêu thị",
        "convenience": "Cửa hàng", "shop": "Cửa hàng", "clothing_store": "Cửa hàng", "mall": "Trung tâm mua sắm", "marketplace": "Chợ", "bus": PlaceIndex.busStop, "bus_stop": PlaceIndex.busStop, "bus_station": "Bến xe",
        "railway": "Nhà ga", "station": "Nhà ga", "parking": "Bãi đỗ xe", "motorcycle_parking": "Bãi giữ xe", "place_of_worship": "Nơi thờ tự", "park": "Công viên", "museum": "Bảo tàng", "attraction": "Điểm tham quan",
        "police": "Công an", "post": "Bưu điện", "post_office": "Bưu điện", "town_hall": "Cơ quan nhà nước", "townhall": "Cơ quan nhà nước", "library": "Thư viện", "stadium": "Sân vận động", "cinema": "Rạp phim",
        "ferry_terminal": "Bến phà", "toll_booth": "Trạm thu phí", "car_repair": "Sửa xe", "motorcycle_repair": "Sửa xe", "city": "Thành phố", "town": "Thị xã, thị trấn", "village": "Xã, làng", "hamlet": "Thôn, ấp",
        "suburb": "Phường", "quarter": "Khu phố", "neighbourhood": "Khu dân cư", "island": "Đảo", "province": "Tỉnh, thành",
    ]

    /// The street a rider is on: the nearest one that runs their way, within 30 m.
    public func street(at c: Coord, heading: Double?) -> String? {
        let n = Double(1 << MapCell.tileZoom)
        let flat = MapFrame.flat(c) * n
        let here = SIMD2<Float>(Float(flat.x - flat.x.rounded(.down)), Float(flat.y - flat.y.rounded(.down)))
        let meter = Float(n / (40_075_016.686 * cos(c.lat * .pi / 180)))
        var best: (name: String, meters: Float)?
        for street in streets where all(here .>= street.low - 30 * meter) && all(here .<= street.high + 30 * meter) {
            for part in street.parts {
                for (a, b) in zip(part, part.dropFirst()) {
                    let d = b - a, p = here - a
                    let square = (d * d).sum()
                    guard square > 0 else { continue }
                    let away = p - d * min(max((p * d).sum() / square, 0), 1)
                    var meters = (away * away).sum().squareRoot() / meter
                    guard meters <= 30 else { continue }
                    if let heading {
                        let way = Double(atan2(d.x, -d.y)) * 180 / .pi
                        let gap = Geo.headingGap(way, heading)
                        // Across a junction the side street may be nearer than the one being ridden.
                        if min(gap, 180 - gap) > 35 { meters += 40 }
                    }
                    if best.map({ meters < $0.meters }) ?? true { best = (street.name, meters) }
                }
            }
        }
        return best?.name
    }

    private static func rank(_ type: String?) -> Int {
        switch type {
        case "motorway", "trunk": return 0
        case "primary": return 1
        case "secondary": return 2
        case "tertiary": return 3
        case "minor", "busway": return 4
        default: return 5
        }
    }
    private static let layers: Set = ["water", "waterway", "landcover", "park", "building", "transportation", "transportation_name"]

    private static func kind(_ layer: String, _ about: [String: String]) -> Kind? {
        let type = about["class"] ?? ""
        switch layer {
        case "water": return type == "swimming_pool" || about["brunnel"] == "tunnel" ? nil : .water
        case "waterway":
            if about["brunnel"] == "tunnel" { return nil }
            return type == "river" || type == "canal" ? .river : .stream
        case "landcover": return type == "grass" || type == "wood" ? .green : nil
        case "park": return .green
        case "building": return .building
        default:
            let ramp = about["ramp"] == "1"
            switch type {
            case "motorway", "trunk": return ramp ? .medium : .highway
            case "primary": return ramp ? .medium : .major
            case "secondary", "tertiary": return .medium
            case "minor", "busway": return .minor
            case "service", "track": return .service
            case "rail", "transit": return about["brunnel"] == "tunnel" ? nil : .rail
            default: return nil
            }
        }
    }

    /// The words attached to the features of one layer; numbers come back as text too.
    private struct Tags {
        let keys: [String]
        let values: [String]
        init(_ layer: ProtoReader) {
            keys = layer.slices(3).map { String(decoding: $0, as: UTF8.self) }
            values = layer.slices(4).map { v in
                guard let v = ProtoReader(v) else { return "" }
                return v.text(1) ?? (v.int(4) ?? v.int(5) ?? v.int(6).map { ($0 >> 1) ^ -($0 & 1) } ?? v.int(7)).map(String.init) ?? ""
            }
        }
        func read(_ packed: ArraySlice<UInt8>?) -> [String: String] {
            guard let packed else { return [:] }
            var out: [String: String] = [:]
            var i = packed.startIndex
            while i < packed.endIndex, let k = ProtoReader.varint(packed, &i), let v = ProtoReader.varint(packed, &i) {
                guard k < UInt64(keys.count), v < UInt64(values.count) else { break }
                let key = keys[Int(k)]
                if Self.wanted.contains(key) { out[key] = values[Int(v)] }
            }
            return out
        }
        private static let wanted: Set = ["class", "subclass", "brunnel", "ramp", "oneway", "name", "name:vi", "ref"]
    }

    /// Unpacks the pen moves of one feature.
    private static func lines(_ packed: ArraySlice<UInt8>, _ scale: Float, closed: Bool, single: Bool = false) -> ([[SIMD2<Float>]], SIMD2<Float>, SIMD2<Float>)? {
        var parts: [[SIMD2<Float>]] = []
        var part: [SIMD2<Float>] = []
        var x = 0, y = 0
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        var i = packed.startIndex
        func delta() -> Int? {
            guard let v = ProtoReader.varint(packed, &i), v <= UInt64(UInt32.max) else { return nil }
            return Int(v >> 1) ^ -Int(v & 1)
        }
        func finish() {
            if part.count >= (closed ? 3 : single ? 1 : 2) { parts.append(part) }
            part = []
        }
        while i < packed.endIndex {
            guard let command = ProtoReader.varint(packed, &i) else { return nil }
            switch command & 7 {
            case 1, 2:
                for _ in 0..<(command >> 3) {
                    guard let dx = delta(), let dy = delta() else { return nil }
                    if command & 7 == 1 { finish() }
                    x += dx
                    y += dy
                    // A corrupt tile must not crash the ride.
                    guard abs(x) < 1 << 20, abs(y) < 1 << 20 else { return nil }
                    let p = SIMD2(Float(x), Float(y)) * scale
                    low = pointwiseMin(low, p)
                    high = pointwiseMax(high, p)
                    part.append(p)
                }
            case 7: break
            default: return nil
            }
        }
        finish()
        return parts.isEmpty ? nil : (parts, low, high)
    }
}
