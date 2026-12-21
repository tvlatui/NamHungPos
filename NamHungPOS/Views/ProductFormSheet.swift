import SwiftUI
import PhotosUI
import UIKit

// MARK: - Local Draft Models for Multi-Unit & Multi-Variant Matrix

private struct ExtraUnitDraft: Identifiable {
    let id = UUID()
    var existingProductId: Int? = nil
    var unitName: String = ""
    var conversionText: String = "10"
    var code: String = ""
    var barcode: String = ""
    var salePriceText: String = ""
    var userEditedPrice: Bool = false
}

private struct AttributeGroupDraft: Identifiable {
    let id = UUID()
    var name: String
    var values: [String] = []
    var pendingInput: String = ""
}

private struct VariantRowDraft: Identifiable {
    let id = UUID()
    let combinationKey: String
    let attributes: [ProductAttribute]
    var code: String
    var userEditedCode: Bool = false
    var costPriceText: String
    var salePriceText: String
    var stockText: String
}

private struct EditableAttrPair: Identifiable {
    let id = UUID()
    var name: String
    var value: String
}

// MARK: - Full Add / Edit Product Form (Multi-Unit + Multi-Variant + Google Image)

struct ProductFormSheet: View {
    let editing: Product?

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    // Core Fields
    @State private var name: String
    @State private var code: String
    @State private var barcode: String
    @State private var unit: String
    @State private var categoryId: Int?
    @State private var brandId: Int?
    @State private var locationId: Int?
    @State private var salePriceText: String
    @State private var costPriceText: String
    @State private var stockText: String
    @State private var minStockText: String
    @State private var desc: String

    // Photo state
    @State private var previewImageUrl: String?
    @State private var pendingImageUrl: String?
    @State private var pendingImageDataUrl: String?
    @State private var showGoogleImagePicker = false
    @State private var showDirectCamera = false
    @State private var photoPickerItem: PhotosPickerItem?

    // Continuous cursor focus when adding attribute values with Enter
    @FocusState private var focusedAttrGroupId: UUID?

    // Barcode scanner
    @State private var showBarcodeScanner = false

    // Multi-Unit (1f-IV)
    @State private var extraUnits: [ExtraUnitDraft] = []

    // Multi-Classification x Multi-Attribute Matrix (1f-V — create mode)
    @State private var attrGroups: [AttributeGroupDraft] = []
    @State private var variantRows: [VariantRowDraft] = []

    // Edit-mode single product attributes
    @State private var editAttrs: [EditableAttrPair] = []

    @State private var isSaving = false
    @State private var saveErrorText: String? = nil

    private let quickUnits = ["Cái", "Hộp", "Mét", "Cuộn", "Bộ", "Cây", "Kg", "Thùng", "Lốc"]
    private let quickAttrGroupNames = ["Màu sắc", "Kích cỡ", "Quy cách", "Công suất", "Phân loại", "Chất liệu"]

    init(editing: Product?) {
        self.editing = editing
        _name = State(initialValue: editing?.name ?? "")
        _code = State(initialValue: editing?.code ?? "")
        _barcode = State(initialValue: editing?.barcode ?? "")
        _unit = State(initialValue: editing?.unitDisplay ?? "Cái")
        _categoryId = State(initialValue: editing?.category_id)
        _brandId = State(initialValue: editing?.brand_id)
        _locationId = State(initialValue: editing?.location_id)
        _salePriceText = State(initialValue: editing != nil ? NHFormat.money(editing!.sale_price) : "")
        _costPriceText = State(initialValue: editing != nil ? NHFormat.money(editing!.cost_price ?? 0) : "")
        _stockText = State(initialValue: editing != nil ? NHFormat.qty(editing!.stock_qty) : "0")
        _minStockText = State(initialValue: editing != nil ? NHFormat.qty(editing!.min_stock ?? 0) : "0")
        _desc = State(initialValue: editing?.description ?? "")
        _previewImageUrl = State(initialValue: editing?.image_url)
        let existingAttrs = (editing?.realAttributes ?? []).map {
            EditableAttrPair(name: $0.name ?? "Phân loại", value: $0.value ?? "")
        }
        _editAttrs = State(initialValue: existingAttrs)
    }

