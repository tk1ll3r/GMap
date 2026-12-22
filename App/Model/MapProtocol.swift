import BandMap
import Foundation
import MapLibre

/// Stands between the iPhone's map and OpenFreeMap: what is stored on the phone comes from there, the rest from the network.
final class MapProtocol: URLProtocol {
    /// Before the first map is made.
    static func install() {
        let manager = MLNNetworkConfiguration.sharedManager
        guard let c = manager.sessionConfiguration else { return }
        c.protocolClasses = [MapProtocol.self] + (c.protocolClasses ?? [])
        c.httpAdditionalHeaders = ["User-Agent": Services.agent]
        manager.sessionConfiguration = c
        // To see in a test what comes from the stored areas alone.
        if Services.isOff { MLNOfflineStorage.shared.setMaximumAmbientCacheSize(0) { _ in } }
    }

    private static let network: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForResource = 30
        c.httpMaximumConnectionsPerHost = 8
        // The map keeps its own copies.
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    private var ask: URLSessionDataTask?
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { request.url.flatMap(MapResource.init) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let resource = MapResource(url) else { return fail(URLError(.badURL)) }
        let stored: Data?
        switch resource {
        case .planet: stored = nil
        case .tile: stored = OfflineFiles.fresh(resource)
        // Letters and icons do not age.
        case .part: stored = OfflineFiles.data(resource)
        }
        if let stored { return answer(url, stored) }
        guard !Services.isOff else { return fall(back: resource, url, URLError(.notConnectedToInternet)) }

        var question = request
        if resource == .planet { question.timeoutInterval = 8 }
        // The client wants to hear from the thread it called on.
        let loop = CFRunLoopGetCurrent()
        ask = Self.network.dataTask(with: question) { [weak self] data, response, error in
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                guard let self, !self.stopped else { return }
                if error == nil, let response = response as? HTTPURLResponse, response.statusCode < 500 { self.pass(response, data ?? Data()) } else {
                    self.fall(back: resource, url, error ?? URLError(.badServerResponse))
                }
            }
            CFRunLoopWakeUp(loop)
        }
        ask?.resume()
    }
    override func stopLoading() {
        stopped = true
        ask?.cancel()
    }

    /// An old map is better than none.
    private func fall(back resource: MapResource, _ url: URL, _ error: Error) {
        if let stored = OfflineFiles.data(resource) { answer(url, stored) } else { fail(error) }
    }
    private func answer(_ url: URL, _ data: Data) {
        // Without an age the map would keep this copy for good and never ask for news.
        send(HTTPURLResponse(url: url, statusCode: data.isEmpty ? 204 : 200, httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "max-age=600"]), data)
    }
    private func pass(_ response: HTTPURLResponse, _ data: Data) {
        var headers = response.allHeaderFields as? [String: String] ?? [:]
        // The data has been unpacked on the way.
        for name in headers.keys where ["content-encoding", "content-length", "transfer-encoding"].contains(name.lowercased()) { headers[name] = nil }
        send(HTTPURLResponse(url: response.url ?? request.url!, statusCode: response.statusCode, httpVersion: "HTTP/1.1", headerFields: headers), data)
    }
    private func send(_ response: HTTPURLResponse?, _ data: Data) {
        guard let response else { return fail(URLError(.badServerResponse)) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    private func fail(_ error: Error) { client?.urlProtocol(self, didFailWithError: error) }
}
