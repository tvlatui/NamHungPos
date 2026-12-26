import Foundation

/// Generates 100% web-identical Invoice (Templates A, B, C, D) and Return/Exchange Receipt HTML
enum ReceiptHTMLBuilder {

    static func templateTitle(_ code: String) -> String {
        switch code {
        case "B": return "Mẫu B (K80 nhiệt)"
        case "C": return "Mẫu C (Có chiết khấu)"
        case "D": return "Mẫu D (Gọn không logo)"
        default: return "Mẫu A (A5/A4 Chuẩn)"
        }
    }

    static func templateSubtitle(_ code: String) -> String {
        switch code {
        case "B": return "Khổ giấy nhiệt K80 (80mm), phù hợp máy in bill quầy."
        case "C": return "Khổ A5/A4 hiển thị đủ cột CK 1, CK 2 và Giá sau CK."
        case "D": return "Khổ A5/A4 tối giản không logo/QR, tiết kiệm giấy."
        default: return "Khổ A5/A4 mặc định đầy đủ Logo, QR, bảng hàng & công nợ."
        }
    }

    // MARK: - Vietnamese Amount in Words (docSoThanhChu)

    static func amountInWords(_ value: Double) -> String {
        let num = Int64(abs(value).rounded())
        if num == 0 { return "Không đồng" }
        let digits = ["không", "một", "hai", "ba", "bốn", "năm", "sáu", "bảy", "tám", "chín"]
        let scales = ["", " nghìn", " triệu", " tỷ", " nghìn tỷ"]

        func readThree(_ n: Int, full: Bool) -> String {
            let h = n / 100
            let t = (n % 100) / 10
            let u = n % 10
            var parts: [String] = []
            if h > 0 || full {
                parts.append("\(digits[h]) trăm")
            }
            if t == 0 {
                if u > 0 && (h > 0 || full) {
                    parts.append("lẻ \(digits[u])")
                } else if u > 0 {
                    parts.append(digits[u])
                }
            } else if t == 1 {
                parts.append("mười")
                if u == 5 { parts.append("lăm") }
                else if u > 0 { parts.append(digits[u]) }
            } else {
                parts.append("\(digits[t]) mươi")
                if u == 1 { parts.append("mốt") }
                else if u == 4 { parts.append("tư") }
                else if u == 5 { parts.append("lăm") }
                else if u > 0 { parts.append(digits[u]) }
            }
            return parts.joined(separator: " ")
        }

        var groups: [Int] = []
        var rem = num
        while rem > 0 {
            groups.append(Int(rem % 1000))
            rem /= 1000
        }
        var chunks: [String] = []
        for idx in stride(from: groups.count - 1, through: 0, by: -1) {
            let g = groups[idx]
            if g == 0 { continue }
            let needFull = idx < groups.count - 1
            let text = readThree(g, full: needFull)
            let scale = idx < scales.count ? scales[idx] : ""
            chunks.append(text + scale)
        }
        let joined = chunks.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = joined.first else { return "Không đồng" }
        return "\(String(first).uppercased())\(joined.dropFirst()) đồng chẵn"
    }

    // MARK: - Build Sales Invoice HTML (Templates A / B / C / D)

