import Foundation

/// The looks of the iPhone's map. OpenFreeMap draws them; `adapted` gives them Vietnamese names, the islands of
/// Hoàng Sa and Trường Sa, and what the rider has switched on.
public enum MapStyle: String, CaseIterable, Codable, Sendable {
    case liberty, bright, positron, grey, dark, fiord

    public enum Problem: Error { case notAStyle }

    public var isDark: Bool { [.grey, .dark, .fiord].contains(self) }
    /// The style of OpenFreeMap it is made from. The grey one is Liberty in other colours.
    public var base: String { self == .grey ? "liberty" : rawValue }
    public var url: URL { URL(string: "https://tiles.openfreemap.org/styles/\(base)")! }
    /// The copy that comes with the app, for a first start without a network.
    public var bundled: Data? {
        Bundle.module.url(forResource: base, withExtension: "json", subdirectory: "styles").flatMap { try? Data(contentsOf: $0) }
    }

    /// `json`: the style as OpenFreeMap serves it.
    public func adapted(_ json: Data, buildings: Bool, terrain: Bool) throws -> String {
        guard var style = try JSONSerialization.jsonObject(with: json) as? [String: Any], var layers = style["layers"] as? [[String: Any]],
              var sources = style["sources"] as? [String: Any], let map = sources.first(where: { ($0.value as? [String: Any])?["type"] as? String == "vector" })?.key
        else { throw Problem.notAStyle }

        for i in layers.indices {
            Self.translate(&layers[i])
            // Borders at sea are drawn as rings around the islands.
            if layers[i]["source-layer"] as? String == "boundary" { Self.narrow(&layers[i], ["!=", ["get", "maritime"], 1]) }
            if self == .dark { Self.lightUp(&layers[i]) }
            if self == .grey { Self.fade(&layers[i]) }
        }
        // Coloured relief for the view from high above.
        if self == .grey { layers.removeAll { $0["type"] as? String == "raster" } }

        layers.removeAll { $0["type"] as? String == "fill-extrusion" }
        // Two of the styles draw borders over the names of the streets. Houses, the route and signs come above the last line: they would hide those names.
        if let names = layers.firstIndex(where: { $0["source-layer"] as? String == "transportation_name" }) {
            let isLabel = { (layer: [String: Any]) in layer["type"] as? String == "symbol" }
            layers[names...] = ArraySlice(layers[names...].filter { !isLabel($0) } + layers[names...].filter(isLabel))
        }
        if buildings {
            layers.insert([
                "id": "buildings-3d", "type": "fill-extrusion", "source": map, "source-layer": "building", "minzoom": 14.5,
                "filter": ["!", ["has", "hide_3d"]] as [Any],
                "paint": [
                    // Towers at their real height would hide the streets behind them.
                    "fill-extrusion-base": ["min", ["get", "render_min_height"], 30] as [Any],
                    "fill-extrusion-height": ["min", ["get", "render_height"], 30] as [Any],
                    "fill-extrusion-color": houses, "fill-extrusion-opacity": self == .grey ? 0.85 : 0.6,
                ] as [String: Any],
            ], at: Self.roof(layers))
        }
        if terrain {
            sources["terrain"] = [
                "type": "raster-dem", "tiles": ["https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"],
                "encoding": "terrarium", "tileSize": 256, "maxzoom": 13,
            ] as [String: Any]
            // Over woods and fields, under water, roads and houses.
            let ground = layers.lastIndex { ["landcover", "landuse", "park"].contains($0["source-layer"] as? String) } ?? 0
            let water = layers.firstIndex { $0["source-layer"] as? String == "water" } ?? layers.count
            layers.insert([
                "id": "terrain", "type": "hillshade", "source": "terrain", "maxzoom": 15,
                // Close up the heights are too coarse: flat streets would look stained.
                "paint": ["hillshade-exaggeration": ["interpolate", ["linear"], ["zoom"], 11, isDark ? 0.35 : 0.45, 15, 0] as [Any], "hillshade-shadow-color": isDark ? "#000000" : "#5a5346",
                          "hillshade-highlight-color": isDark ? "#6b7685" : "#ffffff"] as [String: Any],
            ], at: water < ground ? water : ground + 1)
        }
        if let sea = Self.islands {
            sources["vietnam-islands"] = ["type": "geojson", "data": sea]
            layers += islandLabels
        }
        style["layers"] = layers
        style["sources"] = sources
        return String(decoding: try JSONSerialization.data(withJSONObject: style, options: [.sortedKeys]), as: UTF8.self)
    }

