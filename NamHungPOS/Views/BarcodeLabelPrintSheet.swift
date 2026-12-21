import SwiftUI
import UIKit

struct BarcodeQueueEntry: Identifiable, Hashable {
    let id: Int // product.id
    let product: Product
    var qty: Int
}

struct BarcodeLabelPrintSheet: View {
    let initialProducts: [Product]
    var initialQty: Int = 1
    var startOnPreview: Bool = false
    var onPrinted: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    // 0: Danh sách & Số lượng, 1: Xem trước & Tùy chọn
    @State private var activeTab: Int
    @State private var queue: [BarcodeQueueEntry] = []
    @State private var config: BarcodePrintConfig = BarcodePrintConfig()
    @State private var showAddProductPicker = false
    @State private var showOptionsSheet = false
    @State private var showManualLabels = false
    @State private var isPrinting = false

    // Printer host quick-edit
    @State private var printerHost: String = ""
    @State private var printerPortText: String = "9100"

    init(initialProducts: [Product], initialQty: Int = 1, startOnPreview: Bool = false, onPrinted: (() -> Void)? = nil) {
        self.initialProducts = initialProducts
        self.initialQty = max(1, initialQty)
        self.startOnPreview = startOnPreview
        self.onPrinted = onPrinted
        _activeTab = State(initialValue: startOnPreview ? 1 : 0)
        // Initialize queue eagerly in init so sheet NEVER opens empty!
        let qty = max(1, initialQty)
        var seen = Set<Int>()
        var initialQueue: [BarcodeQueueEntry] = []
        for p in initialProducts where !seen.contains(p.id) {
            seen.insert(p.id)
            initialQueue.append(BarcodeQueueEntry(id: p.id, product: p, qty: qty))
        }
        _queue = State(initialValue: initialQueue)
    }

    private var totalLabels: Int {
        queue.reduce(0) { $0 + max(0, $1.qty) }
    }

