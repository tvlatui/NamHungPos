import SwiftUI

// MARK: - Grouped Product Row Model (Collapses same-classification variants into 1 row!)

private enum ProductListRowEntry: Identifiable {
    case single(Product)
    case group(key: String, baseName: String, variants: [Product])

    var id: String {
        switch self {
        case .single(let p): return "s_\(p.id)"
        case .group(let key, _, _): return "g_\(key)"
        }
    }

    var allProducts: [Product] {
        switch self {
        case .single(let p): return [p]
        case .group(_, _, let list): return list
        }
    }

    var primaryImageURL: String? {
        allProducts.first(where: { !($0.image_url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.image_url
    }
}

struct ProductsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager

    @State private var searchText = ""
    @State private var selectedCategoryId: Int? = nil
    @State private var selectedBrandId: Int? = nil
    @State private var selectedLocationId: Int? = nil
    @State private var showChildUnitsInList = false

    @State private var selectedProduct: Product?
    @State private var selectedVariantGroup: VariantGroupSheetPayload?
    @State private var showAddForm = false
    @State private var showBarcodeScanner = false
    @State private var showAIImportSheet = false
    @State private var mergeSheetRequest: MergeSheetRequest?
    @State private var labelPrintRequest: LabelPrintSheetRequest?

    // Multi-select mode (activated by long-press on any row — 1e)
    @State private var isSelectionMode = false
    @State private var selectedIds: Set<Int> = []

    // Delete confirmations (swipe-left single/group delete + multi-select bulk delete — 1e)
    @State private var pendingSwipeDeleteItems: [Product] = []
    @State private var pendingSwipeDeleteTitle: String = ""
    @State private var showBulkDeleteConfirm = false

    @State private var displayLimit = 80
    @State private var cachedEntries: [ProductListRowEntry] = []
    @State private var totalFilteredCount: Int = 0
    @State private var filterTask: Task<Void, Never>? = nil

    private func scheduleRecompute(debounceMs: UInt64 = 0) {
        filterTask?.cancel()
        let prods = store.products
        let searchIdx = store.productSearchIndex
        let baseNormIdx = store.productBaseNameNorm
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let catId = selectedCategoryId
        let brId = selectedBrandId
        let locId = selectedLocationId
        let showChild = showChildUnitsInList

        filterTask = Task {
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
                if Task.isCancelled { return }
            }
            let result = await Task.detached(priority: .userInitiated) { () -> ([ProductListRowEntry], Int) in
                let tokens = NHFormat.searchTokens(from: q)
                let qNorm = tokens.joined(separator: " ")

                var filtered: [Product] = []
                filtered.reserveCapacity(min(prods.count, 512))
                for p in prods {
                    if (p.is_active ?? 1) == 0 { continue }
                    if !showChild && p.master_product_id != nil {
                        if qNorm.isEmpty { continue }
                        let hayCode = searchIdx[p.id] ?? ""
                        let directChildHit = p.code.lowercased().contains(qNorm)
                            || (p.barcode ?? "").lowercased().contains(qNorm)
                            || hayCode.contains(qNorm)
                        if !directChildHit { continue }
                    }
                    if let catId, p.category_id != catId { continue }
                    if let brId, p.brand_id != brId { continue }
                    if let locId, p.location_id != locId { continue }
                    if !tokens.isEmpty {
                        guard let hay = searchIdx[p.id],
                              NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens) else { continue }
                    }
                    filtered.append(p)
                }

                // Collapse products sharing base name + attributes into 1 grouped row (zero normalizeVN in loop!)
                var groupBuckets: [String: [Product]] = [:]
                var entryRefs: [(isGroupCandidate: Bool, key: String, product: Product)] = []
                entryRefs.reserveCapacity(filtered.count)

                for p in filtered {
                    if p.master_product_id == nil && !p.realAttributes.isEmpty,
                       let key = baseNormIdx[p.id], !key.isEmpty {
                        groupBuckets[key, default: []].append(p)
                        entryRefs.append((true, key, p))
                    } else {
                        entryRefs.append((false, "", p))
                    }
                }

                var emittedGroups = Set<String>()
                var entries: [ProductListRowEntry] = []
                entries.reserveCapacity(filtered.count)

                for ref in entryRefs {
                    if ref.isGroupCandidate, let members = groupBuckets[ref.key], members.count >= 2 {
                        if !emittedGroups.contains(ref.key) {
                            emittedGroups.insert(ref.key)
                            let baseTitle = members.first?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ref.product.name
                            entries.append(.group(key: ref.key, baseName: baseTitle, variants: members))
                        }
                    } else {
                        entries.append(.single(ref.product))
                    }
                }
                return (entries, filtered.count)
            }.value

            if !Task.isCancelled {
                cachedEntries = result.0
                totalFilteredCount = result.1
            }
        }
    }