    private var houses: String {
        switch self {
        case .grey: return "#8c8c8c"
        case .dark: return "#2a2f36"
        case .fiord: return "#4a5a78"
        default: return "#ddd8d0"
        }
    }
    /// Shades of grey that rest the eyes: pale houses, white names, streets with black edges.
    private static func fade(_ layer: inout [String: Any]) {
        guard let id = layer["id"] as? String, let type = layer["type"] as? String else { return }
        let content = layer["source-layer"] as? String ?? ""
        var paint = layer["paint"] as? [String: Any] ?? [:]
        switch type {
        case "background": paint["background-color"] = "#2e2e2e"
        case "fill":
            paint["fill-pattern"] = nil
            paint["fill-outline-color"] = content == "building" ? "#5a5a5a" : nil
            paint["fill-color"] = ["water": "#1c2833", "building": "#8c8c8c", "park": "#2c342e", "landcover": "#2c342e", "transportation": "#4c4c4c"][content] ?? "#343434"
        case "line":
            paint["line-color"] = content == "transportation" ? street(id) : ["waterway": "#1c2833", "boundary": "#777777"][content] ?? "#3d3d3d"
        // The letters on road signs belong to the pictures under them.
        case "symbol" where paint["text-color"] != nil && !id.contains("shield"):
            paint["text-color"] = "#ffffff"
            paint["text-halo-color"] = "#1a1a1a"
            paint["text-halo-width"] = 1.5
            paint["text-halo-blur"] = nil
        default: break
        }
        layer["paint"] = paint
    }
    private static func street(_ id: String) -> String {
        if id.hasSuffix("casing") { return "#0a0a0a" }
        if id.contains("rail") { return "#474747" }
        if id.contains("path") { return "#4d4d4d" }
        if id.contains("motorway") || id.contains("trunk") { return "#858585" }
        return id.contains("secondary") ? "#737373" : "#5f5f5f"
    }

    /// Above everything that is drawn as a surface or a line, below the first of the labels on top.
    private static func roof(_ layers: [[String: Any]]) -> Int { (layers.lastIndex { $0["type"] as? String != "symbol" } ?? -1) + 1 }

    /// OpenFreeMap's dark style hides its streets in black. For riding at night they have to stand out.
    private static func lightUp(_ layer: inout [String: Any]) {
        guard let id = layer["id"] as? String, let type = layer["type"] as? String else { return }
        var paint = layer["paint"] as? [String: Any] ?? [:]
        if type == "symbol", paint["text-color"] != nil {
            paint["text-color"] = "#b4c0cc"
            paint["text-halo-color"] = "#0b0f14"
            paint["text-halo-width"] = 1.4
        } else if let colour = night[id] {
            paint["\(type)-color"] = colour
            paint["fill-outline-color"] = nil
        }
        layer["paint"] = paint
    }
    private static let night = [
        "background": "#0b0f14", "water": "#17304a", "waterway": "#17304a", "landcover_wood": "#12251b", "landuse_park": "#12251b",
        "landuse_residential": "#10151b", "building": "#171d24", "highway_path": "#2a323b", "highway_minor": "#414c58",
        "highway_major_casing": "#0b0f14", "highway_major_inner": "#66727f", "highway_major_subtle": "#4a5561",
        "highway_motorway_casing": "#0b0f14", "highway_motorway_inner": "#8b98a6", "highway_motorway_subtle": "#66727f",
        "railway": "#2c343d", "railway_minor": "#2c343d", "railway_transit": "#2c343d",
        "boundary_state": "#3b4550", "boundary_country_z0-4": "#5a6470", "boundary_country_z5-": "#5a6470",
    ]

