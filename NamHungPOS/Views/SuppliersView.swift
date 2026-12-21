import SwiftUI
import UIKit

/// Step 7d: Nhà cung cấp & Công nợ phải trả Native SwiftUI (GET/POST/PUT/DELETE /api/suppliers & pay-debt)
struct SuppliersView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var suppliers: [SupplierDetailItem] = []
    @State private var totalDebt: Double = 0
    @State private var isLoading = false
    @State private var searchText = ""
    @State private var debtOnly = false

    @State private var selectedSupplier: SupplierDetailItem? = nil
    @State private var showAddSupplier = false

    private var filtered: [SupplierDetailItem] {
        let q = NHFormat.normalizeVN(searchText.trimmingCharacters(in: .whitespacesAndNewlines))
        return suppliers.filter { s in
            if debtOnly && (s.debt ?? 0) <= 0 { return false }
            if q.isEmpty { return true }
            let hay = NHFormat.normalizeVN("\(s.name) \(s.code ?? "") \(s.phone ?? "") \(s.address ?? "")")
            return NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q)
        }
    }

    var body: some View {
        let t = theme.themeId
        let list = filtered
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        debtOnly.toggle()
                        Haptics.light()
                    } label: {
                        Text("Chỉ còn nợ")
                            .font(.caption.weight(.bold))
                            .foregroundColor(debtOnly ? .white : t.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(debtOnly ? t.accent : t.surface2)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(list.count) nhà cung cấp")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(t.muted)
                        Text("Tổng nợ: \(NHFormat.moneyVND(totalDebt))")
                            .font(.caption.weight(.heavy))
                            .foregroundColor(totalDebt > 0 ? t.danger : t.success)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if isLoading && suppliers.isEmpty {
                    Spacer()
                    ProgressView("Đang tải danh sách nhà cung cấp...")
                    Spacer()
                } else if list.isEmpty {
                    Spacer()
                    Text("Không có nhà cung cấp nào.")
                        .font(.subheadline)
                        .foregroundColor(t.muted)
                    Spacer()
                } else {
                    List(list) { sup in
                        Button {
                            selectedSupplier = sup
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sup.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(t.ink)
                                        .lineLimit(2)
                                    Text([sup.code, sup.phone].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundColor(t.muted)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(NHFormat.moneyVND(sup.debt ?? 0))
                                        .font(.subheadline.weight(.heavy))
                                        .foregroundColor((sup.debt ?? 0) > 0 ? t.danger : t.muted)
                                        .monospacedDigit()
                                    if (sup.total_purchased ?? 0) > 0 {
                                        Text("Nhập: \(NHFormat.money(sup.total_purchased ?? 0))")
                                            .font(.caption2)
                                            .foregroundColor(t.muted)
                                    }
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(t.surface)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                    .refreshable { await loadSuppliers() }
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("Nhà cung cấp & Công nợ")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Tìm tên, mã, SĐT nhà cung cấp...")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddSupplier = true
                    } label: {
                        Image(systemName: "plus").fontWeight(.bold)
                            .foregroundColor(t.accent)
                    }
                }
            }
            .task { await loadSuppliers() }
            .sheet(item: $selectedSupplier) { sup in
                SupplierDetailSheet(supplier: sup) {
                    Task { await loadSuppliers() }
                }
            }
            .sheet(isPresented: $showAddSupplier) {
                SupplierFormSheet(editing: nil) {
                    Task { await loadSuppliers() }
                }
            }
        }
    }

    private func loadSuppliers() async {
        isLoading = true
        defer { isLoading = false }
        if let res: SuppliersListResponse = try? await APIClient.shared.request("/api/suppliers") {
            suppliers = res.suppliers ?? []
            totalDebt = res.total_debt ?? 0
        }
    }
}

private struct SupplierDetailSheet: View {
    let supplier: SupplierDetailItem
    let onChanged: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var latestSupplier: SupplierDetailItem? = nil
    @State private var ledger: [SupplierLedgerEntry] = []
    @State private var isLoading = false
    @State private var showPayDebt = false
    @State private var showEditForm = false
    @State private var showDeleteConfirm = false