    static func buildInvoiceHTML(
        invoice: Invoice,
        settings: StoreSettings,
        templateCode: String = "A",
        isDraft: Bool = false,
        qrMemo: String = ""
    ) -> String {
        let code = invoice.code.isEmpty ? "TẠM TÍNH" : invoice.code
        let isQuotation = (invoice.status ?? "").lowercased().contains("báo giá") || code.uppercased().contains("BÁO GIÁ")
        let created = NHFormat.formatDateTimeVN(invoice.created_at)
        let customerName = (invoice.customer_name ?? "").isEmpty ? "Khách lẻ" : (invoice.customer_name ?? "Khách lẻ")
        let customerPhone = invoice.customer_phone ?? ""
        let customerAddress = invoice.customer_address ?? ""
        let items = invoice.items ?? []

        let totalQty = items.reduce(0.0) { $0 + $1.qty }
        let subtotal = (invoice.subtotal ?? invoice.total_payable).rounded()
        let discount = (invoice.discount ?? 0).rounded()
        let surcharge = (invoice.surcharge ?? 0).rounded()
        let totalPayable = invoice.total_payable.rounded()
        let rawPaid = (invoice.amount_paid ?? totalPayable).rounded()
        let changeAmount = max(0, (invoice.change_amount ?? max(0, rawPaid - totalPayable)).rounded())
        let effectivePaid = min(totalPayable, max(0, rawPaid - changeAmount))
        let oldDebt = (invoice.old_debt ?? 0).rounded()
        let debtAdded = (invoice.debt_added ?? max(0, totalPayable - effectivePaid)).rounded()
        let newDebt = (invoice.new_debt ?? (oldDebt + debtAdded)).rounded()
        let words = amountInWords(totalPayable)
        let note = invoice.note ?? ""

        let storeName = esc((settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (settings.store_name ?? ""))
        let storeAddr = esc(settings.address ?? "")
        let storePhone = esc(settings.phone ?? "")
        let logoSrc = ReceiptLogoCache.shared.logoDataURL(for: settings)
        // Rule: Auto-fill total debt (newDebt) if customer has debt > 0; otherwise fill invoice totalPayable (unless negative credit balance).
        // Uses editable VietQR (Tag 01 = "11", Tag 62 omitted unless custom qrMemo typed) so customers can freely edit BOTH amount & transfer message!
        let qrAmount: Double = newDebt > 0 ? newDebt : (newDebt == 0 ? totalPayable : 0)
        let qrSrc = VietQRGenerator.qrDataURL(settings: settings, amount: qrAmount, memo: qrMemo)
        let fallbackBank = [settings.bank_short_name ?? "", settings.bank_account ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ": ")
        let fallbackOwner = (settings.bank_owner ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackInfo = [fallbackBank, fallbackOwner].filter { !$0.isEmpty }.joined(separator: "\n")
        let bankLines = esc((settings.bank_info ?? "").isEmpty ? fallbackInfo : (settings.bank_info ?? ""))
            .replacingOccurrences(of: "\n", with: "<br/>")

        let logoHtml = logoSrc.isEmpty ? "" : "<img src=\"\(logoSrc)\" alt=\"Logo\" style=\"width:auto;max-width:100px;max-height:92px;object-fit:contain;display:block;margin:0 auto;\" />"
        let qrBoxHtml = """
        <div style="text-align:center;border:1px solid #000;padding:4px;border-radius:4px;display:inline-block;max-width:100%;box-sizing:border-box;background:#fff;">
          \(qrSrc.isEmpty ? "" : "<img src=\"\(qrSrc)\" alt=\"VietQR\" style=\"width:92px;max-width:100%;height:92px;object-fit:contain;display:block;margin:0 auto 2px;border-radius:2px;\" />")
          <div style="font-size:8px;line-height:1.22;font-weight:700;color:#000;word-break:break-word;">\(bankLines)</div>
        </div>
        """

        let bodyContent: String
        if templateCode == "B" {
            let itemRows = items.enumerated().map { idx, it -> String in
                let netPrice = max(0, it.unit_price - (it.discount ?? 0) - (it.discount2 ?? 0))
                let notePart = (it.note ?? "").isEmpty ? "" : " — <i>\(esc(it.note ?? ""))</i>"
                return """
                <tr><td colspan="3" style="padding-top:5px;font-weight:500;"><b>\(idx + 1).</b> \(esc(it.product_name)) (\(esc(it.unit ?? "Cái")))\(notePart)</td></tr>
                <tr style="border-bottom:1px dashed #000;">
                  <td style="padding-bottom:4px;">\(NHFormat.money(netPrice))</td>
                  <td style="text-align:center;padding-bottom:4px;">\(NHFormat.qty(it.qty))</td>
                  <td style="text-align:right;padding-bottom:4px;">\(NHFormat.money(it.line_total))</td>
                </tr>
                """
            }.joined()

            bodyContent = """
            <div style="width:310px;margin:0 auto;padding:12px 10px;font-size:12px;color:#000;background:#fff;border:1px dashed #94a3b8;">
              <div style="text-align:center;border-bottom:1px dashed #000;padding-bottom:8px;margin-bottom:8px;">
                <div style="margin-bottom:4px;">\(logoHtml)</div>
                <div style="font-weight:800;font-size:15px;">\(storeName)</div>
                <div style="font-size:11px;margin-top:2px;">ĐC: \(storeAddr)</div>
                <div style="font-size:11px;">ĐT: \(storePhone)</div>
              </div>
              <div style="text-align:center;margin-bottom:8px;">
                <div style="font-weight:800;font-size:14px;">\(isQuotation ? "BẢNG BÁO GIÁ" : (isDraft ? "HÓA ĐƠN TẠM TÍNH" : "HÓA ĐƠN BÁN HÀNG"))</div>
                <div style="font-size:11px;">Số HĐ: <b>\(esc(code))</b> • \(esc(created))</div>
              </div>
              <div style="margin-bottom:8px;font-size:11.5px;border-bottom:1px dashed #000;padding-bottom:6px;">
                <div><strong>Khách hàng:</strong> \(esc(customerName))</div>
                \(customerPhone.isEmpty ? "" : "<div><strong>SĐT:</strong> \(esc(customerPhone))</div>")
                \(customerAddress.isEmpty ? "" : "<div><strong>Địa chỉ:</strong> \(esc(customerAddress))</div>")
              </div>
              <table style="width:100%;border-collapse:collapse;font-size:11.5px;margin-bottom:8px;">
                <thead>
                  <tr style="border-bottom:1px solid #000;font-weight:700;">
                    <td style="padding:4px 0;">Tên hàng / Đơn giá</td>
                    <td style="text-align:center;padding:4px 0;">SL</td>
                    <td style="text-align:right;padding:4px 0;">Thành tiền</td>
                  </tr>
                </thead>
                <tbody>\(itemRows)</tbody>
              </table>
              <table style="width:100%;border-collapse:collapse;font-size:12px;margin-bottom:6px;font-weight:800;">
                <tr><td>Tổng tiền hàng (\(NHFormat.qty(totalQty)) món):</td><td style="text-align:right;">\(NHFormat.money(subtotal))</td></tr>
                \(discount > 0 ? "<tr><td>Giảm giá HĐ:</td><td style=\"text-align:right;\">-\(NHFormat.money(discount))</td></tr>" : "")
                \(surcharge > 0 ? "<tr><td>Phụ phí:</td><td style=\"text-align:right;\">+\(NHFormat.money(surcharge))</td></tr>" : "")
                <tr style="font-size:13.5px;border-top:1px solid #000;"><td style="padding-top:4px;">KHÁCH CẦN TRẢ:</td><td style="text-align:right;padding-top:4px;">\(NHFormat.money(totalPayable))</td></tr>
                <tr><td>Đã thanh toán:</td><td style="text-align:right;">\(NHFormat.money(effectivePaid))</td></tr>
                \(changeAmount > 0 ? "<tr><td>Tiền thừa trả khách:</td><td style=\"text-align:right;\">\(NHFormat.money(changeAmount))</td></tr>" : "")
                <tr><td>Nợ Cũ:</td><td style="text-align:right;">\(NHFormat.money(oldDebt))</td></tr>
                <tr><td>Nợ Mới:</td><td style="text-align:right;">\(NHFormat.money(newDebt))</td></tr>
              </table>
              \(note.isEmpty ? "" : "<div style=\"font-size:11px;margin-bottom:6px;border-top:1px dashed #ccc;padding-top:4px;\"><strong>Ghi chú:</strong> \(esc(note))</div>")
              <div style="text-align:center;font-style:italic;font-size:11px;margin-bottom:8px;">(\(esc(words)))</div>
              <div style="text-align:center;margin-bottom:6px;">\(qrBoxHtml)</div>
              <div style="text-align:center;font-weight:700;font-size:12px;">Cảm ơn và hẹn gặp lại quý khách!</div>
            </div>
            """
        } else if templateCode == "C" {
            let itemRows = items.enumerated().map { idx, it -> String in
                let d1 = it.discount ?? 0
                let d2 = it.discount2 ?? 0
                let after = max(0, it.unit_price - d1 - d2)
                return """
                <tr>
                  <td style="border:1px solid #000;padding:4px 2px;text-align:center;font-weight:800;">\(idx + 1)</td>
                  <td style="border:1px solid #000;padding:4px;word-break:break-word;">\(esc(it.product_name))</td>
                  <td style="border:1px solid #000;padding:4px 2px;text-align:center;">\(esc(it.unit ?? "Cái"))</td>
                  <td style="border:1px solid #000;padding:4px 2px;text-align:center;">\(NHFormat.qty(it.qty))</td>
                  <td style="border:1px solid #000;padding:4px 3px;text-align:right;">\(NHFormat.money(it.unit_price))</td>
                  <td style="border:1px solid #000;padding:4px 2px;text-align:center;">\(d1 > 0 ? NHFormat.money(d1) : "—")</td>
                  <td style="border:1px solid #000;padding:4px 2px;text-align:center;">\(d2 > 0 ? NHFormat.money(d2) : "—")</td>
                  <td style="border:1px solid #000;padding:4px 3px;text-align:right;">\(NHFormat.money(after))</td>
                  <td style="border:1px solid #000;padding:4px 4px;text-align:right;font-weight:700;">\(NHFormat.money(it.line_total))</td>
                </tr>
                """
            }.joined()

            bodyContent = """
            <div style="padding:10px;background:#fff;color:#000;">
              \(headerTable(logoHtml: logoHtml, storeName: storeName, storeAddr: storeAddr, storePhone: storePhone, created: created, code: code, qrBoxHtml: qrBoxHtml))
              <div style="text-align:center;font-size:15.5px;font-weight:800;margin:6px 0 8px;">\(isQuotation ? "BẢNG BÁO GIÁ (CÓ CHIẾT KHẤU)" : (isDraft ? "PHIẾU TẠM TÍNH (CÓ CHIẾT KHẤU)" : "HÓA ĐƠN BÁN HÀNG (CÓ CHIẾT KHẤU)"))</div>
              \(customerInfoTable(name: customerName, phone: customerPhone, address: customerAddress))
              <table style="width:100%;table-layout:fixed;border-collapse:collapse;border:1px solid #000;font-size:11px;">
                <thead>
                  <tr style="background:#eef2f6;font-weight:800;">
                    <th style="border:1px solid #000;padding:4px 2px;width:5%;">STT</th>
                    <th style="border:1px solid #000;padding:4px;text-align:left;width:27%;">Tên Hàng</th>
                    <th style="border:1px solid #000;padding:4px 2px;width:7%;">ĐVT</th>
                    <th style="border:1px solid #000;padding:4px 2px;width:6%;">SL</th>
                    <th style="border:1px solid #000;padding:4px 3px;text-align:right;width:11%;">Đơn giá</th>
                    <th style="border:1px solid #000;padding:4px 2px;width:9%;">CK</th>
                    <th style="border:1px solid #000;padding:4px 2px;width:8%;">CK 2</th>
                    <th style="border:1px solid #000;padding:4px 3px;text-align:right;width:12%;">Sau CK</th>
                    <th style="border:1px solid #000;padding:4px 4px;text-align:right;width:15%;">Thành tiền</th>
                  </tr>
                </thead>
                <tbody>\(itemRows)</tbody>
              </table>
              \(a5SummaryFooter(totalQty: totalQty, subtotal: subtotal, discount: discount, surcharge: surcharge, totalPayable: totalPayable, effectivePaid: effectivePaid, oldDebt: oldDebt, newDebt: newDebt, note: note, words: words, changeAmount: changeAmount, rawPaid: rawPaid))
              <div style="text-align:center;font-weight:700;font-size:13px;margin-top:10px;">Cảm ơn quý khách đã ủng hộ cửa hàng!</div>
            </div>
            """
        } else {
            // Template A (Default A5-A4) & Template D (Compact without Logo/QR)
            let isD = templateCode == "D"
            let itemRows = items.enumerated().map { idx, it -> String in
                let netPrice = max(0, it.unit_price - (it.discount ?? 0) - (it.discount2 ?? 0))
                return """
                <tr>
                  <td style="border:1px solid #000;padding:5px 3px;text-align:center;font-weight:800;">\(idx + 1)</td>
                  <td style="border:1px solid #000;padding:5px;word-break:break-word;line-height:1.32;">\(esc(it.product_name))</td>
                  <td style="border:1px solid #000;padding:5px 3px;text-align:center;">\(NHFormat.qty(it.qty))</td>
                  <td style="border:1px solid #000;padding:5px 3px;text-align:center;">\(esc(it.unit ?? "Cái"))</td>
                  <td style="border:1px solid #000;padding:5px 4px;text-align:right;">\(NHFormat.money(netPrice))</td>
                  <td style="border:1px solid #000;padding:5px 4px;text-align:right;font-weight:700;">\(NHFormat.money(it.line_total))</td>
                  <td style="border:1px solid #000;padding:5px 4px;word-break:break-word;">\(esc(it.note ?? ""))</td>
                </tr>
                """
            }.joined()

            bodyContent = """
            <div style="padding:10px;background:#fff;color:#000;">
              \(isD ? "" : headerTable(logoHtml: logoHtml, storeName: storeName, storeAddr: storeAddr, storePhone: storePhone, created: created, code: code, qrBoxHtml: qrBoxHtml))
              <div style="text-align:center;font-size:16px;font-weight:800;margin:\(isD ? "2px" : "6px") 0 \(isD ? "4px" : "8px");">
                \(isQuotation ? "BẢNG BÁO GIÁ" : (isD ? (isDraft ? "PHIẾU TẠM TÍNH" : "PHIẾU BÁN HÀNG") : (isDraft ? "PHIẾU TẠM TÍNH" : "PHIẾU GIAO HÀNG")))
              </div>
              \(isD ? "<div style=\"text-align:center;font-size:12px;margin-bottom:6px;\">\(esc(created)) &nbsp;•&nbsp; <strong>Số: \(esc(code))</strong></div>" : "")
              \(customerInfoTable(name: customerName, phone: customerPhone, address: customerAddress))
              <table style="width:100%;table-layout:fixed;border-collapse:collapse;border:1px solid #000;font-size:12px;">
                <thead>
                  <tr style="background:#eef2f6;font-weight:800;">
                    <th style="border:1px solid #000;padding:5px 3px;width:6%;">STT</th>
                    <th style="border:1px solid #000;padding:5px;text-align:left;width:41%;">Tên Hàng</th>
                    <th style="border:1px solid #000;padding:5px 3px;width:7%;">SL</th>
                    <th style="border:1px solid #000;padding:5px 3px;width:8%;">ĐVT</th>
                    <th style="border:1px solid #000;padding:5px 4px;text-align:right;width:13%;">Đơn giá</th>
                    <th style="border:1px solid #000;padding:5px 4px;text-align:right;width:15%;">Thành tiền</th>
                    <th style="border:1px solid #000;padding:5px 4px;text-align:left;width:10%;">Ghi chú</th>
                  </tr>
                </thead>
                <tbody>\(itemRows)</tbody>
              </table>
              \(a5SummaryFooter(totalQty: totalQty, subtotal: subtotal, discount: discount, surcharge: surcharge, totalPayable: totalPayable, effectivePaid: effectivePaid, oldDebt: oldDebt, newDebt: newDebt, note: note, words: words, changeAmount: changeAmount, rawPaid: rawPaid))
              \(isD ? "" : "<div style=\"text-align:center;font-weight:700;font-size:14px;margin-top:10px;\">Cảm ơn quý khách đã ủng hộ cửa hàng!</div>")
            </div>
            """
        }

        return wrapHTMLDocument(bodyContent, isK80: templateCode == "B")
    }

    // MARK: - Build Return / Exchange Receipt HTML (Cloned from buildReturnReceiptHtml)

    static func buildReturnReceiptHTML(ret: ReturnInvoice, settings: StoreSettings, qrMemo: String = "") -> String {
        let items = ret.items ?? []
        let buyMore = ret.buy_more_items ?? []
        let isExchange = !buyMore.isEmpty || (ret.doc_type ?? "").contains("Đổi")
        let totalReturn = (ret.total_return ?? 0).rounded()
        let totalBuyMore = (ret.total_buy_more ?? 0).rounded()
        let netAmount = totalBuyMore - totalReturn
        let oldDebt = (ret.old_debt ?? 0).rounded()
        let newDebt = (ret.new_debt ?? 0).rounded()
        let cashRefund = (ret.cash_refund ?? 0).rounded()
        let paidExtra = (ret.paid_extra ?? max(0, netAmount - max(0, newDebt - oldDebt))).rounded()
        let words = amountInWords(abs(netAmount))

        let storeName = esc((settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (settings.store_name ?? ""))
        let storeAddr = esc(settings.address ?? "")
        let storePhone = esc(settings.phone ?? "")
        let logoSrc = ReceiptLogoCache.shared.logoDataURL(for: settings)
        let qrAmount: Double = newDebt > 0 ? newDebt : (newDebt == 0 && netAmount > 0 ? netAmount : 0)
        let qrSrc = VietQRGenerator.qrDataURL(settings: settings, amount: qrAmount, memo: qrMemo)
        let bankLines = esc(settings.bank_info ?? "").replacingOccurrences(of: "\n", with: "<br/>")
        let logoHtml = logoSrc.isEmpty ? "" : "<img src=\"\(logoSrc)\" style=\"max-width:100px;max-height:90px;object-fit:contain;display:block;margin:0 auto;\" />"
        let qrBoxHtml = """
        <div style="text-align:center;border:1px solid #000;padding:4px;border-radius:4px;display:inline-block;background:#fff;">
          \(qrSrc.isEmpty ? "" : "<img src=\"\(qrSrc)\" style=\"width:90px;height:90px;object-fit:contain;display:block;margin:0 auto 2px;\" />")
          <div style="font-size:8px;font-weight:700;color:#000;">\(bankLines)</div>
        </div>
        """

        func renderTable(title: String, list: [ReturnInvoiceItem], badgeColor: String) -> String {
            let rows = list.enumerated().map { idx, it in
                let name = it.product_name ?? it.name ?? ""
                let price = it.unit_price ?? it.price ?? 0
                let tot = it.line_total ?? it.total ?? (price * (it.qty ?? 1))
                return """
                <tr>
                  <td style="border:1px solid #000;padding:4px 3px;text-align:center;font-weight:700;">\(idx + 1)</td>
                  <td style="border:1px solid #000;padding:4px;">\(esc(name))</td>
                  <td style="border:1px solid #000;padding:4px 3px;text-align:center;">\(NHFormat.qty(it.qty ?? 1))</td>
                  <td style="border:1px solid #000;padding:4px 3px;text-align:center;">\(esc(it.unit ?? "Cái"))</td>
                  <td style="border:1px solid #000;padding:4px 4px;text-align:right;">\(NHFormat.money(price))</td>
                  <td style="border:1px solid #000;padding:4px 4px;text-align:right;font-weight:700;">\(NHFormat.money(tot))</td>
                </tr>
                """
            }.joined()

            return """
            <div style="font-weight:800;font-size:12.5px;margin:8px 0 4px;color:\(badgeColor);">\(esc(title))</div>
            <table style="width:100%;table-layout:fixed;border-collapse:collapse;border:1px solid #000;font-size:12px;">
              <thead>
                <tr style="background:#eef2f6;font-weight:800;">
                  <th style="border:1px solid #000;padding:5px 3px;width:7%;">STT</th>
                  <th style="border:1px solid #000;padding:5px;text-align:left;width:45%;">Tên Hàng</th>
                  <th style="border:1px solid #000;padding:5px 3px;width:8%;">SL</th>
                  <th style="border:1px solid #000;padding:5px 3px;width:9%;">ĐVT</th>
                  <th style="border:1px solid #000;padding:5px 4px;text-align:right;width:15%;">Đơn giá</th>
                  <th style="border:1px solid #000;padding:5px 4px;text-align:right;width:16%;">Thành tiền</th>
                </tr>
              </thead>
              <tbody>\(rows)</tbody>
            </table>
            """
        }

        let summaryHtml = isExchange ? """
        <table style="width:100%;table-layout:fixed;border-collapse:collapse;border:1px solid #000;border-top:none;font-size:12px;">
          <tr>
            <td rowspan="5" style="border:1px solid #000;padding:7px 8px;vertical-align:top;width:54%;">
              <strong>Ghi chú:</strong> \(esc(ret.note ?? ""))<br/>
              <div style="margin-top:5px;font-style:italic;">(\(esc(words)))</div>
              \(cashRefund > 0 ? "<div style=\"margin-top:4px;font-weight:700;color:#15803d;\">Tiền hoàn khách: \(NHFormat.money(cashRefund)) đ</div>" : "")
            </td>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;width:26%;"><strong>Tổng trả hàng:</strong></td>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;width:20%;font-weight:800;color:#15803d;">-\(NHFormat.money(totalReturn))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;"><strong>Chênh lệch đổi trả:</strong></td>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;font-weight:800;">\(netAmount >= 0 ? "+" : "-")\(NHFormat.money(abs(netAmount)))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;"><strong>\(netAmount > 0 ? "Khách trả thêm:" : "Trừ nợ / Hoàn:")</strong></td>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;font-weight:800;">\(NHFormat.money(netAmount > 0 ? paidExtra : abs(netAmount)))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;"><strong>Công nợ cũ:</strong></td>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;font-weight:700;">\(NHFormat.money(oldDebt))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;"><strong>Công nợ mới:</strong></td>
            <td style="border:1px solid #000;padding:4px 8px;text-align:right;font-weight:800;">\(NHFormat.money(newDebt))</td>
          </tr>
        </table>
        """ : """
        <table style="width:100%;table-layout:fixed;border-collapse:collapse;border:1px solid #000;border-top:none;font-size:12px;">
          <tr>
            <td rowspan="3" style="border:1px solid #000;padding:7px 8px;vertical-align:top;width:54%;">
              <strong>Ghi chú:</strong> \(esc(ret.note ?? ""))<br/>
              <div style="margin-top:5px;font-style:italic;">(\(esc(words)))</div>
              \(cashRefund > 0 ? "<div style=\"margin-top:4px;font-weight:700;color:#15803d;\">Tiền mặt hoàn khách: \(NHFormat.money(cashRefund)) đ</div>" : "")
            </td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;width:26%;"><strong>Tổng tiền trả:</strong></td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;width:20%;font-weight:800;color:#15803d;">\(NHFormat.money(totalReturn))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;"><strong>Công nợ cũ:</strong></td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:700;">\(NHFormat.money(oldDebt))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;"><strong>Công nợ mới:</strong></td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">\(NHFormat.money(newDebt))</td>
          </tr>
        </table>
        """

        let body = """
        <div style="padding:10px;background:#fff;color:#000;">
          \(headerTable(logoHtml: logoHtml, storeName: storeName, storeAddr: storeAddr, storePhone: storePhone, created: NHFormat.formatDateTimeVN(ret.created_at), code: ret.displayCode, qrBoxHtml: qrBoxHtml))
          <div style="text-align:center;font-size:16px;font-weight:800;margin:6px 0 8px;">\(isExchange ? "HÓA ĐƠN ĐỔI TRẢ HÀNG" : "PHIẾU TRẢ HÀNG")</div>
          \(customerInfoTable(name: ret.customer_name ?? "Khách lẻ", phone: ret.customer_phone ?? "", address: ret.customer_address ?? ""))
          \(renderTable(title: "I. HÀNG KHÁCH TRẢ LẠI", list: items, badgeColor: "#15803d"))
          \(buyMore.isEmpty ? "" : renderTable(title: "II. HÀNG KHÁCH MUA THÊM", list: buyMore, badgeColor: "#002f87"))
          \(summaryHtml)
          <div style="text-align:center;font-weight:700;font-size:13.5px;margin-top:10px;">Cảm ơn quý khách đã ủng hộ cửa hàng!</div>
        </div>
        """
        return wrapHTMLDocument(body, isK80: false)
    }

    // MARK: - Step 6: Customer History & Payment Statement HTML (Cloned 1:1 from openCustomerDebtPrintModal)

    struct CustomerStatementRowData {
        let createdAt: String
        let code: String
        let typeLabel: String
        let debitVal: Double
        let creditVal: Double
        let afterDebt: Double
    }

    static func buildCustomerStatementHTML(
        customer: Customer,
        settings: StoreSettings,
        periodLabel: String,
        openingDebt: Double,
        closingDebt: Double,
        totalPurchase: Double,
        totalPaidAndCredit: Double,
        rows: [CustomerStatementRowData],
        qrMemo: String = ""
    ) -> String {
        let storeName = esc((settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (settings.store_name ?? ""))
        let storeAddr = esc(settings.address ?? "")
        let storePhone = esc(settings.phone ?? "")
        let logoUrl = ReceiptLogoCache.shared.logoDataURL(for: settings)
        let qrUrl = closingDebt > 0 ? VietQRGenerator.qrDataURL(settings: settings, amount: closingDebt, memo: qrMemo) : ""
        let bankLines = esc(settings.bank_info ?? "").replacingOccurrences(of: "\n", with: "<br/>")
        let phoneStr = (customer.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let addrStr = (customer.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let tableRows: String
        if rows.isEmpty {
            tableRows = "<tr><td colspan=\"6\" style=\"padding:14px;text-align:center;color:#64748b;\">Không có giao dịch phát sinh trong khoảng thời gian này.</td></tr>"
        } else {
            tableRows = rows.map { r in
                """
                <tr style="border-bottom:1px solid #cbd5e1;">
                  <td style="padding:5px 4px;white-space:nowrap;font-size:11px;">\(esc(r.createdAt))</td>
                  <td style="padding:5px 4px;font-weight:700;color:#002f87;white-space:nowrap;">\(esc(r.code))</td>
                  <td style="padding:5px 4px;color:#334155;">\(esc(r.typeLabel))</td>
                  <td style="padding:5px 4px;text-align:right;font-weight:700;white-space:nowrap;">\(r.debitVal > 0 ? "\(NHFormat.money(r.debitVal)) đ" : "—")</td>
                  <td style="padding:5px 4px;text-align:right;color:#15803d;font-weight:700;white-space:nowrap;">\(r.creditVal > 0 ? "-\(NHFormat.money(r.creditVal)) đ" : "—")</td>
                  <td style="padding:5px 4px;text-align:right;font-weight:800;color:\(r.afterDebt > 0 ? "#dc2626" : "#002f87");white-space:nowrap;">\(NHFormat.money(r.afterDebt)) đ</td>
                </tr>
                """
            }.joined()
        }

        let body = """
        <div style="padding:10px;background:#fff;color:#0f172a;font-size:12px;">
          <table style="width:100%;border-collapse:collapse;border-bottom:2px solid #002f87;margin-bottom:10px;">
            <tr>
              <td style="padding-bottom:8px;vertical-align:middle;">
                <div style="display:flex;align-items:center;gap:8px;">
                  \(logoUrl.isEmpty ? "" : "<img src=\"\(esc(logoUrl))\" style=\"height:42px;width:auto;object-fit:contain;\" />")
                  <div>
                    <div style="font-weight:900;font-size:14.5px;color:#002f87;">\(storeName)</div>
                    <div style="font-size:10.5px;color:#475569;">\(storeAddr)</div>
                    <div style="font-size:10.5px;color:#475569;">SĐT: \(storePhone)</div>
                  </div>
                </div>
              </td>
              <td style="padding-bottom:8px;text-align:right;vertical-align:middle;">
                <div style="font-weight:900;font-size:14px;color:#ff6a00;">LỊCH SỬ MUA HÀNG &amp; THANH TOÁN</div>
                <div style="font-size:11px;color:#475569;margin-top:2px;">\(esc(periodLabel))</div>
              </td>
            </tr>
          </table>

          <table style="width:100%;border-collapse:collapse;margin-bottom:10px;font-size:12px;">
            <tr>
              <td style="vertical-align:top;">
                <div>Khách hàng: <b style="color:#002f87;">\(esc(customer.name))</b> (\(esc(customer.code)))\(phoneStr.isEmpty ? "" : " • SĐT: <b>\(esc(phoneStr))</b>")</div>
                \(addrStr.isEmpty ? "" : "<div>Địa chỉ: \(esc(addrStr))</div>")
              </td>
              <td style="text-align:right;vertical-align:top;white-space:nowrap;">
                <span style="display:inline-block;background:#f8fafc;border:1px solid #cbd5e1;border-radius:6px;padding:4px 9px;font-weight:800;color:#002f87;">
                  Nợ đầu kỳ: \(NHFormat.money(openingDebt)) đ
                </span>
              </td>
            </tr>
          </table>

          <table style="width:100%;border-collapse:collapse;font-size:11.5px;margin-bottom:10px;border:1px solid #cbd5e1;">
            <thead>
              <tr style="background:#eff6ff;color:#002f87;border-bottom:1.5px solid #002f87;">
                <th style="padding:6px 4px;text-align:left;">Ngày giờ</th>
                <th style="padding:6px 4px;text-align:left;">Chứng từ</th>
                <th style="padding:6px 4px;text-align:left;">Nội dung</th>
                <th style="padding:6px 4px;text-align:right;">Phát sinh</th>
                <th style="padding:6px 4px;text-align:right;">Thanh toán</th>
                <th style="padding:6px 4px;text-align:right;">Dư nợ</th>
              </tr>
            </thead>
            <tbody>\(tableRows)</tbody>
          </table>

          <table style="width:100%;border-collapse:collapse;border-top:1.5px dashed #cbd5e1;padding-top:8px;">
            <tr>
              <td style="padding-top:8px;vertical-align:bottom;width:54%;">
                <div style="display:flex;align-items:center;gap:8px;">
                  \((closingDebt > 0 && !qrUrl.isEmpty) ? "<img src=\"\(esc(qrUrl))\" style=\"width:84px;height:84px;border:1px solid #cbd5e1;border-radius:6px;padding:2px;background:#fff;\" />" : "")
                  <div style="font-size:11px;color:#475569;">
                    <div>Tổng chứng từ trong kỳ: <b>\(rows.count)</b></div>
                    \(bankLines.isEmpty ? "" : "<div style=\"margin-top:3px;font-weight:700;color:#0f172a;\">\(bankLines)</div>")
                  </div>
                </div>
              </td>
              <td style="padding-top:8px;text-align:right;vertical-align:bottom;font-size:12.5px;line-height:1.55;">
                <div>Nợ đầu kỳ: <b>\(NHFormat.money(openingDebt)) đ</b></div>
                <div>Mua / phát sinh trong kỳ: <b style="color:#002f87;">+\(NHFormat.money(totalPurchase)) đ</b></div>
                <div>Thanh toán / trả hàng: <b style="color:#15803d;">-\(NHFormat.money(totalPaidAndCredit)) đ</b></div>
                <div style="font-size:14.5px;font-weight:900;color:\(closingDebt > 0 ? "#dc2626" : "#15803d");margin-top:3px;">
                  DƯ NỢ CUỐI KỲ: \(NHFormat.money(closingDebt)) đ
                </div>
              </td>
            </tr>
          </table>
        </div>
        """
        return wrapHTMLDocument(body, isK80: false)
    }

    // MARK: - Step 6: Customer Itemized Debt Print HTML (Cloned 1:1 from openCustomerItemizedDebtPrintModal)

    struct CustomerItemizedLineData {
        let productName: String
        let unit: String
        let qty: Double
        let unitPrice: Double
        let lineTotal: Double
        let note: String
    }

    struct CustomerItemizedGroupData {
        let groupType: String // "invoice" | "return" | "payment" | "adjustment"
        let typeLabel: String
        let docCode: String
        let dateTimeShort: String
        let totalAmount: Double
        let debtActionTitle: String
        let debtActionAmount: String
        let isDebt: Bool
        let note: String
        let items: [CustomerItemizedLineData]
    }

    static func buildCustomerItemizedDebtHTML(
        customer: Customer,
        settings: StoreSettings,
        periodLabel: String,
        isPeriodMode: Bool,
        groups: [CustomerItemizedGroupData],
        totalBuy: Double,
        totalPaidOnOrders: Double,
        totalReturn: Double,
        totalCashRefund: Double,
        totalPayment: Double,
        displayedDebt: Double,
        qrMemo: String = ""
    ) -> String {
        let storeName = esc((settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (settings.store_name ?? ""))
        let storeAddr = esc(settings.address ?? "")
        let storePhone = esc(settings.phone ?? "")
        let logoUrl = ReceiptLogoCache.shared.logoDataURL(for: settings)
        let qrUrl = displayedDebt > 0 ? VietQRGenerator.qrDataURL(settings: settings, amount: displayedDebt, memo: qrMemo) : ""
        let bankLines = esc(settings.bank_info ?? "").replacingOccurrences(of: "\n", with: "<br/>")
        let phoneStr = (customer.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let addrStr = (customer.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let signedDebt = "\(displayedDebt < 0 ? "-" : "")\(NHFormat.money(abs(displayedDebt))) đ"
        let totalItemCount = groups.reduce(0) { $0 + $1.items.count }

        let groupRowsHtml: String
        if groups.isEmpty {
            groupRowsHtml = "<tr><td colspan=\"7\" style=\"padding:14px;text-align:center;color:#64748b;\">Không có dữ liệu công nợ trong kỳ này.</td></tr>"
        } else {
            groupRowsHtml = groups.map { grp -> String in
                if grp.groupType == "payment" || grp.groupType == "adjustment" {
                    let isAdj = grp.groupType == "adjustment"
                    let bg = isAdj ? "#fffbeb" : "#f0fdf4"
                    let col = grp.totalAmount > 0 ? "#dc2626" : "#15803d"
                    let pfx = grp.totalAmount > 0 ? "+" : "-"
                    return """
                    <tr style="background:\(bg);">
                      <td style="border:1px solid #94a3b8;padding:4px;white-space:nowrap;">
                        <b style="color:\(isAdj ? "#92400e" : "#15803d");">[\(esc(grp.typeLabel))]</b> \(esc(grp.docCode))
                        <div style="font-size:10px;color:#475569;">\(esc(grp.dateTimeShort))</div>
                      </td>
                      <td colspan="4" style="border:1px solid #94a3b8;padding:4px;font-weight:700;color:\(isAdj ? "#92400e" : "#166534");">\(esc(grp.typeLabel))\(grp.note.isEmpty ? "" : " — \(esc(grp.note))")</td>
                      <td style="border:1px solid #94a3b8;padding:4px;text-align:right;font-weight:900;color:\(col);white-space:nowrap;">\(pfx)\(NHFormat.money(abs(grp.totalAmount)))</td>
                      <td style="border:1px solid #94a3b8;padding:4px;text-align:center;color:\(col);font-weight:800;font-size:10.5px;">\(esc(grp.debtActionTitle))<br/>\(esc(grp.debtActionAmount))</td>
                    </tr>
                    """
                }
                let bg = grp.groupType == "return" ? "#f0f9ff" : "#eff6ff"
                let amtCol = grp.totalAmount < 0 ? "#0369a1" : "#002f87"
                let actCol = grp.isDebt ? "#dc2626" : (grp.groupType == "return" ? "#0369a1" : "#15803d")
                let subRows = grp.items.enumerated().map { idx, it in
                    """
                    <tr>
                      <td style="border:1px solid #cbd5e1;padding:4px;color:#64748b;font-size:10px;padding-left:10px;">↳ #\(idx + 1)</td>
                      <td style="border:1px solid #cbd5e1;padding:4px;"><b>\(esc(it.productName))</b>\(it.note.isEmpty ? "" : " <span style=\"color:#64748b;font-size:10px;\">(\(esc(it.note)))</span>")</td>
                      <td style="border:1px solid #cbd5e1;padding:4px;text-align:center;">\(esc(it.unit))</td>
                      <td style="border:1px solid #cbd5e1;padding:4px;text-align:center;font-weight:700;">\(NHFormat.qty(it.qty))</td>
                      <td style="border:1px solid #cbd5e1;padding:4px;text-align:right;white-space:nowrap;">\(NHFormat.money(it.unitPrice))</td>
                      <td style="border:1px solid #cbd5e1;padding:4px;text-align:right;font-weight:800;white-space:nowrap;">\(it.lineTotal < 0 ? "-\(NHFormat.money(abs(it.lineTotal)))" : NHFormat.money(it.lineTotal))</td>
                      <td style="border:1px solid #cbd5e1;padding:4px;"></td>
                    </tr>
                    """
                }.joined()

                return """
                <tr style="background:\(bg);">
                  <td colspan="5" style="border:1px solid #94a3b8;padding:5px;color:#002f87;">
                    <b style="color:#001f5c;">[\(esc(grp.typeLabel))]</b> <b>\(esc(grp.docCode))</b> • <span style="color:#334155;">\(esc(grp.dateTimeShort))</span>\(grp.note.isEmpty ? "" : " · <i style=\"color:#475569;font-size:10.5px;\">\(esc(grp.note))</i>")
                  </td>
                  <td style="border:1px solid #94a3b8;padding:5px;text-align:right;font-weight:900;color:\(amtCol);white-space:nowrap;">
                    \(grp.totalAmount < 0 ? "-\(NHFormat.money(abs(grp.totalAmount)))" : NHFormat.money(grp.totalAmount))
                  </td>
                  <td style="border:1px solid #94a3b8;padding:4px;text-align:center;color:\(actCol);font-weight:800;font-size:10.5px;">
                    \(esc(grp.debtActionTitle))<br/>\(esc(grp.debtActionAmount))
                  </td>
                </tr>
                \(subRows)
                """
            }.joined()
        }

        let body = """
        <div style="padding:10px;background:#fff;color:#0f172a;font-size:11.5px;">
          <table style="width:100%;border-collapse:collapse;border-bottom:2px solid #002f87;margin-bottom:10px;">
            <tr>
              <td style="padding-bottom:8px;vertical-align:middle;">
                <div style="display:flex;align-items:center;gap:8px;">
                  \(logoUrl.isEmpty ? "" : "<img src=\"\(esc(logoUrl))\" style=\"height:42px;width:auto;object-fit:contain;\" />")
                  <div>
                    <div style="font-weight:900;font-size:14.5px;color:#002f87;">\(storeName)</div>
                    <div style="font-size:10.5px;color:#475569;">\(storeAddr)</div>
                    <div style="font-size:10.5px;color:#475569;">SĐT: \(storePhone)</div>
                  </div>
                </div>
              </td>
              <td style="padding-bottom:8px;text-align:right;vertical-align:middle;">
                <div style="font-weight:900;font-size:14px;color:#ff6a00;">BẢNG CÔNG NỢ CHI TIẾT HÀNG HÓA</div>
                <div style="font-size:11px;color:#475569;margin-top:2px;">\(esc(periodLabel))</div>
              </td>
            </tr>
          </table>

          <table style="width:100%;border-collapse:collapse;margin-bottom:10px;font-size:12px;">
            <tr>
              <td style="vertical-align:top;">
                <div>Khách hàng: <b style="color:#002f87;">\(esc(customer.name))</b> (\(esc(customer.code)))\(phoneStr.isEmpty ? "" : " • SĐT: <b>\(esc(phoneStr))</b>")</div>
                \(addrStr.isEmpty ? "" : "<div>Địa chỉ: \(esc(addrStr))</div>")
              </td>
              <td style="text-align:right;vertical-align:top;white-space:nowrap;">
                <span style="display:inline-block;background:\(displayedDebt > 0 ? "#fff7ed" : "#f0fdf4");border:1px solid \(displayedDebt > 0 ? "#fdba74" : "#86efac");border-radius:6px;padding:4px 9px;font-weight:800;color:\(displayedDebt > 0 ? "#c2410c" : "#15803d");">
                  \(isPeriodMode ? "Công nợ trong kỳ: \(signedDebt)" : "Dư nợ hiện tại: \(NHFormat.money(customer.debt)) đ")
                </span>
              </td>
            </tr>
          </table>

          <table style="width:100%;border-collapse:collapse;font-size:11px;margin-bottom:10px;">
            <thead>
              <tr style="background:#eff6ff;color:#002f87;">
                <th style="border:1px solid #94a3b8;padding:5px 4px;text-align:left;width:16%;">Phiếu / Ngày</th>
                <th style="border:1px solid #94a3b8;padding:5px 4px;text-align:left;">Món hàng / Diễn giải</th>
                <th style="border:1px solid #94a3b8;padding:5px 3px;text-align:center;width:7%;">ĐVT</th>
                <th style="border:1px solid #94a3b8;padding:5px 3px;text-align:center;width:6%;">SL</th>
                <th style="border:1px solid #94a3b8;padding:5px 4px;text-align:right;width:12%;">Giá bán</th>
                <th style="border:1px solid #94a3b8;padding:5px 4px;text-align:right;width:14%;">Thành tiền</th>
                <th style="border:1px solid #94a3b8;padding:5px 4px;text-align:center;width:17%;">Ghi nợ / Trả</th>
              </tr>
            </thead>
            <tbody>\(groupRowsHtml)</tbody>
          </table>

          <table style="width:100%;border-collapse:collapse;border-top:1.5px dashed #cbd5e1;">
            <tr>
              <td style="padding-top:8px;vertical-align:bottom;width:52%;">
                <div style="display:flex;align-items:center;gap:8px;">
                  \((displayedDebt > 0 && !qrUrl.isEmpty) ? "<img src=\"\(esc(qrUrl))\" style=\"width:84px;height:84px;border:1px solid #cbd5e1;border-radius:6px;padding:2px;background:#fff;\" />" : "")
                  <div style="font-size:11px;color:#475569;">
                    <div>Tổng số chứng từ: <b>\(groups.count) phiếu</b> · \(totalItemCount) dòng hàng</div>
                    \(bankLines.isEmpty ? "" : "<div style=\"margin-top:3px;font-weight:700;color:#0f172a;\">\(bankLines)</div>")
                  </div>
                </div>
              </td>
              <td style="padding-top:8px;text-align:right;vertical-align:bottom;font-size:12px;line-height:1.55;">
                <div>Tổng tiền mua hàng: <b style="color:#002f87;">\(NHFormat.money(totalBuy)) đ</b></div>
                \(totalPaidOnOrders > 0 ? "<div>Đã trả ngay trên đơn: <b style=\"color:#15803d;\">-\(NHFormat.money(totalPaidOnOrders)) đ</b></div>" : "")
                <div>Tổng tiền trả hàng: <b style="color:#0369a1;">-\(NHFormat.money(totalReturn)) đ</b></div>
                \(totalCashRefund > 0 ? "<div>Hoàn tiền mặt trả hàng: <b style=\"color:#0369a1;\">+\(NHFormat.money(totalCashRefund)) đ</b></div>" : "")
                <div>Tổng thanh toán thu nợ: <b style="color:#15803d;">-\(NHFormat.money(totalPayment)) đ</b></div>
                <div style="font-size:14.5px;font-weight:900;color:\(displayedDebt > 0 ? "#dc2626" : "#15803d");margin-top:3px;">
                  \(isPeriodMode ? "TỔNG CÔNG NỢ TRONG KỲ: \(signedDebt)" : "TỔNG CÔNG NỢ HIỆN TẠI: \(NHFormat.money(customer.debt)) đ")
                </div>
              </td>
            </tr>
          </table>
        </div>
        """
        return wrapHTMLDocument(body, isK80: false)
    }

    // MARK: - Sample Invoice for Template Manager Preview

    static var sampleInvoice: Invoice {
        Invoice(
            id: 0,
            code: "HD000888",
            customer_id: 1,
            customer_code: "KH001",
            customer_name: "Anh Minh — Công trình Hòa An",
            customer_phone: "0912 345 678",
            customer_address: "Thôn Đông Phước, Xã Hòa An, Phú Hòa",
            price_book_id: 1,
            price_book_name: "Bảng giá chung",
            seller_name: "Chủ CH",
            status: "Hoàn thành",
            subtotal: 465000,
            discount: 15000,
            surcharge: 0,
            total_payable: 450000,
            amount_paid: 300000,
            debt_added: 150000,
            old_debt: 500000,
            new_debt: 650000,
            change_amount: 0,
            payment_method: "Tiền mặt",
            note: "Giao tận công trình",
            created_at: "2026-12-06 09:30:00",
            return_code: nil,
            items: [
                InvoiceItem(id: 1, invoice_id: 0, product_id: 1, product_code: "ONG27", product_name: "Ống nhựa PVC Bình Minh Phi 27", unit: "Cây", qty: 5, unit_price: 45000, discount: 0, discount2: 0, line_total: 225000, note: ""),
                InvoiceItem(id: 2, invoice_id: 0, product_id: 2, product_code: "DAY25", product_name: "Dây điện Cadivi 2×2.5mm", unit: "Mét", qty: 10, unit_price: 24000, discount: 0, discount2: 0, line_total: 240000, note: "Cuộn đỏ")
            ]
        )
    }

    // MARK: - Shared HTML Fragments

    private static func headerTable(logoHtml: String, storeName: String, storeAddr: String, storePhone: String, created: String, code: String, qrBoxHtml: String) -> String {
        """
        <table style="width:100%;table-layout:fixed;border-collapse:collapse;margin-bottom:6px;">
          <tr>
            <td style="width:22%;vertical-align:middle;text-align:center;padding-right:6px;">\(logoHtml)</td>
            <td style="width:56%;text-align:center;vertical-align:middle;line-height:1.35;word-break:break-word;">
              <div style="font-size:16.5px;font-weight:800;">\(storeName)</div>
              <div style="margin-top:2px;font-size:11.5px;">\(storeAddr)</div>
              <div style="margin-top:1px;font-size:11.5px;"><strong>ĐT:</strong> \(storePhone)</div>
              <div style="margin-top:1px;font-size:11.5px;">\(esc(created)) &nbsp;---&nbsp; <strong>Số: \(esc(code))</strong></div>
            </td>
            <td style="width:22%;text-align:right;vertical-align:middle;">\(qrBoxHtml)</td>
          </tr>
        </table>
        """
    }

    private static func customerInfoTable(name: String, phone: String, address: String) -> String {
        """
        <table style="width:100%;table-layout:fixed;border-collapse:collapse;margin-bottom:8px;font-size:12px;">
          <tr>
            <td style="width:66%;padding:2px 0;word-break:break-word;"><strong>Khách hàng:</strong> \(esc(name))</td>
            <td style="width:34%;padding:2px 0;text-align:right;white-space:nowrap;">\(phone.isEmpty ? "" : "<strong>ĐT:</strong> \(esc(phone))")</td>
          </tr>
          \(address.isEmpty ? "" : "<tr><td colspan=\"2\" style=\"padding:2px 0;word-break:break-word;\"><strong>Địa chỉ:</strong> \(esc(address))</td></tr>")
        </table>
        """
    }

    private static func a5SummaryFooter(
        totalQty: Double, subtotal: Double, discount: Double, surcharge: Double,
        totalPayable: Double, effectivePaid: Double, oldDebt: Double, newDebt: Double,
        note: String, words: String, changeAmount: Double, rawPaid: Double
    ) -> String {
        """
        <table style="width:100%;table-layout:fixed;border-collapse:collapse;border:1px solid #000;border-top:none;font-size:12px;">
          <tr style="font-weight:800;background:#eef2f6;">
            <td style="border:1px solid #000;padding:6px 8px;width:54%;">
              <span>TỔNG CỘNG: \(NHFormat.qty(totalQty)) Món</span>
              \(surcharge > 0 ? "<span style=\"margin-left:8px;\">• Phụ phí: +\(NHFormat.money(surcharge))</span>" : "")
              \(discount > 0 ? "<span style=\"margin-left:8px;\">• Giảm: -\(NHFormat.money(discount))</span>" : "")
            </td>
            <td style="border:1px solid #000;padding:6px 8px;text-align:right;width:24%;">Tổng tiền:</td>
            <td style="border:1px solid #000;padding:6px 8px;text-align:right;width:22%;font-size:13.5px;">\(NHFormat.money(totalPayable))</td>
          </tr>
          <tr>
            <td rowspan="3" style="border:1px solid #000;padding:7px 8px;vertical-align:top;">
              <strong>Phần ghi chú:</strong> \(esc(note))<br/>
              <div style="margin-top:5px;font-style:italic;">(\(esc(words)))</div>
              \(changeAmount > 0 ? "<div style=\"margin-top:4px;font-size:11.5px;font-weight:800;\">Khách đưa: \(NHFormat.money(rawPaid)) đ • Tiền thừa: \(NHFormat.money(changeAmount)) đ</div>" : "")
            </td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">Nợ Cũ:</td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">\(NHFormat.money(oldDebt))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">Thanh Toán:</td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">\(NHFormat.money(effectivePaid))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">Nợ Mới:</td>
            <td style="border:1px solid #000;padding:5px 8px;text-align:right;font-weight:800;">\(NHFormat.money(newDebt))</td>
          </tr>
        </table>
        """
    }

    private static func wrapHTMLDocument(_ inner: String, isK80: Bool) -> String {
        // Priority A5 layout (580px wide, crisp large text) that fits cleanly on screen, prints A5 & auto-scales A4,
        // and snapshots cleanly inside a 600pt offscreen WKWebView with ZERO horizontal clipping!
        let baseW = isK80 ? 330 : 580
        let pageSizeCSS = isK80 ? "80mm auto" : "A5 portrait"
        return """
        <!DOCTYPE html>
        <html><head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=\(baseW + 16), initial-scale=1.0, user-scalable=yes" />
        <style>
          @page { size: \(pageSizeCSS); margin: 4mm; }
          * { box-sizing: border-box; }
          html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            background: #ffffff;
            color: #000000;
            font-family: -apple-system, 'Helvetica Neue', Arial, sans-serif;
            font-size: \(isK80 ? "12.5px" : "13px");
            -webkit-text-size-adjust: 100%;
            overflow-x: hidden;
          }
          #nh-receipt-root {
            width: \(baseW)px;
            margin: 0 auto;
            padding: 8px 10px 12px 10px;
            background: #ffffff;
          }
          table { font-size: inherit; }
          @media print {
            html, body {
              width: 100% !important;
              margin: 0 !important;
              padding: 0 !important;
            }
            #nh-receipt-root {
              width: 100% !important;
              max-width: 100% !important;
              padding: 0 !important;
              margin: 0 !important;
            }
          }
        </style>
        </head><body><div id="nh-receipt-root">\(inner)</div></body></html>
        """
    }

    private static func esc(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Build Customer Debt Payment Receipt HTML (Phiếu Thu Tiền)

    static func buildDebtReceiptHTML(
        code: String,
        createdAt: String,
        customerName: String,
        customerCode: String?,
        customerPhone: String?,
        customerAddress: String?,
        paymentMethod: String,
        note: String,
        oldDebt: Double,
        paidAmount: Double,
        newDebt: Double,
        settings: StoreSettings
    ) -> String {
        let storeName = esc((settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (settings.store_name ?? ""))
        let storeAddr = esc(settings.address ?? "")
        let storePhone = esc(settings.phone ?? "")
        let logoSrc = ReceiptLogoCache.shared.logoDataURL(for: settings)
        let qrAmount: Double = newDebt > 0 ? newDebt : 0
        let qrSrc = VietQRGenerator.qrDataURL(settings: settings, amount: qrAmount, memo: "")
        let fallbackBank = [settings.bank_short_name ?? "", settings.bank_account ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ": ")
        let fallbackOwner = (settings.bank_owner ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackInfo = [fallbackBank, fallbackOwner].filter { !$0.isEmpty }.joined(separator: "\n")
        let bankLines = esc((settings.bank_info ?? "").isEmpty ? fallbackInfo : (settings.bank_info ?? ""))
            .replacingOccurrences(of: "\n", with: "<br/>")

        let logoHtml = logoSrc.isEmpty
            ? ""
            : "<img src=\"\(logoSrc)\" alt=\"Logo\" style=\"width:auto;max-width:100px;max-height:92px;object-fit:contain;display:block;margin:0 auto;\" />"
        let qrBoxHtml = """
        <div style="text-align:center;border:1px solid #000;padding:4px;border-radius:4px;display:inline-block;max-width:100%;box-sizing:border-box;background:#fff;">
          \(qrSrc.isEmpty ? "" : "<img src=\"\(qrSrc)\" alt=\"VietQR\" style=\"width:92px;max-width:100%;height:92px;object-fit:contain;display:block;margin:0 auto 2px;border-radius:2px;\" />")
          <div style="font-size:8px;line-height:1.22;font-weight:700;color:#000;word-break:break-word;">\(bankLines)</div>
        </div>
        """

        let custCodePart = (customerCode ?? "").isEmpty ? "" : " (\(esc(customerCode ?? "")))"
        let custPhonePart = (customerPhone ?? "").isEmpty ? "" : "<strong>ĐT:</strong> \(esc(customerPhone ?? ""))"
        let custAddrRow = (customerAddress ?? "").isEmpty
            ? ""
            : "<tr><td colspan=\"2\" style=\"padding:2px 0;\"><strong>Địa chỉ:</strong> \(esc(customerAddress ?? ""))</td></tr>"
        let words = amountInWords(paidAmount)
        let newDebtColor = newDebt > 0 ? "#dc2626" : "#15803d"

        let inner = """
        \(headerTable(logoHtml: logoHtml, storeName: storeName, storeAddr: storeAddr, storePhone: storePhone, created: createdAt, code: code, qrBoxHtml: qrBoxHtml))
        <div style="text-align:center;font-size:17px;font-weight:900;letter-spacing:0.4px;margin:8px 0 10px;">PHIẾU THU TIỀN</div>
        <table style="width:100%;table-layout:fixed;border-collapse:collapse;margin-bottom:8px;font-size:12.5px;">
          <tr>
            <td style="width:66%;padding:2px 0;word-break:break-word;"><strong>Khách hàng:</strong> \(esc(customerName))\(custCodePart)</td>
            <td style="width:34%;padding:2px 0;text-align:right;white-space:nowrap;">\(custPhonePart)</td>
          </tr>
          \(custAddrRow)
          <tr>
            <td style="padding:2px 0;word-break:break-word;"><strong>Lý do:</strong> \(esc(note.isEmpty ? "Thu nợ khách hàng" : note))</td>
            <td style="padding:2px 0;text-align:right;white-space:nowrap;"><strong>HTTT:</strong> \(esc(paymentMethod))</td>
          </tr>
        </table>
        <table style="width:100%;border-collapse:collapse;border:1px solid #000;font-size:13px;margin-bottom:8px;">
          <tr>
            <td style="border:1px solid #000;padding:7px 9px;background:#f8fafc;width:56%;"><strong>Nợ cũ trước khi thu:</strong></td>
            <td style="border:1px solid #000;padding:7px 9px;text-align:right;font-weight:700;">\(NHFormat.moneyVND(oldDebt))</td>
          </tr>
          <tr style="background:#f0fdf4;">
            <td style="border:1px solid #000;padding:8px 9px;font-weight:800;color:#15803d;">Số tiền đã thu:</td>
            <td style="border:1px solid #000;padding:8px 9px;text-align:right;font-weight:900;font-size:16px;color:#15803d;">\(NHFormat.moneyVND(paidAmount))</td>
          </tr>
          <tr>
            <td style="border:1px solid #000;padding:7px 9px;background:#f8fafc;"><strong>Dư nợ còn lại:</strong></td>
            <td style="border:1px solid #000;padding:7px 9px;text-align:right;font-weight:800;color:\(newDebtColor);">\(NHFormat.moneyVND(newDebt))</td>
          </tr>
        </table>
        <div style="font-style:italic;font-size:12.5px;margin-bottom:14px;">
          Bằng chữ: <b>\(esc(words))</b>
        </div>
        <table style="width:100%;border-collapse:collapse;text-align:center;margin-top:16px;margin-bottom:36px;">
          <tr>
            <td style="width:50%;vertical-align:top;">
              <div style="font-weight:800;">Người nộp tiền</div>
              <div style="font-size:11px;color:#64748b;">(Ký, ghi rõ họ tên)</div>
            </td>
            <td style="width:50%;vertical-align:top;">
              <div style="font-weight:800;">Người thu tiền</div>
              <div style="font-size:11px;color:#64748b;">(Ký, ghi rõ họ tên)</div>
            </td>
          </tr>
        </table>
        <div style="text-align:center;font-weight:700;font-size:13px;">Cảm ơn quý khách đã ủng hộ cửa hàng!</div>
        """

        return wrapHTMLDocument(inner, isK80: false)
    }
}