    // MARK: Names

    /// The styles prefer English names. Road signs along the way are in Vietnamese, and so is the voice.
    private static func translate(_ layer: inout [String: Any]) {
        guard layer["type"] as? String == "symbol", var layout = layer["layout"] as? [String: Any], let text = layout["text-field"],
              let words = try? JSONSerialization.data(withJSONObject: [text]), String(decoding: words, as: UTF8.self).contains("\"name") else { return }
        let kind = layer["source-layer"] as? String
        // In Vietnam a street's local name is the short one: "Lê Lợi" against "Đường Lê Lợi" in name:vi.
        let order = kind == "transportation_name" ? ["name:latin", "name:vi", "name"] : ["name:vi", "name:latin", "name"]
        layout["text-field"] = ["coalesce"] + order.map { ["get", $0] } as [Any]
        layer["layout"] = layout

        // Around the islands the map has the names of other countries' claims; the app's own labels stand there.
        let outside: [Any] = ["!", ["within", seas] as [Any]]
        let rule: [Any]
        switch kind {
        case "place": rule = outside
        case "water_name": rule = ["any", outside, ["has", "name:vi"], ["!", ["has", "name:nonlatin"]]]
        default: rule = ["any", outside, ["!", ["has", "name:nonlatin"]]]
        }
        narrow(&layer, rule)
    }
    private static func narrow(_ layer: inout [String: Any], _ rule: [Any]) {
        layer["filter"] = (layer["filter"] as? [Any]).map { ["all", $0, rule] as [Any] } ?? rule
    }

    // MARK: Hoàng Sa and Trường Sa

    private static func box(_ west: Double, _ south: Double, _ east: Double, _ north: Double) -> [[[Double]]] {
        [[[west, south], [east, south], [east, north], [west, north], [west, south]]]
    }
    private static let seas: [String: Any] = [
        "type": "MultiPolygon", "coordinates": [box(110.9, 15.4, 113.2, 17.4), box(111.3, 6.7, 117.4, 12.2)],
    ]
    private static let islands: Any? = Bundle.module.url(forResource: "islands", withExtension: "geojson")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }

    private var islandLabels: [[String: Any]] {
        let ink = isDark ? "#b9d3ee" : "#1f5a8c", halo = isDark ? "#0c1118" : "#ffffff"
        func layer(_ id: String, _ kind: String, zoom: ClosedRange<Double>, _ layout: [String: Any]) -> [String: Any] {
            var layout = layout
            layout["text-field"] = ["get", "name"]
            return ["id": id, "type": "symbol", "source": "vietnam-islands", "minzoom": zoom.lowerBound, "maxzoom": zoom.upperBound,
                    "filter": ["==", ["get", "kind"], kind] as [Any], "layout": layout,
                    "paint": ["text-color": ink, "text-halo-color": halo, "text-halo-width": 1.4] as [String: Any]]
        }
        let grow: [Any] = ["interpolate", ["linear"], ["zoom"], 3, 10, 7, 15]
        return [
            layer("vietnam-seas", "archipelago", zoom: 3...7, [
                "text-font": ["Noto Sans Bold"], "text-size": grow, "text-max-width": 14, "text-line-height": 1.25, "text-allow-overlap": true,
            ]),
            [
                "id": "vietnam-island-marks", "type": "circle", "source": "vietnam-islands", "minzoom": 7, "maxzoom": 13,
                "filter": ["==", ["get", "kind"], "island"] as [Any],
                "paint": ["circle-radius": 2.6, "circle-color": ink, "circle-stroke-color": halo, "circle-stroke-width": 1] as [String: Any],
            ],
            layer("vietnam-islands", "island", zoom: 7...22, [
                "text-font": ["Noto Sans Regular"], "text-size": 12.5, "text-anchor": "top", "text-offset": [0, 0.45], "text-max-width": 8,
            ]),
        ]
    }
}
