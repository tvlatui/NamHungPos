import SwiftUI

struct ProductDetailSheet: View {
    let product: Product

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedSection: Int = 0 // 0: Thông tin, 1: Bảng giá, 2: Thẻ kho
    @State private var stockCards: [StockCardItem] = []
    @State private var isLoadingCards = false
    @State private var showEdit = false
    @State private var showDeleteConfirm = false
    @State private var showImagePicker = false
    @State private var showDirectCamera = false
    @State private var isAutoFillingImage = false

    // Preview-first Label Print (1g-ii — Full 203 DPI Step 3)
    @State private var labelCopies = 1
    @State private var showLabelPreviewSheet = false

    // Inline Price Book Edit
    @State private var editingPriceBook: PriceBookItem?
    @State private var editingPriceText = ""
    @State private var isSavingPrice = false

    private var latest: Product {
        store.products.first(where: { $0.id == product.id }) ?? product
    }

    private var relatedUnits: [Product] {
        let p = latest
        if let mid = p.master_product_id, let master = store.masterProduct(of: p) {
            return [master] + store.childUnits(of: mid)
        }
        let children = store.childUnits(of: p.id)
        return children.isEmpty ? [] : ([p] + children)
    }

    var body: some View {
        let t = theme.themeId
        let p = latest
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // 1. Header Card with Left Photo + Copy Name/SKU Buttons (1f-i)
                    VStack(spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            // Tap photo -> Google Image / Photo picker; Tap small camera badge -> direct iPhone Camera!
                            ZStack(alignment: .bottomTrailing) {
                                Button {
                                    showImagePicker = true
                                } label: {
                                    NHProductThumb(imageURL: p.image_url, size: 78, cornerRadius: 12)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Đổi ảnh sản phẩm")

                                Button {
                                    showDirectCamera = true
                                } label: {
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                        .frame(width: 28, height: 28)
                                        .background(t.accent)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(t.surface, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 6, y: 6)
                                .accessibilityLabel("Chụp ảnh trực tiếp bằng camera")
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                // Product Name + Copy button at end of line (1f-i)
                                HStack(alignment: .top, spacing: 6) {
                                    Text(p.displayName)
                                        .font(.headline)
                                        .foregroundColor(t.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    NHCopyButton(text: p.displayName, label: "tên hàng")
                                }

                                // SKU + Unit + Copy button at end of line (1f-i)
                                HStack(spacing: 6) {
                                    Text(p.code)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(t.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(t.surface2)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    Text(p.unitDisplay)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(t.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(t.accentSoft)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    Spacer()
                                    NHCopyButton(text: p.code, label: "mã SKU")
                                }
                            }
                        }

                        // Quick Google Image buttons
                        HStack(spacing: 8) {
                            Button {
                                showImagePicker = true
                            } label: {
                                Label("Tìm ảnh Google", systemImage: "globe")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))

                            Button {
                                Task { await autoFillImage(p) }
                            } label: {
                                if isAutoFillingImage {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Label("Tự fill ảnh", systemImage: "wand.and.stars")
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                            .disabled(isAutoFillingImage)
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // 2. Primary Action Bar (Crisp Solid Style matching "Bán ngay" — 1f-ii)
                    HStack(spacing: 10) {
                        Button {
                            store.addProductToCart(p, qty: 1)
                            store.showToast("Đã thêm vào giỏ POS")
                            dismiss()
                        } label: {
                            Label("Bán ngay", systemImage: "cart.badge.plus")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))

                        Button {
                            showEdit = true
                        } label: {
                            Label("Sửa", systemImage: "pencil")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                    }

                    // 3. Segmented Section Picker: Thông tin | Bảng giá | Thẻ kho
                    Picker("Mục chi tiết", selection: $selectedSection) {
                        Text("Thông tin").tag(0)
                        Text("Bảng giá").tag(1)
                        Text("Lịch sử kho").tag(2)
                    }
                    .pickerStyle(.segmented)

                    if selectedSection == 0 {
                        overviewSection(p, t: t)
                    } else if selectedSection == 1 {
                        priceBooksSection(p, t: t)
                    } else {
                        stockCardsSection(p, t: t)
                    }

                    // 4. Label Print Card (Preview before printing — 1g-ii)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("In tem mã vạch (74×22mm)", systemImage: "barcode")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            Text("\(store.settings.label_printer_host ?? "192.168.1.5"):\(store.settings.label_printer_port ?? 9100)")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(t.muted)
                        }
                        HStack {
                            Stepper("Số tem: \(labelCopies)", value: $labelCopies, in: 1...100)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button {
                                showLabelPreviewSheet = true
                            } label: {
                                Label("Xem trước & In", systemImage: "printer.fill")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // 5. Delete button (Owner only)
                    if !store.isStaffMode {
                        Button {
                            showDeleteConfirm = true
                        } label: {
                            Label("Xóa hàng hóa", systemImage: "trash")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, fullWidth: true))
                    }
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Chi tiết hàng hóa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .task {
                await loadStockCards()
            }
            .sheet(isPresented: $showEdit) {
                ProductFormSheet(editing: p)
            }
            .sheet(isPresented: $showImagePicker) {
                ProductImagePickerSheet(
                    productId: p.id,
                    productName: p.displayName,
                    productSKU: p.code
                ) { _, _ in }
            }
            .sheet(isPresented: $showDirectCamera) {
                CameraPickerSheet { image in
                    Task {
                        if let raw = image.jpegData(compressionQuality: 0.85),
                           let dataUrl = NHImageEncoder.jpegDataURL(from: raw) {
                            do {
                                _ = try await store.setProductImage(productId: p.id, imageUrl: nil, imageDataUrl: dataUrl)
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showLabelPreviewSheet) {
                BarcodeLabelPrintSheet(
                    initialProducts: [p],
                    initialQty: labelCopies,
                    startOnPreview: true
                )
            }
            .sheet(item: $editingPriceBook) { pb in
                editPriceSheet(product: p, priceBook: pb, t: t)
            }
            .confirmationDialog("Xóa hàng hóa \"\(p.displayName)\"?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Xóa hàng hóa", role: .destructive) {
                    Task {
                        do {
                            try await store.deleteProduct(id: p.id)
                            dismiss()
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                        }
                    }
                }
                Button("Hủy", role: .cancel) {}
            }
        }
    }

    // MARK: - Section 0: Overview (Price, Stock, Category, Location, Brand, Units)

    @ViewBuilder
    private func overviewSection(_ p: Product, t: NHThemeId) -> some View {
        // 2-Col Metrics Grid
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            infoCell("Giá bán", NHFormat.moneyVND(p.sale_price), valueColor: t.accent, t: t)
            infoCell("Tồn kho", "\(NHFormat.qty(p.stock_qty)) \(p.unitDisplay)", valueColor: p.stock_qty <= 0 ? t.danger : t.success, t: t)
            if !store.isStaffMode {
                infoCell("Giá vốn", NHFormat.moneyVND(p.cost_price ?? 0), valueColor: t.costText, t: t)
            }
            infoCell("Giá nhập gần nhất", store.isStaffMode ? "—" : NHFormat.moneyVND(p.last_import_price ?? p.cost_price ?? 0), valueColor: t.ink, t: t)
        }

        // Metadata Card: Nhóm hàng / Vị trí / Thương hiệu / Mã vạch (1f-iii)
        VStack(spacing: 0) {
            detailRow("Nhóm hàng", value: (p.category_name ?? "").isEmpty ? "Chưa phân nhóm" : (p.category_name ?? ""), t: t)
            Divider().overlay(t.line)
            detailRow("Vị trí hàng hóa", value: (p.location_name ?? "").isEmpty ? "Chưa gắn vị trí" : (p.location_name ?? ""), t: t)
            Divider().overlay(t.line)
            detailRow("Thương hiệu", value: (p.brand_name ?? "").isEmpty ? "Chưa chọn" : (p.brand_name ?? ""), t: t)
            Divider().overlay(t.line)
            HStack {
                Text("Mã vạch")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(t.muted)
                Spacer()
                let bc = (p.barcode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                Text(bc.isEmpty ? "Chưa có" : bc)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(bc.isEmpty ? t.muted : t.ink)
                    .monospacedDigit()
                if !bc.isEmpty {
                    NHCopyButton(text: bc, label: "mã vạch")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if !p.realAttributes.isEmpty {
                Divider().overlay(t.line)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Thuộc tính")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.muted)
                    HStack(spacing: 6) {
                        ForEach(Array(p.realAttributes.enumerated()), id: \.offset) { _, attr in
                            Text("\(attr.name ?? "Loại"): \(attr.value ?? "")")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(t.accentSoft)
                                .clipShape(Capsule())
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            if let d = p.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                Divider().overlay(t.line)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mô tả")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.muted)
                    Text(d)
                        .font(.subheadline)
                        .foregroundColor(t.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

        // Multi-Unit Card (1f-IV)
        if !relatedUnits.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Các đơn vị tính của sản phẩm (\(relatedUnits.count) SKU)")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.ink)

                ForEach(relatedUnits) { unitProd in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(unitProd.unitDisplay)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(unitProd.id == p.id ? t.accent : t.ink)
                                if let conv = unitProd.conversion_value, conv > 1 {
                                    Text("(×\(NHFormat.qty(conv)))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(t.muted)
                                }
                                if unitProd.master_product_id == nil {
                                    Text("ĐVT gốc")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(t.success)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(t.successSoft)
                                        .clipShape(Capsule())
                                }
                            }
                            HStack(spacing: 6) {
                                Text("SKU: \(unitProd.code)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(t.muted)
                                Text("· Tồn: \(NHFormat.qty(unitProd.stock_qty))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(unitProd.stock_qty <= 0 ? t.danger : t.muted)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(NHFormat.moneyVND(unitProd.sale_price))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                            if !store.isStaffMode {
                                Text("Vốn: \(NHFormat.money(unitProd.cost_price ?? 0))")
                                    .font(.caption2)
                                    .foregroundColor(t.costText)
                                    .monospacedDigit()
                            }
                        }
                        NHCopyButton(text: unitProd.code, label: "SKU \(unitProd.unitDisplay)")
                        Button {
                            store.addProductToCart(unitProd, qty: 1)
                            store.showToast("Đã thêm \(unitProd.unitDisplay) vào giỏ POS")
                            dismiss()
                        } label: {
                            Image(systemName: "cart.badge.plus")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                    }
                    .padding(10)
                    .background(unitProd.id == p.id ? t.accentSoft.opacity(0.6) : t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(14)
            .background(t.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
        }
    }

    // MARK: - Section 1: Price Books (Bảng giá — 1f-iii)

    @ViewBuilder
    private func priceBooksSection(_ p: Product, t: NHThemeId) -> some View {
        let books: [PriceBookItem] = store.priceBooks.isEmpty
            ? [PriceBookItem(id: 1, name: "Bảng giá chung", is_default: 1, is_active: 1)]
            : store.priceBooks

        VStack(alignment: .leading, spacing: 10) {
            Text("Thiết lập bảng giá sản phẩm")
                .font(.subheadline.weight(.bold))
                .foregroundColor(t.ink)

            ForEach(books) { pb in
                let isDefault = pb.id == 1 || pb.is_default == 1
                let customVal = p.price_books?[String(pb.id)]
                let effectivePrice = isDefault ? p.sale_price : (customVal ?? p.sale_price)
                let hasCustom = !isDefault && (customVal ?? 0) > 0

                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(pb.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            if isDefault {
                                Text("Mặc định")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(t.accentSoft)
                                    .clipShape(Capsule())
                            } else if !hasCustom {
                                Text("Theo giá chung")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                        }
                        let histKey = isDefault ? "sale_price" : "pb_\(pb.id)"
                        if let hist = p.price_history?[histKey], let at = hist.changed_at {
                            Text("Cập nhật: \(NHFormat.formatDateTimeVN(at))")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }
                    }

                    Spacer()

                    Text(NHFormat.moneyVND(effectivePrice))
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(hasCustom || isDefault ? t.accent : t.muted)
                        .monospacedDigit()

                    if !store.isStaffMode {
                        Button {
                            editingPriceText = NHFormat.money(effectivePrice)
                            editingPriceBook = pb
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                    }
                }
                .padding(11)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
    }

    // MARK: - Section 2: Stock Cards / Lịch sử kho (Ngày nhập, giá vốn, giá bán — 1f-iii)

    @ViewBuilder
    private func stockCardsSection(_ p: Product, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Thẻ kho / Lịch sử nhập xuất")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.ink)
                Spacer()
                Button {
                    Task { await loadStockCards() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
            }

            if isLoadingCards {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .padding(.vertical, 24)
            } else if stockCards.isEmpty {
                Text("Chưa có lịch sử kho cho sản phẩm này.")
                    .font(.caption)
                    .foregroundColor(t.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            } else {
                ForEach(stockCards, id: \.stableId) { card in
                    let delta = card.change_qty ?? 0
                    let isIn = delta >= 0
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(card.doc_type ?? "Chứng từ")
                                .font(.caption.weight(.bold))
                                .foregroundColor(isIn ? t.success : t.danger)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(isIn ? t.successSoft : t.dangerSoft)
                                .clipShape(Capsule())
                            if let code = card.doc_code, !code.isEmpty {
                                Text(code)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.ink)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Text(NHFormat.formatDateTimeVN(card.created_at))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(t.muted)
                        }

                        HStack(spacing: 12) {
                            Text("\(isIn ? "+" : "")\(NHFormat.qty(delta))")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(isIn ? t.success : t.danger)
                                .monospacedDigit()

                            Text("Tồn cuối: \(NHFormat.qty(card.endingValue))")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.ink)
                                .monospacedDigit()

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Bán: \(NHFormat.money(card.sale_price ?? p.sale_price))")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                                if !store.isStaffMode {
                                    Text("Vốn: \(NHFormat.money(card.cost_price ?? p.cost_price ?? 0))")
                                        .font(.caption2)
                                        .foregroundColor(t.costText)
                                        .monospacedDigit()
                                }
                            }
                        }

                        if let partner = card.partner_name, !partner.isEmpty {
                            Text("Đối tác: \(partner)")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }
                        if let note = card.note, !note.isEmpty {
                            Text(note)
                                .font(.caption2)
                                .foregroundColor(t.muted)
                                .lineLimit(2)
                        }
                    }
                    .padding(11)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(14)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
    }

    // MARK: - Helpers & Actions

    private func detailRow(_ title: String, value: String, t: NHThemeId) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(t.muted)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(t.ink)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func infoCell(_ title: String, _ value: String, valueColor: Color, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(t.muted)
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundColor(valueColor)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
    }

    private func editPriceSheet(product: Product, priceBook: PriceBookItem, t: NHThemeId) -> some View {
        NavigationStack {
            Form {
                Section("\(priceBook.name) — \(product.displayName)") {
                    HStack {
                        Text("Giá mới (VNĐ)")
                        Spacer()
                        TextField("0", text: $editingPriceText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.headline)
                            .moneyInputFormat($editingPriceText)
                    }
                }
            }
            .navigationTitle("Sửa bảng giá")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { editingPriceBook = nil }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            isSavingPrice = true
                            defer { isSavingPrice = false }
                            let val = NHFormat.parseMoney(editingPriceText)
                            do {
                                try await store.updateProductPriceBookPrice(productId: product.id, priceBookId: priceBook.id, value: val)
                                editingPriceBook = nil
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                            }
                        }
                    } label: {
                        if isSavingPrice { ProgressView() } else { Text("Lưu").fontWeight(.bold) }
                    }
                    .disabled(isSavingPrice)
                }
            }
        }
        .presentationDetents([.height(260)])
    }

    private func loadStockCards() async {
        isLoadingCards = true
        defer { isLoadingCards = false }
        if let loaded = try? await store.fetchProductStockCards(productId: product.id) {
            stockCards = loaded
        }
    }

    private func autoFillImage(_ p: Product) async {
        isAutoFillingImage = true
        defer { isAutoFillingImage = false }
        _ = try? await store.autoFillProductImage(productId: p.id)
    }
}
