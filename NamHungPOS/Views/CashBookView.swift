import SwiftUI
import UIKit

/// Step 7c: Sổ quỹ Thu - Chi Native SwiftUI (GET /api/cashbook, POST & DELETE /api/cashbook/transactions)
struct CashBookView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var period: String = "month"
    @State private var fund: String = "all"
    @State private var data: CashBookResponse? = nil
    @State private var isLoading = false
    @State private var showCreateTx = false

    private let periods: [(id: String, label: String)] = [
        ("day", "Hôm nay"),
        ("week", "7 ngày"),
        ("month", "Tháng này"),
        ("quarter", "Quý này"),
        ("year", "Năm nay"),
        ("all", "Tất cả")
    ]

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                // Filters
                VStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(periods, id: \.id) { p in
                                let active = period == p.id
                                Button {
                                    period = p.id
                                    Haptics.light()
                                    Task { await loadCashBook() }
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
                    }

                    Picker("Quỹ", selection: $fund) {
                        Text("Tất cả quỹ").tag("all")
                        Text("Tiền mặt").tag("Tiền mặt")
                        Text("Ngân hàng").tag("Ngân hàng")
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .onChange(of: fund) { _ in
                        Task { await loadCashBook() }
                    }
                }
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if isLoading && data == nil {
                    Spacer()
                    ProgressView("Đang tải sổ quỹ...")
                    Spacer()
                } else if let res = data {
                    List {
                        if let s = res.summary {
                            Section {
                                VStack(spacing: 10) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Tổng tồn quỹ hiện tại")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(t.muted)
                                            Text(NHFormat.moneyVND(s.total_fund_balance ?? 0))
                                                .font(.title3.weight(.heavy))
                                                .foregroundColor(t.accent)
                                                .monospacedDigit()
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text("Tiền mặt: \(NHFormat.money(s.cash_balance ?? 0))")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.ink)
                                            Text("Ngân hàng: \(NHFormat.money(s.bank_balance ?? 0))")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.muted)
                                        }
                                    }

                                    Divider().overlay(t.line)

                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Thu trong kỳ").font(.caption2).foregroundColor(t.muted)
                                            Text("+\(NHFormat.moneyVND(s.period_in ?? 0))")
                                                .font(.subheadline.weight(.bold))
                                                .foregroundColor(t.success)
                                                .monospacedDigit()
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text("Chi trong kỳ").font(.caption2).foregroundColor(t.muted)
                                            Text("-\(NHFormat.moneyVND(s.period_out ?? 0))")
                                                .font(.subheadline.weight(.bold))
                                                .foregroundColor(t.danger)
                                                .monospacedDigit()
                                        }
                                    }

                                    if !store.isStaffMode, let np = s.net_profit {
                                        HStack {
                                            Text("Lợi nhuận ròng kỳ này")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(t.muted)
                                            Spacer()
                                            Text(NHFormat.moneyVND(np))
                                                .font(.subheadline.weight(.heavy))
                                                .foregroundColor(np >= 0 ? t.success : t.danger)
                                                .monospacedDigit()
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .listRowBackground(t.surface)
                        }

                        Section("Giao dịch thu chi (\(res.entries?.count ?? 0))") {
                            let entries = res.entries ?? []
                            if entries.isEmpty {
                                Text("Chưa có phiếu thu chi nào trong kỳ này.")
                                    .font(.subheadline)
                                    .foregroundColor(t.muted)
                                    .listRowBackground(t.surface)
                            } else {
                                ForEach(entries) { e in
                                    let isThu = (e.tx_type ?? "") == "thu"
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: isThu ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(isThu ? t.success : t.danger)
                                            .padding(.top, 2)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(e.code ?? "")
                                                    .font(.caption.weight(.heavy))
                                                    .foregroundColor(t.ink)
                                                Text(e.fund_type ?? "Tiền mặt")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundColor(t.muted)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(t.surface2)
                                                    .clipShape(Capsule())
                                            }
                                            Text(e.category ?? "")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundColor(t.ink)
                                                .lineLimit(1)
                                            if let partner = e.partner_name, !partner.isEmpty {
                                                Text(partner)
                                                    .font(.caption)
                                                    .foregroundColor(t.muted)
                                            }
                                            if let note = e.note, !note.isEmpty {
                                                Text(note)
                                                    .font(.caption2)
                                                    .foregroundColor(t.muted)
                                                    .lineLimit(2)
                                            }
                                            Text(NHFormat.formatDateTimeVN(e.created_at))
                                                .font(.caption2)
                                                .foregroundColor(t.muted)
                                        }
                                        Spacer()
                                        Text("\(isThu ? "+" : "-")\(NHFormat.moneyVND(e.amount ?? 0))")
                                            .font(.subheadline.weight(.heavy))
                                            .foregroundColor(isThu ? t.success : t.danger)
                                            .monospacedDigit()
                                    }
                                    .padding(.vertical, 2)
                                    .listRowBackground(t.surface)
                                    .swipeActions(edge: .trailing) {
                                        if e.is_manual == true && !store.isStaffMode {
                                            Button(role: .destructive) {
                                                Task { await deleteManualEntry(e) }
                                            } label: {
                                                Label("Xóa", systemImage: "trash")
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
                    .refreshable { await loadCashBook() }
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("Sổ quỹ Thu - Chi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateTx = true
                    } label: {
                        Label("Tạo phiếu", systemImage: "plus.circle.fill")
                            .fontWeight(.bold)
                    }
                    .foregroundColor(t.accent)
                }
            }
            .task { await loadCashBook() }
            .sheet(isPresented: $showCreateTx) {
                CashBookCreateTxSheet {
                    Task { await loadCashBook() }
                }
            }
        }
    }

    private func loadCashBook() async {
        isLoading = true
        defer { isLoading = false }
        let encFund = fund.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? fund
        data = try? await APIClient.shared.request("/api/cashbook?period=\(period)&fund=\(encFund)")
    }

    private func deleteManualEntry(_ e: CashBookEntry) async {
        // Manual entries have id like "manual_123" or numeric id
        let numericId = e.id.replacingOccurrences(of: "manual_", with: "")
        guard Int(numericId) != nil else { return }
        do {
            _ = try await APIClient.shared.requestRaw("/api/cashbook/transactions/\(numericId)", method: "DELETE")
            store.showToast("Đã xóa phiếu \(e.code ?? "")")
            await loadCashBook()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct CashBookCreateTxSheet: View {
    let onSaved: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var txType: String = "chi"
    @State private var fundType: String = "Tiền mặt"
    @State private var amountText: String = ""
    @State private var category: String = "Chi phí vận hành"
    @State private var partnerName: String = ""
    @State private var note: String = ""
    @State private var isSaving = false

    private var presetCategories: [String] {
        txType == "thu"
            ? ["Thu nhập khác", "Nộp tiền vào quỹ", "Hoàn tiền NCC", "Chuyển quỹ"]
            : ["Chi phí vận hành", "Tiền điện nước / Mặt bằng", "Lương nhân viên", "Chi vận chuyển", "Rút quỹ"]
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section("Loại phiếu & Nguồn quỹ") {
                    Picker("Loại phiếu", selection: $txType) {
                        Text("Phiếu Chi").tag("chi")
                        Text("Phiếu Thu").tag("thu")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: txType) { next in
                        category = next == "thu" ? "Thu nhập khác" : "Chi phí vận hành"
                    }

                    Picker("Nguồn quỹ", selection: $fundType) {
                        Text("Tiền mặt").tag("Tiền mặt")
                        Text("Ngân hàng").tag("Ngân hàng")
                    }
                    .pickerStyle(.segmented)
                }

                Section("Thông tin phiếu") {
                    HStack {
                        Text("Số tiền (VNĐ)")
                        Spacer()
                        TextField("0", text: $amountText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.headline.weight(.heavy))
                            .foregroundColor(txType == "thu" ? t.success : t.danger)
                            .moneyInputFormat($amountText)
                    }

                    Picker("Hạng mục", selection: $category) {
                        ForEach(presetCategories, id: \.self) { c in
                            Text(c).tag(c)
                        }
                    }

                    TextField("Đối tác / Người nhận / Người nộp", text: $partnerName)
                    TextField("Ghi chú diễn giải...", text: $note)
                }
            }
            .navigationTitle(txType == "thu" ? "Lập Phiếu Thu" : "Lập Phiếu Chi")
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
                    .disabled(isSaving)
                }
            }
        }
        .tint(t.accent)
    }

    private func save() async {
        let amt = NHFormat.parseMoney(amountText)
        guard amt > 0 else {
            store.showToast("Vui lòng nhập số tiền lớn hơn 0!", isError: true)
            return
        }
        isSaving = true
        defer { isSaving = false }
        let body: [String: Any] = [
            "idempotency_key": "ios_cb_\(UUID().uuidString)",
            "tx_type": txType,
            "fund_type": fundType,
            "amount": amt,
            "category": category,
            "partner_name": partnerName.trimmingCharacters(in: .whitespacesAndNewlines),
            "note": note.trimmingCharacters(in: .whitespacesAndNewlines),
            "created_by": store.isStaffMode ? "Nhân viên" : "Chủ CH"
        ]
        do {
            _ = try await APIClient.shared.requestRaw("/api/cashbook/transactions", method: "POST", body: body)
            store.showToast(txType == "thu" ? "Đã lưu Phiếu Thu sổ quỹ" : "Đã lưu Phiếu Chi sổ quỹ")
            onSaved()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
