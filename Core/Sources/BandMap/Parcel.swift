import BandLink
import Foundation

/// Cuts a picture into pieces of text for the page on the Band. A message is about 1,600 bytes long either way:
/// the words of the ride have to wait behind the pieces under way, and the page cannot draw while it reads one.
enum Parcel {
    static let piece = 1000
    /// Two bytes in every character: the page reads this 25 times quicker than base64, and has that time to draw.
    /// `x` names the values that do not fit, place and value in turn. `s`: characters, so that the page notices a lost one.
    static func wide(_ png: Bytes) -> [[String: WireValue]] {
        stride(from: 0, to: png.count, by: piece).map { start in
            var text: [UInt16] = [], extra: [UInt16] = []
            for i in stride(from: start, to: min(start + piece, png.count), by: 2) {
                let high: UInt16 = i + 1 < png.count ? UInt16(png[i + 1]) : 0
                let word = UInt16(png[i]) | high << 8
                if !fits(word) { extra += [UInt16(256 + text.count), word ^ 0x8000] }
                text.append(fits(word) ? word : 256)
            }
            return ["d": .text(String(decoding: text, as: UTF16.self)), "x": .text(String(decoding: extra, as: UTF16.self)), "s": .int(text.count)]
        }
    }
    /// The page's reader wants four hexadecimal digits. Half a pair is no character, and some readers swallow or replace the marks at the end.
    private static func fits(_ word: UInt16) -> Bool {
        word >= 256 && !(0xD800...0xDFFF).contains(word) && word != 0xFEFF && word < 0xFFFD
    }

    static func base64(_ png: Bytes) -> [[String: WireValue]] {
        let text = Array(Data(png).base64EncodedString().utf8)
        return stride(from: 0, to: text.count, by: 1600).map { ["d": .text(String(decoding: text[$0..<min($0 + 1600, text.count)], as: UTF8.self))] }
    }
}
