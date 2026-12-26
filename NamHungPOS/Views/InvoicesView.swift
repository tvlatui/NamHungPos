import SwiftUI
import UIKit

// MARK: - Unified Invoice / Return Entry for All Invoices List (2a)

private enum InvoiceTimelineEntry: Identifiable {
    case sale(Invoice)
    case returnDoc(ReturnInvoice)

    var id: String {
        switch self {
        case .sale(let inv): return "inv_\(inv.id)"
        case .returnDoc(let ret): return "ret_\(ret.id)"
        }
    }

    var sortKey: String {
        switch self {
        case .sale(let inv): return inv.created_at ?? ""
        case .returnDoc(let ret): return ret.created_at ?? ""
        }
    }
}

struct InvoicesView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager

    @State private var searchText = ""
    // "all" | "sale" | "return" | "debt" | "cancelled"
    @State private var filterKind = "all"
    @State private var selectedInvoice: Invoice?
    @State private var selectedReturn: ReturnInvoice?
    @State private var showPrintTemplates = false
    @State private var showOfflineQueue = false

    private var entries: [InvoiceTimelineEntry] {
        let tokens = NHFormat.searchTokens(from: searchText)
        var list: [InvoiceTimelineEntry] = []

        // Sales Invoices
        if filterKind != "return" {
            for inv in store.invoices {
                if filterKind == "sale" && inv.isCancelled { continue }
                if filterKind == "debt" && (inv.isCancelled || (inv.debt_added ?? 0) <= 0) { continue }
                if filterKind == "cancelled" && !inv.isCancelled { continue }
                if !tokens.isEmpty {
                    let hay = NHFormat.normalizeVN("\(inv.code) \(inv.customer_name ?? "") \(inv.customer_phone ?? "") \(inv.note ?? "")")
                    guard NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens) else { continue }
                }
                list.append(.sale(inv))
            }
        }

        // Return & Exchange Invoices
        if filterKind == "all" || filterKind == "return" {
            for ret in store.returnInvoices {
                if !tokens.isEmpty {
                    let hay = NHFormat.normalizeVN("\(ret.displayCode) \(ret.customer_name ?? "") \(ret.customer_phone ?? "") \(ret.note ?? "") \(ret.doc_type ?? "")")
                    guard NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens) else { continue }
                }
                list.append(.returnDoc(ret))
            }
        }

        return list.sorted { $0.sortKey > $1.sortKey }
    }

    var body: some View {
        let t = theme.themeId
        let list = entries
        NavigationStack {
            VStack(spacing: 0) {
                // 2a: All / Bán hàng / Đổi-Trả / Ghi nợ / Đã hủy filter strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        filterPill("Tất cả", key: "all", count: store.invoices.count + store.returnInvoices.count, t: t)
                        filterPill("Bán hàng", key: "sale", count: store.invoices.filter { !$0.isCancelled }.count, t: t)
                        filterPill("Đổi / Trả", key: "return", count: store.returnInvoices.count, t: t)
                        filterPill("Ghi nợ", key: "debt", count: store.invoices.filter { !$0.isCancelled && ($0.debt_added ?? 0) > 0 }.count, t: t)
                        filterPill("Đã hủy", key: "cancelled", count: store.invoices.filter { $0.isCancelled }.count, t: t)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .background(t.surface)

                Divider().overlay(t.line)

                if !store.pendingOfflineInvoices.isEmpty {
                    Button {
                        Haptics.light()
                        showOfflineQueue = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "icloud.and.arrow.up.fill")
                                .foregroundColor(.white)
                            Text("\(store.pendingOfflineInvoices.count) hóa đơn bán offline chờ đồng bộ")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                            Spacer()
                            Text("Xem / Đồng bộ")
                                .font(.caption2.weight(.heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.22))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(t.warning)
                    }
                    .buttonStyle(.plain)
                }

                if list.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "doc.text")
                            .font(.system(size: 40))
                            .foregroundColor(t.muted)
                        Text("Không có hóa đơn phù hợp")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    List(list) { entry in
                        switch entry {
                        case .sale(let inv):
                            saleInvoiceRow(inv, t: t)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedInvoice = inv }
                        case .returnDoc(let ret):
                            returnInvoiceRow(ret, t: t)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedReturn = ret }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await store.syncAll(force: true)
                    }
                }
            }
            .background(t.bg)
            .navigationTitle("Danh sách hóa đơn")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Tìm mã HĐ, khách hàng, SĐT, ghi chú...")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showPrintTemplates = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "printer.filled.and.paper")
                            Text("Mẫu \(store.selectedPrintTemplate)")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(t.secondaryFill)
                        .clipShape(Capsule())
                    }
                    .accessibilityLabel("Quản lý mẫu in hóa đơn")
                }
            }
            .sheet(item: $selectedInvoice) { inv in
                InvoiceDetailSheet(invoice: inv)
            }
            .sheet(item: $selectedReturn) { ret in
                ReturnInvoiceDetailSheet(returnInvoice: ret)
            }
            .sheet(isPresented: $showPrintTemplates) {
                PrintTemplateManagerSheet()
            }
            .sheet(isPresented: $showOfflineQueue) {
                OfflineInvoicesQueueSheet()
            }
        }
    }

    private func filterPill(_ title: String, key: String, count: Int, t: NHThemeId) -> some View {
        let active = filterKind == key
        return Button {
            filterKind = key
            Haptics.light()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Text("(\(count))")
                    .font(.caption2.weight(.bold))
                    .opacity(active ? 0.9 : 0.7)
            }
            .font(.caption.weight(.bold))
            .foregroundColor(active ? .white : t.ink)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(active ? t.accent : t.surface2)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func saleInvoiceRow(_ inv: Invoice, t: NHThemeId) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(inv.code)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                    if inv.isCancelled {
                        badge(inv.status ?? "Đã hủy", fg: t.danger, bg: t.dangerSoft)
                    } else if (inv.debt_added ?? 0) > 0 {
                        badge("Ghi nợ", fg: t.danger, bg: t.dangerSoft)
                    } else {
                        badge("Bán hàng", fg: t.success, bg: t.successSoft)
                    }
                    if let rc = inv.return_code, !rc.isEmpty {
                        badge("↩ \(rc)", fg: t.accent, bg: t.accentSoft)
                    }
                }
                Text(inv.customer_name ?? "Khách lẻ")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(t.ink)
                    .lineLimit(1)
                Text(NHFormat.formatDateTimeVN(inv.created_at))
                    .font(.caption)
                    .foregroundColor(t.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(NHFormat.moneyVND(inv.total_payable))
                    .font(.subheadline.weight(.heavy))
                    .foregroundColor(inv.isCancelled ? t.muted : t.accent)
                    .strikethrough(inv.isCancelled)
                    .monospacedDigit()
                if (inv.debt_added ?? 0) > 0 && !inv.isCancelled {
                    Text("Nợ +\(NHFormat.money(inv.debt_added ?? 0))")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.danger)
                        .monospacedDigit()
                } else {
                    Text(inv.payment_method ?? "Tiền mặt")
                        .font(.caption)
                        .foregroundColor(t.muted)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func returnInvoiceRow(_ ret: ReturnInvoice, t: NHThemeId) -> some View {
        let isExchange = !(ret.buy_more_items ?? []).isEmpty || (ret.doc_type ?? "").contains("Đổi")
        let net = (ret.total_buy_more ?? 0) - (ret.total_return ?? 0)
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(ret.displayCode)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                    badge(isExchange ? "Đổi trả" : "Trả hàng", fg: .white, bg: t.danger)
                }
                Text(ret.customer_name ?? "Khách lẻ")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(t.ink)
                    .lineLimit(1)
                Text(NHFormat.formatDateTimeVN(ret.created_at))
                    .font(.caption)
                    .foregroundColor(t.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if isExchange {
                    Text("\(net >= 0 ? "+" : "-")\(NHFormat.moneyVND(abs(net)))")
                        .font(.subheadline.weight(.heavy))
                        .foregroundColor(net >= 0 ? t.accent : t.success)
                        .monospacedDigit()
                    Text("Trả: \(NHFormat.money(ret.total_return ?? 0))")
                        .font(.caption)
                        .foregroundColor(t.muted)
                        .monospacedDigit()
                } else {
                    Text("-\(NHFormat.moneyVND(ret.total_return ?? 0))")
                        .font(.subheadline.weight(.heavy))
                        .foregroundColor(t.success)
                        .monospacedDigit()
                    Text("Trả hàng")
                        .font(.caption)
                        .foregroundColor(t.muted)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func badge(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundColor(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(bg)
            .clipShape(Capsule())
    }
}

// MARK: - Sales Invoice Detail Sheet (2b: In xem trước, Chỉnh sửa, Copy ra POS, Hủy)

struct InvoiceDetailSheet: View {
    let invoice: Invoice

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var fullInvoice: Invoice?
    @State private var showCancelConfirm = false
    @State private var showEditOptions = false
    @State private var showPaymentEditSheet = false
    @State private var showPrintPreview = false
    @State private var showReturnSheet = false
    @State private var isSendingZalo = false
    @State private var isRemotePrinting = false

    private var inv: Invoice { fullInvoice ?? invoice }

    private var hasReturn: Bool {
        let rc = (inv.return_code ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !rc.isEmpty { return true }
        return store.returnInvoices.contains(where: { $0.invoice_id == inv.id })
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Header Summary
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(inv.code)
                                .font(.title3.weight(.heavy))
                                .foregroundColor(t.ink)
                            Spacer()
                            Text(inv.status ?? "Hoàn thành")
                                .font(.caption.weight(.bold))
                                .foregroundColor(inv.isCancelled ? t.danger : t.success)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(inv.isCancelled ? t.dangerSoft : t.successSoft)
                                .clipShape(Capsule())
                        }
                        Text("Khách hàng: \(inv.customer_name ?? "Khách lẻ")")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        if let phone = inv.customer_phone, !phone.isEmpty {
                            Text("SĐT: \(phone)")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                        Text("Thời gian: \(NHFormat.formatDateTimeVN(inv.created_at)) · \(inv.payment_method ?? "Tiền mặt")")
                            .font(.caption)
                            .foregroundColor(t.muted)
                        if let note = inv.note, !note.isEmpty {
                            Text("Ghi chú: \(note)")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // Items List
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Chi tiết hàng hóa (\((inv.items ?? []).count) dòng)")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)

                        ForEach(inv.items ?? [], id: \.stableId) { it in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.product_name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(t.ink)
                                    Text("\(NHFormat.qty(it.qty)) \(it.unit ?? "Cái") × \(NHFormat.money(it.unit_price))")
                                        .font(.caption)
                                        .foregroundColor(t.muted)
                                        .monospacedDigit()
                                    if let itemNote = it.note, !itemNote.isEmpty {
                                        Text(itemNote)
                                            .font(.caption2)
                                            .foregroundColor(t.muted)
                                    }
                                }
                                Spacer()
                                Text(NHFormat.moneyVND(it.line_total))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.ink)
                                    .monospacedDigit()
                            }
                            Divider().overlay(t.line)
                        }

                        summaryRow("Tổng tiền hàng", NHFormat.moneyVND(inv.subtotal ?? inv.total_payable), t: t)
                        if (inv.discount ?? 0) > 0 {
                            summaryRow("Giảm giá", "-\(NHFormat.moneyVND(inv.discount ?? 0))", valueColor: t.success, t: t)
                        }
                        if (inv.surcharge ?? 0) > 0 {
                            summaryRow("Phụ thu", "+\(NHFormat.moneyVND(inv.surcharge ?? 0))", t: t)
                        }
                        summaryRow("Tổng thanh toán", NHFormat.moneyVND(inv.total_payable), bold: true, valueColor: t.accent, t: t)
                        summaryRow("Khách đã trả", NHFormat.moneyVND(inv.amount_paid ?? 0), valueColor: t.success, t: t)
                        if (inv.debt_added ?? 0) > 0 {
                            summaryRow("Ghi nợ đơn này", "+\(NHFormat.moneyVND(inv.debt_added ?? 0))", bold: true, valueColor: t.danger, t: t)
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // Action Buttons (In hóa đơn, In lại Canon, Gửi Zalo, Trả hàng, Copy ra Bán hàng, Chỉnh sửa HĐ, Hủy)
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                showPrintPreview = true
                            } label: {
                                Text("In & Chia sẻ")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))

                            Button {
                                Task {
                                    isRemotePrinting = true
                                    defer { isRemotePrinting = false }
                                    _ = await store.remotePrintInvoice(id: inv.id)
                                }
                            } label: {
                                if isRemotePrinting {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("In lại hóa đơn")
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                            .disabled(isRemotePrinting)
                        }

                        if !inv.isCancelled && store.zaloQuickSendEnabled {
                            Button {
                                Task { await sendInvoiceZalo() }
                            } label: {
                                if isSendingZalo {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Gửi Zalo")
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                            .disabled(isSendingZalo)
                        }

                        if !inv.isCancelled {
                            HStack(spacing: 10) {
                                Button {
                                    showReturnSheet = true
                                } label: {
                                    Text("Trả hàng")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, fullWidth: true))

                                Button {
                                    showEditOptions = true
                                } label: {
                                    Text("Chỉnh sửa HĐ")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                            }
                        }

                        Button {
                            store.openInvoiceInPos(inv, isEditMode: false)
                            dismiss()
                        } label: {
                            Text("Copy ra Bán hàng")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, fullWidth: true))

                        if !inv.isCancelled && !store.isStaffMode {
                            Button {
                                showCancelConfirm = true
                            } label: {
                                Text("Hủy hóa đơn & hoàn kho")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, fullWidth: true))
                        }
                    }
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Hóa đơn \(inv.code)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showPrintPreview = true
                    } label: {
                        Label("In / Chia sẻ", systemImage: "square.and.arrow.up")
                    }
                    .fontWeight(.bold)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .task {
                if let res: SingleInvoiceResponse = try? await APIClient.shared.request("/api/invoices/\(invoice.id)"),
                   let loaded = res.invoice {
                    fullInvoice = loaded
                }
            }
            .sheet(isPresented: $showPrintPreview) {
                ReceiptPreviewSheet(
                    title: "Xem trước HĐ \(inv.code)",
                    jobName: "HoaDon_\(inv.code)",
                    invoice: inv,
                    returnInvoice: nil
                )
            }
            .sheet(isPresented: $showReturnSheet) {
                POSReturnSheet(initialInvoice: inv)
            }
            .sheet(isPresented: $showPaymentEditSheet) {
                QuickPaymentEditSheet(invoice: inv) {
                    if let res: SingleInvoiceResponse = try? await APIClient.shared.request("/api/invoices/\(invoice.id)"),
                       let loaded = res.invoice {
                        fullInvoice = loaded
                    }
                }
            }
            .confirmationDialog("Chọn cách chỉnh sửa HĐ \(inv.code)", isPresented: $showEditOptions, titleVisibility: .visible) {
                if !hasReturn {
                    Button("Sửa mặt hàng / giá trên Bán hàng") {
                        store.openInvoiceInPos(inv, isEditMode: true)
                        dismiss()
                    }
                }
                Button("Sửa nhanh tiền thanh toán / ghi chú") {
                    showPaymentEditSheet = true
                }
                Button("Hủy", role: .cancel) {}
            }
            .confirmationDialog("Hủy hóa đơn \(inv.code)?", isPresented: $showCancelConfirm, titleVisibility: .visible) {
                Button("Hủy hóa đơn & hoàn kho", role: .destructive) {
                    Task {
                        do {
                            try await store.cancelInvoice(id: inv.id)
                            dismiss()
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                        }
                    }
                }
                Button("Không", role: .cancel) {}
            }
        }
    }

    private func sendInvoiceZalo() async {
        isSendingZalo = true
        defer { isSendingZalo = false }
        let tpl = store.selectedPrintTemplate
        let html = ReceiptHTMLBuilder.buildInvoiceHTML(
            invoice: inv,
            settings: store.settings,
            templateCode: tpl,
            isDraft: false,
            qrMemo: ""
        )
        let snap = ReceiptOffscreenSnapshotter()
        let img = await snap.renderPNG(html: html, isK80: tpl == "B")
        let ctx = ZaloReceiptContext(
            source: "pos_invoice_btn",
            customerId: inv.customer_id,
            customerPhone: inv.customer_phone,
            customerName: inv.customer_name,
            fallbackText: "Hóa đơn \(inv.code) — \(inv.customer_name ?? "Khách lẻ") — Tổng \(NHFormat.moneyVND(inv.total_payable))",
            meta: [
                "invoice_id": inv.id,
                "invoice_code": inv.code,
                "customer_name": inv.customer_name ?? "",
                "total_payable": inv.total_payable,
                "new_debt": inv.new_debt ?? 0
            ]
        )
        _ = await store.sendReceiptImageToZalo(context: ctx, image: img)
    }

    private func summaryRow(_ label: String, _ value: String, bold: Bool = false, valueColor: Color? = nil, t: NHThemeId) -> some View {
        HStack {
            Text(label)
                .font(bold ? .subheadline.weight(.bold) : .subheadline)
                .foregroundColor(bold ? t.ink : t.muted)
            Spacer()
            Text(value)
                .font(bold ? .headline.weight(.heavy) : .subheadline.weight(.semibold))
                .foregroundColor(valueColor ?? t.ink)
                .monospacedDigit()
        }
    }
}

