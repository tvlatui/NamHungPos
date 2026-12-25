import SwiftUI

struct CustomersView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager

    @State private var searchText = ""
    @State private var debtOnly = false
    @State private var selectedGroup = "Tất cả"
    @State private var selectedCustomer: Customer?
    @State private var payDebtCustomer: Customer?
    @State private var showAddForm = false

    private var groups: [String] {
        let unique = Set(store.customers.compactMap { $0.group_name?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return ["Tất cả"] + unique.sorted()
    }

    private var filtered: [Customer] {
        let tokens = NHFormat.searchTokens(from: searchText)
        return store.customers.filter { c in
            if debtOnly && c.debt == 0 { return false }
            if selectedGroup != "Tất cả" && (c.group_name ?? "Khách lẻ") != selectedGroup { return false }
            if !tokens.isEmpty {
                guard let hay = store.customerSearchIndex[c.id] else { return false }
                return NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens)
            }
            return true
        }
    }

    var body: some View {
        let t = theme.themeId
        let list = filtered
        let totalDebt = list.reduce(0) { $0 + $1.debt }

        NavigationStack {
            VStack(spacing: 0) {
                // Compact Controls Row
                HStack(spacing: 8) {
                    Menu {
                        ForEach(groups, id: \.self) { g in
                            Button(g) { selectedGroup = g }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(selectedGroup)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(t.surface2)
                        .clipShape(Capsule())
                    }

                    Button {
                        debtOnly.toggle()
                        Haptics.light()
                    } label: {
                        Text("Chỉ nợ")
                            .font(.caption.weight(.bold))
                            .foregroundColor(debtOnly ? .white : t.ink)
                            .padding(.horizontal, 11)
                            .frame(height: 32)
                            .background(debtOnly ? t.accent : t.surface2)
                            .clipShape(Capsule())
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(list.count) khách")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(t.muted)
                        Text(NHFormat.moneyVND(totalDebt))
                            .font(.caption.weight(.heavy))
                            .foregroundColor(totalDebt > 0 ? t.danger : t.success)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                // Compact Rows: Name | Debt | Thu nợ button
                List(list) { c in
                    HStack(spacing: 10) {
                        Text(c.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                            .lineLimit(2)
                        Spacer(minLength: 6)
                        Text(NHFormat.moneyVND(c.debt))
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(c.debt > 0 ? t.danger : (c.debt < 0 ? t.info : t.muted))
                            .monospacedDigit()
                        if c.debt > 0 {
                            Button("Thu nợ") {
                                payDebtCustomer = c
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(t.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .buttonStyle(.plain)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(t.muted.opacity(0.6))
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedCustomer = c
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await store.syncAll(force: true)
                }
            }
            .background(t.bg)
            .navigationTitle("Khách hàng")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Tìm mã, tên, SĐT khách hàng...")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddForm = true
                    } label: {
                        Image(systemName: "plus").fontWeight(.bold)
                    }
                }
            }
            .sheet(item: $selectedCustomer) { cust in
                CustomerDetailSheet(customer: cust)
            }
            .sheet(item: $payDebtCustomer) { cust in
                PayDebtSheet(customer: cust)
            }
            .sheet(isPresented: $showAddForm) {
                CustomerFormSheet(editing: nil, onSaved: nil)
            }
        }
    }
}

// MARK: - Customer Detail Sheet

private struct CustomerDetailSheet: View {
    let customer: Customer

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var history: [CustomerHistoryEntry] = []
    @State private var historyInvoices: [Invoice] = []
    @State private var historyReturns: [ReturnInvoice] = []
    @State private var isLoadingHistory = false
    private struct PrintModeItem: Identifiable {
        let id: Int
    }

    @State private var showPayDebt = false
    @State private var showAdjustDebt = false
    @State private var showEditForm = false
    @State private var showDeleteConfirm = false
    @State private var printModeItem: PrintModeItem? = nil
    @State private var openedInvoice: Invoice? = nil
    @State private var openedReturn: ReturnInvoice? = nil
    @State private var openedPaymentReceipt: CompletedDebtReceipt? = nil
    @State private var loadingDocId: String? = nil
    @State private var zaloStatus: ZaloCustomerCareStatus? = nil
    @State private var isUpdatingZalo: Bool = false
    @State private var showZaloEditAlert: Bool = false
    @State private var zaloTargetDraft: String = ""

    private var latest: Customer {
        store.customers.first(where: { $0.id == customer.id }) ?? customer
    }

    var body: some View {
        let t = theme.themeId
        let c = latest
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Summary Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.name)
                                .font(.title3.weight(.bold))
                                .foregroundColor(t.ink)
                            Text("· \(c.code)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            Spacer()
                        }

                        if let phone = c.phone, !phone.isEmpty {
                            Label(phone, systemImage: "phone.fill")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                        if let addr = c.address, !addr.isEmpty {
                            Label(addr, systemImage: "mappin.and.ellipse")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }

                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Nợ hiện tại").font(.caption).foregroundColor(t.muted)
                                Text(NHFormat.moneyVND(c.debt))
                                    .font(.headline.weight(.heavy))
                                    .foregroundColor(c.debt > 0 ? t.danger : (c.debt < 0 ? t.info : t.success))
                                    .monospacedDigit()
                            }
                            Divider().frame(height: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tổng mua").font(.caption).foregroundColor(t.muted)
                                Text(NHFormat.moneyVND(c.total_sales ?? 0))
                                    .font(.headline.weight(.bold))
                                    .foregroundColor(t.ink)
                                    .monospacedDigit()
                            }
                            Spacer()
                        }
                        .padding(.top, 4)

                        // Action Buttons — Grouped logically: Debt -> Print -> Profile
                        VStack(spacing: 8) {
                            // Row 1: Tiền & Công nợ
                            HStack(spacing: 8) {
                                if c.debt > 0 {
                                    Button {
                                        showPayDebt = true
                                    } label: {
                                        Label("Thu nợ", systemImage: "banknote.fill")
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)
                                    }
                                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                                }

                                Button {
                                    showAdjustDebt = true
                                } label: {
                                    Label("Điều chỉnh nợ", systemImage: "slider.horizontal.3")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)
                                }
                                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                            }

                            // Row 2: In & Đối chiếu công nợ
                            HStack(spacing: 8) {
                                Button {
                                    printModeItem = PrintModeItem(id: 1)
                                } label: {
                                    Label("Công nợ chi tiết", systemImage: "list.bullet.rectangle.portrait")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)
                                }
                                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))

                                Button {
                                    printModeItem = PrintModeItem(id: 0)
                                } label: {
                                    Label("In lịch sử & TT", systemImage: "printer.fill")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)
                                }
                                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                            }

                            // Row 3: Hồ sơ khách hàng
                            HStack(spacing: 8) {
                                Button {
                                    showEditForm = true
                                } label: {
                                    Label("Sửa thông tin", systemImage: "pencil")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)
                                }
                                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))

                                if !store.isStaffMode {
                                    Button {
                                        if Int(c.debt.rounded()) != 0 {
                                            store.showToast("Khách còn nợ \(NHFormat.moneyVND(c.debt)) — cần thu hết nợ về 0 trước khi xóa!", isError: true)
                                        } else {
                                            showDeleteConfirm = true
                                        }
                                    } label: {
                                        Label("Xóa KH", systemImage: "trash")
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)
                                    }
                                    .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: true, fullWidth: true))
                                }
                            }

                            // Row 4: Zalo CSKH
                            if let zs = zaloStatus {
                                VStack(spacing: 6) {
                                    HStack(spacing: 8) {
                                        Image(systemName: "bubble.left.and.bubble.right.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(zs.inCare == true ? t.info : t.muted)
                                        if zs.inCare == true {
                                            Text("Zalo: \(zs.target ?? c.phone ?? c.name)")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.ink)
                                                .lineLimit(1)
                                            Spacer()
                                            if !store.isStaffMode {
                                                Button("Sửa") {
                                                    zaloTargetDraft = zs.target ?? c.phone ?? c.name
                                                    showZaloEditAlert = true
                                                }
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.ink)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(t.surface)
                                                .clipShape(Capsule())
                                                .disabled(isUpdatingZalo)

                                                Button {
                                                    Task { await setZaloCareState(c, enabled: false, targetOverride: zs.target) }
                                                } label: {
                                                    Text("Tắt")
                                                }
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.danger)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(t.dangerSoft)
                                                .clipShape(Capsule())
                                                .disabled(isUpdatingZalo)

                                                Button {
                                                    Task { await sendLatestInvoiceZalo(c, target: zs.target ?? c.phone ?? c.name) }
                                                } label: {
                                                    if isUpdatingZalo {
                                                        ProgressView().scaleEffect(0.75)
                                                    } else {
                                                        Text("Gửi HĐ")
                                                    }
                                                }
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(t.info)
                                                .clipShape(Capsule())
                                                .disabled(isUpdatingZalo)
                                            }
                                        } else {
                                            Text("Zalo CSKH")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(t.muted)
                                            Spacer()
                                            if !store.isStaffMode {
                                                Button {
                                                    zaloTargetDraft = (c.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? c.name : (c.phone ?? "")
                                                    showZaloEditAlert = true
                                                } label: {
                                                    if isUpdatingZalo {
                                                        ProgressView().scaleEffect(0.75)
                                                    } else {
                                                        Text("Bật CSKH")
                                                    }
                                                }
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.info)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 5)
                                                .background(t.info.opacity(0.12))
                                                .clipShape(Capsule())
                                                .disabled(isUpdatingZalo)
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // History Section
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Lịch sử giao dịch (\(history.count))")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            if isLoadingHistory { ProgressView().scaleEffect(0.8) }
                        }

                        if history.isEmpty && !isLoadingHistory {
                            Text("Chưa có giao dịch nào.")
                                .font(.subheadline)
                                .foregroundColor(t.muted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(history, id: \.stableId) { h in
                                let rawType = (h.doc_type ?? h.kind ?? "Chứng từ").trimmingCharacters(in: .whitespacesAndNewlines)
                                let lowerKind = (h.kind ?? rawType).lowercased()
                                let isInvoiceRow = lowerKind == "invoice" || (h.code ?? "").uppercased().hasPrefix("HD")
                                let isReturnRow = lowerKind == "return" || (h.code ?? "").uppercased().hasPrefix("TH") || (h.code ?? "").uppercased().hasPrefix("DT")
                                let isPaymentRow = lowerKind == "payment" || lowerKind == "debt_payment" || (h.code ?? "").uppercased().hasPrefix("PT")
                                let isTappable = isInvoiceRow || isReturnRow || isPaymentRow
                                let typeLabel: String = {
                                    switch rawType.lowercased() {
                                    case "invoice": return "Hóa đơn"
                                    case "debt_payment", "payment": return "Thu nợ"
                                    case "debt_adjustment", "adjustment": return "Điều chỉnh"
                                    case "return": return "Trả hàng"
                                    default: return rawType.isEmpty ? "Chứng từ" : rawType
                                    }
                                }()

                                Button {
                                    guard isTappable else { return }
                                    Haptics.light()
                                    Task { await openHistoryEntry(h, customer: c, isInvoice: isInvoiceRow, isReturn: isReturnRow, isPayment: isPaymentRow) }
                                } label: {
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(typeLabel)
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundColor(t.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(t.accentSoft)
                                                    .clipShape(Capsule())
                                                Text(h.code ?? "")
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundColor(t.ink)
                                            }
                                            Text(h.created_at ?? "")
                                                .font(.caption)
                                                .foregroundColor(t.muted)
                                            if let note = h.note, !note.isEmpty {
                                                Text(note)
                                                    .font(.caption)
                                                    .foregroundColor(t.muted)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 3) {
                                            let amt = h.amount ?? h.net_amount ?? 0
                                            Text(NHFormat.moneyVND(amt))
                                                .font(.subheadline.weight(.bold))
                                                .foregroundColor(t.ink)
                                                .monospacedDigit()
                                            if let dc = h.debt_change, dc != 0 {
                                                Text("\(dc > 0 ? "+" : "")\(NHFormat.moneyVND(dc))")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundColor(dc > 0 ? t.danger : t.success)
                                                    .monospacedDigit()
                                            }
                                        }
                                        if loadingDocId == h.stableId {
                                            ProgressView().scaleEffect(0.75)
                                        } else if isTappable {
                                            Image(systemName: "chevron.right")
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(t.muted)
                                        }
                                    }
                                    .padding(11)
                                    .background(t.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(t.line, lineWidth: 1))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Chi tiết khách hàng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .task {
                await loadHistory()
                await loadZaloStatus()
            }
            .sheet(isPresented: $showPayDebt) {
                PayDebtSheet(customer: c) {
                    Task { await loadHistory() }
                }
            }
            .sheet(isPresented: $showAdjustDebt) {
                AdjustDebtSheet(customer: c) {
                    Task { await loadHistory() }
                }
            }
            .sheet(isPresented: $showEditForm) {
                CustomerFormSheet(editing: c, onSaved: nil)
            }
            .sheet(item: $printModeItem) { item in
                CustomerHistoryPrintSheet(customer: c, initialMode: item.id)
            }
            .sheet(item: $openedInvoice, onDismiss: {
                Task { await loadHistory() }
            }) { inv in
                InvoiceDetailSheet(invoice: inv)
            }
            .sheet(item: $openedReturn, onDismiss: {
                Task { await loadHistory() }
            }) { ret in
                ReturnInvoiceDetailSheet(returnInvoice: ret)
            }
            .sheet(item: $openedPaymentReceipt) { rcp in
                ReceiptPreviewSheet(
                    title: "Phiếu thu \(rcp.code)",
                    jobName: "PhieuThu_\(rcp.code)",
                    invoice: nil,
                    returnInvoice: nil,
                    customHTML: rcp.html,
                    zaloContext: rcp.zaloContext
                )
            }
            .alert("Tên Zalo / SĐT chăm sóc", isPresented: $showZaloEditAlert) {
                TextField("Tên Zalo hoặc SĐT", text: $zaloTargetDraft)
                Button("Hủy", role: .cancel) {}
                Button("Lưu & Bật") {
                    let clean = zaloTargetDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await setZaloCareState(c, enabled: true, targetOverride: clean) }
                }
            }
            .confirmationDialog("Xóa khách hàng \(c.name)?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Xóa khách hàng", role: .destructive) {
                    Task {
                        do {
                            try await store.deleteCustomer(id: c.id)
                            dismiss()
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                        }
                    }
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                Text("Các hóa đơn cũ và lịch sử thu tiền Sổ quỹ vẫn được giữ nguyên.")
            }
        }
    }

    private func loadHistory() async {
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        if let res: CustomerHistoryResponse = try? await APIClient.shared.request("/api/customers/\(customer.id)/history") {
            history = res.history ?? []
            historyInvoices = res.invoices ?? []
            historyReturns = res.returns ?? []
        }
    }

    private func loadZaloStatus() async {
        let c = latest
        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "customer_id", value: String(c.id)),
            URLQueryItem(name: "phone", value: c.phone ?? ""),
            URLQueryItem(name: "name", value: c.name)
        ]
        let qs = comps.percentEncodedQuery ?? "customer_id=\(c.id)"
        if let res: ZaloCustomerCareStatus = try? await APIClient.shared.request("/api/zalo-hub/customer-status?\(qs)") {
            zaloStatus = res
        }
    }

    private func sendLatestInvoiceZalo(_ c: Customer, target: String) async {
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTarget.isEmpty else {
            store.showToast("Chưa có tên Zalo", isError: true)
            return
        }
        isUpdatingZalo = true
        defer { isUpdatingZalo = false }
        do {
            _ = try await APIClient.shared.requestRaw(
                "/api/zalo-hub/proxy/api/test/customer-invoice",
                method: "POST",
                body: ["customer_id": c.id, "target": cleanTarget]
            )
            store.showToast("Đã xếp hàng gửi HĐ")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func setZaloCareState(_ c: Customer, enabled: Bool, targetOverride: String?) async {
        isUpdatingZalo = true
        defer { isUpdatingZalo = false }
        do {
            let state: ZaloStateResponse = try await APIClient.shared.request("/api/zalo-hub/proxy/api/state")
            var list = state.config?.customerZaloMap ?? []
            let phone = (c.phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let overrideClean = (targetOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let target = !overrideClean.isEmpty ? overrideClean : (phone.isEmpty ? c.name : phone)
            if let idx = list.firstIndex(where: { $0.customer_id == c.id }) {
                list[idx].enabled = enabled
                list[idx].auto_send = enabled
                if !overrideClean.isEmpty {
                    list[idx].zalo_target = overrideClean
                    list[idx].zalo_name = overrideClean
                }
            } else {
                list.insert(
                    ZaloCareCustomer(
                        customer_id: c.id,
                        customer_code: c.code,
                        customer_name: c.name,
                        phone: phone,
                        debt: c.debt,
                        zalo_target: target,
                        zalo_name: target,
                        enabled: enabled,
                        auto_send: enabled
                    ),
                    at: 0
                )
            }
            let payload: [[String: Any]] = list.map { item in
                [
                    "customer_id": item.customer_id ?? 0,
                    "customer_code": item.customer_code ?? "",
                    "customer_name": item.customer_name ?? "",
                    "phone": item.phone ?? "",
                    "debt": item.debt ?? 0,
                    "zalo_target": item.zalo_target ?? item.resolvedTarget,
                    "zalo_name": item.zalo_name ?? item.resolvedTarget,
                    "enabled": item.isActive,
                    "auto_send": item.isActive
                ]
            }
            _ = try await APIClient.shared.requestRaw(
                "/api/zalo-hub/proxy/api/config",
                method: "POST",
                body: ["customerZaloMap": payload]
            )
            await loadZaloStatus()
            await store.refreshZaloSummary()
            store.showToast(enabled ? "Đã lưu CSKH Zalo" : "Đã tắt CSKH Zalo")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func openHistoryEntry(_ h: CustomerHistoryEntry, customer c: Customer, isInvoice: Bool, isReturn: Bool, isPayment: Bool) async {
        if isInvoice {
            if let hid = h.id {
                if let cached = historyInvoices.first(where: { $0.id == hid }) ?? store.invoices.first(where: { $0.id == hid }) {
                    openedInvoice = cached
                    return
                }
                loadingDocId = h.stableId
                defer { loadingDocId = nil }
                if let res: SingleInvoiceResponse = try? await APIClient.shared.request("/api/invoices/\(hid)"),
                   let loaded = res.invoice {
                    openedInvoice = loaded
                    return
                }
            }
            if let code = h.code, !code.isEmpty,
               let byCode = historyInvoices.first(where: { $0.code == code }) ?? store.invoices.first(where: { $0.code == code }) {
                openedInvoice = byCode
                return
            }
            store.showToast("Không tải được chi tiết hóa đơn \(h.code ?? "")", isError: true)
            return
        }

        if isReturn {
            if let hid = h.id,
               let ret = historyReturns.first(where: { $0.id == hid }) ?? store.returnInvoices.first(where: { $0.id == hid }) {
                openedReturn = ret
                return
            }
            if let code = h.code, !code.isEmpty,
               let ret = historyReturns.first(where: { $0.displayCode == code }) ?? store.returnInvoices.first(where: { $0.displayCode == code }) {
                openedReturn = ret
                return
            }
            store.showToast("Không tìm thấy chi tiết phiếu trả hàng \(h.code ?? "")", isError: true)
            return
        }

        if isPayment {
            let paidAmt = abs(h.amount ?? h.paid ?? h.debt_change ?? 0)
            let code = (h.code ?? "").isEmpty ? "PT" : (h.code ?? "PT")
            let html = ReceiptHTMLBuilder.buildDebtReceiptHTML(
                code: code,
                createdAt: NHFormat.formatDateTimeVN(h.created_at),
                customerName: c.name,
                customerCode: c.code,
                customerPhone: c.phone,
                customerAddress: c.address,
                paymentMethod: h.payment_method ?? "Tiền mặt",
                note: h.note ?? "Thu nợ khách hàng",
                oldDebt: c.debt + paidAmt,
                paidAmount: paidAmt,
                newDebt: c.debt,
                settings: store.settings
            )
            let payCtx = ZaloReceiptContext(
                source: "pos_payment_btn",
                customerId: c.id,
                customerPhone: c.phone,
                customerName: c.name,
                fallbackText: "Phiếu thu \(code) — \(c.name) — Đã thu \(NHFormat.moneyVND(paidAmt))",
                meta: [
                    "payment_code": code,
                    "customer_name": c.name,
                    "paid_amount": paidAmt,
                    "old_debt": c.debt + paidAmt,
                    "new_debt": c.debt,
                    "payment_method": h.payment_method ?? "Tiền mặt"
                ]
            )
            openedPaymentReceipt = CompletedDebtReceipt(code: code, html: html, zaloContext: payCtx)
        }
    }
}

// MARK: - Pay Debt Sheet (with VietQR + Instant Receipt Print/Share)

private struct CompletedDebtReceipt: Identifiable {
    let id = UUID()
    let code: String
    let html: String
    let zaloContext: ZaloReceiptContext?
}

struct PayDebtSheet: View {
    let customer: Customer
    var onDone: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var amountText = ""
    @State private var isDefaultPrefill = true
    @State private var method = "Tiền mặt"
    @State private var note = "Thu nợ khách hàng"
    @State private var showQR = false
    @State private var isSaving = false
    @State private var completedReceipt: CompletedDebtReceipt? = nil

    private let quickAmountsRow1: [(String, Double)] = [
        ("100k", 100_000),
        ("200k", 200_000),
        ("500k", 500_000),
        ("1 Triệu", 1_000_000)
    ]

    private let quickAmountsRow2: [(String, Double)] = [
        ("2 Triệu", 2_000_000),
        ("5 Triệu", 5_000_000),
        ("10 Triệu", 10_000_000)
    ]

    private var amountVal: Double {
        max(0, NHFormat.parseMoney(amountText))
    }

    private var remainingDebt: Double {
        (customer.debt - amountVal).rounded()
    }

    private var isFullPayoff: Bool {
        customer.debt > 0 && amountVal == customer.debt
    }

    private var submitButtonTitle: String {
        if amountVal <= 0 {
            return "Thu tiền"
        }
        if isFullPayoff {
            return "Thu hết nợ · \(NHFormat.moneyVND(amountVal))"
        }
        return "Thu tiền · \(NHFormat.moneyVND(amountVal))"
    }

    private func addQuickAmount(_ delta: Double) {
        let base = isDefaultPrefill ? 0 : amountVal
        isDefaultPrefill = false
        amountText = NHFormat.money(base + delta)
        Haptics.light()
    }

    private func quickChip(_ label: String, amount: Double, t: NHThemeId) -> some View {
        Button {
            addQuickAmount(amount)
        } label: {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundColor(t.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section("Thu nợ: \(customer.name)") {
                    HStack {
                        Text("Dư nợ hiện tại")
                        Spacer()
                        Text(NHFormat.moneyVND(customer.debt))
                            .fontWeight(.heavy)
                            .foregroundColor(customer.debt > 0 ? t.danger : (customer.debt < 0 ? t.info : t.success))
                            .monospacedDigit()
                    }
                    HStack(spacing: 6) {
                        Text("Số tiền thu")
                        Spacer()
                        TextField("0", text: $amountText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.body.weight(.bold))
                            .moneyInputFormat($amountText)
                            .onChange(of: amountText) { newVal in
                                if NHFormat.parseMoney(newVal) != customer.debt {
                                    isDefaultPrefill = false
                                }
                            }
                        if !amountText.isEmpty {
                            Button {
                                amountText = ""
                                isDefaultPrefill = false
                                Haptics.light()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(t.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        Text("Còn lại sau thu")
                            .font(.caption)
                            .foregroundColor(t.muted)
                        Spacer()
                        Text(remainingDebt == 0 && amountVal > 0 ? "0 đ" : NHFormat.moneyVND(remainingDebt))
                            .font(.caption.weight(.bold))
                            .foregroundColor(remainingDebt > 0 ? t.danger : (remainingDebt < 0 ? t.info : t.success))
                            .monospacedDigit()
                    }

                    Picker("Hình thức", selection: $method) {
                        Text("Tiền mặt").tag("Tiền mặt")
                        Text("Chuyển khoản").tag("Chuyển khoản")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: method) { m in
                        if m == "Chuyển khoản" { showQR = true }
                    }

                    TextField("Ghi chú phiếu thu", text: $note)

                    // Quick-amount cumulative suggestion chips right under "Thu nợ khách hàng"
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cộng nhanh tiền thu (chạm nhiều lần để cộng dồn)")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(t.muted)

                        HStack(spacing: 7) {
                            ForEach(quickAmountsRow1, id: \.0) { label, val in
                                quickChip(label, amount: val, t: t)
                            }
                        }

                        HStack(spacing: 7) {
                            ForEach(quickAmountsRow2, id: \.0) { label, val in
                                quickChip(label, amount: val, t: t)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Primary submit button (large) + Centered smaller Hiện VietQR button below it (separate rows to prevent Form tap bubbling)
                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSaving {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: isFullPayoff ? "checkmark.circle.fill" : "banknote.fill")
                                    .font(.system(size: 16, weight: .bold))
                            }
                            Text(isSaving ? "Đang lưu phiếu thu..." : submitButtonTitle)
                                .font(.system(size: 16, weight: .heavy))
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: false, fullWidth: true))
                    .disabled(isSaving || amountVal <= 0)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                    HStack {
                        Spacer()
                        Button {
                            showQR.toggle()
                            Haptics.light()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 13, weight: .bold))
                                Text(showQR ? "Ẩn VietQR" : "Hiện VietQR")
                                    .font(.system(size: 13.5, weight: .bold))
                            }
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        Spacer()
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }

                if showQR {
                    Section("Mã VietQR nhận tiền") {
                        VietQRCardView(settings: store.settings, amount: amountVal, addInfo: nil)
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .navigationTitle("Thu nợ khách hàng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
            }
            .onAppear {
                amountText = customer.debt > 0 ? NHFormat.money(customer.debt) : ""
                isDefaultPrefill = customer.debt > 0
            }
            .sheet(item: $completedReceipt, onDismiss: { dismiss() }) { rcp in
                ReceiptPreviewSheet(
                    title: "Phiếu thu \(rcp.code)",
                    jobName: "PhieuThu_\(rcp.code)",
                    invoice: nil,
                    returnInvoice: nil,
                    customHTML: rcp.html,
                    zaloContext: rcp.zaloContext,
                    onClose: { dismiss() }
                )
            }
        }
    }

    private func submit() async {
        isSaving = true
        defer { isSaving = false }
        let oldDebt = customer.debt
        let paidInput = amountVal
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let res = try await store.payCustomerDebt(
                customerId: customer.id,
                amount: paidInput,
                method: method,
                note: trimmedNote.isEmpty ? "Thu nợ khách hàng" : trimmedNote
            )
            onDone?()
            Haptics.success()

            let paidFinal = res.paid_amount ?? paidInput
            let newDebtFinal = res.new_debt ?? max(0, (oldDebt - paidFinal).rounded())
            let receiptCode = (res.code ?? "").isEmpty ? "PT" : (res.code ?? "PT")
            let df = DateFormatter()
            df.dateFormat = "dd/MM/yyyy HH:mm"
            let nowText = df.string(from: Date())

            let html = ReceiptHTMLBuilder.buildDebtReceiptHTML(
                code: receiptCode,
                createdAt: nowText,
                customerName: customer.name,
                customerCode: customer.code,
                customerPhone: customer.phone,
                customerAddress: customer.address,
                paymentMethod: method,
                note: trimmedNote.isEmpty ? "Thu nợ khách hàng" : trimmedNote,
                oldDebt: oldDebt,
                paidAmount: paidFinal,
                newDebt: newDebtFinal,
                settings: store.settings
            )
            let payCtx = ZaloReceiptContext(
                source: "pos_payment_btn",
                customerId: customer.id,
                customerPhone: customer.phone,
                customerName: customer.name,
                fallbackText: "Phiếu thu \(receiptCode) — \(customer.name) — Đã thu \(NHFormat.moneyVND(paidFinal))",
                meta: [
                    "payment_code": receiptCode,
                    "customer_name": customer.name,
                    "paid_amount": paidFinal,
                    "old_debt": oldDebt,
                    "new_debt": newDebtFinal,
                    "payment_method": method
                ]
            )
            completedReceipt = CompletedDebtReceipt(code: receiptCode, html: html, zaloContext: payCtx)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
            Haptics.error()
        }
    }
}

// MARK: - Adjust Debt Sheet

private struct AdjustDebtSheet: View {
    let customer: Customer
    let onDone: () -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var newDebtText = ""
    @State private var reason = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Điều chỉnh công nợ: \(customer.name)") {
                    HStack {
                        Text("Dư nợ hiện tại")
                        Spacer()
                        Text(NHFormat.moneyVND(customer.debt)).fontWeight(.bold)
                    }
                    HStack {
                        Text("Dư nợ mới")
                        Spacer()
                        TextField("0", text: $newDebtText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .fontWeight(.bold)
                            .moneyInputFormat($newDebtText, allowNegative: true)
                    }
                    TextField("Lý do điều chỉnh *", text: $reason)
                }
            }
            .navigationTitle("Điều chỉnh nợ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("Lưu").fontWeight(.bold) }
                    }
                    .disabled(isSaving || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                newDebtText = NHFormat.money(customer.debt)
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let newDebt = NHFormat.parseMoney(newDebtText)
        do {
            try await store.adjustCustomerDebt(customerId: customer.id, newDebt: newDebt, note: reason.trimmingCharacters(in: .whitespacesAndNewlines))
            onDone()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Add / Edit Customer Form

struct CustomerFormSheet: View {
    let editing: Customer?
    let onSaved: ((Customer?) -> Void)?

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var code: String
    @State private var name: String
    @State private var phone: String
    @State private var address: String
    @State private var groupName: String
    @State private var note: String
    @State private var initialDebtText = "0"
    @State private var isSaving = false

    init(editing: Customer?, onSaved: ((Customer?) -> Void)?) {
        self.editing = editing
        self.onSaved = onSaved
        _code = State(initialValue: editing?.code ?? "")
        _name = State(initialValue: editing?.name ?? "")
        _phone = State(initialValue: editing?.phone ?? "")
        _address = State(initialValue: editing?.address ?? "")
        _groupName = State(initialValue: editing?.group_name ?? "Khách lẻ")
        _note = State(initialValue: editing?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Thông tin khách hàng") {
                    if editing != nil {
                        TextField("Mã khách hàng", text: $code)
                            .textInputAutocapitalization(.characters)
                    }
                    TextField("Tên khách hàng *", text: $name)
                    TextField("Số điện thoại", text: $phone)
                        .keyboardType(.phonePad)
                    TextField("Địa chỉ", text: $address)
                    Picker("Nhóm khách", selection: $groupName) {
                        Text("Khách lẻ").tag("Khách lẻ")
                        Text("Thầu Thợ").tag("Thầu Thợ")
                        Text("Khách VIP").tag("Khách VIP")
                    }
                    if editing == nil {
                        HStack {
                            Text("Nợ đầu kỳ")
                            Spacer()
                            TextField("0", text: $initialDebtText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .moneyInputFormat($initialDebtText, allowNegative: true)
                        }
                    }
                    TextField("Ghi chú", text: $note)
                }
            }
            .navigationTitle(editing == nil ? "Thêm khách hàng" : "Sửa thông tin KH")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("Lưu").fontWeight(.bold) }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let payload = CustomerUpsertPayload(
            code: editing != nil ? code.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            phone: phone.trimmingCharacters(in: .whitespacesAndNewlines),
            address: address.trimmingCharacters(in: .whitespacesAndNewlines),
            group_name: groupName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            debt: editing == nil ? (Double(initialDebtText.replacingOccurrences(of: ",", with: "")) ?? 0) : nil
        )
        do {
            let saved = try await store.saveCustomer(editingId: editing?.id, payload: payload)
            onSaved?(saved)
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