    private var sup: SupplierDetailItem { latestSupplier ?? supplier }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Summary Card
                    VStack(alignment: .leading, spacing: 8) {
                        Text(sup.name)
                            .font(.title3.weight(.bold))
                            .foregroundColor(t.ink)
                        if let code = sup.code, !code.isEmpty {
                            Text("Mã NCC: \(code)\((sup.phone ?? "").isEmpty ? "" : " · SĐT: \(sup.phone!)")")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                        if let addr = sup.address, !addr.isEmpty {
                            Label(addr, systemImage: "mappin.and.ellipse")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }

                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Nợ phải trả NCC").font(.caption).foregroundColor(t.muted)
                                Text(NHFormat.moneyVND(sup.debt ?? 0))
                                    .font(.headline.weight(.heavy))
                                    .foregroundColor((sup.debt ?? 0) > 0 ? t.danger : t.success)
                                    .monospacedDigit()
                            }
                            Divider().frame(height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tổng nhập hàng").font(.caption).foregroundColor(t.muted)
                                Text(NHFormat.moneyVND(sup.total_purchased ?? 0))
                                    .font(.headline.weight(.bold))
                                    .foregroundColor(t.ink)
                                    .monospacedDigit()
                            }
                            Spacer()
                        }
                        .padding(.top, 4)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            if (sup.debt ?? 0) > 0 {
                                Button {
                                    showPayDebt = true
                                } label: {
                                    Label("Trả nợ NCC", systemImage: "banknote.fill")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                            }
                            Button {
                                showEditForm = true
                            } label: {
                                Label("Sửa thông tin", systemImage: "pencil")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))

