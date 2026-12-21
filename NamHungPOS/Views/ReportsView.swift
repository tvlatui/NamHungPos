import SwiftUI
import UIKit

/// Step 7b: Báo cáo Tổng quan Doanh thu, Lợi nhuận & Chi tiết Khách mua (GET /api/reports & /api/reports/customer-products)
struct ReportsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var period: String = "month"
    @State private var customFromDate: Date = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var customToDate: Date = Date()
    @State private var subTab: Int = 0 // 0: Top SP, 1: Top KH, 2: Hóa đơn gần đây
    @State private var report: ReportsResponse? = nil
    @State private var isLoading = false
    @State private var errorMsg: String? = nil

    @State private var selectedCustomerForProducts: ReportTopCustomer? = nil
    @State private var showPinPrompt = false
    @State private var pinInput = ""

    private let periods: [(id: String, label: String)] = [
        ("custom", "Tùy chỉnh"),
        ("day", "Hôm nay"),
        ("week", "7 ngày"),
        ("month", "Tháng này"),
        ("quarter", "Quý này"),
        ("year", "Năm nay"),
        ("all", "Tất cả")
    ]

    private func formatYMD(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: d)
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Group {
                if store.isStaffMode {
                    VStack(spacing: 14) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 42))
                            .foregroundColor(t.accent)
                        Text("Báo cáo tài chính dành cho Chủ cửa hàng")
                            .font(.headline.weight(.bold))
                            .foregroundColor(t.ink)
                        Text("Mở quyền Chủ cửa hàng bằng mã PIN để xem doanh thu, lợi nhuận gộp và chi tiết mua hàng.")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                        Button("Mở khóa bằng mã PIN") {
                            showPinPrompt = true
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        // Period Chips
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(periods, id: \.id) { p in
                                    let active = period == p.id
                                    Button {
                                        period = p.id
                                        Haptics.light()
                                        Task { await loadReport() }
                                    } label: {
                                        HStack(spacing: 4) {
                                            if p.id == "custom" {
                                                Image(systemName: "calendar")
                                                    .font(.caption2.weight(.bold))
                                            }
                                            Text(p.label)
                                                .font(.caption.weight(.bold))
                                        }
                                        .foregroundColor(active ? .white : t.ink)
                                        .padding(.horizontal, 12)
                                        .frame(height: 30)
                                        .background(active ? t.accent : t.surface2)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .background(t.surface)

                        if period == "custom" {
                            HStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    Text("Từ")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(t.muted)
                                    DatePicker("Từ ngày", selection: $customFromDate, displayedComponents: .date)
                                        .labelsHidden()
                                        .datePickerStyle(.compact)
                                        .environment(\.locale, Locale(identifier: "vi_VN"))
                                        .onChange(of: customFromDate) { newVal in
                                            if newVal > customToDate { customToDate = newVal }
                                            Task { await loadReport() }
                                        }
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 4) {
                                    Text("Đến")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(t.muted)
                                    DatePicker("Đến ngày", selection: $customToDate, displayedComponents: .date)
                                        .labelsHidden()
                                        .datePickerStyle(.compact)
                                        .environment(\.locale, Locale(identifier: "vi_VN"))
                                        .onChange(of: customToDate) { newVal in
                                            if newVal < customFromDate { customFromDate = newVal }
                                            Task { await loadReport() }
                                        }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                            .background(t.surface)
                        }

                        Divider().overlay(t.line)

                        if isLoading && report == nil {
                            Spacer()
                            ProgressView("Đang tổng hợp báo cáo...")
                            Spacer()
                        } else if let err = errorMsg {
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
                                Button("Thử lại") { Task { await loadReport() } }
                                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                            }
                            Spacer()
                        } else if let r = report {
                            ScrollView {
                                VStack(spacing: 12) {
                                    // 2x2 KPI Cards
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                        kpiCard("Doanh thu thuần", NHFormat.moneyVND(r.net_revenue ?? 0), sub: "\(r.invoice_count ?? 0) đơn hoàn thành", accent: t.accent, t: t)
                                        kpiCard("Lợi nhuận gộp", NHFormat.moneyVND(r.gross_profit ?? 0), sub: "Giá vốn: \(NHFormat.money(r.total_cogs ?? 0))", accent: (r.gross_profit ?? 0) >= 0 ? t.success : t.danger, t: t)
                                        kpiCard("Thực thu trên đơn", NHFormat.moneyVND(r.total_paid ?? 0), sub: "Trả hàng: \(NHFormat.money(r.total_returns ?? 0))", accent: t.ink, t: t)
                                        kpiCard("Ghi nợ phát sinh", NHFormat.moneyVND(r.total_debt_added ?? 0), sub: "Doanh thu gốc: \(NHFormat.money(r.gross_revenue ?? 0))", accent: t.danger, t: t)
                                    }

                                    // Sub-tab Picker
                                    Picker("Chi tiết", selection: $subTab) {
                                        Text("Top hàng (\(r.top_products?.count ?? 0))").tag(0)
                                        Text("Top khách (\(r.all_customers?.count ?? 0))").tag(1)
                                        Text("Đơn gần đây").tag(2)
                                    }
                                    .pickerStyle(.segmented)

                                    if subTab == 0 {
                                        topProductsSection(r.top_products ?? [], t: t)
                                    } else if subTab == 1 {
                                        topCustomersSection(r.all_customers ?? r.top_customers ?? [], t: t)
                                    } else {
                                        recentInvoicesSection(r.recent_invoices ?? [], t: t)
                                    }
                                }
                                .padding(12)
                            }
                            .refreshable { await loadReport() }
                        }
                    }
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("Tổng quan doanh thu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadReport() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(t.accent)
                    }
                }
            }
            .task {
                if !store.isStaffMode {
                    await loadReport()
                }
            }
            .sheet(item: $selectedCustomerForProducts) { cust in
                ReportCustomerProductsSheet(
                    customerName: cust.name ?? "Khách lẻ",
                    period: period,
                    initialFromDate: customFromDate,
                    initialToDate: customToDate
                )
            }
            .alert("Nhập mã PIN Chủ cửa hàng", isPresented: $showPinPrompt) {
                SecureField("Mã PIN", text: $pinInput)
                    .keyboardType(.numberPad)
                Button("Hủy", role: .cancel) { pinInput = "" }
                Button("Xác nhận") {
                    let entered = pinInput
                    pinInput = ""
                    Task {
                        if await store.unlockOwnerMode(pin: entered) {
                            await loadReport()
                        }
                    }
                }
            }
        }
    }

    private func kpiCard(_ title: String, _ value: String, sub: String, accent: Color, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(t.muted)
            Text(value)
                .font(.headline.weight(.heavy))
                .foregroundColor(accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.caption2)
                .foregroundColor(t.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
    }

    private func topProductsSection(_ list: [ReportTopProduct], t: NHThemeId) -> some View {
        VStack(spacing: 8) {
            if list.isEmpty {
                emptyBox("Chưa có sản phẩm bán ra trong kỳ này.", t: t)
            } else {
                ForEach(Array(list.enumerated()), id: \.offset) { idx, p in
                    HStack(spacing: 10) {
                        Text("#\(idx + 1)")
                            .font(.caption.weight(.heavy))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(idx < 3 ? t.accent : t.secondaryFill)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name ?? p.code ?? "")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(p.code ?? "") · SL: \(NHFormat.qty(p.qty ?? 0)) \(p.unit ?? "")")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(NHFormat.moneyVND(p.revenue ?? 0))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                            Text("Lãi: \(NHFormat.money(p.profit ?? 0))")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor((p.profit ?? 0) >= 0 ? t.success : t.danger)
                                .monospacedDigit()
                        }
                    }
                    .padding(11)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(t.line, lineWidth: 1))
                }
            }
        }
    }

    private func topCustomersSection(_ list: [ReportTopCustomer], t: NHThemeId) -> some View {
        VStack(spacing: 8) {
            if list.isEmpty {
                emptyBox("Chưa có khách mua hàng trong kỳ này.", t: t)
            } else {
                ForEach(list) { c in
                    Button {
                        selectedCustomerForProducts = c
                    } label: {
                        HStack(spacing: 10) {
                            Text("#\(c.rank ?? 0)")
                                .font(.caption.weight(.heavy))
                                .foregroundColor(.white)
                                .frame(width: 26, height: 26)
                                .background((c.rank ?? 99) <= 3 ? t.accent : t.secondaryFill)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name ?? "Khách lẻ")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(t.ink)
                                    .lineLimit(1)
                                Text("\(c.count ?? 0) đơn\((c.phone ?? "").isEmpty ? "" : " · \(c.phone!)") · Chạm xem món đã mua")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                            Spacer()
                            Text(NHFormat.moneyVND(c.revenue ?? 0))
                                .font(.subheadline.weight(.heavy))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }
                        .padding(11)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(t.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func recentInvoicesSection(_ list: [ReportRecentInvoice], t: NHThemeId) -> some View {
        VStack(spacing: 8) {
            if list.isEmpty {
                emptyBox("Chưa có hóa đơn nào trong kỳ này.", t: t)
            } else {
                ForEach(list) { inv in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(inv.code ?? "") · \(inv.customer_name ?? "Khách lẻ")")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(1)
                            Text(NHFormat.formatDateTimeVN(inv.created_at))
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(NHFormat.moneyVND(inv.total_payable ?? 0))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                                .monospacedDigit()
                            if (inv.debt_added ?? 0) > 0 {
                                Text("Nợ +\(NHFormat.money(inv.debt_added ?? 0))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.danger)
                            }
                        }
                    }
                    .padding(11)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(t.line, lineWidth: 1))
                }
            }
        }
    }

    private func emptyBox(_ msg: String, t: NHThemeId) -> some View {
        Text(msg)
            .font(.subheadline)
            .foregroundColor(t.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    private func loadReport() async {
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            let path: String
            if period == "custom" {
                let fromStr = formatYMD(min(customFromDate, customToDate))
                let toStr = formatYMD(max(customFromDate, customToDate))
                path = "/api/reports?period=custom&from=\(fromStr)&to=\(toStr)"
            } else {
                path = "/api/reports?period=\(period)"
            }
            let res: ReportsResponse = try await APIClient.shared.request(path)
            report = res
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

private struct ReportCustomerProductsSheet: View {
    let customerName: String
    let period: String

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var activePeriod: String
    @State private var customFromDate: Date
    @State private var customToDate: Date
    @State private var sortBy: String = "revenue" // "revenue" (Tổng tiền) | "qty" (Số lượng)
    @State private var searchText: String = ""
    @State private var res: ReportCustomerProductsResponse? = nil
    @State private var isLoading = true
    @State private var showPrintPreview = false

    private let periodOptions: [(String, String)] = [
        ("custom", "Tùy chỉnh"),
        ("day", "Hôm nay"),
        ("week", "7 ngày"),
        ("month", "Tháng này"),
        ("quarter", "Quý này"),
        ("year", "Năm nay"),
        ("all", "Tất cả")
    ]

    init(customerName: String, period: String, initialFromDate: Date = Date(), initialToDate: Date = Date()) {
        self.customerName = customerName
        self.period = period
        _activePeriod = State(initialValue: period)
        _customFromDate = State(initialValue: initialFromDate)
        _customToDate = State(initialValue: initialToDate)
    }

    private func formatYMD(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: d)
    }

    private func formatDMY(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy"
        return df.string(from: d)
    }

    private var activePeriodLabel: String {
        if activePeriod == "custom" {
            return "\(formatDMY(min(customFromDate, customToDate))) - \(formatDMY(max(customFromDate, customToDate)))"
        }
        return periodOptions.first(where: { $0.0 == activePeriod })?.1 ?? activePeriod
    }

    private var displayedProducts: [ReportCustomerProductRow] {
        let base = res?.products ?? []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [ReportCustomerProductRow]
        if q.isEmpty {
            filtered = base
        } else {
            filtered = base.filter { p in
                let hay = NHFormat.normalizeVN("\(p.product_name ?? "") \(p.product_code ?? "") \(p.unit ?? "")")
                return NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q)
            }
        }
        return filtered.sorted { a, b in
            if sortBy == "qty" {
                let qa = a.total_qty ?? 0
                let qb = b.total_qty ?? 0
                if abs(qa - qb) > 0.0001 { return qa > qb }
                return (a.total_revenue ?? 0) > (b.total_revenue ?? 0)
            } else {
                let ra = a.total_revenue ?? 0
                let rb = b.total_revenue ?? 0
                if abs(ra - rb) > 0.01 { return ra > rb }
                return (a.total_qty ?? 0) > (b.total_qty ?? 0)
            }
        }
    }

    private var displayedTotalQty: Double {
        displayedProducts.reduce(0) { $0 + ($1.total_qty ?? 0) }
    }

    private var displayedTotalRevenue: Double {
        displayedProducts.reduce(0) { $0 + ($1.total_revenue ?? 0) }
    }

    var body: some View {
        let t = theme.themeId
        let rows = displayedProducts
        NavigationStack {
            VStack(spacing: 0) {
                // Period chips + Sort (Tổng tiền / Số lượng) + Search
                VStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(periodOptions, id: \.0) { pid, label in
                                let active = activePeriod == pid
                                Button(label) {
                                    activePeriod = pid
                                    Haptics.light()
                                    Task { await loadData() }
                                }
                                .font(.caption.weight(.bold))
                                .foregroundColor(active ? .white : t.ink)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(active ? t.accent : t.surface2)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                    }

                    if activePeriod == "custom" {
                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Text("Từ")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.muted)
                                DatePicker("Từ ngày", selection: $customFromDate, displayedComponents: .date)
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                    .environment(\.locale, Locale(identifier: "vi_VN"))
                                    .onChange(of: customFromDate) { newVal in
                                        if newVal > customToDate { customToDate = newVal }
                                        Task { await loadData() }
                                    }
                            }
                            Spacer(minLength: 4)
                            HStack(spacing: 4) {
                                Text("Đến")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.muted)
                                DatePicker("Đến ngày", selection: $customToDate, displayedComponents: .date)
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                    .environment(\.locale, Locale(identifier: "vi_VN"))
                                    .onChange(of: customToDate) { newVal in
                                        if newVal < customFromDate { customFromDate = newVal }
                                        Task { await loadData() }
                                    }
                            }
                        }
                        .padding(.horizontal, 12)
                    }

                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundColor(t.muted)
                            TextField("Tìm tên / mã hàng...", text: $searchText)
                                .font(.caption)
                                .autocorrectionDisabled()
                            if !searchText.isEmpty {
                                Button { searchText = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundColor(t.muted)
                                }
                            }
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 34)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9))

                        Picker("Sắp xếp", selection: $sortBy) {
                            Text("Tổng tiền").tag("revenue")
                            Text("Số lượng").tag("qty")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 158)
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if isLoading {
                    Spacer()
                    ProgressView("Đang tải danh sách hàng khách đã mua...")
                    Spacer()
                } else if let r = res {
                    List {
                        Section {
                            HStack {
                                Text("Tổng đơn hàng")
                                Spacer()
                                Text("\(r.invoice_count ?? 0) đơn").fontWeight(.bold)
                            }
                            HStack {
                                Text("Tổng số lượng (\(rows.count) mã)")
                                Spacer()
                                Text(NHFormat.qty(displayedTotalQty))
                                    .fontWeight(.bold)
                                    .foregroundColor(sortBy == "qty" ? t.accent : t.ink)
                                    .monospacedDigit()
                            }
                            HStack {
                                Text("Tổng doanh thu")
                                Spacer()
                                Text(NHFormat.moneyVND(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (r.total_invoice_revenue ?? displayedTotalRevenue) : displayedTotalRevenue))
                                    .fontWeight(.heavy)
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                            }
                        }

                        Section("Sản phẩm đã mua (\(rows.count)) · Theo \(sortBy == "qty" ? "Số lượng" : "Tổng tiền")") {
                            if rows.isEmpty {
                                Text("Không có sản phẩm phù hợp.")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                            } else {
                                ForEach(rows) { p in
                                    HStack(alignment: .center, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(p.product_name ?? p.product_code ?? "")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundColor(t.ink)
                                            Text("\(p.product_code ?? "") · SL: \(NHFormat.qty(p.total_qty ?? 0)) \(p.unit ?? "") · \(p.invoice_count ?? 0) lần mua")
                                                .font(.caption2)
                                                .foregroundColor(t.muted)
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 2) {
                                            if sortBy == "qty" {
                                                Text("\(NHFormat.qty(p.total_qty ?? 0)) \(p.unit ?? "")")
                                                    .font(.subheadline.weight(.heavy))
                                                    .foregroundColor(t.accent)
                                                    .monospacedDigit()
                                                Text(NHFormat.moneyVND(p.total_revenue ?? 0))
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundColor(t.muted)
                                                    .monospacedDigit()
                                            } else {
                                                Text(NHFormat.moneyVND(p.total_revenue ?? 0))
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundColor(t.accent)
                                                    .monospacedDigit()
                                                Text("\(NHFormat.qty(p.total_qty ?? 0)) \(p.unit ?? "")")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundColor(t.muted)
                                                    .monospacedDigit()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                } else {
                    Spacer()
                    Text("Không tải được dữ liệu.")
                        .foregroundColor(t.muted)
                    Spacer()
                }
            }
            .background(t.bg)
            .navigationTitle(customerName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showPrintPreview = true
                    } label: {
                        Label("In / Chia sẻ", systemImage: "printer.fill")
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.accent)
                    .disabled(isLoading || rows.isEmpty)
                }
            }
            .task {
                await loadData()
            }
            .sheet(isPresented: $showPrintPreview) {
                ReceiptPreviewSheet(
                    title: "Báo cáo · \(customerName)",
                    jobName: "BaoCaoKhach_\(customerName)",
                    invoice: nil,
                    returnInvoice: nil,
                    customHTML: buildPrintableHTML(rows: rows)
                )
            }
        }
        .tint(t.accent)
    }

    private func loadData() async {
        isLoading = true
        defer { isLoading = false }
        let enc = customerName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? customerName
        let path: String
        if activePeriod == "custom" {
            let fromStr = formatYMD(min(customFromDate, customToDate))
            let toStr = formatYMD(max(customFromDate, customToDate))
            path = "/api/reports/customer-products?customer_name=\(enc)&period=custom&from=\(fromStr)&to=\(toStr)"
        } else {
            path = "/api/reports/customer-products?customer_name=\(enc)&period=\(activePeriod)"
        }
        res = try? await APIClient.shared.request(path)
    }

    private func escHtml(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private func buildPrintableHTML(rows: [ReportCustomerProductRow]) -> String {
        let storeName = escHtml((store.settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (store.settings.store_name ?? ""))
        let storeAddr = escHtml(store.settings.address ?? "")
        let storePhone = escHtml(store.settings.phone ?? "")
        let logoSrc = ReceiptLogoCache.shared.logoDataURL(for: store.settings)
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy HH:mm"
        let printedAt = df.string(from: Date())
        let invCount = res?.invoice_count ?? 0
        let grandRev = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (res?.total_invoice_revenue ?? displayedTotalRevenue)
            : displayedTotalRevenue

        let rowsHtml = rows.enumerated().map { idx, p in
            let code = escHtml(p.product_code ?? "")
            let name = escHtml(p.product_name ?? p.product_code ?? "")
            let unit = escHtml(p.unit ?? "")
            let qtyStr = NHFormat.qty(p.total_qty ?? 0)
            let cntStr = "\(p.invoice_count ?? 0)"
            let revStr = NHFormat.money(p.total_revenue ?? 0)
            return """
            <tr>
              <td style="border:1px solid #cbd5e1;padding:5px 4px;text-align:center;">\(idx + 1)</td>
              <td style="border:1px solid #cbd5e1;padding:5px 6px;"><b>\(name)</b><div style="font-size:10px;color:#64748b;">\(code)</div></td>
              <td style="border:1px solid #cbd5e1;padding:5px 4px;text-align:center;">\(unit)</td>
              <td style="border:1px solid #cbd5e1;padding:5px 6px;text-align:right;font-weight:\(sortBy == "qty" ? "800" : "600");color:\(sortBy == "qty" ? "#0f766e" : "#0f172a");">\(qtyStr)</td>
              <td style="border:1px solid #cbd5e1;padding:5px 4px;text-align:center;">\(cntStr)</td>
              <td style="border:1px solid #cbd5e1;padding:5px 6px;text-align:right;font-weight:\(sortBy == "revenue" ? "800" : "600");color:\(sortBy == "revenue" ? "#002f87" : "#0f172a");">\(revStr) đ</td>
            </tr>
            """
        }.joined()

        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
          body{font-family:-apple-system,Helvetica,Arial,sans-serif;margin:0;padding:12px;color:#0f172a;background:#fff;font-size:12px;}
          table{width:100%;border-collapse:collapse;}
          tr{page-break-inside:avoid;}
        </style>
        </head><body>
          <table style="margin-bottom:8px;">
            <tr>
              \(logoSrc.isEmpty ? "" : "<td style=\"width:72px;vertical-align:middle;\"><img src=\"\(logoSrc)\" style=\"max-width:64px;max-height:64px;object-fit:contain;display:block;\" /></td>")
              <td style="text-align:center;vertical-align:middle;">
                <div style="font-weight:800;font-size:15px;">\(storeName)</div>
                \(storeAddr.isEmpty ? "" : "<div style=\"font-size:10.5px;color:#334155;\">\(storeAddr)</div>")
                \(storePhone.isEmpty ? "" : "<div style=\"font-size:10.5px;color:#334155;\">ĐT: \(storePhone)</div>")
              </td>
            </tr>
          </table>
          <div style="text-align:center;font-weight:800;font-size:15.5px;margin:4px 0 2px;">BÁO CÁO HÀNG HÓA KHÁCH ĐÃ MUA</div>
          <div style="text-align:center;font-size:11px;color:#475569;margin-bottom:8px;">
            Khách hàng: <b style="color:#0f172a;">\(escHtml(customerName))</b> · Kỳ: <b>\(escHtml(activePeriodLabel))</b> · Xếp theo: <b>\(sortBy == "qty" ? "Số lượng" : "Tổng tiền")</b> · In lúc: \(printedAt)
          </div>
          <div style="display:flex;justify-content:space-between;background:#f1f5f9;border:1px solid #cbd5e1;border-radius:6px;padding:7px 10px;margin-bottom:8px;font-size:11.5px;">
            <span>Tổng đơn: <b>\(invCount)</b></span>
            <span>Mặt hàng: <b>\(rows.count)</b></span>
            <span>Tổng SL: <b>\(NHFormat.qty(displayedTotalQty))</b></span>
            <span>Tổng tiền: <b style="color:#002f87;">\(NHFormat.moneyVND(grandRev))</b></span>
          </div>
          <table>
            <thead>
              <tr style="background:#e2e8f0;font-weight:800;">
                <th style="border:1px solid #cbd5e1;padding:5px 4px;width:30px;">#</th>
                <th style="border:1px solid #cbd5e1;padding:5px 6px;text-align:left;">Hàng hóa</th>
                <th style="border:1px solid #cbd5e1;padding:5px 4px;width:46px;">ĐVT</th>
                <th style="border:1px solid #cbd5e1;padding:5px 6px;text-align:right;width:58px;">SL</th>
                <th style="border:1px solid #cbd5e1;padding:5px 4px;width:42px;">Lần</th>
                <th style="border:1px solid #cbd5e1;padding:5px 6px;text-align:right;width:92px;">Thành tiền</th>
              </tr>
            </thead>
            <tbody>
              \(rowsHtml)
              <tr style="background:#f8fafc;font-weight:800;">
                <td colspan="3" style="border:1px solid #cbd5e1;padding:6px;text-align:right;">TỔNG CỘNG</td>
                <td style="border:1px solid #cbd5e1;padding:6px;text-align:right;">\(NHFormat.qty(displayedTotalQty))</td>
                <td style="border:1px solid #cbd5e1;padding:6px;text-align:center;">\(invCount)</td>
                <td style="border:1px solid #cbd5e1;padding:6px;text-align:right;color:#002f87;">\(NHFormat.moneyVND(grandRev))</td>
              </tr>
            </tbody>
          </table>
        </body></html>
        """
    }
}
