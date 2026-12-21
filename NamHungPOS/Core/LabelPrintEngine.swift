import Foundation
import UIKit
import CoreGraphics

// MARK: - Barcode Label Data Models (74x22mm Dual Roll @ 203 DPI = 592x176 dots)

struct BarcodeLabelCellData: Hashable {
    let name: String
    let codeVal: String
    let priceText: String
}

struct BarcodeLabelRowPair: Identifiable, Hashable {
    let id: Int
    let left: BarcodeLabelCellData
    let right: BarcodeLabelCellData?
}

// MARK: - Manual Label Data Models (Cloned 1:1 from public/manual-labels.js)

struct ManualLabelCell: Codable, Hashable {
    var text: String = ""
    var charScales: [Double] = []
    var bold: Bool = true
    var uppercase: Bool = false
    var border: Bool = false
    var invert: Bool = false
    var align: String = "center" // "left" | "center" | "right"

    mutating func syncScales(from oldText: String, to newText: String) {
        let a = Array(oldText)
        let b = Array(newText)
        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < (a.count - prefix) && suffix < (b.count - prefix) && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }
        let insertedLen = max(0, b.count - prefix - suffix)
        let inheritScale: Double = (prefix > 0 && prefix - 1 < charScales.count) ? charScales[prefix - 1] : 1.0
        var next: [Double] = []
        next.reserveCapacity(b.count)
        for i in 0..<prefix {
            next.append(i < charScales.count ? charScales[i] : 1.0)
        }
        for _ in 0..<insertedLen {
            next.append(inheritScale)
        }
        if suffix > 0 {
            let startOld = a.count - suffix
            for i in startOld..<a.count {
                next.append(i < charScales.count ? charScales[i] : 1.0)
            }
        }
        text = newText
        charScales = next
    }

    mutating func normalizeScales() {
        let count = text.count
        if charScales.count < count {
            charScales.append(contentsOf: Array(repeating: 1.0, count: count - charScales.count))
        } else if charScales.count > count {
            charScales = Array(charScales.prefix(count))
        }
    }
}

struct ManualLabelRow: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var left: ManualLabelCell = ManualLabelCell(text: "KỆ A1")
    var right: ManualLabelCell = ManualLabelCell(text: "KỆ A2")
    var copies: Int = 1
}

// MARK: - CoreGraphics 203 DPI Label & TSPL 1-Bit Bitmap Engine

enum LabelPrintEngine {
    static let rollW: Int = 592   // 74mm * 8 dots/mm
    static let rollH: Int = 176   // 22mm * 8 dots/mm
    static let cellW: CGFloat = 280 // 35mm * 8 dots/mm
    static let cellH: CGFloat = 176 // 22mm * 8 dots/mm
    static let leftX: CGFloat = 8   // 1mm left margin
    static let rightX: CGFloat = 304 // 1mm + 35mm + 2mm center gap = 38mm * 8

    // MARK: - Pure Swift Code 128B Bit Encoder (Identical to web buildCode128Bits)

    private static let code128Patterns: [String] = [
        "11011001100", "11001101100", "11001100110", "10010011000", "10010001100",
        "10001001100", "10011001000", "10011000100", "10001100100", "11001001000",
        "11001000100", "11000100100", "10110011100", "10011011100", "10011001110",
        "10111001100", "10011101100", "10011100110", "11001110010", "11001011100",
        "11001001110", "11011100100", "11001110100", "11101101110", "11101001100",
        "11100101100", "11100100110", "11101100100", "11100110100", "11100110010",
        "11011011000", "11011000110", "11000110110", "10100011000", "10001011000",
        "10001000110", "10110001000", "10001101000", "10001100010", "11010001000",
        "11000101000", "11000100010", "10110111000", "10110001110", "10001101110",
        "10111011000", "10111000110", "10001110110", "11101110110", "11010001110",
        "11000101110", "11011101000", "11011100010", "11011101110", "11101011000",
        "11101000110", "11100010110", "11101101000", "11101100010", "11100011010",
        "11101111010", "11001000010", "11110001010", "10100110000", "10100001100",
        "10010110000", "10010000110", "10000101100", "10000100110", "10110010000",
        "10110000100", "10011010000", "10011000010", "10000110100", "10000110010",
        "11000010010", "11001010000", "11110111010", "11000010100", "10001111010",
        "10100111100", "10010111100", "10010011110", "10111100100", "10011110100",
        "10011110010", "11110100100", "11110010100", "11110010010", "11011011110",
        "11011110110", "11110110110", "10101111000", "10100011110", "10001011110",
        "10111101000", "10111100010", "11110101000", "11110100010", "10111011110",
        "10111101110", "11101011110", "11110101110", "11010000100", "11010010000",
        "11010011100", "1100011101011"
    ]