                            if !store.isStaffMode && Int((sup.debt ?? 0).rounded()) == 0 {
                                Button {
                                    showDeleteConfirm = true
                                } label: {
                                    Label("Xóa NCC", systemImage: "trash")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: true, fullWidth: true))
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // Ledger History
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Lịch sử nhập & trả nợ (\(ledger.count))")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            if isLoading { ProgressView().scaleEffect(0.8) }
                        }

                        if ledger.isEmpty && !isLoading {
                            Text("Chưa có giao dịch với nhà cung cấp này.")
                                .font(.subheadline)
                                .foregroundColor(t.muted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(ledger, id: \.stableId) { item in
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(item.code ?? "") · \(item.kind == "purchase_order" ? "Nhập hàng" : (item.kind == "debt_adjustment" ? "Điều chỉnh nợ" : "Trả nợ NCC"))")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(t.ink)
                                        Text(NHFormat.formatDateTimeVN(item.created_at))
                                            .font(.caption2)
                                            .foregroundColor(t.muted)
                                        if let n = item.note, !n.isEmpty {
                                            Text(n).font(.caption).foregroundColor(t.muted).lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        let amt = item.total_payable ?? item.amount ?? 0
                                        Text(NHFormat.moneyVND(amt))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(t.ink)
                                            .monospacedDigit()
                                        if let dc = item.debt_change, dc != 0 {
                                            Text("\(dc > 0 ? "+" : "")\(NHFormat.moneyVND(dc))")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(dc > 0 ? t.danger : t.success)
                                                .monospacedDigit()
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
                .padding(14)
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("Chi tiết NCC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
            }
            .task { await loadDetail() }
            .sheet(isPresented: $showPayDebt) {
                SupplierPayDebtSheet(supplier: sup) {
                    onChanged()
                    Task { await loadDetail() }
                }
            }
            .sheet(isPresented: $showEditForm) {
                SupplierFormSheet(editing: sup) {
                    onChanged()
                    Task { await loadDetail() }
                }
            }
            .confirmationDialog("Xóa nhà cung cấp \(sup.name)?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Xóa NCC", role: .destructive) {
                    Task { await deleteSupplier() }
                }
                Button("Hủy", role: .cancel) {}
            }
        }
    }

    private func loadDetail() async {
        isLoading = true
        defer { isLoading = false }
        if let res: SupplierHistoryResponse = try? await APIClient.shared.request("/api/suppliers/\(supplier.id)/history") {
            latestSupplier = res.supplier
            ledger = res.ledger ?? []
        }
    }

    private func deleteSupplier() async {
        do {
            _ = try await APIClient.shared.requestRaw("/api/suppliers/\(sup.id)", method: "DELETE")
            store.showToast("Đã xóa NCC \(sup.name)")
            onChanged()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct SupplierPayDebtSheet: View {
    let supplier: SupplierDetailItem
    let onSaved: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var amountText: String
    @State private var method = "Tiền mặt"
    @State private var note = "Chi trả nợ Nhà cung cấp"
    @State private var isSaving = false

    init(supplier: SupplierDetailItem, onSaved: @escaping () -> Void) {
        self.supplier = supplier
        self.onSaved = onSaved
        _amountText = State(initialValue: NHFormat.money(supplier.debt ?? 0))
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section(supplier.name) {
                    HStack {
                        Text("Dư nợ hiện tại")
                        Spacer()
                        Text(NHFormat.moneyVND(supplier.debt ?? 0))
                            .fontWeight(.bold)
                            .foregroundColor(t.danger)
                    }
                    HStack {
                        Text("Số tiền trả")
                        Spacer()
                        TextField("0", text: $amountText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.headline.weight(.heavy))
                            .foregroundColor(t.accent)
                            .moneyInputFormat($amountText)
                    }
                    Picker("Phương thức", selection: $method) {
                        Text("Tiền mặt").tag("Tiền mặt")
                        Text("Chuyển khoản").tag("Chuyển khoản")
                    }
                    .pickerStyle(.segmented)
                    TextField("Ghi chú", text: $note)
                }
            }
            .navigationTitle("Trả nợ Nhà cung cấp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await submit() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("Xác nhận").fontWeight(.bold) }
                    }
                    .disabled(isSaving)
                }
            }
        }
        .tint(t.accent)
    }

    private func submit() async {
        let amt = NHFormat.parseMoney(amountText)
        guard amt > 0 else {
            store.showToast("Nhập số tiền trả lớn hơn 0!", isError: true)
            return
        }
        isSaving = true
        defer { isSaving = false }
        let body: [String: Any] = [
            "idempotency_key": "ios_spay_\(UUID().uuidString)",
            "amount": amt,
            "payment_method": method,
            "note": note.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        do {
            _ = try await APIClient.shared.requestRaw("/api/suppliers/\(supplier.id)/pay-debt", method: "POST", body: body)
            store.showToast("Đã ghi nhận trả nợ NCC \(NHFormat.moneyVND(amt))")
            onSaved()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct SupplierFormSheet: View {
    let editing: SupplierDetailItem?
    let onSaved: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var phone: String
    @State private var address: String
    @State private var debtText: String
    @State private var note: String
    @State private var isSaving = false

    init(editing: SupplierDetailItem?, onSaved: @escaping () -> Void) {
        self.editing = editing
        self.onSaved = onSaved
        _name = State(initialValue: editing?.name ?? "")
        _phone = State(initialValue: editing?.phone ?? "")
        _address = State(initialValue: editing?.address ?? "")
        _debtText = State(initialValue: editing != nil ? NHFormat.money(editing?.debt ?? 0) : "0")
        _note = State(initialValue: editing?.note ?? "")
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section("Thông tin Nhà cung cấp") {
                    TextField("Tên nhà cung cấp *", text: $name)
                    TextField("Số điện thoại", text: $phone)
                        .keyboardType(.phonePad)
                    TextField("Địa chỉ", text: $address)
                    if !store.isStaffMode {
                        HStack {
                            Text("Công nợ hiện tại")
                            Spacer()
                            TextField("0", text: $debtText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .moneyInputFormat($debtText, allowNegative: true)
                        }
                    }
                    TextField("Ghi chú", text: $note)
                }
            }
            .navigationTitle(editing == nil ? "Thêm Nhà cung cấp" : "Sửa Nhà cung cấp")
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
        .tint(t.accent)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let debt = NHFormat.parseMoney(debtText)
        var body: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "phone": phone.trimmingCharacters(in: .whitespacesAndNewlines),
            "address": address.trimmingCharacters(in: .whitespacesAndNewlines),
            "note": note.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        if !store.isStaffMode {
            body["debt"] = debt
        }
        do {
            if let ed = editing {
                _ = try await APIClient.shared.requestRaw("/api/suppliers/\(ed.id)", method: "PUT", body: body)
                store.showToast("Đã cập nhật NCC \(name)")
            } else {
                _ = try await APIClient.shared.requestRaw("/api/suppliers", method: "POST", body: body)
                store.showToast("Đã thêm NCC \(name)")
            }
            onSaved()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