    private var labelRowPairs: [BarcodeLabelRowPair] {
        var flat: [BarcodeLabelCellData] = []
        for entry in queue where entry.qty > 0 {
            let p = store.products.first(where: { $0.id == entry.id }) ?? entry.product
            let codeVal = (config.codeType == "barcode" && !(p.barcode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                ? (p.barcode ?? p.code)
                : p.code
            let priceVal = p.price(for: config.priceBookId)
            let vndStr = config.showVnd ? " VND" : ""
            let unitStr = config.showUnit ? "/\(p.unitDisplay)" : ""
            let priceText = "\(NHFormat.money(priceVal))\(vndStr)\(unitStr)"
            let cell = BarcodeLabelCellData(name: p.displayName, codeVal: codeVal, priceText: priceText)
            for _ in 0..<entry.qty {
                flat.append(cell)
            }
        }
        var pairs: [BarcodeLabelRowPair] = []
        var idx = 0
        var rowNum = 0
        while idx < flat.count {
            let left = flat[idx]
            let right: BarcodeLabelCellData? = (idx + 1 < flat.count) ? flat[idx + 1] : nil
            pairs.append(BarcodeLabelRowPair(id: rowNum, left: left, right: right))
            idx += 2
            rowNum += 1
        }
        return pairs
    }

    private var storeTitle: String {
        let s = (store.settings.store_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "CỬA HÀNG NAM HÙNG" : s
    }

    var body: some View {
        let t = theme.themeId
        let pairs = labelRowPairs
        NavigationStack {
            VStack(spacing: 0) {
                // Top Segmented Switcher
                HStack(spacing: 8) {
                    Picker("Bước in tem", selection: $activeTab) {
                        Text("1. Chọn số lượng (\(queue.count))").tag(0)
                        Text("2. Xem trước (\(pairs.count) trang)").tag(1)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(t.surface)

                Divider().overlay(t.line)

                if activeTab == 0 {
                    queueEditorView(t: t, pageCount: pairs.count)
                } else {
                    previewPagesView(t: t, pairs: pairs)
                }

                // Bottom Print Action Bar
                bottomActionBar(t: t, pairs: pairs)
            }
            .background(t.bg)
            .navigationTitle("In tem 74×22mm (2 tem/hàng)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            showManualLabels = true
                        } label: {
                            Image(systemName: "text.badge.plus")
                        }
                        .accessibilityLabel("In nhãn thủ công")

                        Button {
                            showOptionsSheet = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                        }
                        .accessibilityLabel("Tùy chọn tem")
                    }
                }
            }
            .onAppear {
                if queue.isEmpty {
                    queue = initialProducts.map { BarcodeQueueEntry(id: $0.id, product: $0, qty: initialQty) }
                }
                config = store.barcodeConfig
                printerHost = store.settings.label_printer_host ?? "192.168.1.5"
                printerPortText = String(store.settings.label_printer_port ?? 9100)
            }
            .sheet(isPresented: $showAddProductPicker) {
                LabelProductPickerSheet(existingIds: Set(queue.map(\.id))) { picked in
                    for p in picked where !queue.contains(where: { $0.id == p.id }) {
                        queue.append(BarcodeQueueEntry(id: p.id, product: p, qty: 1))
                    }
                }
            }
            .sheet(isPresented: $showOptionsSheet) {
                BarcodeOptionsSheet(
                    config: $config,
                    printerHost: $printerHost,
                    printerPortText: $printerPortText
                ) {
                    Task { await store.saveBarcodeConfig(config) }
                }
            }
            .sheet(isPresented: $showManualLabels) {
                ManualLabelsView()
            }
        }
    }

    // MARK: - Tab 0: Queue & Quantities Editor

    private func queueEditorView(t: NHThemeId, pageCount: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    showAddProductPicker = true
                } label: {
                    Label("Thêm hàng hóa", systemImage: "plus")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))

                Button {
                    for i in queue.indices {
                        let st = Int(max(1, queue[i].product.stock_qty.rounded()))
                        queue[i].qty = min(200, st)
                    }
                    Haptics.light()
                } label: {
                    Text("Theo tồn kho")
                }
                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                .disabled(queue.isEmpty)

                Spacer()

                if !queue.isEmpty {
                    Button("Xóa hết") {
                        queue.removeAll()
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.danger)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(t.bg)

            if queue.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "barcode")
                        .font(.system(size: 44))
                        .foregroundColor(t.muted)
                    Text("Chưa có sản phẩm nào trong hàng chờ in tem")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                    Button {
                        showAddProductPicker = true
                    } label: {
                        Label("Chọn hàng hóa để in tem", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t))
                    Spacer()
                }
            } else {
                List {
                    ForEach($queue) { $entry in
                        HStack(spacing: 10) {
                            NHProductThumb(imageURL: entry.product.image_url, size: 44, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.product.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(t.ink)
                                    .lineLimit(2)
                                Text("\(entry.product.code) · \(NHFormat.moneyVND(entry.product.price(for: config.priceBookId)))")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                    .monospacedDigit()
                            }
                            Spacer(minLength: 6)
                            HStack(spacing: 4) {
                                Button {
                                    entry.qty = max(0, entry.qty - 1)
                                    Haptics.light()
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(t.muted)
                                }
                                .buttonStyle(.borderless)

                                TextField("1", value: $entry.qty, format: .number)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.center)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .frame(width: 44, height: 32)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))

                                Button {
                                    entry.qty = min(500, entry.qty + 1)
                                    Haptics.light()
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(t.accent)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    .onDelete { offsets in
                        queue.remove(atOffsets: offsets)
                        Haptics.light()
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: - Tab 1: Exact 74x22mm Page-by-Page Preview (1 page = 2 labels, 50 labels = 25 pages)

    private func previewPagesView(t: NHThemeId, pairs: [BarcodeLabelRowPair]) -> some View {
        VStack(spacing: 0) {
            // Quick toolbar (same as web: Tùy chọn + single-item stepper if only 1 product + summary)
            HStack(spacing: 8) {
                Button {
                    showOptionsSheet = true
                } label: {
                    Label("Tùy chọn tem", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))

                if queue.count == 1 {
                    Stepper("SL: \(queue[0].qty)", value: $queue[0].qty, in: 1...200)
                        .font(.caption.weight(.bold))
                        .fixedSize()
                }

                Spacer()

                Text("\(totalLabels) tem · \(pairs.count) trang")
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.ink)
                    .monospacedDigit()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(t.surface2)

            if pairs.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Text("Chưa có tem nào để xem trước")
                        .font(.subheadline)
                        .foregroundColor(t.muted)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        // Show crisp paginated 74x22mm cards (each card = 1 discrete page = 2 labels!)
                        ForEach(pairs) { pair in
                            let previewImg = LabelPrintEngine.renderBarcodeRowImage(
                                left: pair.left,
                                right: pair.right,
                                cfg: config,
                                storeName: storeTitle,
                                scale: 2.0
                            )
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("Trang \(pair.id + 1)/\(pairs.count)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(t.accent)
                                    Text("· Khổ 74×22mm (2 tem 35×22mm + biên 2mm)")
                                        .font(.caption2)
                                        .foregroundColor(t.muted)
                                    Spacer()
                                }
                                Image(uiImage: previewImg)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(592.0 / 176.0, contentMode: .fit)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(t.ink.opacity(0.22), lineWidth: 1.2)
                                    )
                                    .shadow(color: Color.black.opacity(0.06), radius: 3, y: 1)
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    // MARK: - Bottom Action Bar

    private func bottomActionBar(t: NHThemeId, pairs: [BarcodeLabelRowPair]) -> some View {
        VStack(spacing: 8) {
            Divider().overlay(t.line)
            HStack {
                Image(systemName: "network")
                    .font(.caption)
                    .foregroundColor(t.muted)
                Text("Máy in LAN: \(printerHost):\(printerPortText)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(t.muted)
                    .monospacedDigit()
                Spacer()
                Text("\(totalLabels) tem = \(pairs.count) trang")
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.ink)
                    .monospacedDigit()
            }
            .padding(.horizontal, 14)

            HStack(spacing: 10) {
                if activeTab == 0 {
                    Button {
                        activeTab = 1
                    } label: {
                        Label("Xem trước (\(pairs.count) trang)", systemImage: "eye.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(pairs.isEmpty)
                } else {
                    Button {
                        printAirPrint(pairs: pairs)
                    } label: {
                        Label("AirPrint", systemImage: "doc.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t))
                    .disabled(pairs.isEmpty || isPrinting)

                    Button {
                        Task { await printDirectLAN(pairs: pairs) }
                    } label: {
                        if isPrinting {
                            HStack(spacing: 6) {
                                ProgressView().tint(.white)
                                Text("Đang gửi in...")
                            }
                        } else {
                            Label("In thẳng LAN (\(pairs.count) trang)", systemImage: "printer.fill")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(pairs.isEmpty || isPrinting)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .background(t.surface)
    }

    // MARK: - Print Actions

    private func printDirectLAN(pairs: [BarcodeLabelRowPair]) async {
        guard !pairs.isEmpty else { return }
        isPrinting = true
        defer { isPrinting = false }
        let cfgSnapshot = config
        let titleSnapshot = storeTitle
        let rowsBase64: [String] = pairs.map { pair in
            LabelPrintEngine.renderBarcodeRowTSPLBase64(
                left: pair.left,
                right: pair.right,
                cfg: cfgSnapshot,
                storeName: titleSnapshot
            )
        }
        let port = Int(printerPortText) ?? (store.settings.label_printer_port ?? 9100)
        do {
            _ = try await store.printLabelsTSPL(rowsBase64: rowsBase64, hostOverride: printerHost, portOverride: port)
            onPrinted?()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func printAirPrint(pairs: [BarcodeLabelRowPair]) {
        guard !pairs.isEmpty else { return }
        // Build multi-page PDF where each page is strictly 74x22mm (209.76 x 62.36 pt)
        let pageRect = CGRect(x: 0, y: 0, width: 74.0 / 25.4 * 72.0, height: 22.0 / 25.4 * 72.0)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let pdfData = renderer.pdfData { ctx in
            for pair in pairs {
                ctx.beginPage()
                let img = LabelPrintEngine.renderBarcodeRowImage(
                    left: pair.left,
                    right: pair.right,
                    cfg: config,
                    storeName: storeTitle,
                    scale: 2.0
                )
                img.draw(in: pageRect)
            }
        }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .grayscale
        info.jobName = "TemMaVach_74x22mm"
        controller.printInfo = info
        controller.printingItem = pdfData
        controller.present(animated: true)
    }
}

// MARK: - Barcode Print Options Sheet (Cloned 100% from Web & Synced to /api/barcode-config)

private struct BarcodeOptionsSheet: View {
    @Binding var config: BarcodePrintConfig
    @Binding var printerHost: String
    @Binding var printerPortText: String
    let onSave: () -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Nội dung hiển thị trên tem 35×22mm") {
                    Toggle("Hiện tên cửa hàng", isOn: $config.showStore)
                    Toggle("Hiện tên hàng hóa", isOn: $config.showName)
                    Toggle("Hiện giá bán", isOn: $config.showPrice)
                    Toggle("Hiện chữ \"VND\"", isOn: $config.showVnd)
                    Toggle("Hiện đơn vị tính (/Cái, /Hộp...)", isOn: $config.showUnit)
                }

                Section("Mã vạch & Bảng giá") {
                    Picker("Loại mã in", selection: $config.codeType) {
                        Text("Mã hàng (SKU)").tag("code")
                        Text("Mã vạch (Barcode)").tag("barcode")
                    }
                    Picker("Áp dụng bảng giá", selection: $config.priceBookId) {
                        let books = store.priceBooks.isEmpty
                            ? [PriceBookItem(id: 1, name: "Bảng giá chung", is_default: 1, is_active: 1)]
                            : store.priceBooks
                        ForEach(books) { pb in
                            Text(pb.name).tag(pb.id)
                        }
                    }
                }

                Section("Máy in tem nhiệt LAN (TSPL 203 DPI)") {
                    HStack {
                        Text("Địa chỉ IP")
                        Spacer()
                        TextField("192.168.1.5", text: $printerHost)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Cổng TCP")
                        Spacer()
                        TextField("9100", text: $printerPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            .navigationTitle("Tùy chọn in tem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") {
                        onSave()
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Add Products to Label Print Queue Picker

private struct LabelProductPickerSheet: View {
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
        for p in store.products {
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
                let already = existingIds.contains(p.id)
                let chosen = already || selectedIds.contains(p.id)
                Button {
                    guard !already else { return }
                    if selectedIds.contains(p.id) { selectedIds.remove(p.id) }
                    else { selectedIds.insert(p.id) }
                    Haptics.light()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(already ? t.muted : (chosen ? t.accent : t.muted))
                        NHProductThumb(imageURL: p.image_url, size: 40, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(p.code) · \(NHFormat.moneyVND(p.sale_price))")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "Tìm hàng hóa để thêm vào danh sách in...")
            .navigationTitle("Thêm hàng in tem")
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
