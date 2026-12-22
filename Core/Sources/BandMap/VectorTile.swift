import BandLink
import Foundation

/// One square of the OpenMapTiles world, reduced to what the Band's map draws.
public struct VectorTile: Sendable {
    public struct Place: Hashable, Sendable {
        public let zoom: Int, x: Int, y: Int
        public init(zoom: Int, x: Int, y: Int) { self.zoom = zoom; self.x = x; self.y = y }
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
    }
    struct Street: Sendable {
        let name: String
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
                    streets.append(Street(name: street, parts: parts, low: low, high: high))
                } else if let kind = Self.kind(name, about), kind.isArea == (type == 3),
                          let (parts, low, high) = Self.lines(geometry, scale, closed: kind.isArea) {
                    shapes.append(Shape(kind: kind, parts: parts, low: low, high: high))
                }
            }
        }
        self.shapes = shapes
        self.streets = streets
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
        private static let wanted: Set = ["class", "brunnel", "ramp", "name", "name:vi", "ref"]
    }

    /// Unpacks the pen moves of one feature.
    private static func lines(_ packed: ArraySlice<UInt8>, _ scale: Float, closed: Bool) -> ([[SIMD2<Float>]], SIMD2<Float>, SIMD2<Float>)? {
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
            if part.count >= (closed ? 3 : 2) { parts.append(part) }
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
