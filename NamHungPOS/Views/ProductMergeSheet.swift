import SwiftUI

struct MergeRowDraft: Identifiable {
    let id: Int
    let originalName: String
    var code: String
    var attrValue: String
    var costPriceText: String
    var salePriceText: String
    var stockQtyText: String
}

struct ProductMergeSheet: View {
    let initialProducts: [Product]

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var baseName: String = ""
    @State private var attrName: String = "Phân loại"
    @State private var skuPrefix: String = ""
    @State private var rows: [MergeRowDraft] = []
    @State private var showAddProductPicker = false
    @State private var isSaving = false

    private let quickAttrNames = ["Phân loại", "Kích cỡ", "Màu sắc", "Quy cách", "Công suất"]

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // Header Info Card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Thông tin chung sau khi gộp")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tên hàng hóa chung *")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            TextField("VD: Ống nhựa PVC Bình Minh", text: $baseName)
                                .textFieldStyle(.plain)
                                .padding(10)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Tên phân loại / thuộc tính")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            TextField("Phân loại", text: $attrName)
                                .textFieldStyle(.plain)
                                .padding(10)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickAttrNames, id: \.self) { label in
                                        Button(label) {
                                            attrName = label
                                        }
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(attrName == label ? .white : t.ink)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(attrName == label ? t.accent : t.surface2)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                        }

                        // Optional SKU Prefix + Auto Regenerate
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Đánh lại mã SKU theo tiền tố chung (tùy chọn)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            HStack(spacing: 8) {
                                TextField("VD: ONGPVC", text: $skuPrefix)
                                    .textInputAutocapitalization(.characters)
                                    .textFieldStyle(.plain)
                                    .padding(10)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))

                                Button {
                                    regenerateSKUs()
                                } label: {
                                    Label("Đánh SKU", systemImage: "wand.and.stars")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                                .disabled(skuPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rows.isEmpty)
                            }
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // Selected Products Section
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Sản phẩm sẽ gộp (\(rows.count))")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            Button {
                                showAddProductPicker = true
                            } label: {
                                Label("Chọn thêm", systemImage: "plus")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        }

                        if rows.count < 2 {
                            Text("Cần chọn ít nhất 2 sản phẩm để gộp cùng thuộc tính.")
                                .font(.caption)
                                .foregroundColor(t.danger)
                        }

                        ForEach($rows) { $row in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top) {
                                    Text(row.originalName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(t.muted)
                                        .lineLimit(2)
                                    Spacer()
                                    Button {
                                        rows.removeAll(where: { $0.id == row.id })
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(t.danger)
                                    }
                                    .buttonStyle(.plain)
                                }

                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(attrName.isEmpty ? "Thuộc tính" : attrName)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(t.muted)
                                        TextField("VD: Phi 21", text: $row.attrValue)
                                            .textFieldStyle(.plain)
                                            .font(.subheadline.weight(.semibold))
                                            .padding(8)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Mã SKU *")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(t.muted)
                                        TextField("SKU", text: $row.code)
                                            .textInputAutocapitalization(.characters)
                                            .textFieldStyle(.plain)
                                            .font(.subheadline.weight(.bold))
                                            .padding(8)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }

                                HStack(spacing: 8) {
                                    if !store.isStaffMode {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("Giá vốn")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundColor(t.muted)
                                            TextField("0", text: $row.costPriceText)
                                                .keyboardType(.numberPad)
                                                .textFieldStyle(.plain)
                                                .font(.caption.weight(.semibold))
                                                .padding(7)
                                                .background(t.surface2)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .moneyInputFormat($row.costPriceText)
                                        }
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Giá bán")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(t.muted)
                                        TextField("0", text: $row.salePriceText)
                                            .keyboardType(.numberPad)
                                            .textFieldStyle(.plain)
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(t.accent)
                                            .padding(7)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .moneyInputFormat($row.salePriceText)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Tồn kho")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(t.muted)
                                        TextField("0", text: $row.stockQtyText)
                                            .keyboardType(.decimalPad)
                                            .textFieldStyle(.plain)
                                            .font(.caption.weight(.semibold))
                                            .padding(7)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                            .padding(12)
                            .background(t.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
                        }
                    }

                    Button {
                        Task { await submitMerge() }
                    } label: {
                        if isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Label("Xác nhận gộp \(rows.count) hàng hóa", systemImage: "rectangle.compress.vertical")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(isSaving || rows.count < 2 || baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Gộp hàng hóa cùng loại")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onAppear {
                if rows.isEmpty && !initialProducts.isEmpty {
                    seedRows(from: initialProducts)
                }
            }
            .sheet(isPresented: $showAddProductPicker) {
                MergeProductMultiPicker(existingIds: Set(rows.map(\.id))) { picked in
                    let existing = Set(rows.map(\.id))
                    let fresh = picked.filter { !existing.contains($0.id) }
                    if !fresh.isEmpty {
                        let combined = rows.compactMap { r in store.products.first(where: { $0.id == r.id }) } + fresh
                        seedRows(from: combined)
                    }
                }
            }
        }
    }

    private func seedRows(from list: [Product]) {
        let names = list.map { $0.displayName }
        let common = Self.longestCommonWordPrefix(names)
        if baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            baseName = common.isEmpty ? (list.first?.name ?? "") : common
        }
        let currentBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        rows = list.enumerated().map { idx, p in
            var attrVal = p.realAttributes.compactMap(\.value).joined(separator: " - ")
            if attrVal.isEmpty {
                let dName = p.displayName
                if !currentBase.isEmpty && dName.lowercased().hasPrefix(currentBase.lowercased()) {
                    attrVal = String(dName.dropFirst(currentBase.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " -–/()"))
                }
                if attrVal.isEmpty {
                    attrVal = "Loại \(idx + 1)"
                }
            }
            return MergeRowDraft(
                id: p.id,
                originalName: p.displayName,
                code: p.code,
                attrValue: attrVal,
                costPriceText: NHFormat.money(p.cost_price ?? 0),
                salePriceText: NHFormat.money(p.sale_price),
                stockQtyText: NHFormat.qty(p.stock_qty)
            )
        }
    }

    private func regenerateSKUs() {
        let prefix = skuPrefix.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !prefix.isEmpty else { return }
        var used = Set<String>()
        for i in rows.indices {
            let sfx = NHFormat.buildVariantAttrSuffix([rows[i].attrValue])
            let baseCand = prefix + (sfx.isEmpty ? "\(i + 1)" : sfx)
            var cand = baseCand
            var dup = 2
            while used.contains(cand) {
                cand = "\(baseCand)\(dup)"
                dup += 1
            }
            used.insert(cand)
            rows[i].code = cand
        }
        Haptics.light()
    }

    private func submitMerge() async {
        let cleanBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBase.isEmpty, rows.count >= 2 else { return }
        isSaving = true
        defer { isSaving = false }

        let payload = MergeGroupPayload(
            base_name: cleanBase,
            attr_name: attrName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Phân loại" : attrName.trimmingCharacters(in: .whitespacesAndNewlines),
            items: rows.map { r in
                MergeGroupItemPayload(
                    id: r.id,
                    code: r.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                    attr_value: r.attrValue.trimmingCharacters(in: .whitespacesAndNewlines),
                    cost_price: NHFormat.parseMoney(r.costPriceText),
                    sale_price: NHFormat.parseMoney(r.salePriceText),
                    stock_qty: Double(r.stockQtyText.replacingOccurrences(of: ",", with: ".")) ?? 0
                )
            }
        )
        do {
            _ = try await store.mergeProductGroup(payload: payload)
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private static func longestCommonWordPrefix(_ strings: [String]) -> String {
        guard strings.count >= 2 else { return strings.first ?? "" }
        let wordLists = strings.map { $0.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
        guard let first = wordLists.first else { return "" }
        var shared: [String] = []
        for i in 0..<first.count {
            let w = first[i]
            if wordLists.allSatisfy({ $0.count > i && $0[i].lowercased() == w.lowercased() }) {
                shared.append(w)
            } else {
                break
            }
        }
        return shared.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–/"))
    }
}

// MARK: - Product Multi-Picker for Merge Sheet

private struct MergeProductMultiPicker: View {
    let existingIds: Set<Int>
    let onDone: ([Product]) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var selectedIds: Set<Int> = []

    private var filtered: [Product] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [Product] = []
        for p in store.products where p.master_product_id == nil {
            if !q.isEmpty {
                guard let hay = store.productSearchIndex[p.id],
                      NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) else { continue }
            }
            out.append(p)
            if out.count >= 80 { break }
        }
        return out
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            List(filtered) { p in
                let isAlready = existingIds.contains(p.id)
                let isSelected = isAlready || selectedIds.contains(p.id)
                Button {
                    guard !isAlready else { return }
                    if selectedIds.contains(p.id) {
                        selectedIds.remove(p.id)
                    } else {
                        selectedIds.insert(p.id)
                    }
                    Haptics.light()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(isAlready ? t.muted : (isSelected ? t.accent : t.muted))
                        NHProductThumb(imageURL: p.image_url, size: 42, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(p.code) · \(NHFormat.moneyVND(p.sale_price))")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "Tìm sản phẩm để gộp...")
            .navigationTitle("Chọn sản phẩm gộp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Thêm (\(selectedIds.count))") {
                        let picked = store.products.filter { selectedIds.contains($0.id) }
                        onDone(picked)
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .disabled(selectedIds.isEmpty)
                }
            }
        }
    }
}