    private var selectedProductsList: [Product] {
        store.products.filter { selectedIds.contains($0.id) }
    }

    var body: some View {
        let t = theme.themeId
        let allEntries = cachedEntries
        let visibleEntries = Array(allEntries.prefix(displayLimit))
        let unitMap = store.childUnitsByMaster

        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    if !isSelectionMode {
                        // Inline Search Bar + Trailing Barcode Camera Button
                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundColor(t.muted)
                                TextField("Tìm mã SKU, tên hàng, mã vạch, vị trí...", text: $searchText)
                                    .autocorrectionDisabled()
                                    .submitLabel(.search)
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
                            .clipShape(RoundedRectangle(cornerRadius: 11))

                            Button {
                                showBarcodeScanner = true
                            } label: {
                                Image(systemName: "barcode.viewfinder")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundColor(t.ink)
                                    .frame(width: 40, height: 40)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(t.line, lineWidth: 1))
                            }
                            .accessibilityLabel("Quét mã vạch")
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                        .background(t.surface)
                    }

                    if isSelectionMode {
                        selectionHeaderBar(visibleEntries: visibleEntries, t: t)
                    } else {
                        filterStrip(productCount: totalFilteredCount, rowCount: allEntries.count, t: t)
                    }

                    Divider().overlay(t.line)

