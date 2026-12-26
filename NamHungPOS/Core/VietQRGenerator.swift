import Foundation
import CoreImage
import UIKit

// MARK: - Native Offline EMVCo NAPAS 247 VietQR Generator (Editable Pre-Filled Amount — Tag 01 = "11")

enum VietQRGenerator {

    private static func emvTlv(_ id: String, _ value: String) -> String {
        guard !value.isEmpty else { return "" }
        let lenStr = String(format: "%02d", value.utf8.count)
        return "\(id)\(lenStr)\(value)"
    }

    private static func crc16CcittFalse(_ input: String) -> String {
        var crc: UInt16 = 0xFFFF
        for byte in input.utf8 {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return String(format: "%04X", crc)
    }

    /// Builds a valid NAPAS 247 VietQR EMVCo string.
    /// Uses Tag 01 = "11" (Static/Editable) WITH Tag 54 = amount so banking apps pre-fill the exact amount
    /// while STILL allowing the customer to freely edit the transfer amount!
    static func buildPayload(
        bankBin: String,
        accountNo: String,
        amount: Double,
        memo: String = ""
    ) -> String {
        let cleanBin = bankBin.filter { $0.isNumber }
        let effectiveBin = cleanBin
        guard !effectiveBin.isEmpty else { return "" }
        let cleanAcct = accountNo.filter { $0.isLetter || $0.isNumber }
        guard !cleanAcct.isEmpty else { return "" }

        let amtInt = max(0, Int(amount.rounded()))
        let rawMemo = NHFormat.normalizeVN(memo)
            .uppercased()
            .map { ch -> Character in
                (ch.isASCII && (ch.isLetter || ch.isNumber || ch == " " || ch == "." || ch == "-")) ? ch : " "
            }
        let cleanMemo = String(String(rawMemo)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .prefix(25))

        let beneficiary = emvTlv("00", effectiveBin) + emvTlv("01", cleanAcct)
        let napasMerchant = emvTlv("00", "A000000727") + emvTlv("01", beneficiary) + emvTlv("02", "QRIBFTTA")

        var body = ""
        body += emvTlv("00", "01")
        // Tag 01 = "11" allows customer to edit the pre-filled amount on Vietnamese banking apps!
        body += emvTlv("01", "11")
        body += emvTlv("38", napasMerchant)
        body += emvTlv("53", "704")
        if amtInt > 0 {
            body += emvTlv("54", String(amtInt))
        }
        body += emvTlv("58", "VN")
        if !cleanMemo.isEmpty {
            body += emvTlv("62", emvTlv("08", cleanMemo))
        }
        body += "6304"
        return body + crc16CcittFalse(body)
    }

    /// Generates a razor-sharp crisp black-on-white VietQR UIImage offline in < 2ms.
    static func qrUIImage(
        settings: StoreSettings,
        amount: Double,
        memo: String = "",
        pixelSize: CGFloat = 280
    ) -> UIImage? {
        let bin = (settings.bank_bin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = (settings.bank_account ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = buildPayload(bankBin: bin, accountNo: acc, amount: amount, memo: memo)
        guard !payload.isEmpty, let data = payload.data(using: .utf8) else { return nil }

        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let quietPadding: CGFloat = 12
        let qrSide = max(120, pixelSize - quietPadding * 2)
        let scaleX = qrSide / max(1, output.extent.size.width)
        let scaleY = qrSide / max(1, output.extent.size.height)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let context = CIContext(options: nil)
        guard let cgImg = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixelSize, height: pixelSize), format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
            ctx.cgContext.interpolationQuality = .none
            let drawRect = CGRect(x: quietPadding, y: quietPadding, width: qrSide, height: qrSide)
            UIImage(cgImage: cgImg).draw(in: drawRect)
        }
    }

    /// Returns inline Base64 data:image/png;base64,... string for guaranteed zero-network rendering in WKWebView, PNG Snapshot & AirPrint!
    static func qrDataURL(
        settings: StoreSettings,
        amount: Double,
        memo: String = ""
    ) -> String {
        guard let img = qrUIImage(settings: settings, amount: amount, memo: memo, pixelSize: 280),
              let png = img.pngData() else {
            return ""
        }
        return "data:image/png;base64,\(png.base64EncodedString())"
    }

    /// Renders a clean, high-resolution shareable/copyable VietQR card image (720px wide)
    /// with pre-filled editable amount (Tag 01 = "11") and NO locked memo (memo = "").
    static func qrCardUIImage(
        settings: StoreSettings,
        amount: Double
    ) -> UIImage? {
        let cleanAmt = max(0, amount.rounded())
        guard let qrImg = qrUIImage(settings: settings, amount: cleanAmt, memo: "", pixelSize: 520) else {
            return nil
        }

        let cardW: CGFloat = 720
        let hasAmount = cleanAmt > 0
        let cardH: CGFloat = hasAmount ? 868 : 776

        let storeName = ((settings.store_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)).isEmpty
            ? "CỬA HÀNG NAM HÙNG"
            : (settings.store_name ?? "CỬA HÀNG NAM HÙNG").trimmingCharacters(in: .whitespacesAndNewlines)
        let bankLine = [settings.bank_short_name ?? "", settings.bank_account ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let ownerLine = (settings.bank_owner ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: cardW, height: cardH), format: format)

        return renderer.image { ctx in
            let cg = ctx.cgContext

            // Crisp white background + subtle outer border
            UIColor.white.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: cardW, height: cardH))

            let borderPath = UIBezierPath(roundedRect: CGRect(x: 14, y: 14, width: cardW - 28, height: cardH - 28), cornerRadius: 24)
            UIColor(red: 0.85, green: 0.88, blue: 0.92, alpha: 1.0).setStroke()
            borderPath.lineWidth = 3
            borderPath.stroke()

            let centerPara = NSMutableParagraphStyle()
            centerPara.alignment = .center
            centerPara.lineBreakMode = .byWordWrapping

            // Store title
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .heavy),
                .foregroundColor: UIColor(red: 0.0, green: 0.184, blue: 0.529, alpha: 1.0),
                .paragraphStyle: centerPara
            ]
            (storeName as NSString).draw(in: CGRect(x: 36, y: 38, width: cardW - 72, height: 42), withAttributes: titleAttrs)

            // Subtitle
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                .foregroundColor: UIColor(red: 0.35, green: 0.40, blue: 0.48, alpha: 1.0),
                .paragraphStyle: centerPara
            ]
            ("QUÉT MÃ VIETQR CHUYỂN KHOẢN" as NSString).draw(in: CGRect(x: 36, y: 82, width: cardW - 72, height: 28), withAttributes: subAttrs)

            // Sharp QR Code Box
            let qrSize: CGFloat = 490
            let qrRect = CGRect(x: (cardW - qrSize) / 2, y: 124, width: qrSize, height: qrSize)
            let qrFrame = UIBezierPath(roundedRect: qrRect.insetBy(dx: -8, dy: -8), cornerRadius: 18)
            UIColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1.0).setStroke()
            qrFrame.lineWidth = 2
            qrFrame.stroke()

            cg.interpolationQuality = .none
            qrImg.draw(in: qrRect)

            // Bank & Account Line
            let bankAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 30, weight: .heavy),
                .foregroundColor: UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1.0),
                .paragraphStyle: centerPara
            ]
            (bankLine as NSString).draw(in: CGRect(x: 32, y: 636, width: cardW - 64, height: 40), withAttributes: bankAttrs)

            // Owner Name
            if !ownerLine.isEmpty {
                let ownerAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                    .foregroundColor: UIColor(red: 0.32, green: 0.37, blue: 0.44, alpha: 1.0),
                    .paragraphStyle: centerPara
                ]
                (ownerLine as NSString).draw(in: CGRect(x: 36, y: 680, width: cardW - 72, height: 56), withAttributes: ownerAttrs)
            }

            // Pre-filled Amount Pill (Editable by Customer)
            if hasAmount {
                let pillRect = CGRect(x: 56, y: 754, width: cardW - 112, height: 74)
                let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: 16)
                UIColor(red: 0.94, green: 0.98, blue: 0.95, alpha: 1.0).setFill()
                pillPath.fill()
                UIColor(red: 0.08, green: 0.50, blue: 0.24, alpha: 0.35).setStroke()
                pillPath.lineWidth = 2
                pillPath.stroke()

                let amtAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 32, weight: .heavy),
                    .foregroundColor: UIColor(red: 0.08, green: 0.50, blue: 0.24, alpha: 1.0),
                    .paragraphStyle: centerPara
                ]
                let amtStr = "Số tiền: \(NHFormat.moneyVND(cleanAmt))"
                (amtStr as NSString).draw(in: CGRect(x: 64, y: 772, width: cardW - 128, height: 42), withAttributes: amtAttrs)
            }
        }
    }
}

