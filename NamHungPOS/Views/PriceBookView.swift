import SwiftUI
import UIKit

/// Step 7a: Thiết lập bảng giá Native SwiftUI (PUT /api/price-books/update-price & /api/price-books/bulk-set-prices)
struct PriceBookView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPriceBookId: Int = 1
    @State private var selectedCategoryId: Int? = nil
    @State private var searchText: String = ""
    @State private var isSelecting: Bool = false
    @State private var selectedIds: Set<Int> = []
    @State private var editingProduct: Product? = nil
    @State private var showBulkAdjust = false

    private var activeBook: PriceBookItem? {
        store.priceBooks.first(where: { $0.id == selectedPriceBookId })
    }

    private var isFiltered: Bool {
        selectedCategoryId != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredProducts: [Product] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var res: [Product] = []
        res.reserveCapacity(120)
        for p in store.products {
            if (p.is_active ?? 1) == 0 { continue }
            if let catId = selectedCategoryId, p.category_id != catId { continue }
            if !q.isEmpty {
                guard let hay = store.productSearchIndex[p.id],
                      NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) else { continue }
            }
            res.append(p)
            if q.isEmpty && selectedCategoryId == nil && res.count >= 120 { break }
        }
        return res
    }

    var body: some View {
        let t = theme.themeId
        let items = filteredProducts
        let selectedProducts = store.products.filter { selectedIds.contains($0.id) }
        let bulkTargets: [Product] = !selectedProducts.isEmpty ? selectedProducts : (isFiltered ? items : [])
        let showBulkButton = !store.isStaffMode && (!selectedProducts.isEmpty || (isFiltered && !items.isEmpty))

        NavigationStack {
            VStack(spacing: 0) {
                // Price Book Picker + Category Filter
                VStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(store.priceBooks) { pb in
                                let active = selectedPriceBookId == pb.id
                                Button {
                                    selectedPriceBookId = pb.id
                                    Haptics.light()
                                } label: {
                                    Text(pb.name)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(active ? .white : t.ink)
                                        .padding(.horizontal, 12)
                                        .frame(height: 32)
                                        .background(active ? t.accent : t.surface2)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                    }

                    HStack(spacing: 8) {
                        Menu {
                            Button("Tất cả nhóm hàng") { selectedCategoryId = nil }
                            ForEach(store.categories) { cat in
                                Button(cat.name) { selectedCategoryId = cat.id }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text(store.categories.first(where: { $0.id == selectedCategoryId })?.name ?? "Tất cả nhóm")
                                    .lineLimit(1)
                                Image(systemName: "chevron.down").font(.system(size: 9))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(t.surface2)
                            .clipShape(Capsule())
                        }

                        Spacer()

                        if isSelecting && !items.isEmpty {
                            let allFilteredSelected = items.allSatisfy { selectedIds.contains($0.id) }
                            Button(allFilteredSelected ? "Bỏ chọn" : "Chọn hết (\(items.count))") {
                                if allFilteredSelected {
                                    for p in items { selectedIds.remove(p.id) }
                                } else {
                                    for p in items { selectedIds.insert(p.id) }
                                }
                                Haptics.light()
                            }
                            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                        }

                        if showBulkButton {
                            Button {
                                showBulkAdjust = true
                            } label: {
                                Label("Chỉnh hàng loạt (\(bulkTargets.count))", systemImage: "slider.horizontal.3")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if items.isEmpty {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "tag.slash")
                            .font(.system(size: 36))
                            .foregroundColor(t.muted)
                        Text("Không có hàng hóa phù hợp")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.muted)
                    }
                    Spacer()
                } else {
                    List(items) { p in
                        let pbPrice = p.price(for: selectedPriceBookId)
                        let hasCustom = selectedPriceBookId > 1 && (p.price_books?[String(selectedPriceBookId)] ?? 0) > 0
                        let isChecked = selectedIds.contains(p.id)

                        HStack(spacing: 10) {
                            if isSelecting {
                                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundColor(isChecked ? t.accent : t.muted.opacity(0.45))
                                    .frame(width: 24)
                            }
                            NHProductThumb(imageURL: p.image_url, size: 42, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(t.ink)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(p.code)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(t.muted)
                                    Text("Tồn: \(NHFormat.qty(p.stock_qty)) \(p.unitDisplay)")
                                        .font(.caption2)
                                        .foregroundColor(t.muted)
                                    if !store.isStaffMode, let cost = p.cost_price, cost > 0 {
                                        Text("Vốn: \(NHFormat.money(cost))")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(t.costText)
                                    }
                                }
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(NHFormat.moneyVND(pbPrice))
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundColor(hasCustom || selectedPriceBookId == 1 ? t.accent : t.ink)
                                    .monospacedDigit()
                                if selectedPriceBookId > 1 {
                                    Text(hasCustom ? "Giá riêng" : "Theo giá chung")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(hasCustom ? t.success : t.muted)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isSelecting {
                                if isChecked {
                                    selectedIds.remove(p.id)
                                } else {
                                    selectedIds.insert(p.id)
                                }
                                Haptics.light()
                            } else if store.isStaffMode {
                                store.showToast("Chỉ Chủ cửa hàng mới được chỉnh bảng giá!", isError: true)
                            } else {
                                editingProduct = p
                            }
                        }
                        .onLongPressGesture(minimumDuration: 0.35) {
                            guard !store.isStaffMode else { return }
                            Haptics.medium()
                            if !isSelecting {
                                isSelecting = true
                            }
                            selectedIds.insert(p.id)
                        }
                        .listRowBackground(isChecked ? t.accentSoft.opacity(0.45) : t.surface)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("Thiết lập bảng giá")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Tìm mã SKU, tên sản phẩm...")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                if !store.isStaffMode {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(isSelecting ? "Xong" : "Chọn") {
                            isSelecting.toggle()
                            if !isSelecting {
                                selectedIds.removeAll()
                            }
                            Haptics.light()
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.accent)
                    }
                }
            }
            .sheet(item: $editingProduct) { prod in
                SinglePriceEditSheet(
                    product: prod,
                    priceBookId: selectedPriceBookId,
                    priceBookName: activeBook?.name ?? "Bảng giá chung"
                )
            }
            .sheet(isPresented: $showBulkAdjust, onDismiss: {
                if !selectedIds.isEmpty {
                    selectedIds.removeAll()
                    isSelecting = false
                }
            }) {
                BulkPriceAdjustSheet(
                    products: bulkTargets,
                    priceBookId: selectedPriceBookId,
                    priceBookName: activeBook?.name ?? "Bảng giá chung"
                )
            }
        }
    }
}

private struct SinglePriceEditSheet: View {
    let product: Product
    let priceBookId: Int
    let priceBookName: String

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var priceText: String
    @State private var costText: String
    @State private var stockText: String
    @State private var isSaving = false

    init(product: Product, priceBookId: Int, priceBookName: String) {
        self.product = product
        self.priceBookId = priceBookId
        self.priceBookName = priceBookName
        _priceText = State(initialValue: NHFormat.money(product.price(for: priceBookId)))
        _costText = State(initialValue: NHFormat.money(product.cost_price ?? 0))
        _stockText = State(initialValue: NHFormat.qty(product.stock_qty))
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        NHProductThumb(imageURL: product.image_url, size: 46, cornerRadius: 9)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(product.displayName)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Text("\(product.code) · \(product.unitDisplay)")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                    }
                }

                Section("Giá áp dụng: \(priceBookName)") {
                    HStack {
                        Text(priceBookId == 1 ? "Giá bán chung" : "Giá \(priceBookName)")
                        Spacer()
                        TextField("0", text: $priceText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.headline.weight(.heavy))
                            .foregroundColor(t.accent)
                            .moneyInputFormat($priceText)
                    }

                    if priceBookId == 1 {
                        HStack {
                            Text("Giá vốn nhập")
                            Spacer()
                            TextField("0", text: $costText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .foregroundColor(t.costText)
                                .moneyInputFormat($costText)
                        }
                        HStack {
                            Text("Tồn kho hiện tại")
                            Spacer()
                            TextField("0", text: $stockText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                    } else {
                        HStack {
                            Text("Giá bán chung (tham khảo)")
                                .foregroundColor(t.muted)
                            Spacer()
                            Text(NHFormat.moneyVND(product.sale_price))
                                .foregroundColor(t.muted)
                        }
                        if let cost = product.cost_price, cost > 0 {
                            HStack {
                                Text("Giá vốn (tham khảo)")
                                    .foregroundColor(t.muted)
                                Spacer()
                                Text(NHFormat.moneyVND(cost))
                                    .foregroundColor(t.costText)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Chỉnh giá sản phẩm")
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
        isSaving = true
        defer { isSaving = false }
        let newPrice = Double(priceText.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")) ?? 0
        do {
            try await store.updateProductPriceBookPrice(productId: product.id, priceBookId: priceBookId, value: newPrice)
            if priceBookId == 1 {
                let newCost = Double(costText.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")) ?? (product.cost_price ?? 0)
                if Int(newCost.rounded()) != Int((product.cost_price ?? 0).rounded()) {
                    _ = try await APIClient.shared.requestRaw("/api/price-books/update-price", method: "PUT", body: [
                        "product_id": product.id,
                        "price_book_id": 1,
                        "field": "cost_price",
                        "value": newCost
                    ])
                }
                let newStock = Double(stockText.replacingOccurrences(of: ",", with: ".")) ?? product.stock_qty
                if abs(newStock - product.stock_qty) > 0.0001 {
                    _ = try await APIClient.shared.requestRaw("/api/price-books/update-price", method: "PUT", body: [
                        "product_id": product.id,
                        "price_book_id": 1,
                        "field": "stock_qty",
                        "value": newStock
                    ])
                }
                await store.syncAll(force: true)
            }
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct BulkPriceAdjustSheet: View {
    let products: [Product]
    let priceBookId: Int
    let priceBookName: String

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var baseSource: String = "sale" // "sale" | "cost"
    @State private var opMode: String = "pct" // "pct" | "vnd"
    @State private var deltaText: String = "0"
    @State private var roundTo1000: Bool = true
    @State private var isApplying = false

    private var deltaValue: Double {
        if opMode == "vnd" {
            return NHFormat.parseMoney(deltaText)
        }
        return Double(deltaText.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private func computeNewPrice(for p: Product) -> Double {
        let base = baseSource == "cost" ? (p.cost_price ?? p.sale_price) : p.sale_price
        var val: Double
        if opMode == "pct" {
            val = base * (1.0 + deltaValue / 100.0)
        } else {
            val = base + deltaValue
        }
        val = max(0, val)
        if roundTo1000 {
            val = (val / 1000.0).rounded() * 1000.0
        } else {
            val = val.rounded()
        }
        return val
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section("Áp dụng cho \(products.count) sản phẩm — \(priceBookName)") {
                    Picker("Tính theo giá gốc", selection: $baseSource) {
                        Text("Giá bán chung").tag("sale")
                        Text("Giá vốn nhập").tag("cost")
                    }
                    .pickerStyle(.segmented)

                    Picker("Kiểu điều chỉnh", selection: $opMode) {
                        Text("Theo % (vd: -10 hoặc +15)").tag("pct")
                        Text("Theo VNĐ (vd: -5,000 hoặc +10,000)").tag("vnd")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: opMode) { newMode in
                        if newMode == "vnd" {
                            deltaText = NHFormat.formatMoneyInput(deltaText, allowNegative: true)
                        }
                    }

                    HStack {
                        Text(opMode == "pct" ? "Tỷ lệ (%)" : "Số tiền (VNĐ)")
                        Spacer()
                        TextField("0", text: $deltaText)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .font(.headline.weight(.bold))
                            .foregroundColor(t.accent)
                            .onChange(of: deltaText) { val in
                                if opMode == "vnd" {
                                    let fmt = NHFormat.formatMoneyInput(val, allowNegative: true)
                                    if fmt != val { deltaText = fmt }
                                }
                            }
                    }

                    Toggle("Làm tròn đến 1,000đ", isOn: $roundTo1000)
                        .tint(t.accent)
                }

                if let sample = products.first {
                    Section("Xem trước mẫu") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sample.displayName)
                                .font(.subheadline.weight(.semibold))
                            HStack {
                                Text("Cũ: \(NHFormat.moneyVND(sample.price(for: priceBookId)))")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                Image(systemName: "arrow.right")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                                Text("Mới: \(NHFormat.moneyVND(computeNewPrice(for: sample)))")
                                    .font(.caption.weight(.heavy))
                                    .foregroundColor(t.accent)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Chỉnh giá hàng loạt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await applyBulk() }
                    } label: {
                        if isApplying { ProgressView() } else { Text("Áp dụng").fontWeight(.bold) }
                    }
                    .disabled(isApplying || products.isEmpty)
                }
            }
        }
        .tint(t.accent)
    }

    private func applyBulk() async {
        isApplying = true
        defer { isApplying = false }
        let items: [[String: Any]] = products.map { p in
            ["product_id": p.id, "value": computeNewPrice(for: p)]
        }
        let body: [String: Any] = [
            "price_book_id": priceBookId,
            "field": priceBookId == 1 ? "sale_price" : "price_book",
            "items": items
        ]
        do {
            _ = try await APIClient.shared.requestRaw("/api/price-books/bulk-set-prices", method: "PUT", body: body)
            store.showToast("Đã cập nhật giá hàng loạt cho \(products.count) sản phẩm")
            await store.syncAll(force: true)
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
