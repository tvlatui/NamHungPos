import SwiftUI
import UIKit

/// Step 6: Lịch sử Mua hàng & Thanh toán + Bảng Công nợ Chi tiết Hàng hóa
/// Cloned 1:1 from Web (`openCustomerDebtPrintModal` & `openCustomerItemizedDebtPrintModal`),
/// with date presets, live A5 preview, crisp unclipped 2x PNG share, and AirPrint!
struct CustomerHistoryPrintSheet: View {
    let customer: Customer
    let initialMode: Int // 0 = Lịch sử & Thanh toán, 1 = Công nợ chi tiết hàng hóa

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var webCtrl = ReceiptWebViewController()

    @State private var reportMode: Int
    @State private var preset: String
    @State private var fromDate: Date
    @State private var toDate: Date
    @State private var showCustomDates: Bool = false

    @State private var data: CustomerHistoryResponse? = nil
    @State private var cachedHTML: String = ""
    @State private var isLoading = true
    @State private var loadError: String? = nil

    @State private var isCapturingPNG = false
    @State private var sharedBundle: ShareImagesBundle? = nil

    init(customer: Customer, initialMode: Int = 0) {
        self.customer = customer
        self.initialMode = initialMode
        _reportMode = State(initialValue: initialMode)
        let now = Date()
        if initialMode == 0 {
            _preset = State(initialValue: "1m")
            _fromDate = State(initialValue: Calendar.current.date(byAdding: .month, value: -1, to: now) ?? now)
            _toDate = State(initialValue: now)
        } else {
            _preset = State(initialValue: "all")
            _fromDate = State(initialValue: Calendar.current.date(from: DateComponents(year: 2020, month: 1, day: 1)) ?? now)
            _toDate = State(initialValue: now)
        }
    }

    private var activeCustomer: Customer {
        data?.customer ?? store.customers.first(where: { $0.id == customer.id }) ?? customer
    }

    private var presets: [(id: String, label: String)] {
        if reportMode == 0 {
            return [
                ("1w", "1 tuần"),
                ("1m", "1 tháng"),
                ("3m", "3 tháng"),
                ("this_year", "Năm nay"),
                ("last_year", "Năm ngoái"),
                ("all", "Toàn bộ"),
                ("custom", "Tùy chỉnh")
            ]
        } else {
            return [
                ("all", "Toàn bộ"),
                ("today", "Hôm nay"),
                ("1w", "1 tuần"),
                ("1m", "1 tháng"),
                ("3m", "3 tháng"),
                ("this_year", "Năm nay"),
                ("custom", "Tùy chỉnh")
            ]
        }
    }