// MARK: - Inline Base64 Logo Cache (Bundled Fallback + Live Server Sync)

final class ReceiptLogoCache {
    static let shared = ReceiptLogoCache()
    private init() {}

    private var cachedServerLogoDataURL: String?
    private var cachedServerLogoPath: String?
    private lazy var bundledLogoDataURL: String = {
        if let url = Bundle.main.url(forResource: "namhung-logo", withExtension: "png") {
            // Re-encode via UIImage.pngData() so Xcode's Apple CgBI PNG compression is converted to standard PNG (compatible with Edge/Chromium remote print!)
            if let img = UIImage(contentsOfFile: url.path),
               let stdPng = img.pngData() {
                return "data:image/png;base64,\(stdPng.base64EncodedString())"
            }
            if let data = try? Data(contentsOf: url) {
                return "data:image/png;base64,\(data.base64EncodedString())"
            }
        }
        return ""
    }()

    /// Synchronously returns an inline Base64 data URL (server logo if prefetched, otherwise bundled namhung-logo.png).
    func logoDataURL(for settings: StoreSettings) -> String {
        if let serverData = cachedServerLogoDataURL, !serverData.isEmpty {
            return serverData
        }
        if !bundledLogoDataURL.isEmpty {
            return bundledLogoDataURL
        }
        return APIClient.shared.resolvedImageURL(settings.logo_url ?? "/namhung-logo.png")?.absoluteString ?? ""
    }

    /// Prefetches the live store logo through APIClient (which trusts private LAN HTTPS) and caches as inline Base64.
    func prefetchIfNeeded(logoPath rawPath: String?) async {
        let path = (rawPath ?? "/namhung-logo.png").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return }
        if cachedServerLogoPath == path, cachedServerLogoDataURL != nil { return }
        if path.hasPrefix("data:image/") {
            cachedServerLogoPath = path
            cachedServerLogoDataURL = path
            return
        }
        if path.hasPrefix("/") {
            if let data = try? await APIClient.shared.requestRaw(path, method: "GET"), data.count > 100 {
                let lower = path.lowercased()
                let mime = lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") ? "image/jpeg" : "image/png"
                cachedServerLogoPath = path
                cachedServerLogoDataURL = "data:\(mime);base64,\(data.base64EncodedString())"
            }
        }
    }
}
