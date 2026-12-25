import MapLibre
import NavCore
import SwiftUI

extension Coord { var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) } }

/// What decides how the map is drawn.
struct MapChoice: Equatable {
    var style: MapStyle, buildings: Bool, terrain: Bool
}
extension Settings {
    /// By itself the map is dark grey at night, like the rest of the app, and full of colour by day.
    func style(_ scheme: ColorScheme) -> MapStyle { mapStyle ?? (scheme == .dark ? .grey : .liberty) }
}

struct MapView: UIViewRepresentable {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var moment: RideMoment
    @EnvironmentObject var settings: Settings
    @Environment(\.colorScheme) private var scheme
    /// Room taken by the cards, so that the rider is not drawn behind them.
    var covered = UIEdgeInsets.zero
    /// Distance of the compass from the top.
    var compass = 12.0

    private var choice: MapChoice {
        MapChoice(style: settings.style(scheme), buildings: settings.buildings, terrain: settings.terrain)
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleJSON: StyleStore.style(choice))
        context.coordinator.choice = choice
        context.coordinator.map = map
        map.delegate = context.coordinator
        map.setCenter(CLLocationCoordinate2D(latitude: 16.05, longitude: 107.5), zoomLevel: 4.6, animated: false)
        map.logoView.isHidden = true
        map.compassViewPosition = .topRight
        map.automaticallyAdjustsContentInset = false
        // The credit stands on the screen itself, where no card can hide it.
        map.attributionButton.isHidden = true
        map.maximumPitch = 60
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held))
        map.addGestureRecognizer(hold)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        for case let other as UITapGestureRecognizer in map.gestureRecognizers ?? [] where other.numberOfTapsRequired == 2 {
            tap.require(toFail: other)
        }
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        if context.coordinator.choice != choice {
            context.coordinator.choice = choice
            context.coordinator.styleChanging()
            map.styleJSON = StyleStore.style(choice)
        }
        if map.contentInset != covered || context.coordinator.covered == nil {
            let isFirst = context.coordinator.covered == nil
            context.coordinator.covered = covered
            map.setContentInset(covered, animated: !isFirst, completionHandler: nil)
        }
        let margins = CGPoint(x: 12, y: compass)
        if map.compassViewMargins != margins { map.compassViewMargins = margins }
        context.coordinator.isTilted = model.isRiding ? settings.tiltedRide : settings.tiltedMap
        context.coordinator.update(map)
    }

    @MainActor
    final class Coordinator: NSObject, MLNMapViewDelegate {
        private let model: AppModel
        var choice: MapChoice?
        /// nil until the map has been told.
        var covered: UIEdgeInsets? { didSet { framed = []; lastSight = nil } }
        var isTilted = false
        private var drawnRoutes: [Route]?
        private var drawnChoice = -1
        private var drawnLayers: Set<PlaceKind>?
        private var drawnCameras = -1
        private var drawnTrip: Trip??
        private var drawnSigns: Bool?
        private var drawnSignCount = -1
        private var framed: [Route] = []
        private var located = false
        private struct Sight: Equatable { let coord: Coord; let altitude: Double; let heading: Double; let pitch: Double; let driving: Bool }
        private var lastSight: Sight?
        private var lastTilt = false
        private var pitch: CGFloat { isTilted ? 50 : 0 }

        /// Keeps the map under the rider between two fixes.
        private let ride = RideCamera()

        init(_ model: AppModel) {
            self.model = model
            super.init()
            ride.onArrow = { [weak self] in self?.map?.style.map { self?.drawRider($0) } }
        }
        weak var map: MLNMapView?

        func styleChanging() {
            drawnRoutes = nil
            drawnLayers = nil
            drawnTrip = nil
            drawnSigns = nil
            drawnSignCount = -1
        }

        nonisolated func mapView(_ map: MLNMapView, didFinishLoading style: MLNStyle) {
            MainActor.assumeIsolated {
                styleChanging()
                update(map)
            }
        }
        nonisolated func mapViewDidFinishRenderingFrame(_ map: MLNMapView, fullyRendered: Bool, frameEncodingTime: Double, frameRenderingTime: Double) {
            MainActor.assumeIsolated { ride.drawn(encoding: frameEncodingTime, rendering: frameRenderingTime) }
        }
        nonisolated func mapView(_ map: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            let byHand: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureTilt]
            guard !reason.isDisjoint(with: byHand) else { return }
            // Not inside SwiftUI's own update pass.
            DispatchQueue.main.async { if self.model.following { self.model.following = false } }
        }

        // MARK: Layers

        private func source(_ id: String, _ style: MLNStyle, options: [MLNShapeSourceOption: Any]? = nil) -> MLNShapeSource {
            let s = MLNShapeSource(identifier: id, shape: nil, options: options)
            style.addSource(s)
            return s
        }
        private func line(_ id: String, _ source: MLNSource, _ colour: UIColor, _ width: Double, _ style: MLNStyle) {
            let l = MLNLineStyleLayer(identifier: id, source: source)
            l.lineColor = NSExpression(forConstantValue: colour)
            l.lineWidth = NSExpression(forConstantValue: width)
            l.lineCap = NSExpression(forConstantValue: "round")
            l.lineJoin = NSExpression(forConstantValue: "round")
            // Over streets and houses, under the names.
            if let roof { style.insertLayer(l, above: roof) } else { style.addLayer(l) }
            roof = l
        }
        private var roof: MLNStyleLayer?
        private func icon(_ symbol: String, _ colour: UIColor, size: CGFloat = 26) -> UIImage {
            let box = CGSize(width: size, height: size)
            return UIGraphicsImageRenderer(size: box).image { _ in
                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(origin: .zero, size: box)).fill()
                colour.setFill()
                UIBezierPath(ovalIn: CGRect(origin: .zero, size: box).insetBy(dx: 1.5, dy: 1.5)).fill()
                let config = UIImage.SymbolConfiguration(pointSize: size * 0.46, weight: .bold)
                guard let glyph = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
                glyph.draw(at: CGPoint(x: (size - glyph.size.width) / 2, y: (size - glyph.size.height) / 2))
            }
        }
        private func symbols(_ id: String, _ image: UIImage, _ style: MLNStyle, minimumZoom: Float) {
            style.setImage(image, forName: id)
            let l = MLNSymbolStyleLayer(identifier: id, source: source(id, style))
            l.iconImageName = NSExpression(forConstantValue: id)
            l.minimumZoomLevel = minimumZoom
            style.addLayer(l)
        }
        private func build(_ style: MLNStyle) {
            roof = style.layers.last { !($0 is MLNSymbolStyleLayer) && !$0.identifier.hasPrefix("vietnam-") }
            line("others", source("others", style), .systemGray, 6, style)
            let chosen = source("chosen", style)
            line("chosen-edge", chosen, UIColor(red: 0.03, green: 0.32, blue: 0.75, alpha: 1), 10, style)
            line("chosen", chosen, UIColor(red: 0.18, green: 0.52, blue: 1, alpha: 1), 7, style)
            symbols("fuel", icon("fuelpump.fill", .systemOrange), style, minimumZoom: 11)
            symbols("charging", icon("bolt.fill", .systemGreen), style, minimumZoom: 9)
            symbols("camera", icon("camera.fill", .systemRed), style, minimumZoom: 9)
            for category in TrafficSign.Category.allCases {
                style.setImage(signIcon(category), forName: "sign-\(category.rawValue)")
            }
            for limit in Set(model.signs.signs.compactMap(\.limit)) {
                style.setImage(limitIcon(limit), forName: "sign-limit-\(limit)")
            }
            let signs = MLNSymbolStyleLayer(identifier: "signs", source: source("signs", style))
            signs.iconImageName = NSExpression(forKeyPath: "image")
            signs.minimumZoomLevel = 15
            style.addLayer(signs)
            for i in 0..<Trip.maxStops { style.setImage(icon("\(i + 1).circle.fill", .systemOrange, size: 30), forName: "stop\(i + 1)") }
            let stops = MLNSymbolStyleLayer(identifier: "stops", source: source("stops", style))
            stops.iconImageName = NSExpression(forKeyPath: "image")
            stops.iconAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(stops)
            symbols("start", icon("figure.walk.departure", .systemBlue, size: 30), style, minimumZoom: 0)
            symbols("destination", icon("flag.checkered", .black, size: 34), style, minimumZoom: 0)
            symbols("rider", RiderArrow.picture, style, minimumZoom: 0)
            if let l = style.layer(withIdentifier: "rider") as? MLNSymbolStyleLayer {
                l.iconRotation = NSExpression(forKeyPath: "heading")
                l.iconRotationAlignment = NSExpression(forConstantValue: "map")
                l.iconPitchAlignment = NSExpression(forConstantValue: "map")
                l.iconAllowsOverlap = NSExpression(forConstantValue: true)
                l.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            }
            (style.layer(withIdentifier: "destination") as? MLNSymbolStyleLayer)?.iconAllowsOverlap = NSExpression(forConstantValue: true)
        }
        private func signIcon(_ category: TrafficSign.Category) -> UIImage {
            switch category {
            case .regulatory: return icon("nosign", .systemRed)
            case .warning: return icon("exclamationmark.triangle.fill", .systemOrange)
            case .information: return icon("info", .systemBlue)
            case .complementary: return icon("rectangle.fill", .systemGray)
            case .other: return icon("questionmark", .systemGray2)
            }
        }
        private func limitIcon(_ limit: Int) -> UIImage {
            let size: CGFloat = 30
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                let box = CGRect(x: 1, y: 1, width: size - 2, height: size - 2)
                UIColor.white.setFill()
                UIBezierPath(ovalIn: box).fill()
                UIColor(red: 0.86, green: 0.12, blue: 0.12, alpha: 1).setStroke()
                let ring = UIBezierPath(ovalIn: box)
                ring.lineWidth = 3
                ring.stroke()
                let font = UIFont.systemFont(ofSize: limit > 99 ? 10 : 13, weight: .bold)
                let text = "\(limit)" as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
                let measured = text.size(withAttributes: attributes)
                text.draw(at: CGPoint(x: (size - measured.width) / 2, y: (size - measured.height) / 2), withAttributes: attributes)
            }
        }

        // MARK: Updating

        private func set(_ id: String, _ shape: MLNShape?, _ style: MLNStyle) {
            (style.source(withIdentifier: id) as? MLNShapeSource)?.shape = shape
        }
        private func polyline(_ r: Route) -> MLNPolylineFeature {
            var c = r.points.map(\.cl)
            return MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
        }
        private func point(_ c: Coord, _ attributes: [String: Any] = [:]) -> MLNPointFeature {
            let f = MLNPointFeature()
            f.coordinate = c.cl
            f.attributes = attributes
            return f
        }
        private func points(_ places: [Place]) -> MLNShape { MLNShapeCollectionFeature(shapes: places.map { point($0.coord) }) }

        func update(_ map: MLNMapView) {
            guard let style = map.style else { return }
            // Not only when the map says that its style is there: the first one is ready before anybody listens.
            if style.source(withIdentifier: "rider") == nil {
                build(style)
                styleChanging()
            }
            if drawnRoutes != model.routes || drawnChoice != model.chosen {
                drawnRoutes = model.routes
                drawnChoice = model.chosen
                set("others", MLNShapeCollectionFeature(shapes: model.routes.enumerated().filter { $0.offset != model.chosen }.map { polyline($0.element) }), style)
                set("chosen", model.route.map(polyline), style)
            }
            if drawnLayers != model.layers || drawnCameras != model.cameras.all.count {
                drawnLayers = model.layers
                drawnCameras = model.cameras.all.count
                for kind in PlaceKind.allCases {
                    let all = kind == .camera ? model.cameras.all : model.places.all.filter { $0.kind == kind }
                    set(kind.rawValue, points(model.layers.contains(kind) ? all : []), style)
                }
            }
            if drawnSigns != model.showsSigns || drawnSignCount != model.signs.signs.count {
                drawnSigns = model.showsSigns
                drawnSignCount = model.signs.signs.count
                let shown = model.showsSigns ? model.signs.signs : []
                set("signs", MLNShapeCollectionFeature(shapes: shown.map { point($0.coord, ["image": $0.icon]) }), style)
            }
            let trip: Trip?
            switch model.stage {
            case .browse, .roaming: trip = nil
            case .place(let p): trip = Trip(to: p)
            case .choosing(let t), .driving(let t): trip = t
            }
            if drawnTrip != .some(trip) {
                drawnTrip = .some(trip)
                set("destination", trip.map { point($0.destination.coord) }, style)
                set("start", trip?.start.map { point($0.coord) }, style)
                set("stops", MLNShapeCollectionFeature(shapes: (trip?.stops ?? []).enumerated().map { i, stop in
                    point(stop.coord, ["image": "stop\(i + 1)"])
                }), style)
            }
            if model.isRiding { ride.begin(map, note: model.settings.glides ? "mới" : "cũ") } else { ride.end() }
            moveCamera(map, model.moment.place, model.heading)
            drawRider(style)
        }
        /// As a part of the map, unless it stands on the glass.
        private func drawRider(_ style: MLNStyle) {
            let place = ride.hasArrow ? nil : model.moment.place
            ride.drawnRider = place
            set("rider", place.map { point($0, ["heading": model.heading]) }, style)
        }

        private func moveCamera(_ map: MLNMapView, _ position: Coord?, _ heading: Double) {
            // Heights turn into zoom levels by the size of the view.
            guard map.bounds.height > 0 else { return }
            if let c = model.focus {
                ride.letGo()
                DispatchQueue.main.async { self.model.focus = nil }
                map.setCenter(c.cl, zoomLevel: max(map.zoomLevel, 15), animated: true)
                return
            }
            defer { lastTilt = isTilted }
            if case .choosing = model.stage, !model.routes.isEmpty {
                guard framed != model.routes else { return }
                framed = model.routes
                let c = model.routes.flatMap(\.points)
                let bounds = MLNCoordinateBounds(
                    sw: CLLocationCoordinate2D(latitude: c.map(\.lat).min()!, longitude: c.map(\.lon).min()!),
                    ne: CLLocationCoordinate2D(latitude: c.map(\.lat).max()!, longitude: c.map(\.lon).max()!))
                let wide = (covered?.left ?? 0) > 0
                // The panel's own height is known to the map already.
                map.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: wide ? 30 : 80, left: 40, bottom: 30, right: 40),
                                               animated: true, completionHandler: nil)
                return
            }
            framed = []
            guard model.following, let position else {
                ride.letGo()
                lastSight = nil
                if lastTilt != isTilted {
                    let camera = map.camera
                    camera.pitch = pitch
                    map.setCamera(camera, animated: true)
                }
                return
            }
            let driving = model.isRiding
            // Riders look ahead, so the arrow stands just above the panel.
            let above = max(map.bounds.height - (covered?.bottom ?? 0) - 150, 0)
            ride.standing = (above + map.bounds.height + (covered?.top ?? 0) - (covered?.bottom ?? 0)) / 2
            if driving, model.settings.glides, let place = model.rider {
                lastSight = nil
                ride.follow(place, on: model.route, pitch: pitch, flies: located)
                located = true
                return
            }
            ride.letGo()
            let altitude = driving ? RideCamera.altitude(model.moment.kph) : 1800
            // The compass may turn the arrow many times a second; the map itself stays.
            let sight = Sight(coord: position, altitude: altitude, heading: driving ? heading : 0, pitch: pitch, driving: driving)
            guard sight != lastSight else { return }
            lastSight = sight
            let camera = MLNMapCamera(lookingAtCenter: position.cl, altitude: altitude, pitch: pitch, heading: driving ? heading : 0)
            let inset = UIEdgeInsets(top: driving ? above : 0, left: 0, bottom: 0, right: 0)
            if !located {
                located = true
                map.setCamera(camera, animated: false)
            } else {
                map.setCamera(camera, withDuration: 0.9, animationTimingFunction: CAMediaTimingFunction(name: .linear), edgePadding: inset, completionHandler: nil)
            }
        }

        // MARK: Touch

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map = g.view as? MLNMapView, !model.isDriving else { return }
            let c = map.convert(g.location(in: map), toCoordinateFrom: map)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            model.pick(Coord(c.latitude, c.longitude))
        }
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MLNMapView, !model.isDriving else { return }
            let spot = g.location(in: map)
            let area = CGRect(x: spot.x - 18, y: spot.y - 18, width: 36, height: 36)
            guard let hit = map.visibleFeatures(in: area, styleLayerIdentifiers: ["fuel", "charging", "camera"]).first else { return }
            let c = Coord(hit.coordinate.latitude, hit.coordinate.longitude)
            let near = model.places.near(c, meters: 60, kinds: [.fuel, .charging]) + model.cameras.near(c, meters: 60, kinds: [.camera])
            guard let place = near.min(by: { $0.meters < $1.meters })?.place else { return }
            if place.kind == .camera { model.cameraShown = place } else { model.show(SavedPlace(place)) }
        }
    }
}

extension SavedPlace {
    init(_ p: Place) {
        let fallback = p.kind == .fuel ? "Trạm xăng" : p.kind == .charging ? "Trạm sạc" : "Camera"
        self.init(name: p.name.isEmpty ? fallback : p.name, address: [p.name.isEmpty ? "" : fallback, p.detail].filter { !$0.isEmpty }.joined(separator: " · "), coord: p.coord)
    }
}