                List {
                    ForEach(visibleEntries) { entry in
                        let entryProducts = entry.allProducts
                        let isSelected = !entryProducts.isEmpty && entryProducts.allSatisfy { selectedIds.contains($0.id) }

                        Group {
                            switch entry {
                            case .single(let p):
                                singleProductRow(p, isSelected: isSelected, childUnits: unitMap[p.id] ?? [], t: t)
                            case .group(_, let baseName, let variants):
                                groupedProductRow(baseName: baseName, variants: variants, isSelected: isSelected, t: t)
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(isSelected ? t.accentSoft.opacity(0.65) : t.surface)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isSelectionMode {
                                toggleSelection(for: entryProducts)
                            } else {
                                switch entry {
                                case .single(let p):
                                    selectedProduct = p
                                case .group(_, let baseName, let variants):
                                    selectedVariantGroup = VariantGroupSheetPayload(baseName: baseName, variants: variants)
                                }
                            }
                        }
                        .onLongPressGesture(minimumDuration: 0.35) {
                            Haptics.medium()
                            if !isSelectionMode {
                                isSelectionMode = true
                            }
                            for p in entryProducts {
                                selectedIds.insert(p.id)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !store.isStaffMode {
                                Button {
                                    pendingSwipeDeleteItems = entryProducts
                                    switch entry {
                                    case .single(let p):
                                        pendingSwipeDeleteTitle = p.displayName
                                    case .group(_, let baseName, let variants):
                                        pendingSwipeDeleteTitle = "\(baseName) (\(variants.count) phân loại)"
                                    }
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                                .tint(Color(hex: 0xDC2626))
                            }
                        }
                    }

                    if visibleEntries.count < allEntries.count {
                        Button("Xem thêm (\(allEntries.count - visibleEntries.count) mục)...") {
                            displayLimit += 100
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .foregroundColor(t.accent)
                        .listRowBackground(t.bg)
                    }

                    // Bottom clearance so last product scrolls cleanly above floating "+ Thêm hàng hóa" button
                    if !isSelectionMode {
                        Color.clear
                            .frame(height: 62)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await store.syncAll(force: true)
                }

                // Multi-select Bottom Bar: In tem | Gộp hàng | Xóa | Bỏ chọn (after Xóa!)
                if isSelectionMode {
                    selectionBottomBar(t: t)
                }
            }

                // Floating "+ Thêm hàng hóa" button pinned bottom-right (above Khách hàng & Menu tabs)
                if !isSelectionMode {
                    Button {
                        Haptics.light()
                        showAddForm = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .heavy))
                            Text("Thêm hàng hóa")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .background(t.accent)
                        .clipShape(Capsule())
                        .shadow(color: t.accent.opacity(0.35), radius: 10, x: 0, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .padding(.bottom, 12)
                    .accessibilityLabel("Thêm hàng hóa")
                }
            }
            .background(t.bg)
            .navigationTitle(isSelectionMode ? "Đã chọn \(selectedIds.count)" : "Hàng hóa")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if cachedEntries.isEmpty && !store.products.isEmpty {
                    scheduleRecompute(debounceMs: 0)
                }
            }
            .onChange(of: store.productsRevision) { _ in
                scheduleRecompute(debounceMs: 0)
            }
            .onChange(of: searchText) { _ in
                displayLimit = 80
                scheduleRecompute(debounceMs: 65)
            }
            .onChange(of: selectedCategoryId) { _ in
                displayLimit = 80
                scheduleRecompute(debounceMs: 0)
            }
            .onChange(of: selectedBrandId) { _ in
                displayLimit = 80
                scheduleRecompute(debounceMs: 0)
            }
            .onChange(of: selectedLocationId) { _ in
                displayLimit = 80
                scheduleRecompute(debounceMs: 0)
            }
            .onChange(of: showChildUnitsInList) { _ in
                displayLimit = 80
                scheduleRecompute(debounceMs: 0)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !isSelectionMode {
                        Button {
                            showAIImportSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 12, weight: .bold))
                                Text("Nhập hàng AI")
                                    .font(.caption.weight(.heavy))
                                if store.aiPendingCount > 0 {
                                    Text("\(min(99, store.aiPendingCount))")
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(t.danger)
                                        .clipShape(Capsule())
                                }
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 29)
                            .background(t.secondaryFill)
                            .clipShape(Capsule())
                        }
                        .accessibilityLabel("Nhập hàng AI")
                    }
                }
            }
            .sheet(item: $selectedProduct) { prod in
                ProductDetailSheet(product: prod)
            }
            .sheet(item: $selectedVariantGroup) { grp in
                VariantGroupSheet(
                    payload: grp,
                    onSelectVariant: { prod in
                        selectedVariantGroup = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            selectedProduct = prod
                        }
                    },
                    onPrintGroupLabels: { prods in
                        selectedVariantGroup = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            labelPrintRequest = LabelPrintSheetRequest(products: prods, initialQty: 1, startOnPreview: false)
                        }
                    }
                )
            }
            .sheet(isPresented: $showAddForm) {
                ProductFormSheet(editing: nil)
            }
            .sheet(item: $mergeSheetRequest) { req in
                ProductMergeSheet(initialProducts: req.products)
            }
            .sheet(isPresented: $showAIImportSheet) {
                AIPurchaseImportSheet()
            }
            .sheet(item: $labelPrintRequest) { req in
                BarcodeLabelPrintSheet(
                    initialProducts: req.products,
                    initialQty: req.initialQty,
                    startOnPreview: req.startOnPreview,
                    onPrinted: { exitSelectionMode() }
                )
            }
            .sheet(isPresented: $showBarcodeScanner) {
                BarcodeScannerSheet(title: "Quét mã tìm hàng hóa") { code in
                    if let p = store.findProductByBarcode(code) {
                        selectedProduct = p
                    } else {
                        searchText = code
                    }
                }
            }
            .confirmationDialog(
                "Xóa \"\(pendingSwipeDeleteTitle)\"?",
                isPresented: Binding(
                    get: { !pendingSwipeDeleteItems.isEmpty },
                    set: { if !$0 { pendingSwipeDeleteItems = [] } }
                ),
                titleVisibility: .visible
            ) {
                Button("Xóa hàng hóa", role: .destructive) {
                    let targets = pendingSwipeDeleteItems
                    pendingSwipeDeleteItems = []
                    Task {
                        do {
                            if targets.count == 1, let only = targets.first {
                                try await store.deleteProduct(id: only.id)
                            } else {
                                try await store.bulkDeleteProducts(ids: targets.map(\.id))
                            }
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                        }
                    }
                }
                Button("Hủy", role: .cancel) {
                    pendingSwipeDeleteItems = []
                }
            }
            .confirmationDialog(
                "Xóa \(selectedIds.count) hàng hóa đã chọn?",
                isPresented: $showBulkDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Xóa \(selectedIds.count) hàng hóa", role: .destructive) {
                    let ids = Array(selectedIds)
                    Task {
                        do {
                            try await store.bulkDeleteProducts(ids: ids)
                            exitSelectionMode()
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                        }
                    }
                }
                Button("Hủy", role: .cancel) {}
            }
        }
    }

    // MARK: - Single Product Row

    private func singleProductRow(_ p: Product, isSelected: Bool, childUnits: [Product], t: NHThemeId) -> some View {
        HStack(spacing: 10) {
            if isSelectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundColor(isSelected ? t.accent : t.muted.opacity(0.6))
            }

            // 1c: Left product photo
            NHProductThumb(imageURL: p.image_url, size: 52, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 4) {
                Text(p.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(t.ink)
                    .lineLimit(2)

                HStack(spacing: 5) {
                    Text(p.code)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.muted)
                        .monospacedDigit()
                        .lineLimit(1)

                    Text("·")
                        .font(.caption2)
                        .foregroundColor(t.muted)

                    Text(p.unitDisplay)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(t.ink.opacity(0.8))

                    if !childUnits.isEmpty {
                        Text("+\(childUnits.count) ĐVT")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(t.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(t.accentSoft)
                            .clipShape(Capsule())
                    }

                    Text("· Tồn \(NHFormat.qty(p.stock_qty))")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(p.stock_qty <= 0 ? t.danger : t.muted)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 6)

            // 1d: Sale price + muted non-italic cost price below
            VStack(alignment: .trailing, spacing: 3) {
                Text(NHFormat.money(p.sale_price))
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.accent)
                    .monospacedDigit()

                if !store.isStaffMode {
                    Text(NHFormat.money(p.cost_price ?? 0))
                        .font(.caption.weight(.medium))
                        .foregroundColor(t.costText)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - Grouped Variant Product Row (Common Name + Truncated Attributes Below!)

    private func groupedProductRow(baseName: String, variants: [Product], isSelected: Bool, t: NHThemeId) -> some View {
        let thumbUrl = variants.first(where: { !($0.image_url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.image_url
        let attrSummary = variants
            .map { v in v.realAttributes.compactMap(\.value).joined(separator: " / ") }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        let salePrices = variants.map(\.sale_price)
        let minSale = salePrices.min() ?? 0
        let maxSale = salePrices.max() ?? 0
        let saleText = (abs(maxSale - minSale) < 1)
            ? NHFormat.money(minSale)
            : "\(NHFormat.money(minSale))–\(NHFormat.money(maxSale))"

        let costPrices = variants.map { $0.cost_price ?? 0 }
        let minCost = costPrices.min() ?? 0
        let maxCost = costPrices.max() ?? 0
        let costText = (abs(maxCost - minCost) < 1)
            ? NHFormat.money(minCost)
            : "\(NHFormat.money(minCost))–\(NHFormat.money(maxCost))"

        let totalStock = variants.reduce(0.0) { $0 + $1.stock_qty }

        return HStack(spacing: 10) {
            if isSelectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundColor(isSelected ? t.accent : t.muted.opacity(0.6))
            }

            NHProductThumb(imageURL: thumbUrl, size: 52, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 3) {
                // Only common base name on top
                Text(baseName)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)

                // Attributes right underneath — truncates with "..." when long!
                if !attrSummary.isEmpty {
                    Text(attrSummary)
                        .font(.caption.weight(.medium))
                        .foregroundColor(t.accent)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                HStack(spacing: 6) {
                    Text("\(variants.count) phân loại")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(t.ink)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(t.surface2)
                        .clipShape(Capsule())

                    Text("Tồn \(NHFormat.qty(totalStock))")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(totalStock <= 0 ? t.danger : t.muted)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 3) {
                Text(saleText)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.accent)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if !store.isStaffMode {
                    Text(costText)
                        .font(.caption.weight(.medium))
                        .foregroundColor(t.costText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - Filter Strip & Multi-Select Bars

    private func filterStrip(productCount: Int, rowCount: Int, t: NHThemeId) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Menu {
                    Button("Tất cả nhóm hàng") { selectedCategoryId = nil }
                    ForEach(store.categories) { cat in
                        Button(cat.name) { selectedCategoryId = cat.id }
                    }
                } label: {
                    filterChip(
                        icon: "folder",
                        title: store.categories.first(where: { $0.id == selectedCategoryId })?.name ?? "Nhóm hàng",
                        active: selectedCategoryId != nil,
                        t: t
                    )
                }

                if !store.locations.isEmpty {
                    Menu {
                        Button("Tất cả vị trí") { selectedLocationId = nil }
                        ForEach(store.locations) { loc in
                            Button(loc.name) { selectedLocationId = loc.id }
                        }
                    } label: {
                        filterChip(
                            icon: "mappin.and.ellipse",
                            title: store.locations.first(where: { $0.id == selectedLocationId })?.name ?? "Vị trí",
                            active: selectedLocationId != nil,
                            t: t
                        )
                    }
                }

                if !store.brands.isEmpty {
                    Menu {
                        Button("Tất cả thương hiệu") { selectedBrandId = nil }
                        ForEach(store.brands) { br in
                            Button(br.name) { selectedBrandId = br.id }
                        }
                    } label: {
                        filterChip(
                            icon: "tag",
                            title: store.brands.first(where: { $0.id == selectedBrandId })?.name ?? "Thương hiệu",
                            active: selectedBrandId != nil,
                            t: t
                        )
                    }
                }

                Button {
                    showChildUnitsInList.toggle()
                    Haptics.light()
                } label: {
                    filterChip(
                        icon: "square.stack.3d.up",
                        title: showChildUnitsInList ? "Hiện ĐVT con" : "Gộp ĐVT",
                        active: showChildUnitsInList,
                        t: t
                    )
                }

                Button {
                    isSelectionMode = true
                    Haptics.light()
                } label: {
                    filterChip(icon: "checkmark.circle", title: "Chọn nhiều", active: false, t: t)
                }

                Text("\(productCount) SKU")
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.muted)
                    .padding(.leading, 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(t.surface)
    }

    private func filterChip(icon: String, title: String, active: Bool, t: NHThemeId) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            Text(title)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(active ? .white : t.ink)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(active ? t.accent : t.surface2)
        .clipShape(Capsule())
    }

    private func selectionHeaderBar(visibleEntries: [ProductListRowEntry], t: NHThemeId) -> some View {
        let visibleProducts = visibleEntries.flatMap(\.allProducts)
        return HStack(spacing: 10) {
            Text("Giữ hoặc chạm để chọn · Đã chọn \(selectedIds.count)")
                .font(.caption.weight(.semibold))
                .foregroundColor(t.ink)
            Spacer()
            Button("Chọn nhanh (\(min(visibleProducts.count, 50)))") {
                for p in visibleProducts.prefix(50) {
                    selectedIds.insert(p.id)
                }
                Haptics.light()
            }
            .font(.caption.weight(.bold))
            .foregroundColor(t.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(t.accentSoft)
    }

    /// Multi-select Bottom Bar: In tem | Gộp | Xóa | Bỏ chọn (Bỏ chọn strictly AFTER Xóa!)
    private func selectionBottomBar(t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(t.line)
            HStack(spacing: 7) {
                Button {
                    let chosen = selectedProductsList
                    guard !chosen.isEmpty else { return }
                    labelPrintRequest = LabelPrintSheetRequest(products: chosen, initialQty: 1, startOnPreview: false)
                } label: {
                    Label("In tem (\(selectedIds.count))", systemImage: "barcode")
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                .disabled(selectedIds.isEmpty)

                Button {
                    let chosen = selectedProductsList
                    mergeSheetRequest = MergeSheetRequest(products: chosen)
                    exitSelectionMode()
                } label: {
                    Label("Gộp", systemImage: "rectangle.compress.vertical")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                .disabled(selectedIds.count < 2)

                if !store.isStaffMode {
                    Button {
                        showBulkDeleteConfirm = true
                    } label: {
                        Image(systemName: "trash.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: true))
                    .disabled(selectedIds.isEmpty)
                    .accessibilityLabel("Xóa hàng hóa đã chọn")
                }

                // "Bỏ chọn" placed right AFTER Delete button as requested!
                Button("Bỏ chọn") {
                    exitSelectionMode()
                }
                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(t.surface)
        }
    }

    private func toggleSelection(for products: [Product]) {
        let allIn = products.allSatisfy { selectedIds.contains($0.id) }
        if allIn {
            for p in products { selectedIds.remove(p.id) }
        } else {
            for p in products { selectedIds.insert(p.id) }
        }
        Haptics.light()
    }

    private func exitSelectionMode() {
        isSelectionMode = false
        selectedIds.removeAll()
    }
}

// MARK: - Variant Group Sheet (Opens when tapping a grouped product row)

private struct VariantGroupSheetPayload: Identifiable {
    let id = UUID()
    let baseName: String
    let variants: [Product]
}

private struct VariantGroupSheet: View {
    let payload: VariantGroupSheetPayload
    let onSelectVariant: (Product) -> Void
    let onPrintGroupLabels: ([Product]) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let t = theme.themeId
        let liveVariants: [Product] = payload.variants.compactMap { v in
            store.products.first(where: { $0.id == v.id })
        }
        let items = liveVariants.isEmpty ? payload.variants : liveVariants

        NavigationStack {
            VStack(spacing: 0) {
                List {
                    ForEach(items) { p in
                        let attrLabel = p.realAttributes.compactMap(\.value).joined(separator: " - ")
                        HStack(spacing: 10) {
                            NHProductThumb(imageURL: p.image_url, size: 46, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(attrLabel.isEmpty ? p.displayName : attrLabel)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.ink)
                                HStack(spacing: 6) {
                                    Text(p.code)
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(t.muted)
                                        .monospacedDigit()
                                    Text("· \(p.unitDisplay) · Tồn \(NHFormat.qty(p.stock_qty))")
                                        .font(.caption2)
                                        .foregroundColor(p.stock_qty <= 0 ? t.danger : t.muted)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(NHFormat.money(p.sale_price))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                                if !store.isStaffMode {
                                    Text(NHFormat.money(p.cost_price ?? 0))
                                        .font(.caption2)
                                        .foregroundColor(t.costText)
                                        .monospacedDigit()
                                }
                            }
                            Button {
                                store.addProductToCart(p, qty: 1)
                                store.showToast("Đã thêm \(p.displayName) vào giỏ")
                            } label: {
                                Image(systemName: "cart.badge.plus")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSelectVariant(p)
                        }
                    }
                }
                .listStyle(.plain)

                HStack(spacing: 10) {
                    Button {
                        onPrintGroupLabels(items)
                    } label: {
                        Label("In tem cả nhóm (\(items.count) loại)", systemImage: "barcode")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                }
                .padding(12)
                .background(t.surface)
            }
            .background(t.bg)
            .navigationTitle(payload.baseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Sheet Item Requests (Guarantees non-empty payload on frame 0!)

private struct MergeSheetRequest: Identifiable {
    let id = UUID()
    let products: [Product]
}

private struct LabelPrintSheetRequest: Identifiable {
    let id = UUID()
    let products: [Product]
    let initialQty: Int
    let startOnPreview: Bool
}
