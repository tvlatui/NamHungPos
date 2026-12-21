import SwiftUI
import UIKit

private struct ReturnCartLine: Identifiable {
    let id = UUID()
    let invoiceId: Int?
    let productId: Int
    let code: String
    let name: String
    let unit: String
    var qty: Double
    var soldQty: Double? = nil
    var returnedQty: Double = 0
    var maxQty: Double? // Remaining returnable qty when returning from an invoice
    var unitPrice: Double
    var originalUnitPrice: Double

    var isFullyReturned: Bool {
        invoiceId != nil && (maxQty ?? 1) <= 0
    }
}

private struct PendingDeleteLine: Identifiable {
    let id: UUID
    let name: String
    let isBuyMore: Bool
}

private struct PendingQtyEdit: Identifiable {
    let id: UUID
    let name: String
    let currentQty: Double
    let maxQty: Double?
    let isBuyMore: Bool
    let allowZero: Bool
}

private struct PendingPriceEdit: Identifiable {
    let id: UUID
    let name: String
    let currentPrice: Double
    let originalPrice: Double
    let isBuyMore: Bool
}

/// 3c: Trả hàng / Đổi trả ngay trên POS — Trả theo hóa đơn HOẶC Trả nhanh chọn hàng + Mua thêm bên dưới + Mẫu in giống web
struct POSReturnSheet: View {
    var initialInvoice: Invoice? = nil

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    // 0: Trả theo hóa đơn, 1: Trả nhanh chọn hàng
    @State private var mode: Int = 0

    // Mode 0: Invoice search
    @State private var invSearchQuery: String = ""
    @State private var foundInvoices: [ReturnSearchInvoice] = []
    @State private var isSearchingInvoices = false
    @State private var linkedInvoice: ReturnSearchInvoice? = nil

    // Shared customer & carts (POS-identical layout!)
    @State private var selectedCustomerId: Int? = nil
    @State private var showCustomerPicker = false
    @State private var returnItems: [ReturnCartLine] = []
    @State private var buyMoreItems: [ReturnCartLine] = []

    @State private var showPickReturnProduct = false
    @State private var showPickBuyMoreProduct = false

    // Settlement
    @State private var deductDebt: Bool = true
    @State private var paidExtraText: String = ""
    @State private var userEditedPaidExtra = false
    @State private var paymentMethod: String = "Tiền mặt"
    @State private var noteText: String = ""
    @State private var isSubmitting = false

    // Completed Return Receipt Preview (Web-identical!)
    @State private var completedReturnDoc: ReturnInvoice? = nil
    @State private var pendingDeleteLine: PendingDeleteLine? = nil
    @State private var pendingQtyEdit: PendingQtyEdit? = nil
    @State private var qtyEditText: String = ""
    @State private var pendingPriceEdit: PendingPriceEdit? = nil
    @State private var priceEditText: String = ""
    @State private var showOverBuyAlert = false

    private var selectedCustomer: Customer? {
        store.customer(for: selectedCustomerId)
    }

    private var activeReturnItems: [ReturnCartLine] {
        returnItems.filter { $0.qty > 0 }
    }

    private var activeBuyMoreItems: [ReturnCartLine] {
        buyMoreItems.filter { $0.qty > 0 }
    }

    private var totalReturn: Double {
        activeReturnItems.reduce(0) { $0 + ($1.qty * $1.unitPrice).rounded() }
    }

    private var totalBuyMore: Double {
        activeBuyMoreItems.reduce(0) { $0 + ($1.qty * $1.unitPrice).rounded() }
    }

    /// > 0: khách cần trả thêm; < 0: cửa hàng hoàn/trừ nợ
    private var netAmount: Double {
        totalBuyMore - totalReturn
    }

