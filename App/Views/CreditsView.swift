import SwiftUI

/// Where maps, routes and places come from.
struct CreditsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        List {
            Section("Bản đồ") {
                source("OpenStreetMap", "© OpenStreetMap contributors, giấy phép ODbL. Đường, giới hạn tốc độ, biển cấm rẽ, chỗ cắt đường sắt, gờ giảm tốc, địa điểm, trạm xăng, trạm sạc.", "https://www.openstreetmap.org/copyright")
                source("OpenMapTiles", "© OpenMapTiles. Dữ liệu OpenStreetMap xếp thành ô bản đồ.", "https://openmaptiles.org")
                source("OpenFreeMap", "Máy chủ ô bản đồ và năm kiểu bản đồ. GNavi đổi tên gọi sang tiếng Việt, thêm nhãn biển đảo và chỉnh màu kiểu Tối. Kiểu Xám tối đổi màu từ kiểu Liberty.", "https://openfreemap.org")
                source("MapLibre Native", "© MapLibre contributors. Vẽ bản đồ trên iPhone.", "https://maplibre.org")
            }
            Section("Camera phạt nguội") {
                source("OpenStreetMap", "Camera tốc độ do người đóng góp ghi lại.", "https://www.openstreetmap.org/copyright")
                ForEach(model.places.sources, id: \.name) { source($0.name, "Danh sách đăng ngày \($0.day). Toạ độ do GNavi tính từ tên đường.", $0.link) }
            }
            let own = model.signFiles.files.compactMap(\.signs)
            if !own.isEmpty {
                Section("Biển báo của bạn") {
                    ForEach(own.indices, id: \.self) { i in
                        if let link = own[i].link { source(own[i].source, own[i].about, link.absoluteString) } else { Text(own[i].source) }
                    }
                }
            }
            Section("Tìm đường, tìm địa điểm") {
                source("Valhalla", "Máy chủ công cộng do FOSSGIS vận hành. Trên máy: valhalla-mobile của Rallista.", "https://valhalla.openstreetmap.de")
                source("Geofabrik", "Bản OpenStreetMap của Việt Nam, dùng làm dữ liệu đường trên máy.", "https://download.geofabrik.de/asia/vietnam.html")
                source("OpenStreetMapSpeeds", "Tốc độ thực tế theo loại đường, dùng để ước tính thời gian khi tìm đường trên máy.", "https://github.com/OpenStreetMapSpeeds/schema")
                source("Photon", "Máy chủ công cộng của komoot.", "https://photon.komoot.io")
                source("Google Maps", "Tên, địa chỉ và vị trí của nơi bạn chia sẻ từ đó sang GNavi. App chỉ hỏi Google khi mở liên kết như thế.", "https://www.google.com/maps")
            }
            if AppModel.houseFile != nil {
                Section("Số nhà và hẻm ở TP.HCM") {
                    source("OpenStreetMap", "Đường, hẻm và số nhà do người đóng góp khảo sát.", "https://www.openstreetmap.org/copyright")
                    source("Overture Maps", "Vị trí của các địa chỉ từ Meta, Microsoft (CDLA-Permissive-2.0) và AllThePlaces (CC0), bản 16/12/2026. GNavi chỉ lấy số nhà và toạ độ, không lấy tên địa điểm.", "https://docs.overturemaps.org/attribution/")
                    Text("GNavi trộn hai nguồn này thành một tệp, theo giấy phép ODbL. Vị trí trong hẻm là ước tính.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                source("Terrain Tiles", "Mapzen. Các nguồn độ cao:", "https://registry.opendata.aws/terrain-tiles/")
                ForEach(Self.terrain, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("Bóng địa hình") }
            Section {
                Text("Phông chữ trên vòng: Roboto, © The Roboto Project Authors, SIL Open Font License 1.1.").font(.footnote).foregroundStyle(.secondary)
                NavigationLink("Giấy phép đầy đủ") { LicensesView() }
            }
        }
        .navigationTitle("Nguồn dữ liệu").navigationBarTitleDisplayMode(.inline)
    }

    private func source(_ name: String, _ about: String, _ link: String) -> some View {
        Link(destination: URL(string: link)!) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(about).font(.footnote).foregroundStyle(Color.secondary)
            }
        }
    }

    /// Word for word as the project asks: github.com/tilezen/joerd, docs/attribution.md.
    private static let terrain = [
        "ArcticDEM terrain data DEM(s) were created from DigitalGlobe, Inc., imagery and funded under National Science Foundation awards 1043681, 1559691, and 1542736",
        "Australia terrain data © Commonwealth of Australia (Geoscience Australia) 2017",
        "Austria terrain data © offene Daten Österreichs – Digitales Geländemodell (DGM) Österreich",
        "Canada terrain data contains information licensed under the Open Government Licence – Canada",
        "Europe terrain data produced using Copernicus data and information funded by the European Union - EU-DEM layers",
        "Global ETOPO1 terrain data U.S. National Oceanic and Atmospheric Administration",
        "Mexico terrain data source: INEGI, Continental relief, 2016",
        "New Zealand terrain data Copyright 2011 Crown copyright (c) Land Information New Zealand and the New Zealand Government (All rights reserved)",
        "Norway terrain data © Kartverket",
        "United Kingdom terrain data © Environment Agency copyright and/or database right 2015. All rights reserved",
        "United States 3DEP (formerly NED) and global GMTED2010 and SRTM terrain data courtesy of the U.S. Geological Survey",
    ]
}

private struct LicensesView: View {
    @State private var text = ""
    var body: some View {
        ScrollView { Text(text).font(.caption.monospaced()).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading) }
            .navigationTitle("Giấy phép").navigationBarTitleDisplayMode(.inline)
            .task { text = Bundle.main.url(forResource: "licenses", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    }
}