    static func sanitizeBarcodeText(_ raw: String) -> String {
        let stripped = NHFormat.normalizeVN(raw).uppercased()
        let allowed = stripped.unicodeScalars.filter { $0.value >= 32 && $0.value <= 126 }
        let res = String(String.UnicodeScalarView(allowed)).trimmingCharacters(in: .whitespacesAndNewlines)
        return res.isEmpty ? "NH0001" : res
    }

    static func buildCode128Bits(_ rawText: String) -> [Bool] {
        let text = sanitizeBarcodeText(rawText)
        var codes: [Int] = [104] // Start Code B
        var checksum = 104
        for (idx, scalar) in text.unicodeScalars.enumerated() {
            let val = max(0, min(94, Int(scalar.value) - 32))
            codes.append(val)
            checksum += val * (idx + 1)
        }
        codes.append(checksum % 103)
        codes.append(106) // Stop

        var bits: [Bool] = []
        bits.reserveCapacity(codes.count * 12)
        for c in codes {
            let pat = code128Patterns[min(c, code128Patterns.count - 1)]
            for ch in pat {
                bits.append(ch == "1")
            }
        }
        return bits
    }

    // MARK: - Product Barcode Label Rendering (Exact Match to Web renderLabelRowToTsplBase64)

    static func renderBarcodeRowImage(
        left: BarcodeLabelCellData?,
        right: BarcodeLabelCellData?,
        cfg: BarcodePrintConfig,
        storeName: String,
        scale: CGFloat = 1.0
    ) -> UIImage {
        let w = CGFloat(rollW) * scale
        let h = CGFloat(rollH) * scale
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)