    private var isExchange: Bool {
        !activeBuyMoreItems.isEmpty
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                // Mode Switcher: Trả theo hóa đơn | Trả nhanh chọn hàng
                Picker("Chế độ trả hàng", selection: $mode) {
                    Text("Trả theo hóa đơn").tag(0)
                    Text("Trả nhanh chọn hàng").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if mode == 0 && linkedInvoice == nil && returnItems.isEmpty {
                    invoiceSearchView(t: t)
                } else {
                    returnPosWorkspaceView(t: t)
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle(isExchange ? "Đổi trả hàng" : "Trả hàng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                if linkedInvoice != nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Chọn HĐ khác") {
                            linkedInvoice = nil
                            returnItems = []
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.accent)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.accent)
                }
            }
            .task {
                if let pre = initialInvoice, linkedInvoice == nil, returnItems.isEmpty {
                    preloadFromInvoice(pre)
                    if let freshList = try? await store.searchReturnInvoices(query: "", invoiceId: pre.id, includeReturned: true),
                       let freshInv = freshList.first(where: { $0.id == pre.id }),
                       returnItems.allSatisfy({ $0.qty == 0 }) {
                        selectInvoiceForReturn(freshInv)
                    }
                }
                await searchInvoices()
            }
            .alert(
                "Xác nhận xóa món?",
                isPresented: Binding(
                    get: { pendingDeleteLine != nil },
                    set: { if !$0 { pendingDeleteLine = nil } }
                ),
                presenting: pendingDeleteLine
            ) { target in
                Button("Không", role: .cancel) {
                    pendingDeleteLine = nil
                }
                Button("Xóa", role: .destructive) {
                    if target.isBuyMore {
                        buyMoreItems.removeAll(where: { $0.id == target.id })
                    } else {
                        returnItems.removeAll(where: { $0.id == target.id })
                    }
                    Haptics.light()
                    pendingDeleteLine = nil
                }
            } message: { target in
                Text("Bạn có muốn xóa \"\(target.name)\" khỏi danh sách \(target.isBuyMore ? "mua thêm" : "trả hàng") không?")
            }
            .alert(
                "Nhập số lượng",
                isPresented: Binding(
                    get: { pendingQtyEdit != nil },
                    set: { if !$0 { pendingQtyEdit = nil } }
                ),
                presenting: pendingQtyEdit
            ) { target in
                TextField("Nhập số lượng", text: $qtyEditText)
                    .keyboardType(.decimalPad)
                Button("Cập nhật") {
                    applyTypedQty(for: target)
                }
                if let maxQ = target.maxQty, maxQ > 0 {
                    Button("Trả đủ \(NHFormat.qty(maxQ))") {
                        setQtyDirect(id: target.id, isBuyMore: target.isBuyMore, newQty: maxQ)
                        pendingQtyEdit = nil
                    }
                }
                Button("Hủy", role: .cancel) {
                    pendingQtyEdit = nil
                }
            } message: { target in
                if let maxQ = target.maxQty {
                    Text("\(target.name)\nCòn trên đơn: \(NHFormat.qty(maxQ))")
                } else {
                    Text(target.name)
                }
            }
            .alert("Cảnh báo lệch mua", isPresented: $showOverBuyAlert) {
                Button("Vẫn lập phiếu") {
                    Task { await submitReturn() }
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                let lines = activeReturnItems
                    .filter { $0.maxQty != nil && $0.qty > ($0.maxQty ?? 0) + 0.0001 }
                    .map { "- \($0.name): trả \(NHFormat.qty($0.qty))/\(NHFormat.qty($0.maxQty ?? 0))" }
                Text(lines.joined(separator: "\n"))
            }
            .alert(
                "Sửa giá",
                isPresented: Binding(
                    get: { pendingPriceEdit != nil },
                    set: { if !$0 { pendingPriceEdit = nil } }
                ),
                presenting: pendingPriceEdit
            ) { target in
                TextField("Nhập giá", text: $priceEditText)
                    .keyboardType(.numberPad)
                Button("Cập nhật") {
                    applyTypedPrice(for: target)
                }
                if target.currentPrice != target.originalPrice {
                    Button("Giá gốc \(NHFormat.money(target.originalPrice))") {
                        setPriceDirect(id: target.id, isBuyMore: target.isBuyMore, newPrice: target.originalPrice)
                        pendingPriceEdit = nil
                    }
                }
                Button("Hủy", role: .cancel) {
                    pendingPriceEdit = nil
                }
            } message: { target in
                Text(target.name)
            }
            .sheet(isPresented: $showCustomerPicker) {
                ReturnCustomerPickerSheet(selectedId: selectedCustomerId) { cid in
                    selectedCustomerId = cid
                }
            }
            .sheet(isPresented: $showPickReturnProduct) {
                let existingMap = Dictionary(grouping: returnItems.filter { $0.qty > 0 }, by: { $0.productId })
                    .mapValues { $0.reduce(0) { $0 + $1.qty } }
                ReturnProductPickerSheet(title: "Chọn hàng khách trả", existingQtyByProductId: existingMap) { prods in
                    for prod in prods {
                        addReturnProduct(prod)
                    }
                }
            }
            .sheet(isPresented: $showPickBuyMoreProduct) {
                let existingMap = Dictionary(grouping: buyMoreItems.filter { $0.qty > 0 }, by: { $0.productId })
                    .mapValues { $0.reduce(0) { $0 + $1.qty } }
                ReturnProductPickerSheet(title: "Chọn hàng khách mua thêm", existingQtyByProductId: existingMap) { prods in
                    for prod in prods {
                        addBuyMoreProduct(prod)
                    }
                }
            }
            .sheet(item: $completedReturnDoc, onDismiss: { dismiss() }) { ret in
                ReceiptPreviewSheet(
                    title: "Phiếu \(ret.displayCode)",
                    jobName: "TraHang_\(ret.displayCode)",
                    invoice: nil,
                    returnInvoice: ret
                )
            }
        }
    }

    // MARK: - Mode 0: Search Completed Invoice to Return From

    private func invoiceSearchView(t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(t.muted)
                    TextField("Tìm mã HĐ (VD: HD...) hoặc tên khách...", text: $invSearchQuery)
                        .submitLabel(.search)
                        .onSubmit { Task { await searchInvoices() } }
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(t.surface)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))

                Button("Tìm") {
                    Task { await searchInvoices() }
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
            }
            .padding(12)

            if isSearchingInvoices {
                Spacer()
                ProgressView("Đang tải hóa đơn có thể trả...")
                Spacer()
            } else if foundInvoices.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 38))
                        .foregroundColor(t.muted)
                    Text("Không tìm thấy hóa đơn phù hợp")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                    Button("Chuyển sang Trả nhanh không cần HĐ") {
                        mode = 1
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                }
                Spacer()
            } else {
                List(foundInvoices) { inv in
                    let allItems = inv.items ?? []
                    let remainCount = allItems.filter { ($0.remaining_qty ?? $0.qty ?? 0) > 0 }.count
                    let fullyReturnedInv = !allItems.isEmpty && remainCount == 0
                    Button {
                        selectInvoiceForReturn(inv)
                    } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(inv.code)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundColor(fullyReturnedInv ? t.muted : t.ink)
                                        .strikethrough(fullyReturnedInv, color: t.muted)
                                    if fullyReturnedInv {
                                        Text("Đã trả hết")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(t.danger)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(t.dangerSoft)
                                            .clipShape(Capsule())
                                    } else if remainCount < allItems.count {
                                        Text("Đã trả 1 phần")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(t.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(t.accentSoft)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(inv.customer_name ?? "Khách lẻ")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(fullyReturnedInv ? t.muted : t.ink)
                                Text(
                                    fullyReturnedInv
                                        ? "\(NHFormat.formatDateTimeVN(inv.created_at)) · Tất cả \(allItems.count) món đã trả hết"
                                        : "\(NHFormat.formatDateTimeVN(inv.created_at)) · Còn \(remainCount)/\(allItems.count) món trả được"
                                )
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                            Spacer()
                            Text(NHFormat.moneyVND(inv.total_payable ?? 0))
                                .font(.subheadline.weight(.heavy))
                                .foregroundColor(fullyReturnedInv ? t.muted : t.accent)
                                .monospacedDigit()
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(t.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(t.bg)
            }
        }
    }

    // MARK: - POS-Identical Return + Buy-More Workspace

    private func returnPosWorkspaceView(t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            // Customer Strip
            HStack(spacing: 8) {
                Button {
                    showCustomerPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "person.fill")
                            .foregroundColor(t.accent)
                        Text(selectedCustomer?.name ?? linkedInvoice?.customer_name ?? "Khách lẻ")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                            .lineLimit(1)
                        if let c = selectedCustomer, c.debt != 0 {
                            Text("Nợ \(NHFormat.money(c.debt))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(c.debt > 0 ? t.danger : t.info)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)

                Spacer()

                if let inv = linkedInvoice {
                    Text("Từ \(inv.code)")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(t.secondaryFill)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(t.surface)

            Divider().overlay(t.line)

            List {
                // Section 1: Hàng khách trả lại (Swipe-left asks to delete!)
                Section {
                    if returnItems.isEmpty {
                        Text("Chưa có hàng trả. Nhấn \"Chọn hàng trả\" ở trên để thêm sản phẩm khách trả lại.")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .padding(.vertical, 6)
                            .listRowBackground(t.surface)
                    } else {
                        if linkedInvoice != nil && activeReturnItems.isEmpty {
                            let returnableCount = returnItems.filter { !$0.isFullyReturned }.count
                            Text(
                                returnableCount == 0
                                    ? "Tất cả món trong hóa đơn này đã trả hết."
                                    : "Mặc định hàng trong đơn đang là 0 — nhấn (+) ở món khách trả, hoặc vuốt trái để xóa món khỏi danh sách."
                            )
                                .font(.caption)
                                .foregroundColor(t.muted)
                                .listRowBackground(t.surface)
                        }
                        ForEach($returnItems) { $item in
                            cartItemRow(
                                $item,
                                accentColor: t.ink,
                                t: t,
                                allowZero: item.invoiceId != nil,
                                onTapQty: {
                                    qtyEditText = item.qty > 0 ? NHFormat.qty(item.qty) : ""
                                    pendingQtyEdit = PendingQtyEdit(
                                        id: item.id,
                                        name: item.name,
                                        currentQty: item.qty,
                                        maxQty: item.maxQty,
                                        isBuyMore: false,
                                        allowZero: item.invoiceId != nil
                                    )
                                },
                                onTapPrice: {
                                    priceEditText = item.unitPrice > 0 ? String(Int(item.unitPrice.rounded())) : "0"
                                    pendingPriceEdit = PendingPriceEdit(
                                        id: item.id,
                                        name: item.name,
                                        currentPrice: item.unitPrice,
                                        originalPrice: item.originalUnitPrice,
                                        isBuyMore: false
                                    )
                                },
                                onRequestDelete: {
                                    pendingDeleteLine = PendingDeleteLine(id: item.id, name: item.name, isBuyMore: false)
                                }
                            )
                            .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                            .listRowBackground(t.surface)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    pendingDeleteLine = PendingDeleteLine(id: item.id, name: item.name, isBuyMore: false)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                                .tint(t.danger)
                            }
                        }
                    }
                } header: {
                    let returnableCount = returnItems.filter { !$0.isFullyReturned }.count
                    let returnHeaderText = linkedInvoice != nil
                        ? "I. Hàng khách trả (\(activeReturnItems.count)/\(returnableCount))"
                        : "I. Hàng khách trả (\(activeReturnItems.count))"
                    HStack {
                        Label(returnHeaderText, systemImage: "arrow.uturn.backward.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                            .textCase(nil)
                        Spacer()
                        Button {
                            showPickReturnProduct = true
                        } label: {
                            Label("Chọn hàng trả", systemImage: "plus")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        .textCase(nil)
                    }
                    .padding(.vertical, 2)
                }

                // Section 2: Hàng khách mua thêm (Swipe-left asks to delete!)
                Section {
                    if buyMoreItems.isEmpty {
                        Text("Nếu khách chỉ trả hàng thì để trống. Nhấn \"Mua thêm\" để chọn nhiều hàng tạo hóa đơn Đổi trả.")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .padding(.vertical, 4)
                            .listRowBackground(t.surface)
                    } else {
                        ForEach($buyMoreItems) { $item in
                            cartItemRow(
                                $item,
                                accentColor: t.accent,
                                t: t,
                                allowZero: false,
                                onTapQty: {
                                    qtyEditText = item.qty > 0 ? NHFormat.qty(item.qty) : ""
                                    pendingQtyEdit = PendingQtyEdit(
                                        id: item.id,
                                        name: item.name,
                                        currentQty: item.qty,
                                        maxQty: nil,
                                        isBuyMore: true,
                                        allowZero: false
                                    )
                                },
                                onTapPrice: {
                                    priceEditText = item.unitPrice > 0 ? String(Int(item.unitPrice.rounded())) : "0"
                                    pendingPriceEdit = PendingPriceEdit(
                                        id: item.id,
                                        name: item.name,
                                        currentPrice: item.unitPrice,
                                        originalPrice: item.originalUnitPrice,
                                        isBuyMore: true
                                    )
                                },
                                onRequestDelete: {
                                    pendingDeleteLine = PendingDeleteLine(id: item.id, name: item.name, isBuyMore: true)
                                }
                            )
                            .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                            .listRowBackground(t.surface)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    pendingDeleteLine = PendingDeleteLine(id: item.id, name: item.name, isBuyMore: true)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                                .tint(t.danger)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Label("II. Hàng khách mua thêm (\(activeBuyMoreItems.count))", systemImage: "cart.badge.plus")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.accent)
                            .textCase(nil)
                        Spacer()
                        Button {
                            showPickBuyMoreProduct = true
                        } label: {
                            Label("Mua thêm", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                        .textCase(nil)
                    }
                    .padding(.vertical, 2)
                }

                // Section 3: Settlement & Note Card
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Tổng tiền hàng trả")
                                .font(.subheadline)
                                .foregroundColor(t.muted)
                            Spacer()
                            Text("-\(NHFormat.moneyVND(totalReturn))")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.success)
                                .monospacedDigit()
                        }
                        if totalBuyMore > 0 {
                            HStack {
                                Text("Tổng tiền mua thêm")
                                    .font(.subheadline)
                                    .foregroundColor(t.muted)
                                Spacer()
                                Text("+\(NHFormat.moneyVND(totalBuyMore))")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                            }
                        }
                        Divider().overlay(t.line)
                        HStack {
                            Text(netAmount >= 0 ? "Khách cần trả thêm" : "Cửa hàng trả / Trừ nợ")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            Text(NHFormat.moneyVND(abs(netAmount)))
                                .font(.headline.weight(.heavy))
                                .foregroundColor(netAmount >= 0 ? t.accent : t.success)
                                .monospacedDigit()
                        }

                        if netAmount < 0 && selectedCustomerId != nil {
                            let curCustDebt = selectedCustomer?.debt ?? 0
                            Toggle("Trừ vào công nợ \(NHFormat.moneyVND(curCustDebt))", isOn: $deductDebt)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.ink)
                                .tint(t.accent)
                            let previewDebt = deductDebt ? (curCustDebt - abs(netAmount)) : curCustDebt
                            HStack {
                                Text("Nợ sau xử lý")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                Spacer()
                                Text(NHFormat.moneyVND(previewDebt))
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(previewDebt > 0 ? t.danger : (previewDebt < 0 ? t.info : t.success))
                                    .monospacedDigit()
                            }
                        }

                        if netAmount > 0 {
                            HStack(spacing: 8) {
                                Text("Khách trả thêm:")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.muted)
                                TextField(NHFormat.money(netAmount), text: $paidExtraText)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .font(.subheadline.weight(.bold))
                                    .padding(7)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .moneyInputFormat($paidExtraText)
                                    .onChange(of: paidExtraText) { _ in userEditedPaidExtra = true }

                                Button("Trả đủ") {
                                    paidExtraText = NHFormat.money(netAmount)
                                    userEditedPaidExtra = true
                                }
                                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))

                                if selectedCustomerId != nil {
                                    Button("Ghi nợ") {
                                        paidExtraText = "0"
                                        userEditedPaidExtra = true
                                    }
                                    .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: true))
                                }
                            }
                        }

                        Picker("Phương thức", selection: $paymentMethod) {
                            Text("Tiền mặt").tag("Tiền mặt")
                            Text("Chuyển khoản").tag("Chuyển khoản")
                        }
                        .pickerStyle(.segmented)

                        TextField("Ghi chú đổi / trả hàng...", text: $noteText)
                            .padding(9)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(t.surface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(t.bg)

            // Bottom Dock: [+ Mua thêm] + [Hoàn thành Trả / Đổi hàng]
            VStack(spacing: 8) {
                Divider().overlay(t.line)
                HStack(spacing: 10) {
                    Button {
                        showPickBuyMoreProduct = true
                    } label: {
                        Label("Mua thêm", systemImage: "cart.badge.plus")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t))

                    Button {
                        let hasOverBuy = activeReturnItems.contains { $0.maxQty != nil && $0.qty > ($0.maxQty ?? 0) + 0.0001 }
                        if hasOverBuy {
                            showOverBuyAlert = true
                        } else {
                            Task { await submitReturn() }
                        }
                    } label: {
                        if isSubmitting {
                            ProgressView().tint(.white)
                        } else {
                            Label(isExchange ? "Hoàn thành Đổi trả" : "Hoàn thành Trả hàng", systemImage: "checkmark.circle.fill")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(isSubmitting || activeReturnItems.isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .background(t.surface)
        }
    }

    private func cartItemRow(
        _ item: Binding<ReturnCartLine>,
        accentColor: Color,
        t: NHThemeId,
        allowZero: Bool,
        onTapQty: @escaping () -> Void,
        onTapPrice: @escaping () -> Void,
        onRequestDelete: @escaping () -> Void
    ) -> some View {
        let val = item.wrappedValue
        let isDone = val.isFullyReturned && val.qty <= 0
        let isOverBuy = val.maxQty != nil && val.qty > (val.maxQty ?? 0) + 0.0001
        let isActive = !isDone && val.qty > 0
        let hasPartialReturn = !isDone && val.returnedQty > 0
        let subtitleText: String = {
            if isOverBuy, let maxQ = val.maxQty {
                return "\(val.code) · \(val.unit) · Lệch mua \(NHFormat.qty(val.qty))/\(NHFormat.qty(maxQ))"
            }
            if isDone {
                let soldStr = NHFormat.qty(val.soldQty ?? val.returnedQty)
                return "\(val.code) · \(val.unit) · Đã trả \(NHFormat.qty(val.returnedQty))/\(soldStr)"
            }
            if hasPartialReturn, let rem = val.maxQty {
                let soldStr = NHFormat.qty(val.soldQty ?? (rem + val.returnedQty))
                return "\(val.code) · \(val.unit) · Đã trả \(NHFormat.qty(val.returnedQty))/\(soldStr) · Còn \(NHFormat.qty(rem))"
            }
            if let maxQ = val.maxQty {
                return "\(val.code) · \(val.unit) · Mua: \(NHFormat.qty(maxQ))"
            }
            return "\(val.code) · \(val.unit)"
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(val.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(isDone ? t.muted : (isActive ? t.ink : t.ink.opacity(0.8)))
                        .strikethrough(isDone, color: t.muted)
                        .lineLimit(2)
                    Text(subtitleText)
                        .font(.caption2)
                        .foregroundColor(isOverBuy ? t.danger : (hasPartialReturn ? t.accent : t.muted))
                }
                Spacer()
                if isOverBuy {
                    Text("Lệch mua")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(t.danger)
                        .clipShape(Capsule())
                } else if isDone {
                    Text("Đã trả hết")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.danger)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(t.dangerSoft)
                        .clipShape(Capsule())
                } else if isActive {
                    let badgeLabel = val.maxQty != nil ? "Trả \(NHFormat.qty(val.qty))/\(NHFormat.qty(val.maxQty!))" : "Trả \(NHFormat.qty(val.qty))"
                    Text(badgeLabel)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(t.accent)
                        .clipShape(Capsule())
                } else if hasPartialReturn, let rem = val.maxQty {
                    Text("Còn \(NHFormat.qty(rem))")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(t.accentSoft)
                        .clipShape(Capsule())
                }
            }

            HStack {
                HStack(spacing: 4) {
                    Button {
                        if allowZero {
                            if val.qty > 0 {
                                item.wrappedValue.qty = max(0, val.qty - 1)
                                Haptics.light()
                            }
                        } else {
                            let next = val.qty - 1
                            if next <= 0 {
                                onRequestDelete()
                            } else {
                                item.wrappedValue.qty = next
                                Haptics.light()
                            }
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title2)
                            .foregroundColor(val.qty > 0 ? t.muted : t.muted.opacity(0.3))
                            .frame(width: 36, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(allowZero && val.qty <= 0)

                    Button(action: onTapQty) {
                        Text(NHFormat.qty(val.qty))
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(isOverBuy ? t.danger : (isActive ? t.ink : t.muted))
                            .monospacedDigit()
                            .frame(minWidth: 44, minHeight: 30)
                            .padding(.horizontal, 6)
                            .background(t.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isOverBuy ? t.danger : (isActive ? accentColor.opacity(0.5) : t.line), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let nextQty = val.qty + 1
                        item.wrappedValue.qty = nextQty
                        if let maxQ = val.maxQty, nextQty > maxQ + 0.0001 {
                            store.showToast("Lệch mua: trả \(NHFormat.qty(nextQty))/\(NHFormat.qty(maxQ))", isError: true)
                        }
                        Haptics.light()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundColor(accentColor)
                            .frame(width: 36, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                let priceEdited = val.unitPrice != val.originalUnitPrice
                Button(action: onTapPrice) {
                    Text("× \(NHFormat.money(val.unitPrice))")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(priceEdited ? t.accent : t.ink)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .frame(minHeight: 30)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(priceEdited ? t.accent.opacity(0.65) : t.line, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                Text(NHFormat.moneyVND((val.qty * val.unitPrice).rounded()))
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(isActive ? accentColor : t.muted)
                    .monospacedDigit()
            }
        }
        .padding(10)
        .background(isDone ? t.surface2.opacity(0.4) : (isActive ? t.surface2 : t.surface2.opacity(0.65)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isOverBuy ? t.danger.opacity(0.7) : (isActive ? t.accent.opacity(0.45) : Color.clear), lineWidth: 1.2)
        )
    }

    // MARK: - Actions & API

    private func setQtyDirect(id: UUID, isBuyMore: Bool, newQty: Double) {
        if isBuyMore {
            if let idx = buyMoreItems.firstIndex(where: { $0.id == id }) {
                buyMoreItems[idx].qty = newQty
                Haptics.light()
            }
        } else {
            if let idx = returnItems.firstIndex(where: { $0.id == id }) {
                returnItems[idx].qty = newQty
                Haptics.light()
            }
        }
    }

    private func applyTypedQty(for target: PendingQtyEdit) {
        let cleaned = qtyEditText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let parsed = Double(cleaned) ?? (cleaned.isEmpty ? 0 : target.currentQty)
        let clamped = max(0, parsed)
        if let maxQ = target.maxQty, clamped > maxQ + 0.0001 {
            store.showToast("Lệch mua: trả \(NHFormat.qty(clamped))/\(NHFormat.qty(maxQ))", isError: true)
        }
        pendingQtyEdit = nil
        if !target.allowZero && clamped <= 0 {
            pendingDeleteLine = PendingDeleteLine(id: target.id, name: target.name, isBuyMore: target.isBuyMore)
            return
        }
        setQtyDirect(id: target.id, isBuyMore: target.isBuyMore, newQty: clamped)
    }

    private func setPriceDirect(id: UUID, isBuyMore: Bool, newPrice: Double) {
        let clean = max(0, newPrice.rounded())
        if isBuyMore {
            if let idx = buyMoreItems.firstIndex(where: { $0.id == id }) {
                buyMoreItems[idx].unitPrice = clean
                Haptics.light()
            }
        } else {
            if let idx = returnItems.firstIndex(where: { $0.id == id }) {
                returnItems[idx].unitPrice = clean
                Haptics.light()
            }
        }
    }

    private func applyTypedPrice(for target: PendingPriceEdit) {
        let trimmed = priceEditText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmed.isEmpty ? 0 : NHFormat.parseMoney(trimmed)
        pendingPriceEdit = nil
        setPriceDirect(id: target.id, isBuyMore: target.isBuyMore, newPrice: parsed)
    }

    private func searchInvoices() async {
        isSearchingInvoices = true
        defer { isSearchingInvoices = false }
        if let list = try? await store.searchReturnInvoices(query: invSearchQuery, includeReturned: true) {
            foundInvoices = list
        }
    }

    private func preloadFromInvoice(_ inv: Invoice) {
        // Compute already-returned qty immediately from synced store.returnInvoices (matches server buildReturnedQtyMap!)
        var returnedMap: [String: Double] = [:]
        for r in store.returnInvoices where r.invoice_id == inv.id {
            for rit in (r.items ?? []) {
                let keyId = rit.product_id.map { String($0) } ?? (rit.product_code ?? rit.code ?? "")
                let key = "\(inv.id)_\(keyId)"
                returnedMap[key, default: 0] += (rit.qty ?? 0)
            }
        }
        let mappedItems: [ReturnSearchItem] = (inv.items ?? []).map { it in
            let keyId = it.product_id.map { String($0) } ?? (it.product_code ?? "")
            let key = "\(inv.id)_\(keyId)"
            let returnedQty = returnedMap[key] ?? 0
            let remainingQty = max(0, ((it.qty - returnedQty) * 10000).rounded() / 10000)
            return ReturnSearchItem(
                id: it.id,
                invoice_id: inv.id,
                product_id: it.product_id,
                product_code: it.product_code,
                product_name: it.product_name,
                unit: it.unit,
                qty: it.qty,
                unit_price: it.unit_price,
                discount: it.discount,
                discount2: it.discount2,
                line_total: it.line_total,
                returned_qty: returnedQty,
                remaining_qty: remainingQty
            )
        }
        let searchInv = ReturnSearchInvoice(
            id: inv.id,
            code: inv.code,
            created_at: inv.created_at,
            customer_id: inv.customer_id,
            customer_name: inv.customer_name,
            total_payable: inv.total_payable,
            items: mappedItems
        )
        selectInvoiceForReturn(searchInv)
    }

    private func selectInvoiceForReturn(_ inv: ReturnSearchInvoice) {
        linkedInvoice = inv
        selectedCustomerId = inv.customer_id
        returnItems = (inv.items ?? []).compactMap { it in
            guard let pid = it.product_id else { return nil }
            let netUnit = max(0, (it.unit_price ?? 0) - (it.discount ?? 0) - (it.discount2 ?? 0))
            let sold = it.qty ?? 0
            let retQty = max(0, it.returned_qty ?? 0)
            let rem = max(0, it.remaining_qty ?? max(0, sold - retQty))
            return ReturnCartLine(
                invoiceId: inv.id,
                productId: pid,
                code: it.product_code ?? "",
                name: it.product_name ?? "",
                unit: it.unit ?? "Cái",
                qty: 0,
                soldQty: sold,
                returnedQty: retQty,
                maxQty: rem,
                unitPrice: netUnit,
                originalUnitPrice: netUnit
            )
        }
    }

    private func addReturnProduct(_ p: Product) {
        if let idx = returnItems.firstIndex(where: { $0.productId == p.id && $0.invoiceId == nil }) {
            returnItems[idx].qty += 1
        } else {
            returnItems.append(ReturnCartLine(
                invoiceId: nil,
                productId: p.id,
                code: p.code,
                name: p.displayName,
                unit: p.unitDisplay,
                qty: 1,
                maxQty: nil,
                unitPrice: p.sale_price,
                originalUnitPrice: p.sale_price
            ))
        }
        Haptics.light()
    }

    private func addBuyMoreProduct(_ p: Product) {
        if let idx = buyMoreItems.firstIndex(where: { $0.productId == p.id }) {
            buyMoreItems[idx].qty += 1
        } else {
            buyMoreItems.append(ReturnCartLine(
                invoiceId: nil,
                productId: p.id,
                code: p.code,
                name: p.displayName,
                unit: p.unitDisplay,
                qty: 1,
                maxQty: nil,
                unitPrice: p.sale_price,
                originalUnitPrice: p.sale_price
            ))
        }
        Haptics.light()
    }

    private func submitReturn() async {
        let itemsToReturn = activeReturnItems
        let itemsToBuyMore = activeBuyMoreItems
        guard !itemsToReturn.isEmpty else {
            store.showToast("Vui lòng tăng số lượng ít nhất 1 món khách trả", isError: true)
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }

        let paidExtra: Double
        if netAmount > 0 {
            if userEditedPaidExtra {
                paidExtra = NHFormat.parseMoney(paidExtraText)
            } else {
                paidExtra = netAmount
            }
        } else {
            paidExtra = 0
        }

        let custName = selectedCustomer?.name ?? linkedInvoice?.customer_name ?? "Khách lẻ"
        let payload = ReturnCreatePayload(
            idempotency_key: "ios_ret_\(UUID().uuidString)",
            customer_id: selectedCustomerId,
            customer_name: custName,
            invoice_id: linkedInvoice?.id,
            deduct_debt: deductDebt,
            paid_extra: paidExtra,
            payment_method: paymentMethod,
            note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
            items: itemsToReturn.map {
                ReturnCreateItemPayload(
                    invoice_id: $0.invoiceId,
                    product_id: $0.productId,
                    product_code: $0.code,
                    product_name: $0.name,
                    unit: $0.unit,
                    qty: $0.qty,
                    return_price: $0.unitPrice,
                    unit_price: $0.unitPrice
                )
            },
            buy_more_items: itemsToBuyMore.map {
                ReturnBuyMoreItemPayload(
                    product_id: $0.productId,
                    product_code: $0.code,
                    product_name: $0.name,
                    unit: $0.unit,
                    qty: $0.qty,
                    unit_price: $0.unitPrice
                )
            }
        )

        do {
            let res = try await store.submitReturnInvoice(payload)
            // Build previewable ReturnInvoice directly so user can Print / Share PNG immediately!
            let builtDoc = ReturnInvoice(
                id: Int(Date().timeIntervalSince1970),
                invoice_id: linkedInvoice?.id,
                code: res.return_code,
                return_code: res.return_code,
                doc_type: res.doc_type ?? (isExchange ? "Đổi trả" : "Trả hàng"),
                customer_id: selectedCustomerId,
                customer_name: custName,
                customer_phone: selectedCustomer?.phone,
                customer_address: selectedCustomer?.address,
                total_return: res.total_return ?? totalReturn,
                total_buy_more: res.total_buy_more ?? totalBuyMore,
                net_amount: res.net_amount ?? netAmount,
                paid_extra: res.paid_extra ?? paidExtra,
                payment_method: paymentMethod,
                old_debt: res.old_debt ?? (selectedCustomer?.debt ?? 0),
                debt_deducted: res.debt_deducted ?? 0,
                new_debt: res.new_debt ?? (selectedCustomer?.debt ?? 0),
                cash_refund: res.cash_refund ?? 0,
                note: noteText,
                created_at: res.created_at,
                items: itemsToReturn.map {
                    ReturnInvoiceItem(product_id: $0.productId, code: $0.code, product_code: $0.code, name: $0.name, product_name: $0.name, unit: $0.unit, qty: $0.qty, unit_price: $0.unitPrice, price: $0.unitPrice, line_total: ($0.qty * $0.unitPrice).rounded(), total: ($0.qty * $0.unitPrice).rounded())
                },
                buy_more_items: itemsToBuyMore.map {
                    ReturnInvoiceItem(product_id: $0.productId, code: $0.code, product_code: $0.code, name: $0.name, product_name: $0.name, unit: $0.unit, qty: $0.qty, unit_price: $0.unitPrice, price: $0.unitPrice, line_total: ($0.qty * $0.unitPrice).rounded(), total: ($0.qty * $0.unitPrice).rounded())
                }
            )
            completedReturnDoc = builtDoc
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Pickers for Return Sheet

private struct ReturnProductPickerSheet: View {
    let title: String
    var existingQtyByProductId: [Int: Double] = [:]
    let onPickedMultiple: ([Product]) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selectedIds: [Int] = []

    private var filtered: [Product] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var res: [Product] = []
        for p in store.products {
            if !q.isEmpty {
                guard let hay = store.productSearchIndex[p.id],
                      NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) else { continue }
            }
            res.append(p)
            if res.count >= 80 { break }
        }
        return res
    }

    private func toggleSelection(_ p: Product) {
        if let idx = selectedIds.firstIndex(of: p.id) {
            selectedIds.remove(at: idx)
        } else {
            selectedIds.append(p.id)
        }
        Haptics.light()
    }

    private func confirmSelection() {
        guard !selectedIds.isEmpty else {
            dismiss()
            return
        }
        let byId = Dictionary(store.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picked = selectedIds.compactMap { byId[$0] }
        if !picked.isEmpty {
            onPickedMultiple(picked)
        }
        dismiss()
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(t.muted)
                    TextField("Tìm tên hàng, mã SKU, mã vạch...", text: $searchText)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(t.muted)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 40)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                List(filtered) { p in
                    let isSelected = selectedIds.contains(p.id)
                    let existingQty = existingQtyByProductId[p.id] ?? 0
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(isSelected ? t.accent : t.muted.opacity(0.45))
                            .frame(width: 26)

                        NHProductThumb(imageURL: p.image_url, size: 42, cornerRadius: 8)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                Text(p.code)
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                Text("Tồn: \(NHFormat.qty(p.stock_qty)) \(p.unitDisplay)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(p.stock_qty <= 0 ? t.danger : t.muted)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(p.stock_qty <= 0 ? t.dangerSoft : t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }

                        Spacer(minLength: 6)

                        VStack(alignment: .trailing, spacing: 4) {
                            Text(NHFormat.moneyVND(p.sale_price))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                            if existingQty > 0 {
                                Text("Đã có: \(NHFormat.qty(existingQty))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(t.accentSoft)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleSelection(p)
                    }
                    .listRowBackground(isSelected ? t.accentSoft.opacity(0.35) : t.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(t.bg)

                if !selectedIds.isEmpty {
                    VStack(spacing: 8) {
                        Divider().overlay(t.line)
                        HStack(spacing: 10) {
                            Button("Bỏ chọn") {
                                selectedIds.removeAll()
                            }
                            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))

                            Button {
                                confirmSelection()
                            } label: {
                                Label("Thêm \(selectedIds.count) hàng đã chọn", systemImage: "checkmark.circle.fill")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                    .background(t.surface)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(selectedIds.isEmpty ? "Xong" : "Thêm (\(selectedIds.count))") {
                        confirmSelection()
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.accent)
                }
            }
        }
        .tint(t.accent)
    }
}

private struct ReturnCustomerPickerSheet: View {
    let selectedId: Int?
    let onPicked: (Int?) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filtered: [Customer] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return Array(store.customers.prefix(60)) }
        return store.customers.filter { c in
            guard let hay = store.customerSearchIndex[c.id] else { return false }
            return NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q)
        }.prefix(60).map { $0 }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            List {
                Button {
                    onPicked(nil)
                    dismiss()
                } label: {
                    HStack {
                        Text("Khách lẻ")
                            .fontWeight(.semibold)
                            .foregroundColor(t.ink)
                        Spacer()
                        if selectedId == nil { Image(systemName: "checkmark").foregroundColor(t.accent) }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(t.surface)
                ForEach(filtered) { c in
                    Button {
                        onPicked(c.id)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name).fontWeight(.semibold).foregroundColor(t.ink)
                                Text("\(c.phone ?? "") · Nợ: \(NHFormat.moneyVND(c.debt))")
                                    .font(.caption)
                                    .foregroundColor(c.debt > 0 ? t.danger : (c.debt < 0 ? t.info : t.muted))
                            }
                            Spacer()
                            if selectedId == c.id { Image(systemName: "checkmark").foregroundColor(t.accent) }
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(t.surface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(t.bg)
            .searchable(text: $searchText, prompt: "Tìm tên hoặc SĐT khách hàng...")
            .navigationTitle("Chọn khách hàng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                        .foregroundColor(t.accent)
                }
            }
        }
        .tint(t.accent)
    }
}
