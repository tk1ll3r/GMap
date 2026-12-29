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
        context.coordinator.signsFor = settings.mapSigns ? settings.vehicle : nil
        context.coordinator.update(map)
    }

    @MainActor
    final class Coordinator: NSObject, MLNMapViewDelegate {
        private let model: AppModel
        var choice: MapChoice?
        /// nil until the map has been told.
        var covered: UIEdgeInsets? { didSet { hasNewRoom = true; lastSight = nil } }
        var isTilted = false
        /// The lines on the map: the one in blue, and the others with what stands on them.
        private struct Lines: Equatable { var chosen: Route?, others: [RouteChoice] = [], times: [String] = [], chosenTime: String? }
        private var drawnLines: Lines?
        /// nil: the rider wants no signs on the map.
        var signsFor: Vehicle?
        private var drawnLayers: Set<PlaceKind>?
        private var drawnCameras = -1
        private struct SignChoice: Equatable { let vehicle: Vehicle?; let count: Int; let files: [SignFiles.File] }
        private var drawnSigns: SignChoice?
        /// What stands behind the signs on the map; each knows its number here.
        private var standing: [AppModel.SignsShown] = []
        private var drawnRide: Bool?
        private var drawnTrip: Trip??
        /// What the map shows as a whole: all the ways of one search, or the other ways to go on.
        private enum Whole: Equatable { case search(Int), offers(Double) }
        private var shown: Whole?
        /// The last answers are in it too.
        private var isComplete = false
        /// The cards leave more of the map free, or less.
        private var hasNewRoom = false
        /// The rider has moved the map since: from then on it is theirs.
        private var isTouched = false
        private var homing: Timer?
        /// Seconds after which it goes back to a rider under way.
        private static let patience = 8.0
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
            drawnLines = nil
            drawnLayers = nil
            drawnSigns = nil
            drawnRide = nil
            drawnTrip = nil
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
        private nonisolated static let byHand: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureTilt]
        nonisolated func mapView(_ map: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            guard !reason.isDisjoint(with: Self.byHand) else { return }
            // Not inside SwiftUI's own update pass.
            DispatchQueue.main.async { self.touched() }
        }
        nonisolated func mapView(_ map: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            guard !reason.isDisjoint(with: Self.byHand) else { return }
            DispatchQueue.main.async { self.touched() }
        }
        /// The rider looks at another part of the map. Under way it comes back by itself: nobody can look for a button on the road.
        private func touched() {
            isTouched = true
            if model.following { model.following = false }
            model.touchOffers()
            homing?.invalidate()
            guard model.isRiding else { return }
            homing = Timer.scheduledTimer(withTimeInterval: Self.patience, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.goHome() } }
        }
        private func goHome() {
            // With the list of other ways open the map shows these; it goes back when the list closes.
            guard let map, model.isRiding, model.offers == nil else { return }
            // A finger may lie still on the glass.
            let isHeld = (map.gestureRecognizers ?? []).contains { $0.state == .began || $0.state == .changed }
            if isHeld { touched() } else { model.following = true }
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
        /// Signs side by side, with a small clock when they only count at some hours.
        private func picture(_ signs: [UIImage], side: CGFloat, isTimed: Bool = false) -> UIImage {
            let step = side + 2, size = CGSize(width: CGFloat(signs.count) * step - 2, height: side)
            return UIGraphicsImageRenderer(size: size).image { _ in
                for (i, sign) in signs.enumerated() { sign.draw(in: CGRect(x: CGFloat(i) * step, y: 0, width: side, height: side)) }
                guard isTimed else { return }
                let clock = CGRect(x: size.width - 13, y: side - 13, width: 13, height: 13)
                UIColor.white.setFill()
                UIBezierPath(ovalIn: clock).fill()
                UIImage(systemName: "clock.fill")?.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: clock.insetBy(dx: 1, dy: 1))
            }
        }
        private func signLayer(_ id: String, from zoom: Float, below names: MLNStyleLayer? = nil, _ style: MLNStyle) {
            let l = MLNSymbolStyleLayer(identifier: id, source: source(id, style))
            l.iconImageName = NSExpression(forKeyPath: "image")
            // Smaller from afar, where junctions are close together.
            l.iconScale = NSExpression(mglJSONObject: ["interpolate", ["linear"], ["zoom"], 15, 0.6, 17, 1] as [Any])
            l.minimumZoomLevel = zoom
            if let names { style.insertLayer(l, below: names) } else { style.addLayer(l) }
        }
        private func build(_ style: MLNStyle) {
            roof = style.layers.last { !($0 is MLNSymbolStyleLayer) && !$0.identifier.hasPrefix("vietnam-") }
            // Streets are grey on the dark maps: a grey line is lost among them.
            let others = source("others", style)
            line("others-edge", others, UIColor(red: 0.16, green: 0.24, blue: 0.4, alpha: 1), 9, style)
            line("others", others, UIColor(red: 0.62, green: 0.74, blue: 0.93, alpha: 1), 6, style)
            let chosen = source("chosen", style)
            line("chosen-edge", chosen, Self.blue, 10, style)
            line("chosen", chosen, UIColor(red: 0.18, green: 0.52, blue: 1, alpha: 1), 7, style)
            // Where there is no room for all, the upper layer wins. A file may hold thousands of signs: names of shops make way for them, those of
            // streets do not.
            let names = style.layers.first { ($0 as? MLNSymbolStyleLayer)?.sourceLayerIdentifier == "transportation_name" }
            signLayer("own-still", from: 17, below: names, style)
            signLayer("own-near", from: 16, below: names, style)
            signLayer("own-far", from: 15, below: names, style)
            signLayer("signs", from: 15, style)
            // Cameras of anybody, from the rider's own file. Below those that fine people.
            signLayer("own-camera", from: 14, style)
            symbols("fuel", icon("fuelpump.fill", .systemOrange), style, minimumZoom: 11)
            symbols("charging", icon("bolt.fill", .systemGreen), style, minimumZoom: 9)
            symbols("camera", icon("camera.fill", .systemRed), style, minimumZoom: 9)
            for i in 0..<Trip.maxStops { style.setImage(icon("\(i + 1).circle.fill", .systemOrange, size: 30), forName: "stop\(i + 1)") }
            let stops = MLNSymbolStyleLayer(identifier: "stops", source: source("stops", style))
            stops.iconImageName = NSExpression(forKeyPath: "image")
            stops.iconAllowsOverlap = NSExpression(forConstantValue: true)
            style.addLayer(stops)
            symbols("start", icon("figure.walk.departure", .systemBlue, size: 30), style, minimumZoom: 0)
            symbols("destination", icon("flag.checkered", .black, size: 34), style, minimumZoom: 0)
            let times = MLNSymbolStyleLayer(identifier: "times", source: source("times", style))
            times.iconImageName = NSExpression(forKeyPath: "image")
            times.iconAllowsOverlap = NSExpression(forConstantValue: true)
            times.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            style.addLayer(times)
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
        /// How long a way takes, to stand on its line.
        private func timeIcon(_ text: String, isChosen: Bool) -> UIImage {
            let font = UIFont.systemFont(ofSize: 15, weight: .bold), words = text as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: isChosen ? UIColor.white : UIColor.black]
            let room = words.size(withAttributes: attributes), size = CGSize(width: ceil(room.width) + 18, height: ceil(room.height) + 10)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let shape = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5), cornerRadius: size.height / 2 - 1.5)
                (isChosen ? Self.blue : UIColor.white).setFill()
                shape.fill()
                shape.lineWidth = 2
                (isChosen ? UIColor.white : UIColor.systemGray).setStroke()
                shape.stroke()
                words.draw(at: CGPoint(x: 9, y: 5), withAttributes: attributes)
            }
        }
        private static let blue = UIColor(red: 0.03, green: 0.32, blue: 0.75, alpha: 1)

        // MARK: Updating

        private func set(_ id: String, _ shape: MLNShape?, _ style: MLNStyle) {
            (style.source(withIdentifier: id) as? MLNShapeSource)?.shape = shape
        }
        private func polyline(_ r: Route, _ attributes: [String: Any] = [:]) -> MLNPolylineFeature {
            var c = r.points.map(\.cl)
            let line = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
            line.attributes = attributes
            return line
        }
        /// The ways that can be tapped, with the number of each in its list.
        private func drawLines(_ style: MLNStyle) {
            var lines = Lines(chosen: model.route)
            if case .choosing = model.stage {
                lines.others = model.choices
                lines.times = model.choices.map { Say.duration($0.route.seconds) }
                lines.chosenTime = model.choice.map { Say.duration($0.route.seconds) }
            } else if let offers = model.offers, let route = model.route {
                lines.others = offers.list.map(\.choice)
                lines.times = lines.others.map { Say.gap($0.route.seconds - route.secondsLeft(from: offers.fork)) }
            }
            guard lines != drawnLines else { return }
            drawnLines = lines
            let others = lines.others.enumerated().filter { $0.element.route != lines.chosen }
            set("others", MLNShapeCollectionFeature(shapes: others.map { polyline($0.element.route, ["index": $0.offset]) }), style)
            set("chosen", lines.chosen.map { polyline($0) }, style)
            var times: [MLNPointFeature] = []
            func add(_ i: Int, isChosen: Bool) {
                let name = isChosen ? "time-chosen" : "time-\(i)"
                style.setImage(timeIcon(lines.times[i], isChosen: isChosen), forName: name)
                times.append(point(lines.others[i].label, ["image": name, "index": i]))
            }
            for i in lines.others.indices where lines.others[i].route != lines.chosen { add(i, isChosen: false) }
            // The last one lies on top.
            if lines.chosenTime != nil, let i = lines.others.firstIndex(where: { $0.route == lines.chosen }) { add(i, isChosen: true) }
            set("times", MLNShapeCollectionFeature(shapes: times), style)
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
            drawLines(style)
            if drawnLayers != model.layers || drawnCameras != model.cameras.all.count {
                drawnLayers = model.layers
                drawnCameras = model.cameras.all.count
                for kind in PlaceKind.allCases {
                    let all = kind == .camera ? model.cameras.all : model.places.all.filter { $0.kind == kind }
                    set(kind.rawValue, points(model.layers.contains(kind) ? all : []), style)
                }
                style.layer(withIdentifier: "own-camera")?.isVisible = model.layers.contains(.camera)
            }
            let signs = SignChoice(vehicle: signsFor, count: model.roadSigns.all.count, files: model.signFiles.files)
            if drawnSigns != signs {
                drawnSigns = signs
                draw(signs, style)
            }
            if drawnRide != model.isRiding {
                drawnRide = model.isRiding
                style.layer(withIdentifier: "own-still")?.isVisible = !model.isRiding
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

        private func draw(_ signs: SignChoice, _ style: MLNStyle) {
            var shapes: [String: [MLNPointFeature]] = ["signs": [], "own-far": [], "own-near": [], "own-still": [], "own-camera": []], names: Set<String> = []
            standing = []
            func add(_ what: AppModel.SignsShown, to layer: String, _ name: String, _ picture: () -> UIImage) {
                if names.insert(name).inserted { style.setImage(picture(), forName: name) }
                shapes[layer]?.append(point(what.coord, ["image": name, "sign": standing.count]))
                standing.append(what)
            }
            if let vehicle = signs.vehicle {
                for post in model.roadSigns.posts(for: vehicle) {
                    add(.map(post), to: "signs", "sign " + post.kinds.map(\.rawValue).joined(separator: " ") + (post.isTimed ? " timed" : "")) {
                        picture(post.kinds.compactMap(\.image), side: 28, isTimed: post.isTimed)
                    }
                }
            }
            for (i, file) in signs.files.enumerated() {
                guard let own = file.signs else { continue }
                // One without a picture could not be drawn; it still stands on the card.
                let images = own.kinds.map { UIImage(data: $0.picture, scale: 3) ?? UIImage() }
                // Cameras have a switch of their own.
                for show in signs.vehicle == nil ? [.camera] : SignData.Show.allCases {
                    for post in own.posts(for: signs.vehicle, show) {
                        // A little smaller than those that say for whom and when they count.
                        add(.own(post, own), to: "own-\(show.rawValue)", "own \(i) " + post.signs.map { String($0.kind) }.joined(separator: " ")) {
                            picture(post.signs.map { images[$0.kind] }, side: 24)
                        }
                    }
                }
            }
            for (layer, points) in shapes { set(layer, MLNShapeCollectionFeature(shapes: points), style) }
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
            if case .choosing = model.stage, !model.choices.isEmpty {
                return show(.search(model.searches), model.choices.flatMap(\.route.points), isComplete: !model.isLookingFurther, map)
            }
            if let offers = model.offers, !offers.list.isEmpty, !model.following, let position {
                ride.letGo()
                lastSight = nil
                // Not the whole trip: where the ways part and meet again.
                return show(.offers(offers.fork), [position] + offers.list.flatMap { $0.choice.route.part($0.choice.stretch) }, isComplete: offers.isComplete, map)
            }
            shown = nil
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

        /// Shows all of these places: when the first answer is there, and when the last one is, should anything lie outside by then.
        /// In between the map stays as it is, and a map that has been moved by hand stays for good.
        private func show(_ whole: Whole, _ places: [Coord], isComplete isLast: Bool, _ map: MLNMapView) {
            let isNew = shown != whole
            if isNew { (shown, isTouched, isComplete) = (whole, false, false) }
            guard isNew || !isTouched && (hasNewRoom || isLast && !isComplete) else { return }
            let needsLook = !isNew && !hasNewRoom
            (hasNewRoom, isComplete) = (false, isLast)
            let lat = places.map(\.lat), lon = places.map(\.lon)
            guard let south = lat.min(), let north = lat.max(), let west = lon.min(), let east = lon.max() else { return }
            let sw = CLLocationCoordinate2D(latitude: south, longitude: west), ne = CLLocationCoordinate2D(latitude: north, longitude: east)
            let free = map.bounds.inset(by: covered ?? .zero)
            if needsLook, [sw, ne].allSatisfy({ free.contains(map.convert($0, toPointTo: map)) }) { return }
            // The panel's own height is known to the map already; the compass stands right below whatever is at the top.
            let wide = (covered?.left ?? 0) > 0, top = wide ? 30 : map.safeAreaInsets.top + map.compassViewMargins.y + 12
            map.setVisibleCoordinateBounds(MLNCoordinateBounds(sw: sw, ne: ne), edgePadding: UIEdgeInsets(top: top, left: 40, bottom: 30, right: 40),
                                           animated: true, completionHandler: nil)
        }

        // MARK: Touch

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map = g.view as? MLNMapView, !model.isDriving else { return }
            let c = map.convert(g.location(in: map), toCoordinateFrom: map)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            model.pick(Coord(c.latitude, c.longitude))
        }
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MLNMapView else { return }
            let spot = g.location(in: map)
            let area = CGRect(x: spot.x - 18, y: spot.y - 18, width: 36, height: 36)
            // Another way: its time first, which may lie over the line of the next one.
            for layer in ["times", "others"] {
                guard let i = map.visibleFeatures(in: area, styleLayerIdentifiers: [layer]).compactMap({ $0.attribute(forKey: "index") as? Int }).min() else { continue }
                if let offers = model.offers { return offers.list.indices.contains(i) ? model.take(offers.list[i]) : () }
                return model.choose(i)
            }
            guard !model.isDriving else { return }
            let layers: Set<String> = ["signs", "own-far", "own-near", "own-still", "own-camera", "fuel", "charging", "camera"]
            guard let hit = map.visibleFeatures(in: area, styleLayerIdentifiers: layers).first else { return }
            if let sign = (hit.attribute(forKey: "sign") as? NSNumber)?.intValue {
                if standing.indices.contains(sign) { model.signsShown = standing[sign] }
                return
            }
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