            if let left {
                drawBarcodeCell(cg: cg, lbl: left, offsetX: leftX, cfg: cfg, storeName: storeName)
            }
            if let right {
                drawBarcodeCell(cg: cg, lbl: right, offsetX: rightX, cfg: cfg, storeName: storeName)
            }
            cg.restoreGState()
        }
    }

    static func renderBarcodeRowTSPLBase64(
        left: BarcodeLabelCellData?,
        right: BarcodeLabelCellData?,
        cfg: BarcodePrintConfig,
        storeName: String
    ) -> String {
        let img = renderBarcodeRowImage(left: left, right: right, cfg: cfg, storeName: storeName, scale: 1.0)
        return imageToTSPLBase64(img)
    }

    private static func drawBarcodeCell(
        cg: CGContext,
        lbl: BarcodeLabelCellData,
        offsetX: CGFloat,
        cfg: BarcodePrintConfig,
        storeName: String
    ) {
        let maxTextW = cellW - 6
        let topPad: CGFloat = 6
        let botPad: CGFloat = 6
        let usableH = cellH - topPad - botPad // 164

        let hasStore = cfg.showStore
        let trimmedName = lbl.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasName = cfg.showName && !trimmedName.isEmpty
        let trimmedPrice = lbl.priceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrice = cfg.showPrice && !trimmedPrice.isEmpty

        let storeFontPx: CGFloat = (!hasName && !hasPrice) ? 16 : 13
        let storeH: CGFloat = hasStore ? (storeFontPx + 2) : 0

        // Word-wrap name into max 2 lines (exact web logic)
        var nameLines: [String] = []
        var nameFontPx: CGFloat = 20
        var nameLineH: CGFloat = 21
        if hasName {
            let measureFont = UIFont.boldSystemFont(ofSize: nameFontPx)
            let words = trimmedName.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var l1 = ""
            var l2 = ""
            for w in words {
                let test = l1.isEmpty ? w : "\(l1) \(w)"
                if l2.isEmpty && textWidth(test, font: measureFont) <= maxTextW {
                    l1 = test
                } else {
                    l2 = l2.isEmpty ? w : "\(l2) \(w)"
                }
            }
            if !l1.isEmpty && l2.isEmpty {
                nameLines = [l1]
                nameFontPx = hasStore ? 21 : 23
                nameLineH = nameFontPx + 2
            } else {
                nameLines = [l1, l2].filter { !$0.isEmpty }
                nameFontPx = 19
                nameLineH = 20
            }
        }
        let nameH = CGFloat(nameLines.count) * nameLineH

        let codeFontPx: CGFloat = (!hasStore && !hasName) ? 16 : 13
        let codeH = codeFontPx + 1

        // Auto-scaling bold price so unit never overflows
        var priceFontPx: CGFloat = (!hasStore || nameLines.count <= 1) ? 35 : 31
        if hasPrice {
            while priceFontPx > 16 && textWidth(trimmedPrice, font: UIFont.systemFont(ofSize: priceFontPx, weight: .black)) > maxTextW {
                priceFontPx -= 1
            }
        }
        let priceH: CGFloat = hasPrice ? (priceFontPx + 2) : 0

        let blockCount = (hasStore ? 1 : 0) + (nameLines.isEmpty ? 0 : 1) + 1 + 1 + (hasPrice ? 1 : 0)
        let gapTotal = max(CGFloat(2), CGFloat(blockCount - 1) * 2)
        let fixedTextH = storeH + nameH + codeH + priceH + gapTotal
        let barcodeH = max(CGFloat(24), usableH - fixedTextH)
        let stepGap: CGFloat = blockCount > 1
            ? max(1, floor((usableH - (storeH + nameH + barcodeH + codeH + priceH)) / CGFloat(blockCount - 1)))
            : 0

        var y = topPad

        if hasStore {
            let storeText = (storeName.isEmpty ? "CỬA HÀNG NAM HÙNG" : storeName).uppercased()
            drawCenteredText(storeText, font: UIFont.boldSystemFont(ofSize: storeFontPx), x: offsetX + 3, y: y, maxW: maxTextW)
            y += storeH + stepGap
        }

        if !nameLines.isEmpty {
            let font = UIFont.boldSystemFont(ofSize: nameFontPx)
            for ln in nameLines {
                drawCenteredText(ln, font: font, x: offsetX + 3, y: y, maxW: maxTextW)
                y += nameLineH
            }
            y += stepGap
        }

        // Draw crisp Code 128 barcode
        let cleanCode = sanitizeBarcodeText(lbl.codeVal)
        let bits = buildCode128Bits(cleanCode)
        let maxBarW = cellW - 8
        let intModW = floor(maxBarW / CGFloat(bits.count))
        let useInt = intModW >= 2 && (CGFloat(bits.count) * intModW >= maxBarW * 0.88)
        let modW = useInt ? intModW : (maxBarW / CGFloat(bits.count))
        let actualBarW = useInt ? (CGFloat(bits.count) * intModW) : maxBarW
        let barStartX = offsetX + floor((cellW - actualBarW) / 2)

        cg.setFillColor(UIColor.black.cgColor)
        var bi = 0
        while bi < bits.count {
            if bits[bi] {
                var run = 1
                while bi + run < bits.count && bits[bi + run] { run += 1 }
                let x0 = barStartX + round(CGFloat(bi) * modW)
                let x1 = barStartX + round(CGFloat(bi + run) * modW)
                cg.fill(CGRect(x: x0, y: y, width: max(1, x1 - x0), height: barcodeH))
                bi += run
            } else {
                bi += 1
            }
        }
        y += barcodeH + max(2, stepGap - 1)

        drawCenteredText(cleanCode, font: UIFont.boldSystemFont(ofSize: codeFontPx), x: offsetX + 3, y: y, maxW: maxTextW)
        y += codeH + stepGap

        if hasPrice {
            let finalY = min(y, cellH - botPad - priceFontPx)
            drawCenteredText(trimmedPrice, font: UIFont.systemFont(ofSize: priceFontPx, weight: .black), x: offsetX + 3, y: finalY, maxW: maxTextW)
        }
    }

    // MARK: - Manual Label Rendering (No-Wrap Auto-Shrink + Per-Char Scale — Cloned from manual-labels.js)

    static func renderManualRowImage(row: ManualLabelRow, scale: CGFloat = 1.0) -> UIImage {
        let w = CGFloat(rollW) * scale
        let h = CGFloat(rollH) * scale
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)
            drawManualCell(cg: cg, cell: row.left, offsetX: leftX)
            drawManualCell(cg: cg, cell: row.right, offsetX: rightX)
            cg.restoreGState()
        }
    }

    static func renderManualRowTSPLBase64(row: ManualLabelRow) -> String {
        let img = renderManualRowImage(row: row, scale: 1.0)
        return imageToTSPLBase64(img)
    }

    private struct MeasuredCharItem {
        let ch: String
        let fontPx: CGFloat
        let width: CGFloat
    }

    private struct MeasuredLine {
        let width: CGFloat
        let maxFontPx: CGFloat
        let lineH: CGFloat
        let items: [MeasuredCharItem]
    }

    private static func drawManualCell(cg: CGContext, cell: ManualLabelCell, offsetX: CGFloat) {
        cg.saveGState()
        defer { cg.restoreGState() }

        if cell.invert {
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(x: offsetX + 4, y: 4, width: cellW - 8, height: cellH - 8))
        }
        if cell.border {
            cg.setStrokeColor((cell.invert ? UIColor.white : UIColor.black).cgColor)
            cg.setLineWidth(3)
            cg.stroke(CGRect(x: offsetX + 5, y: 5, width: cellW - 10, height: cellH - 10))
        }

        let raw = cell.text.replacingOccurrences(of: "\r", with: "")
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let displayStr = cell.uppercase ? raw.uppercased() : raw
        let chars = Array(displayStr)
        var rawLines: [[(String, Double)]] = [[]]
        for i in 0..<chars.count {
            if chars[i] == "\n" {
                rawLines.append([])
            } else {
                let sc = (i < cell.charScales.count && cell.charScales[i] >= 0.4 && cell.charScales[i] <= 3.5)
                    ? cell.charScales[i] : 1.0
                rawLines[rawLines.count - 1].append((String(chars[i]), sc))
            }
        }

        let padX: CGFloat = (cell.border || cell.invert) ? 14 : 8
        let padY: CGFloat = (cell.border || cell.invert) ? 12 : 8
        let boxW = cellW - padX * 2
        let boxH = cellH - padY * 2
        let weight: UIFont.Weight = cell.bold ? .black : .semibold

        func measureLine(_ ln: [(String, Double)], basePx: CGFloat) -> MeasuredLine {
            if ln.isEmpty {
                let emptyH = max(8, round(basePx * 0.8))
                return MeasuredLine(width: 0, maxFontPx: emptyH, lineH: round(emptyH * 1.1), items: [])
            }
            var totalW: CGFloat = 0
            var maxPx: CGFloat = 0
            var items: [MeasuredCharItem] = []
            for (ch, sc) in ln {
                let fpx = max(6, round(basePx * CGFloat(sc) * 10) / 10)
                let font = UIFont.systemFont(ofSize: fpx, weight: weight)
                let w = textWidth(ch, font: font)
                totalW += w
                if fpx > maxPx { maxPx = fpx }
                items.append(MeasuredCharItem(ch: ch, fontPx: fpx, width: w))
            }
            return MeasuredLine(width: totalW, maxFontPx: maxPx, lineH: round(maxPx * 1.14), items: items)
        }

        // Binary search largest basePx in [6...140] where EVERY line fits width <= boxW and total height <= boxH
        var lo = 6
        var hi = 140
        var bestLines: [MeasuredLine] = []
        var bestTotalH: CGFloat = 0

        while lo <= hi {
            let mid = (lo + hi) / 2
            var ok = true
            var totH: CGFloat = 0
            var measured: [MeasuredLine] = []
            for ln in rawLines {
                let m = measureLine(ln, basePx: CGFloat(mid))
                if m.width > boxW { ok = false; break }
                totH += m.lineH
                if totH > boxH { ok = false; break }
                measured.append(m)
            }
            if ok {
                bestLines = measured
                bestTotalH = totH
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }

        if bestLines.isEmpty {
            bestLines = rawLines.map { measureLine($0, basePx: 6) }
            bestTotalH = bestLines.reduce(0) { $0 + $1.lineH }
        }

        let fgColor: UIColor = cell.invert ? .white : .black
        var curY = (cellH - bestTotalH) / 2

        for line in bestLines {
            let hCompress: CGFloat = (line.width > boxW && line.width > 0) ? (boxW / line.width) : 1.0
            let finalW = line.width * hCompress
            var startX: CGFloat
            if cell.align == "left" {
                startX = offsetX + padX
            } else if cell.align == "right" {
                startX = offsetX + cellW - padX - finalW
            } else {
                startX = offsetX + (cellW - finalW) / 2
            }

            // Align characters along bottom baseline inside line box
            let lineBottomY = curY + line.lineH * 0.88
            var x = startX
            for item in line.items {
                let font = UIFont.systemFont(ofSize: item.fontPx, weight: weight)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: fgColor
                ]
                let drawY = lineBottomY - font.ascender
                cg.saveGState()
                if hCompress < 0.999 {
                    cg.translateBy(x: x, y: drawY)
                    cg.scaleBy(x: hCompress, y: 1.0)
                    (item.ch as NSString).draw(at: .zero, withAttributes: attrs)
                } else {
                    (item.ch as NSString).draw(at: CGPoint(x: x, y: drawY), withAttributes: attrs)
                }
                cg.restoreGState()
                x += item.width * hCompress
            }
            curY += line.lineH
        }
    }

    // MARK: - 1-Bit TSPL Bitmap Packing (592x176 -> 13,024 bytes Base64)

    static func imageToTSPLBase64(_ image: UIImage) -> String {
        let w = rollW
        let h = rollH
        let bytesPerRowRGBA = w * 4
        var rgba = [UInt8](repeating: 255, count: bytesPerRowRGBA * h)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        if let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRowRGBA,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let cgImg = image.cgImage {
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }

        let bytesPerRowTSPL = w / 8 // 74
        var out = Data(count: bytesPerRowTSPL * h)
        out.withUnsafeMutableBytes { rawBuf in
            let dst = rawBuf.bindMemory(to: UInt8.self)
            // TSPL BITMAP: 0 = print black dot, 1 = white (no dot)
            for row in 0..<h {
                for bx in 0..<bytesPerRowTSPL {
                    var byteVal: UInt8 = 0
                    for bit in 0..<8 {
                        let px = bx * 8 + bit
                        let idx = (row * w + px) * 4
                        let r = Double(rgba[idx])
                        let g = Double(rgba[idx + 1])
                        let b = Double(rgba[idx + 2])
                        let lum = 0.299 * r + 0.587 * g + 0.114 * b
                        if lum >= 150.0 {
                            byteVal |= (1 << (7 - bit))
                        }
                    }
                    dst[row * bytesPerRowTSPL + bx] = byteVal
                }
            }
        }
        return out.base64EncodedString()
    }

    // MARK: - Text Drawing Helpers

    private static func textWidth(_ text: String, font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func drawCenteredText(_ text: String, font: UIFont, x: CGFloat, y: CGFloat, maxW: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.black
        ]
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        guard size.width > 0 else { return }
        if size.width <= maxW {
            let drawX = x + (maxW - size.width) / 2
            ns.draw(at: CGPoint(x: drawX, y: y), withAttributes: attrs)
        } else {
            // Horizontally compress cleanly to stay inside 35mm cell without overflowing
            let ratio = maxW / size.width
            if let cg = UIGraphicsGetCurrentContext() {
                cg.saveGState()
                cg.translateBy(x: x, y: y)
                cg.scaleBy(x: ratio, y: 1.0)
                ns.draw(at: .zero, withAttributes: attrs)
                cg.restoreGState()
            }
        }
    }
}