    private func rebuildCachedHTML() {
        guard let data else {
            cachedHTML = ""
            return
        }
        if reportMode == 0 {
            cachedHTML = buildStatementHTML(data: data)
        } else {
            cachedHTML = buildItemizedHTML(data: data)
        }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                // Report Mode Switcher
                Picker("Loại phiếu", selection: $reportMode) {
                    Text("Lịch sử & Thanh toán").tag(0)
                    Text("Công nợ chi tiết").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .background(t.surface)
                .onChange(of: reportMode) { newMode in
                    applyPreset(newMode == 0 ? "1m" : "all")
                    rebuildCachedHTML()
                }

                // Period Preset Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(presets, id: \.id) { p in
                            let active = preset == p.id
                            Button {
                                applyPreset(p.id)
                                Haptics.light()
                            } label: {
                                Text(p.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(active ? .white : t.ink)
                                    .padding(.horizontal, 11)
                                    .frame(height: 30)
                                    .background(active ? t.accent : t.surface2)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
                .background(t.surface)

                // Custom Date Pickers (shown when "Tùy chỉnh" selected)
                if showCustomDates || preset == "custom" {
                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            Text("Từ:")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.muted)
                            DatePicker("", selection: $fromDate, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.compact)
                                .onChange(of: fromDate) { newVal in
                                    preset = "custom"
                                    if newVal > toDate { toDate = newVal }
                                    rebuildCachedHTML()
                                }
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            Text("Đến:")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.muted)
                            DatePicker("", selection: $toDate, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.compact)
                                .onChange(of: toDate) { newVal in
                                    preset = "custom"
                                    if newVal < fromDate { fromDate = newVal }
                                    rebuildCachedHTML()
                                }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .background(t.surface)
                }

                Divider().overlay(t.line)

                // Live A5 HTML Preview
                if isLoading {
                    Spacer()
                    ProgressView("Đang tải dữ liệu công nợ & lịch sử...")
                    Spacer()
                } else if let err = loadError {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundColor(t.danger)
                        Text(err)
                            .font(.subheadline)
                            .foregroundColor(t.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("Thử lại") {
                            Task { await loadHistoryData() }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                    }
                    Spacer()
                } else {
                    ReceiptHTMLWebView(html: cachedHTML, controller: webCtrl)
                        .background(Color.white)
                }

                Divider().overlay(t.line)

                // Bottom Action Bar: Share Crisp Multi-Page PNG + Safe Paginated AirPrint
                HStack(spacing: 10) {
                    Button {
                        Task { await shareCrispPNG() }
                    } label: {
                        if isCapturingPNG {
                            HStack(spacing: 6) {
                                ProgressView().tint(.white)
                                Text("Đang xuất...")
                            }
                        } else {
                            Label("Chia sẻ ảnh", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                    .disabled(isLoading || data == nil || isCapturingPNG)

                    Button {
                        let prefix = reportMode == 0 ? "LichSuCongNo" : "CongNoChiTiet"
                        webCtrl.printAirPrint(jobName: "\(prefix)_\(activeCustomer.code)", fallbackHTML: cachedHTML)
                    } label: {
                        Label("In phiếu", systemImage: "printer.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(isLoading || data == nil)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(t.surface)
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle(reportMode == 0 ? "Lịch sử & Thanh toán" : "Công nợ chi tiết")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadHistoryData() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(t.accent)
                    }
                }
            }
            .task {
                await loadHistoryData()
            }
            .sheet(item: $sharedBundle) { bundle in
                ShareImagesSheet(images: bundle.images)
            }
        }
    }

    // MARK: - Load & Actions

    private func loadHistoryData() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let res: CustomerHistoryResponse = try await APIClient.shared.request("/api/customers/\(customer.id)/history")
            data = res
            rebuildCachedHTML()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func applyPreset(_ id: String) {
        let cal = Calendar.current
        let now = Date()
        preset = id
        showCustomDates = (id == "custom")
        switch id {
        case "all":
            fromDate = cal.date(from: DateComponents(year: 2020, month: 1, day: 1)) ?? now
            toDate = now
        case "today":
            fromDate = now
            toDate = now
        case "1w":
            fromDate = cal.date(byAdding: .day, value: -7, to: now) ?? now
            toDate = now
        case "1m":
            fromDate = cal.date(byAdding: .month, value: -1, to: now) ?? now
            toDate = now
        case "3m":
            fromDate = cal.date(byAdding: .month, value: -3, to: now) ?? now
            toDate = now
        case "this_year":
            let y = cal.component(.year, from: now)
            fromDate = cal.date(from: DateComponents(year: y, month: 1, day: 1)) ?? now
            toDate = now
        case "last_year":
            let y = cal.component(.year, from: now) - 1
            fromDate = cal.date(from: DateComponents(year: y, month: 1, day: 1)) ?? now
            toDate = cal.date(from: DateComponents(year: y, month: 12, day: 31)) ?? now
        case "custom":
            if cal.component(.year, from: fromDate) <= 2020 {
                let comps = cal.dateComponents([.year, .month], from: now)
                fromDate = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)) ?? now
                toDate = now
            }
        default:
            break
        }
        rebuildCachedHTML()
    }

    @MainActor
    private func shareCrispPNG() async {
        guard data != nil, !cachedHTML.isEmpty else { return }
        isCapturingPNG = true
        defer { isCapturingPNG = false }
        let pages = await webCtrl.captureCrispPNGPages(html: cachedHTML, isK80: false)
        if !pages.isEmpty {
            if pages.count > 1 {
                store.showToast("Đã tách thành \(pages.count) ảnh rõ nét (chống quá tải bộ nhớ)")
            }
            sharedBundle = ShareImagesBundle(images: pages)
            Haptics.success()
        } else {
            store.showToast("Không thể xuất ảnh phiếu công nợ", isError: true)
        }
    }

    // MARK: - Date Helpers (Matches Web parseExactDateTime)

    private func startOfDay(_ d: Date) -> Date {
        Calendar.current.startOfDay(for: d)
    }

    private func endOfDay(_ d: Date) -> Date {
        let start = Calendar.current.startOfDay(for: d)
        return Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? d
    }

    private func fmtDateVN(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy"
        return f.string(from: d)
    }

    private func parseServerDate(_ raw: String?) -> Date? {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd",
            "dd/MM/yyyy HH:mm:ss",
            "dd/MM/yyyy HH:mm",
            "dd/MM/yyyy"
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }

    private func fmtDateTimeShortVN(_ raw: String?) -> String {
        if let d = parseServerDate(raw) {
            let f = DateFormatter()
            f.dateFormat = "dd/MM/yyyy HH:mm"
            return f.string(from: d)
        }
        return raw ?? ""
    }

    // MARK: - Tab 0 Calculation: Lịch sử Mua hàng & Thanh toán (Exact Web Parity)

    private func buildStatementHTML(data: CustomerHistoryResponse) -> String {
        let c = activeCustomer
        let isAll = (preset == "all")
        let fromBound = isAll ? Date(timeIntervalSince1970: 0) : startOfDay(fromDate)
        let toBound = isAll ? Date.distantFuture : endOfDay(toDate)

        // Exclude duplicate invoice_payment rows (matches public/app.js:13491)
        let rawHistory = data.history ?? []
        var indexed: [(ev: CustomerHistoryEntry, dt: Date?, idx: Int)] = []
        for (i, h) in rawHistory.enumerated() {
            if h.kind == "payment" && h.subkind == "invoice_payment" { continue }
            indexed.append((h, parseServerDate(h.created_at), i))
        }
        indexed.sort { a, b in
            let ta = a.dt?.timeIntervalSince1970 ?? 0
            let tb = b.dt?.timeIntervalSince1970 ?? 0
            if ta != tb { return ta < tb }
            return a.idx > b.idx
        }

        let currentDebt = c.debt
        let debtAfterTo = indexed
            .filter { if let d = $0.dt { return d > toBound } else { return false } }
            .reduce(0.0) { $0 + ($1.ev.debt_change ?? 0) }
        let closingDebt = currentDebt - debtAfterTo

        let periodEvents = indexed.filter { item in
            if isAll { return true }
            guard let d = item.dt else { return false }
            return d >= fromBound && d <= toBound
        }
        let periodNetChange = periodEvents.reduce(0.0) { $0 + ($1.ev.debt_change ?? 0) }
        let openingDebt = closingDebt - periodNetChange

        var runningDebt = openingDebt
        var totalPurchase = 0.0
        var totalPaidAndCredit = 0.0
        var rows: [ReceiptHTMLBuilder.CustomerStatementRowData] = []

        for item in periodEvents {
            let ev = item.ev
            let dc = ev.debt_change ?? 0
            runningDebt += dc

            var typeLabel = "Mua hàng"
            var debitVal = 0.0
            var creditVal = 0.0

            if ev.kind == "invoice" {
                typeLabel = "Mua hàng"
                debitVal = ev.amount ?? 0
                creditVal = ev.paid ?? 0
            } else if ev.kind == "payment" {
                let n = (ev.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                typeLabel = n.isEmpty ? "Thu nợ" : n
                creditVal = ev.amount ?? 0
            } else if ev.kind == "adjustment" {
                let n = (ev.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                typeLabel = n.isEmpty ? "Điều chỉnh công nợ" : n
                if dc > 0 { debitVal = dc } else { creditVal = abs(dc) }
            } else if ev.kind == "return" {
                if ev.doc_type == "Đổi trả" {
                    typeLabel = "Đổi trả hàng"
                    debitVal = ev.total_buy_more ?? 0
                    let retVal = ev.total_return ?? 0
                    creditVal = retVal + max(0, debitVal - retVal - max(0, dc))
                } else {
                    typeLabel = "Trả hàng trừ nợ"
                    creditVal = abs(dc)
                }
            }

            totalPurchase += debitVal
            totalPaidAndCredit += creditVal

            rows.append(ReceiptHTMLBuilder.CustomerStatementRowData(
                createdAt: fmtDateTimeShortVN(ev.created_at),
                code: ev.code ?? "",
                typeLabel: typeLabel,
                debitVal: debitVal,
                creditVal: creditVal,
                afterDebt: runningDebt
            ))
        }

        let periodLabel = isAll
            ? "Toàn thời gian"
            : "Kỳ: \(fmtDateVN(fromDate)) → \(fmtDateVN(toDate))"

        return ReceiptHTMLBuilder.buildCustomerStatementHTML(
            customer: c,
            settings: store.settings,
            periodLabel: periodLabel,
            openingDebt: openingDebt,
            closingDebt: closingDebt,
            totalPurchase: totalPurchase,
            totalPaidAndCredit: totalPaidAndCredit,
            rows: rows
        )
    }

    // MARK: - Tab 1 Calculation: Công nợ Chi tiết Hàng hóa (Exact Web Parity)

    private func buildItemizedHTML(data: CustomerHistoryResponse) -> String {
        let c = activeCustomer
        let isPeriodMode = (preset != "all")
        let fromBound = isPeriodMode ? startOfDay(fromDate) : Date(timeIntervalSince1970: 0)
        let toBound = isPeriodMode ? endOfDay(toDate) : Date.distantFuture

        func inPeriod(_ raw: String?) -> Bool {
            if !isPeriodMode { return true }
            guard let d = parseServerDate(raw) else { return false }
            return d >= fromBound && d <= toBound
        }

        let filteredInvs = (data.invoices ?? []).filter { inPeriod($0.created_at) }
        let filteredRets = (data.returns ?? []).filter { inPeriod($0.created_at) }
        let filteredHist = (data.history ?? []).filter { inPeriod($0.created_at) }

        var totalBuy = 0.0
        var totalPaidOnOrders = 0.0
        var totalReturn = 0.0
        var totalCashRefund = 0.0
        var totalPayment = 0.0
        var periodNetDebt = 0.0

        var sortableGroups: [(ts: TimeInterval, grp: ReceiptHTMLBuilder.CustomerItemizedGroupData)] = []

        // 1) Sales Invoices
        for inv in filteredInvs {
            let invPayable = inv.total_payable.rounded()
            let invPaid = min(invPayable, max(0, inv.effectivePaidAmount.rounded()))
            let invDebt = max(0, (inv.debt_added ?? (invPayable - invPaid)).rounded())
            totalBuy += invPayable
            totalPaidOnOrders += invPaid
            periodNetDebt += invDebt

            var actionTitle = "Trả tiền"
            var actionAmt = "-\(NHFormat.money(invPaid)) đ"
            if invPayable > 0 && invDebt >= invPayable {
                actionTitle = "Ghi nợ"
                actionAmt = "+\(NHFormat.money(invDebt)) đ"
            } else if invDebt > 0 {
                actionTitle = "Trả / Ghi nợ"
                actionAmt = "-\(NHFormat.money(invPaid)) / +\(NHFormat.money(invDebt))"
            }

            let items = (inv.items ?? []).map { it -> ReceiptHTMLBuilder.CustomerItemizedLineData in
                let netPrice = max(0, (it.unit_price - (it.discount ?? 0) - (it.discount2 ?? 0)).rounded())
                let lineTotal = it.line_total > 0 ? it.line_total.rounded() : (it.qty * netPrice).rounded()
                return ReceiptHTMLBuilder.CustomerItemizedLineData(
                    productName: it.product_name,
                    unit: it.unit ?? "Cái",
                    qty: it.qty,
                    unitPrice: netPrice,
                    lineTotal: lineTotal,
                    note: (it.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }

            let rawNote = (inv.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanNote = rawNote.lowercased() == "mua hàng" ? "" : rawNote

            let grp = ReceiptHTMLBuilder.CustomerItemizedGroupData(
                groupType: "invoice",
                typeLabel: "Bán hàng",
                docCode: inv.code,
                dateTimeShort: fmtDateTimeShortVN(inv.created_at),
                totalAmount: invPayable,
                debtActionTitle: actionTitle,
                debtActionAmount: actionAmt,
                isDebt: invDebt > 0,
                note: cleanNote,
                items: items
            )
            sortableGroups.append((parseServerDate(inv.created_at)?.timeIntervalSince1970 ?? 0, grp))
        }

        // 2) Return / Exchange Invoices
        for ret in filteredRets {
            let retTotal = (ret.total_return ?? 0).rounded()
            let buyMoreTotal = (ret.total_buy_more ?? 0).rounded()
            let debtDeducted = (ret.debt_deducted ?? 0).rounded()
            let netDiff = (ret.net_amount ?? (buyMoreTotal - retTotal)).rounded()
            let paidEx = (ret.paid_extra ?? 0).rounded()
            let refundCash = netDiff < 0 ? max(0, (ret.cash_refund ?? 0).rounded()) : 0

            totalReturn += retTotal
            totalBuy += buyMoreTotal
            totalCashRefund += refundCash

            if netDiff >= 0 {
                totalPaidOnOrders += min(netDiff, max(0, paidEx))
                if ret.debt_deducted != nil {
                    periodNetDebt -= debtDeducted
                } else {
                    periodNetDebt += max(0, netDiff - paidEx)
                }
            } else {
                periodNetDebt -= debtDeducted
            }

            let isExchange = buyMoreTotal > 0
            var actionTitle = debtDeducted > 0 ? "Trừ nợ" : "Hoàn tiền"
            var actionAmt = "-\(NHFormat.money(debtDeducted > 0 ? debtDeducted : (refundCash > 0 ? refundCash : retTotal))) đ"
            var isDebt = false

            if isExchange && netDiff > 0 {
                let extraDebt = max(0, netDiff - paidEx)
                if extraDebt > 0 {
                    actionTitle = paidEx > 0 ? "Trả / Ghi nợ" : "Ghi nợ"
                    actionAmt = paidEx > 0 ? "-\(NHFormat.money(paidEx)) / +\(NHFormat.money(extraDebt))" : "+\(NHFormat.money(extraDebt)) đ"
                    isDebt = true
                } else {
                    actionTitle = "Trả tiền"
                    actionAmt = "-\(NHFormat.money(paidEx)) đ"
                }
            }

            var lines: [ReceiptHTMLBuilder.CustomerItemizedLineData] = []
            for rit in (ret.items ?? []) {
                let q = abs(rit.qty ?? 0)
                let p = (rit.return_price ?? rit.unit_price ?? rit.price ?? 0).rounded()
                lines.append(ReceiptHTMLBuilder.CustomerItemizedLineData(
                    productName: rit.name ?? rit.product_name ?? "",
                    unit: rit.unit ?? "Cái",
                    qty: -q,
                    unitPrice: p,
                    lineTotal: -(q * p).rounded(),
                    note: (rit.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
            for bm in (ret.buy_more_items ?? []) {
                let q = bm.qty ?? 0
                let p = (bm.unit_price ?? bm.sale_price ?? bm.price ?? 0).rounded()
                lines.append(ReceiptHTMLBuilder.CustomerItemizedLineData(
                    productName: "\(bm.name ?? bm.product_name ?? "") · Mua thêm",
                    unit: bm.unit ?? "Cái",
                    qty: q,
                    unitPrice: p,
                    lineTotal: (q * p).rounded(),
                    note: (bm.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }

            let grp = ReceiptHTMLBuilder.CustomerItemizedGroupData(
                groupType: "return",
                typeLabel: isExchange ? "Đổi trả" : "Trả hàng",
                docCode: ret.displayCode,
                dateTimeShort: fmtDateTimeShortVN(ret.created_at),
                totalAmount: isExchange ? netDiff : -retTotal,
                debtActionTitle: actionTitle,
                debtActionAmount: actionAmt,
                isDebt: isDebt,
                note: (ret.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                items: lines
            )
            sortableGroups.append((parseServerDate(ret.created_at)?.timeIntervalSince1970 ?? 0, grp))
        }

        // 3) Standalone Debt Payments & Debt Adjustments
        for h in filteredHist {
            if h.kind == "payment" && h.subkind != "invoice_payment" {
                let amt = abs((h.amount ?? 0).rounded())
                totalPayment += amt
                periodNetDebt -= amt
                let grp = ReceiptHTMLBuilder.CustomerItemizedGroupData(
                    groupType: "payment",
                    typeLabel: "Thu nợ",
                    docCode: h.code ?? "",
                    dateTimeShort: fmtDateTimeShortVN(h.created_at),
                    totalAmount: -amt,
                    debtActionTitle: "Trả nợ",
                    debtActionAmount: "-\(NHFormat.money(amt)) đ",
                    isDebt: false,
                    note: (h.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    items: []
                )
                sortableGroups.append((parseServerDate(h.created_at)?.timeIntervalSince1970 ?? 0, grp))
            } else if h.kind == "adjustment" {
                let delta = (h.debt_change ?? h.amount ?? 0).rounded()
                periodNetDebt += delta
                let grp = ReceiptHTMLBuilder.CustomerItemizedGroupData(
                    groupType: "adjustment",
                    typeLabel: "Điều chỉnh nợ",
                    docCode: h.code ?? "",
                    dateTimeShort: fmtDateTimeShortVN(h.created_at),
                    totalAmount: delta,
                    debtActionTitle: delta >= 0 ? "Tăng nợ" : "Giảm nợ",
                    debtActionAmount: "\(delta >= 0 ? "+" : "-")\(NHFormat.money(abs(delta))) đ",
                    isDebt: delta > 0,
                    note: (h.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    items: []
                )
                sortableGroups.append((parseServerDate(h.created_at)?.timeIntervalSince1970 ?? 0, grp))
            }
        }

        sortableGroups.sort { $0.ts > $1.ts }
        let displayedDebt = isPeriodMode ? periodNetDebt : c.debt.rounded()
        let periodLabel = isPeriodMode
            ? "Kỳ: \(fmtDateVN(fromDate)) → \(fmtDateVN(toDate))"
            : "Toàn thời gian"

        return ReceiptHTMLBuilder.buildCustomerItemizedDebtHTML(
            customer: c,
            settings: store.settings,
            periodLabel: periodLabel,
            isPeriodMode: isPeriodMode,
            groups: sortableGroups.map { $0.grp },
            totalBuy: totalBuy,
            totalPaidOnOrders: totalPaidOnOrders,
            totalReturn: totalReturn,
            totalCashRefund: totalCashRefund,
            totalPayment: totalPayment,
            displayedDebt: displayedDebt
        )
    }
}
