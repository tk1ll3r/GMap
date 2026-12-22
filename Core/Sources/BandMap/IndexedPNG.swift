import BandLink
import CZlib
import Foundation

/// PNG with up to 16 colours, four bits a pixel.
enum IndexedPNG {
    /// `pixels`: one palette index each, row by row.
    static func encode(_ pixels: [UInt8], width: Int, palette: [SIMD3<UInt8>]) -> Bytes? {
        guard width > 0, pixels.count % width == 0, (1...16).contains(palette.count) else { return nil }
        let height = pixels.count / width
        var rows: Bytes = []
        rows.reserveCapacity(height * (width / 2 + 2))
        for y in 0..<height {
            rows.append(0)
            for x in stride(from: y * width, to: (y + 1) * width, by: 2) {
                rows.append(pixels[x] << 4 | (x + 1 < (y + 1) * width ? pixels[x + 1] : 0))
            }
        }
        var size = compressBound(uLong(rows.count))
        var packed = Bytes(repeating: 0, count: Int(size))
        guard compress2(&packed, &size, rows, uLong(rows.count), 9) == Z_OK else { return nil }
        func big(_ v: Int) -> Bytes { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) } }
        func chunk(_ name: String, _ body: Bytes) -> Bytes {
            let named = Bytes(name.utf8) + body
            return big(body.count) + named + big(Int(crc32(0, named, uInt(named.count))))
        }
        return [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
            + chunk("IHDR", big(width) + big(height) + [4, 3, 0, 0, 0])
            + chunk("PLTE", palette.flatMap { [$0.x, $0.y, $0.z] })
            + chunk("IDAT", Bytes(packed.prefix(Int(size))))
            + chunk("IEND", [])
    }
}