    private var baseSaleNum: Double {
        Double(salePriceText.replacingOccurrences(of: ",", with: "")) ?? 0
    }

    private var baseCostNum: Double {
        Double(costPriceText.replacingOccurrences(of: ",", with: "")) ?? 0
    }

    private var baseStockNum: Double {
        Double(stockText.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private var isVariantMode: Bool {
        editing == nil && !variantRows.isEmpty
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                if let err = saveErrorText, !err.isEmpty {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(t.danger)
                            Text(err)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.danger)
                        }
                    }
                }
                imageSection(t: t)
                basicInfoSection(t: t)
                classificationSection(t: t)
                pricingSection(t: t)
                if editing?.master_product_id == nil {
                    extraUnitsSection(t: t)
                }
                if editing == nil {
                    variantsInputSection(t: t)
                    if !variantRows.isEmpty {
                        variantsListSection(t: t)
                    }
                } else if editing?.master_product_id == nil {
                    editAttributesSection(t: t)
                }
                Section("Ghi chú / Mô tả") {
                    TextField("Mô tả thêm về sản phẩm...", text: $desc, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            HStack(spacing: 8) {
                                ProgressView().tint(.white)
                                Text("Đang lưu hàng hóa...")
                            }
                        } else {
                            Label(
                                editing == nil
                                    ? (isVariantMode ? "Lưu \(variantRows.count) hàng hóa mới" : "Lưu hàng hóa mới")
                                    : "Lưu thay đổi",
                                systemImage: "checkmark.circle.fill"
                            )
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    .listRowBackground(Color.clear)
                }
            }
            .tint(t.accent)
            .navigationTitle(editing == nil ? "Thêm hàng hóa" : "Sửa hàng hóa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text(isVariantMode ? "Lưu (\(variantRows.count) SKU)" : "Lưu")
                                .fontWeight(.bold)
                        }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
            .alert("Không thể lưu hàng hóa", isPresented: Binding(
                get: { saveErrorText != nil },
                set: { if !$0 { saveErrorText = nil } }
            )) {
                Button("Đã hiểu", role: .cancel) { saveErrorText = nil }
            } message: {
                Text(saveErrorText ?? "")
            }
            .onAppear {
                if let ed = editing, ed.master_product_id == nil, extraUnits.isEmpty {
                    let children = store.childUnits(of: ed.id)
                    extraUnits = children.map { ch in
                        ExtraUnitDraft(
                            existingProductId: ch.id,
                            unitName: ch.unitDisplay,
                            conversionText: NHFormat.qty(ch.conversion_value ?? 1),
                            code: ch.code,
                            barcode: ch.barcode ?? "",
                            salePriceText: NHFormat.money(ch.sale_price),
                            userEditedPrice: true
                        )
                    }
                }
            }
            .onChange(of: photoPickerItem) { newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let dataUrl = NHImageEncoder.jpegDataURL(from: data) {
                        pendingImageDataUrl = dataUrl
                        pendingImageUrl = nil
                    }
                    photoPickerItem = nil
                }
            }
            .sheet(isPresented: $showGoogleImagePicker) {
                ProductImagePickerSheet(
                    productId: editing?.id,
                    productName: name,
                    productSKU: code
                ) { remoteUrl, dataUrl in
                    if let remoteUrl, !remoteUrl.isEmpty {
                        previewImageUrl = remoteUrl
                        pendingImageUrl = editing == nil ? remoteUrl : nil
                        pendingImageDataUrl = nil
                    } else if let dataUrl, !dataUrl.isEmpty {
                        pendingImageDataUrl = dataUrl
                        pendingImageUrl = nil
                    }
                }
            }
            .sheet(isPresented: $showDirectCamera) {
                CameraPickerSheet { image in
                    if let raw = image.jpegData(compressionQuality: 0.85),
                       let dataUrl = NHImageEncoder.jpegDataURL(from: raw) {
                        pendingImageDataUrl = dataUrl
                        pendingImageUrl = nil
                        if let edId = editing?.id {
                            Task {
                                _ = try? await store.setProductImage(productId: edId, imageUrl: nil, imageDataUrl: dataUrl)
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showBarcodeScanner) {
                BarcodeScannerSheet(title: "Quét mã vạch sản phẩm") { scanned in
                    barcode = scanned
                }
            }
        }
    }

    // MARK: - Modular Form Sections (Fast Swift 5.9 Type-Checking)

    @ViewBuilder
    private func imageSection(t: NHThemeId) -> some View {
        Section("Hình ảnh hàng hóa") {
            HStack(spacing: 12) {
                // Tap photo -> Google Image picker; Tap small camera icon -> Direct iPhone Camera!
                ZStack(alignment: .bottomTrailing) {
                    Button {
                        showGoogleImagePicker = true
                    } label: {
                        Group {
                            if let dataUrl = pendingImageDataUrl,
                               let uiImg = decodeDataUrlImage(dataUrl) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 72, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
                            } else {
                                NHProductThumb(imageURL: pendingImageUrl ?? previewImageUrl, size: 72, cornerRadius: 12)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        showDirectCamera = true
                    } label: {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .background(t.accent)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(t.surface, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .offset(x: 5, y: 5)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            showGoogleImagePicker = true
                        } label: {
                            Label("Tìm ảnh Google", systemImage: "globe")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))

                        PhotosPicker(selection: $photoPickerItem, matching: .images) {
                            Label("Thư viện", systemImage: "photo")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 34)
                                .background(t.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    Text("Chạm biểu tượng camera để chụp trực tiếp, chạm tấm hình để đổi ảnh.")
                        .font(.caption2)
                        .foregroundColor(t.muted)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func basicInfoSection(t: NHThemeId) -> some View {
        Section("Thông tin cơ bản") {
            TextField("Tên hàng hóa chung *", text: $name)
            TextField("Mã SKU (để trống tự tạo)", text: $code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .onChange(of: code) { newVal in
                    let upper = newVal.uppercased()
                    if upper != newVal { code = upper }
                    if isVariantMode { refreshVariantAutoSKUs() }
                }
            HStack {
                TextField("Mã vạch (nếu có)", text: $barcode)
                Button {
                    showBarcodeScanner = true
                } label: {
                    Image(systemName: "barcode.viewfinder")
                        .font(.title3)
                        .foregroundColor(t.accent)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 6) {
                TextField("Đơn vị tính cơ bản (Cái, Hộp, Mét...)", text: $unit)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickUnits, id: \.self) { u in
                            Button(u) { unit = u }
                                .font(.caption2.weight(.bold))
                                .foregroundColor(unit == u ? .white : t.ink)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(unit == u ? t.accent : t.surface2)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func classificationSection(t: NHThemeId) -> some View {
        Section("Phân nhóm & Vị trí kho") {
            Picker("Nhóm hàng", selection: $categoryId) {
                Text("Chưa phân nhóm").tag(Int?.none)
                ForEach(store.categories) { cat in
                    Text(cat.name).tag(Int?.some(cat.id))
                }
            }

            Picker("Thương hiệu", selection: $brandId) {
                Text("Chưa chọn thương hiệu").tag(Int?.none)
                ForEach(store.brands) { b in
                    Text(b.name).tag(Int?.some(b.id))
                }
            }

            Picker("Vị trí hàng hóa", selection: $locationId) {
                Text("Chưa gắn vị trí").tag(Int?.none)
                ForEach(store.locations) { loc in
                    Text(loc.name).tag(Int?.some(loc.id))
                }
            }
        }
    }

    @ViewBuilder
    private func pricingSection(t: NHThemeId) -> some View {
        Section(isVariantMode ? "Giá & Tồn kho mặc định (cho các biến thể)" : "Giá & Tồn kho") {
            HStack {
                Text("Giá bán (VNĐ)")
                Spacer()
                TextField("0", text: $salePriceText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .moneyInputFormat($salePriceText)
                    .onChange(of: salePriceText) { _ in syncAutoPrices() }
            }
            if !store.isStaffMode {
                HStack {
                    Text("Giá vốn (VNĐ)")
                    Spacer()
                    TextField("0", text: $costPriceText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .moneyInputFormat($costPriceText)
                        .onChange(of: costPriceText) { _ in syncVariantDefaults() }
                }
            }
            HStack {
                Text("Tồn kho")
                Spacer()
                TextField("0", text: $stockText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .onChange(of: stockText) { _ in syncVariantDefaults() }
            }
            HStack {
                Text("Định mức tồn tối thiểu")
                Spacer()
                TextField("0", text: $minStockText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    @ViewBuilder
    private func extraUnitsSection(t: NHThemeId) -> some View {
        Section {
            if extraUnits.isEmpty {
                Text("Thêm nhiều ĐVT (VD: 1 Hộp = 10 \(unit.isEmpty ? "Cái" : unit)) mà không tách hàng hóa. Mỗi ĐVT sẽ tạo 1 mã SKU riêng.")
                    .font(.caption)
                    .foregroundColor(t.muted)
            } else {
                ForEach($extraUnits) { $eu in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Tên ĐVT (VD: Hộp, Thùng)", text: $eu.unitName)
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            Button {
                                extraUnits.removeAll(where: { $0.id == eu.id })
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(t.danger)
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Quy đổi (=\(unit.isEmpty ? "Cái" : unit))")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                                TextField("10", text: $eu.conversionText)
                                    .keyboardType(.decimalPad)
                                    .padding(7)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .onChange(of: eu.conversionText) { newVal in
                                        if !eu.userEditedPrice, let conv = Double(newVal.replacingOccurrences(of: ",", with: ".")), conv > 0, baseSaleNum > 0 {
                                            eu.salePriceText = NHFormat.money(baseSaleNum * conv)
                                        }
                                    }
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Giá bán ĐVT này")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                                TextField("Tự tính", text: $eu.salePriceText)
                                    .keyboardType(.numberPad)
                                    .padding(7)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .moneyInputFormat($eu.salePriceText)
                                    .onChange(of: eu.salePriceText) { _ in
                                        eu.userEditedPrice = true
                                    }
                            }
                        }

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mã SKU ĐVT (trống = tự tạo)")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                                TextField("Tự động", text: $eu.code)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .onChange(of: eu.code) { val in
                                        let up = val.uppercased()
                                        if up != val { eu.code = up }
                                    }
                                    .padding(7)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mã vạch ĐVT")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                                TextField("Tùy chọn", text: $eu.barcode)
                                    .padding(7)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Button {
                let suggestedPrice = baseSaleNum > 0 ? NHFormat.money(baseSaleNum * 10) : ""
                extraUnits.append(ExtraUnitDraft(unitName: "", conversionText: "10", code: "", barcode: "", salePriceText: suggestedPrice, userEditedPrice: false))
                Haptics.light()
            } label: {
                Label("Thêm đơn vị tính quy đổi", systemImage: "plus.circle.fill")
            }
            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
        } header: {
            Text("Nhiều Đơn vị tính (ĐVT quy đổi)")
        }
    }

    @ViewBuilder
    private func variantsInputSection(t: NHThemeId) -> some View {
        Section {
            if attrGroups.isEmpty {
                Text("VD: 2 phân loại (Màu sắc: Đỏ, Xanh × Kích cỡ: 16, 20) → tự tạo 4 sản phẩm với 4 mã SKU riêng. Nhập giá trị rồi bấm Enter để thêm nhanh.")
                    .font(.caption)
                    .foregroundColor(t.muted)
            } else {
                ForEach($attrGroups) { $group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Tên phân loại (VD: Màu sắc, Kích cỡ)", text: $group.name)
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            Button {
                                attrGroups.removeAll(where: { $0.id == group.id })
                                rebuildVariantMatrix()
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(t.danger)
                            }
                            .buttonStyle(.plain)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(quickAttrGroupNames, id: \.self) { preset in
                                    Button(preset) {
                                        group.name = preset
                                        rebuildVariantMatrix()
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(group.name == preset ? .white : t.muted)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(group.name == preset ? t.secondaryFill : t.surface2)
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            TextField("Nhập giá trị rồi bấm Enter (VD: Đỏ, 16mm)...", text: $group.pendingInput)
                                .focused($focusedAttrGroupId, equals: group.id)
                                .submitLabel(.next)
                                .onSubmit {
                                    addAttributeValue(to: group.id, keepFocus: true)
                                }
                                .padding(8)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 8))

                            Button {
                                addAttributeValue(to: group.id, keepFocus: true)
                            } label: {
                                Image(systemName: "plus")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                            .disabled(group.pendingInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if !group.values.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(group.values, id: \.self) { val in
                                        HStack(spacing: 4) {
                                            Text(val)
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.accent)
                                            Button {
                                                removeAttributeValue(val, from: group.id)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundColor(t.muted)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(t.accentSoft)
                                        .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Button {
                let nextName = attrGroups.isEmpty ? "Màu sắc" : (attrGroups.count == 1 ? "Kích cỡ" : "Phân loại \(attrGroups.count + 1)")
                attrGroups.append(AttributeGroupDraft(name: nextName))
                Haptics.light()
            } label: {
                Label("Thêm phân loại thuộc tính", systemImage: "square.grid.2x2.fill")
            }
            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
        } header: {
            Text("Phân loại & Thuộc tính (Tạo nhiều SKU)")
        }
    }

    @ViewBuilder
    private func variantsListSection(t: NHThemeId) -> some View {
        Section {
            ForEach($variantRows) { $row in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        let labelStr = row.attributes.compactMap(\.value).joined(separator: " - ")
                        Text("\(name.isEmpty ? "Sản phẩm" : name) - \(labelStr)")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            variantRows.removeAll(where: { $0.id == row.id })
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(t.danger)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("SKU (trống = tự sinh)")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                            TextField("Tự tạo", text: $row.code)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.caption.weight(.bold))
                                .padding(7)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .onChange(of: row.code) { val in
                                    let up = val.uppercased()
                                    if up != val { row.code = up }
                                    row.userEditedCode = true
                                }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Giá bán")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                            TextField("0", text: $row.salePriceText)
                                .keyboardType(.numberPad)
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.accent)
                                .padding(7)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .moneyInputFormat($row.salePriceText)
                        }

                        if !store.isStaffMode {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Giá vốn")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                                TextField("0", text: $row.costPriceText)
                                    .keyboardType(.numberPad)
                                    .font(.caption.weight(.semibold))
                                    .padding(7)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .moneyInputFormat($row.costPriceText)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tồn")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                            TextField("0", text: $row.stockText)
                                .keyboardType(.decimalPad)
                                .font(.caption.weight(.semibold))
                                .frame(width: 48)
                                .padding(7)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Danh sách biến thể sẽ tạo (\(variantRows.count) sản phẩm)")
        }
    }

    @ViewBuilder
    private func editAttributesSection(t: NHThemeId) -> some View {
        Section("Thuộc tính sản phẩm") {
            ForEach($editAttrs) { $pair in
                HStack(spacing: 8) {
                    TextField("Tên thuộc tính", text: $pair.name)
                        .frame(maxWidth: 120)
                    TextField("Giá trị", text: $pair.value)
                        .fontWeight(.semibold)
                    Button {
                        editAttrs.removeAll(where: { $0.id == pair.id })
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundColor(t.danger)
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                editAttrs.append(EditableAttrPair(name: "Phân loại", value: ""))
            } label: {
                Label("Thêm thuộc tính", systemImage: "plus")
            }
            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
        }
    }

    // MARK: - Attribute & Variant Matrix Logic

    private func addAttributeValue(to groupId: UUID, keepFocus: Bool = false) {
        guard let idx = attrGroups.firstIndex(where: { $0.id == groupId }) else { return }
        let raw = attrGroups[idx].pendingInput
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else {
            if keepFocus { focusedAttrGroupId = groupId }
            return
        }
        for val in parts {
            if !attrGroups[idx].values.contains(where: { $0.lowercased() == val.lowercased() }) {
                attrGroups[idx].values.append(val)
            }
        }
        attrGroups[idx].pendingInput = ""
        Haptics.light()
        rebuildVariantMatrix()
        if keepFocus {
            focusedAttrGroupId = groupId
            DispatchQueue.main.async {
                focusedAttrGroupId = groupId
            }
        }
    }

    private func removeAttributeValue(_ val: String, from groupId: UUID) {
        guard let idx = attrGroups.firstIndex(where: { $0.id == groupId }) else { return }
        attrGroups[idx].values.removeAll(where: { $0 == val })
        rebuildVariantMatrix()
    }

    private func rebuildVariantMatrix() {
        let activeGroups = attrGroups.filter { !$0.values.isEmpty }
        guard !activeGroups.isEmpty else {
            variantRows = []
            return
        }

        // Cartesian product across all classification groups
        var combos: [[ProductAttribute]] = [[]]
        for g in activeGroups {
            let gName = g.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Phân loại" : g.name.trimmingCharacters(in: .whitespacesAndNewlines)
            var next: [[ProductAttribute]] = []
            for existing in combos {
                for val in g.values {
                    next.append(existing + [ProductAttribute(name: gName, value: val)])
                }
            }
            combos = next
        }

        let oldByKey = Dictionary(uniqueKeysWithValues: variantRows.map { ($0.combinationKey, $0) })
        let basePrefix = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var usedCodes = Set<String>()

        variantRows = combos.enumerated().map { idx, attrs in
            let vals = attrs.compactMap(\.value)
            let key = vals.joined(separator: "|").lowercased()
            if var prev = oldByKey[key] {
                if !prev.userEditedCode {
                    prev.code = autoCode(prefix: basePrefix, values: vals, index: idx, used: &usedCodes)
                } else if !prev.code.isEmpty {
                    usedCodes.insert(prev.code.uppercased())
                }
                return prev
            }
            let generated = autoCode(prefix: basePrefix, values: vals, index: idx, used: &usedCodes)
            return VariantRowDraft(
                combinationKey: key,
                attributes: attrs,
                code: generated,
                userEditedCode: false,
                costPriceText: costPriceText,
                salePriceText: salePriceText,
                stockText: stockText
            )
        }
    }

    private func refreshVariantAutoSKUs() {
        let basePrefix = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var used = Set<String>()
        for i in variantRows.indices {
            if !variantRows[i].userEditedCode {
                let vals = variantRows[i].attributes.compactMap(\.value)
                variantRows[i].code = autoCode(prefix: basePrefix, values: vals, index: i, used: &used)
            } else if !variantRows[i].code.isEmpty {
                used.insert(variantRows[i].code.uppercased())
            }
        }
    }

    private func autoCode(prefix: String, values: [String], index: Int, used: inout Set<String>) -> String {
        guard !prefix.isEmpty else { return "" }
        let sfx = NHFormat.buildVariantAttrSuffix(values)
        let baseCand = prefix + (sfx.isEmpty ? "\(index + 1)" : sfx)
        var cand = baseCand
        var dup = 2
        while used.contains(cand) {
            cand = "\(baseCand)\(dup)"
            dup += 1
        }
        used.insert(cand)
        return cand
    }

    private func syncAutoPrices() {
        for i in extraUnits.indices {
            if !extraUnits[i].userEditedPrice,
               let conv = Double(extraUnits[i].conversionText.replacingOccurrences(of: ",", with: ".")),
               conv > 0, baseSaleNum > 0 {
                extraUnits[i].salePriceText = NHFormat.money(baseSaleNum * conv)
            }
        }
        syncVariantDefaults()
    }

    private func syncVariantDefaults() {
        for i in variantRows.indices {
            if variantRows[i].salePriceText.isEmpty { variantRows[i].salePriceText = salePriceText }
            if variantRows[i].costPriceText.isEmpty { variantRows[i].costPriceText = costPriceText }
            if variantRows[i].stockText.isEmpty || variantRows[i].stockText == "0" { variantRows[i].stockText = stockText }
        }
    }

    private func buildExtraUnitPayloads() -> [ExtraUnitPayload] {
        extraUnits.compactMap { eu in
            let uName = eu.unitName.trimmingCharacters(in: .whitespacesAndNewlines)
            let conv = Double(eu.conversionText.replacingOccurrences(of: ",", with: ".")) ?? 0
            guard !uName.isEmpty, conv > 0 else { return nil }
            let price = Double(eu.salePriceText.replacingOccurrences(of: ",", with: "")) ?? (baseSaleNum * conv).rounded()
            let cleanCode = eu.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return ExtraUnitPayload(
                id: eu.existingProductId,
                unit_name: uName,
                conversion_value: conv,
                code: cleanCode,
                barcode: eu.barcode.trimmingCharacters(in: .whitespacesAndNewlines),
                sale_price: max(0, price),
                customCode: !cleanCode.isEmpty
            )
        }
    }

    private func save() async {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            saveErrorText = "Vui lòng nhập tên hàng hóa!"
            return
        }
        saveErrorText = nil
        isSaving = true
        defer { isSaving = false }

        let cleanUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Cái" : unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let extraPayloads = buildExtraUnitPayloads()

        do {
            if isVariantMode {
                let basePayload = BatchVariantsBasePayload(
                    code: code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                    barcode: barcode.trimmingCharacters(in: .whitespacesAndNewlines),
                    base_unit: cleanUnit,
                    category_id: categoryId,
                    brand_id: brandId,
                    location_id: locationId,
                    min_stock: Double(minStockText.replacingOccurrences(of: ",", with: ".")) ?? 0,
                    description: desc.trimmingCharacters(in: .whitespacesAndNewlines),
                    image_url: pendingImageUrl ?? "",
                    extra_units: extraPayloads
                )
                let variants: [BatchVariantItemPayload] = variantRows.map { row in
                    BatchVariantItemPayload(
                        name: cleanName,
                        code: row.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                        barcode: barcode.trimmingCharacters(in: .whitespacesAndNewlines),
                        cost_price: Double(row.costPriceText.replacingOccurrences(of: ",", with: "")) ?? baseCostNum,
                        sale_price: Double(row.salePriceText.replacingOccurrences(of: ",", with: "")) ?? baseSaleNum,
                        stock_qty: Double(row.stockText.replacingOccurrences(of: ",", with: ".")) ?? baseStockNum,
                        image_url: pendingImageUrl ?? "",
                        attributes: row.attributes
                    )
                }
                let batchPayload = BatchVariantsPayload(base: basePayload, variants: variants)
                _ = try await store.createBatchVariants(payload: batchPayload)
                dismiss()
            } else {
                let attrPayload: [ProductAttribute]? = editing != nil
                    ? editAttrs
                        .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        .map { ProductAttribute(name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Phân loại" : $0.name.trimmingCharacters(in: .whitespacesAndNewlines), value: $0.value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    : nil
                let payload = ProductUpsertPayload(
                    code: code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                    barcode: barcode.trimmingCharacters(in: .whitespacesAndNewlines),
                    name: cleanName,
                    base_unit: cleanUnit,
                    category_id: categoryId,
                    brand_id: brandId,
                    location_id: locationId,
                    sale_price: baseSaleNum,
                    cost_price: baseCostNum,
                    stock_qty: baseStockNum,
                    min_stock: Double(minStockText.replacingOccurrences(of: ",", with: ".")) ?? 0,
                    description: desc.trimmingCharacters(in: .whitespacesAndNewlines),
                    attributes: attrPayload,
                    extra_units: editing?.master_product_id == nil ? extraPayloads : nil
                )
                try await store.saveProduct(
                    editingId: editing?.id,
                    payload: payload,
                    pendingImageUrl: pendingImageUrl,
                    pendingImageDataUrl: pendingImageDataUrl
                )
                dismiss()
            }
        } catch {
            saveErrorText = error.localizedDescription
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func decodeDataUrlImage(_ dataUrl: String) -> UIImage? {
        guard let comma = dataUrl.firstIndex(of: ",") else { return nil }
        let b64 = String(dataUrl[dataUrl.index(after: comma)...])
        guard let data = Data(base64Encoded: b64) else { return nil }
        return UIImage(data: data)
    }
}