// MARK: - Quick Invoice Payment & Note Edit Sheet

private struct QuickPaymentEditSheet: View {
    let invoice: Invoice
    let onSaved: () async -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var amountPaidText: String
    @State private var method: String
    @State private var note: String
    @State private var isSaving = false

    init(invoice: Invoice, onSaved: @escaping () async -> Void) {
        self.invoice = invoice
        self.onSaved = onSaved
        _amountPaidText = State(initialValue: NHFormat.money(invoice.amount_paid ?? invoice.total_payable))
        _method = State(initialValue: invoice.payment_method ?? "Tiền mặt")
        _note = State(initialValue: invoice.note ?? "")
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section("Thanh toán hóa đơn \(invoice.code)") {
                    HStack {
                        Text("Tổng tiền HĐ")
                        Spacer()
                        Text(NHFormat.moneyVND(invoice.total_payable))
                            .fontWeight(.bold)
                            .foregroundColor(t.accent)
                    }
                    HStack {
                        Text("Khách đã trả")
                        Spacer()
                        TextField("0", text: $amountPaidText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .fontWeight(.bold)
                            .moneyInputFormat($amountPaidText)
                    }
                    HStack(spacing: 8) {
                        Button("Trả đủ") {
                            amountPaidText = NHFormat.money(invoice.total_payable)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))

                        if invoice.customer_id != nil {
                            Button("Ghi nợ toàn bộ") {
                                amountPaidText = "0"
                            }
                            .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: true, fullWidth: true))
                        }
                    }
                    Picker("Phương thức", selection: $method) {
                        Text("Tiền mặt").tag("Tiền mặt")
                        Text("Chuyển khoản").tag("Chuyển khoản")
                    }
                }
                Section("Ghi chú") {
                    TextField("Ghi chú hóa đơn...", text: $note)
                }
            }
            .navigationTitle("Sửa thanh toán")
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
        .presentationDetents([.medium])
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let paid = NHFormat.parseMoney(amountPaidText)
        do {
            try await store.updateInvoicePayment(id: invoice.id, amountPaid: paid, method: method, note: note)
            await onSaved()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Return / Exchange Invoice Detail Sheet

struct ReturnInvoiceDetailSheet: View {
    let returnInvoice: ReturnInvoice

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var showPrintPreview = false
    @State private var showCancelConfirm = false
    @State private var isSendingZalo = false

    private var isExchange: Bool {
        !(returnInvoice.buy_more_items ?? []).isEmpty || (returnInvoice.doc_type ?? "").contains("Đổi")
    }

    var body: some View {
        let t = theme.themeId
        let ret = returnInvoice
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Header
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(ret.displayCode)
                                .font(.title3.weight(.heavy))
                                .foregroundColor(t.ink)
                            Spacer()
                            Text(isExchange ? "Đổi trả" : "Trả hàng")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(t.danger)
                                .clipShape(Capsule())
                        }
                        Text("Khách hàng: \(ret.customer_name ?? "Khách lẻ")")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        Text("Thời gian: \(NHFormat.formatDateTimeVN(ret.created_at))")
                            .font(.caption)
                            .foregroundColor(t.muted)
                        if let note = ret.note, !note.isEmpty {
                            Text("Ghi chú: \(note)")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // Returned Items
                    returnItemsSection(title: "Hàng khách trả lại", items: ret.items ?? [], accent: t.success, t: t)

                    // Buy More Items (if Exchange)
                    if let more = ret.buy_more_items, !more.isEmpty {
                        returnItemsSection(title: "Hàng khách mua thêm", items: more, accent: t.accent, t: t)
                    }

                    // Financial Summary
                    VStack(spacing: 6) {
                        rowLine("Tổng tiền trả hàng", "-\(NHFormat.moneyVND(ret.total_return ?? 0))", color: t.success, t: t)
                        if (ret.total_buy_more ?? 0) > 0 {
                            rowLine("Tổng tiền mua thêm", "+\(NHFormat.moneyVND(ret.total_buy_more ?? 0))", color: t.accent, t: t)
                        }
                        if (ret.cash_refund ?? 0) > 0 {
                            rowLine("Hoàn tiền mặt khách", NHFormat.moneyVND(ret.cash_refund ?? 0), color: t.success, t: t)
                        }
                        rowLine("Công nợ cũ", NHFormat.moneyVND(ret.old_debt ?? 0), color: t.muted, t: t)
                        rowLine("Công nợ sau xử lý", NHFormat.moneyVND(ret.new_debt ?? 0), color: t.ink, bold: true, t: t)
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    HStack(spacing: 10) {
                        Button {
                            showPrintPreview = true
                        } label: {
                            Text("Xem trước & In")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))

                        if store.zaloQuickSendEnabled {
                            Button {
                                Task { await sendReturnZalo() }
                            } label: {
                                if isSendingZalo {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Gửi Zalo")
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                            .disabled(isSendingZalo)
                        }
                    }

                    if !store.isStaffMode {
                        Button {
                            showCancelConfirm = true
                        } label: {
                            Label("Hủy phiếu \(isExchange ? "đổi trả" : "trả hàng")", systemImage: "xmark.circle")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, fullWidth: true))
                    }
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Phiếu \(ret.displayCode)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showPrintPreview = true
                    } label: {
                        Label("In / Chia sẻ", systemImage: "square.and.arrow.up")
                    }
                    .fontWeight(.bold)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .sheet(isPresented: $showPrintPreview) {
                ReceiptPreviewSheet(
                    title: "Phiếu \(ret.displayCode)",
                    jobName: "TraHang_\(ret.displayCode)",
                    invoice: nil,
                    returnInvoice: ret
                )
            }
            .confirmationDialog("Hủy phiếu \(ret.displayCode)?", isPresented: $showCancelConfirm, titleVisibility: .visible) {
                Button("Xác nhận hủy phiếu", role: .destructive) {
                    Task {
                        do {
                            try await store.cancelReturnInvoice(id: ret.id)
                            dismiss()
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                        }
                    }
                }
                Button("Không", role: .cancel) {}
            }
        }
    }

    private func sendReturnZalo() async {
        isSendingZalo = true
        defer { isSendingZalo = false }
        let ret = returnInvoice
        let html = ReceiptHTMLBuilder.buildReturnReceiptHTML(ret: ret, settings: store.settings, qrMemo: "")
        let snap = ReceiptOffscreenSnapshotter()
        let img = await snap.renderPNG(html: html, isK80: false)
        let ctx = ZaloReceiptContext(
            source: "pos_return_btn",
            customerId: ret.customer_id,
            customerPhone: ret.customer_phone,
            customerName: ret.customer_name,
            fallbackText: "\(ret.doc_type ?? "Trả hàng") \(ret.displayCode) — \(ret.customer_name ?? "Khách lẻ") — Tổng trả \(NHFormat.moneyVND(ret.total_return ?? 0))",
            meta: [
                "return_id": ret.id,
                "return_code": ret.displayCode,
                "doc_type": ret.doc_type ?? "Trả hàng",
                "customer_name": ret.customer_name ?? "",
                "total_return": ret.total_return ?? 0,
                "total_buy_more": ret.total_buy_more ?? 0,
                "new_debt": ret.new_debt ?? 0
            ]
        )
        _ = await store.sendReceiptImageToZalo(context: ctx, image: img)
    }

    private func returnItemsSection(title: String, items: [ReturnInvoiceItem], accent: Color, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(title) (\(items.count) dòng)")
                .font(.subheadline.weight(.bold))
                .foregroundColor(accent)
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                let name = it.product_name ?? it.name ?? ""
                let price = it.unit_price ?? it.price ?? 0
                let tot = it.line_total ?? it.total ?? (price * (it.qty ?? 1))
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(t.ink)
                        Text("\(NHFormat.qty(it.qty ?? 1)) \(it.unit ?? "Cái") × \(NHFormat.money(price))")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    }
                    Spacer()
                    Text(NHFormat.moneyVND(tot))
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                        .monospacedDigit()
                }
                Divider().overlay(t.line)
            }
        }
        .padding(14)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
    }

    private func rowLine(_ label: String, _ value: String, color: Color, bold: Bool = false, t: NHThemeId) -> some View {
        HStack {
            Text(label)
                .font(bold ? .subheadline.weight(.bold) : .subheadline)
                .foregroundColor(bold ? t.ink : t.muted)
            Spacer()
            Text(value)
                .font(bold ? .headline.weight(.heavy) : .subheadline.weight(.bold))
                .foregroundColor(color)
                .monospacedDigit()
        }
    }
}
