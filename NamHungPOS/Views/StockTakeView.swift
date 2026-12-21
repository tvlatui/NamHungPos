import SwiftUI
import UIKit

// MARK: - Local Draft & Session Models

private struct BatchStockTakeLine: Codable, Identifiable {
    let id: UUID
    let productId: Int
    var code: String
    var name: String
    var unit: String
    var imageUrl: String?
    var systemQty: Double
    var actualQty: Double?
    var costPrice: Double
    var salePrice: Double
    var locationId: Int?

    var isCounted: Bool { actualQty != nil }
    var diffQty: Double { (actualQty ?? systemQty) - systemQty }
    var diffValue: Double { (diffQty * costPrice).rounded() }
}

private struct QuickCheckSessionEntry: Identifiable {
    let id = UUID()
    let docCode: String
    let productId: Int
    let code: String
    let name: String
    let unit: String
    let oldQty: Double
    let newQty: Double
    let timeText: String

    var diff: Double { newQty - oldQty }
}

private struct BatchQtyEditTarget: Identifiable {
    let id: UUID
    let name: String
    let systemQty: Double
    let currentActual: Double?
}

/// Native 3-Tab Kiểm kho & Cân bằng:
/// 0 = Kiểm nhanh 1-1 (Quét mã / tìm SKU → nhập SL → OK cập nhật kho ngay)
/// 1 = Kiểm hàng loạt (Theo phiếu — quét +1 / chọn nhiều / nạp nhóm-kệ-tồn âm, tự lưu nháp)
/// 2 = Lịch sử phiếu kiểm kho (KK... + chi tiết + In/Chia sẻ ảnh)
struct StockTakeView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: Int = 0

    // Tab 0: Quick 1-1 Check
    @State private var quickSearch: String = ""
    @State private var quickTargetProduct: Product? = nil
    @State private var showQuickScanner: Bool = false
    @State private var autoReopenScanner: Bool = false
    @State private var quickSessionLogs: [QuickCheckSessionEntry] = []

    // Tab 1: Batch Stock Take
    @State private var batchLines: [BatchStockTakeLine] = []
    @State private var batchFilter: Int = 0 // 0=Tất cả, 1=Có lệch, 2=Khớp tồn, 3=Chưa đếm
    @State private var batchNote: String = ""
    @State private var batchScanAddOneMode: Bool = false
    @State private var showBatchScanner: Bool = false
    @State private var showBatchProductPicker: Bool = false
    @State private var batchQtyEditTarget: BatchQtyEditTarget? = nil
    @State private var batchQtyEditText: String = ""
    @State private var pendingDeleteBatchLine: BatchStockTakeLine? = nil
    @State private var showBatchSubmitConfirm: Bool = false
    @State private var showClearBatchConfirm: Bool = false
    @State private var isSubmittingBatch: Bool = false

    // Tab 2: History
    @State private var historyRecords: [StockTakeRecord] = []
    @State private var isLoadingHistory: Bool = false
    @State private var historySearch: String = ""
    @State private var selectedHistoryRecord: StockTakeRecord? = nil

    private var quickFilteredProducts: [Product] {
        let q = quickSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var res: [Product] = []
        res.reserveCapacity(50)
        for p in store.products {
            if (p.is_active ?? 1) == 0 { continue }
            if let hay = store.productSearchIndex[p.id],
               NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) {
                res.append(p)
                if res.count >= 50 { break }
            }
        }
        return res
    }

    private var visibleBatchLines: [BatchStockTakeLine] {
        switch batchFilter {
        case 1: return batchLines.filter { $0.isCounted && abs($0.diffQty) > 0.0001 }
        case 2: return batchLines.filter { $0.isCounted && abs($0.diffQty) <= 0.0001 }
        case 3: return batchLines.filter { !$0.isCounted }
        default: return batchLines
        }
    }

    private var batchCountedLines: [BatchStockTakeLine] {
        batchLines.filter { $0.isCounted }
    }

    private var batchTotalActual: Double {
        batchCountedLines.reduce(0) { $0 + ($1.actualQty ?? 0) }
    }

    private var batchDiffUp: Double {
        batchCountedLines.reduce(0) { $0 + max(0, $1.diffQty) }
    }

    private var batchDiffDown: Double {
        batchCountedLines.reduce(0) { $0 + min(0, $1.diffQty) }
    }

    private var batchDiffValue: Double {
        batchCountedLines.reduce(0) { $0 + $1.diffValue }
    }

    private var filteredHistory: [StockTakeRecord] {
        let q = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return historyRecords }
        return historyRecords.filter { r in
            let itemNames = (r.items ?? []).compactMap { $0.product_name }.joined(separator: " ")
            let hay = NHFormat.normalizeVN("\(r.code) \(r.created_by ?? "") \(r.note ?? "") \(itemNames)")
            return NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q)
        }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Chế độ kiểm kho", selection: $activeTab) {
                    Text("Kiểm nhanh 1-1").tag(0)
                    Text(batchLines.isEmpty ? "Kiểm hàng loạt" : "Hàng loạt (\(batchLines.count))").tag(1)
                    Text("Lịch sử").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if activeTab == 0 {
                    quickCheckTab(t)
                } else if activeTab == 1 {
                    batchCheckTab(t)
                } else {
                    historyTab(t)
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("Kiểm kho & Cân bằng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadHistory() }
                    } label: {
                        if isLoadingHistory {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundColor(t.accent)
                        }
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
            .onAppear {
                loadBatchDraftFromDisk()
            }
            .task {
                await loadHistory()
            }
            // Quick 1-1 Scanner
            .sheet(isPresented: $showQuickScanner) {
                BarcodeScannerSheet(title: "Quét mã kiểm kho 1-1") { code in
                    handleQuickBarcodeScanned(code)
                }
            }
            // Quick 1-1 Quantity Update Popup
            .sheet(item: $quickTargetProduct) { prod in
                QuickStockCheckSheet(product: prod) { code, oldQty, newQty in
                    let df = DateFormatter()
                    df.dateFormat = "HH:mm:ss"
                    let entry = QuickCheckSessionEntry(
                        docCode: code,
                        productId: prod.id,
                        code: prod.code,
                        name: prod.displayName,
                        unit: prod.unitDisplay,
                        oldQty: oldQty,
                        newQty: newQty,
                        timeText: df.string(from: Date())
                    )
                    quickSessionLogs.insert(entry, at: 0)
                    quickSearch = ""
                    Task { await loadHistory() }
                    if autoReopenScanner {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showQuickScanner = true
                        }
                    }
                }
            }
            // Batch Scanner
            .sheet(isPresented: $showBatchScanner) {
                BarcodeScannerSheet(title: batchScanAddOneMode ? "Quét mã (+1 thực tế)" : "Quét mã thêm vào phiếu") { code in
                    handleBatchBarcodeScanned(code)
                }
            }
            // Batch Multi-Select Product Picker
            .sheet(isPresented: $showBatchProductPicker) {
                let existingIds = Set(batchLines.map { $0.productId })
                StockTakeMultiPickerSheet(alreadyInBatchIds: existingIds) { picked in
                    addProductsToBatch(picked)
                }
            }
            // History Detail
            .sheet(item: $selectedHistoryRecord) { rec in
                StockTakeDetailSheet(record: rec)
            }
            // Batch Qty Direct Input Alert
            .alert(
                "Nhập số lượng thực tế",
                isPresented: Binding(
                    get: { batchQtyEditTarget != nil },
                    set: { if !$0 { batchQtyEditTarget = nil } }
                ),
                presenting: batchQtyEditTarget
            ) { target in
                TextField("Tồn HT: \(NHFormat.qty(target.systemQty))", text: $batchQtyEditText)
                    .keyboardType(.decimalPad)
                Button("Cập nhật") {
                    let cleaned = batchQtyEditText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
                    if let val = Double(cleaned), val >= 0 {
                        setBatchLineActual(id: target.id, value: val)
                    } else if cleaned.isEmpty {
                        setBatchLineActual(id: target.id, value: 0)
                    }
                    batchQtyEditTarget = nil
                }
                Button("Khớp tồn (\(NHFormat.qty(target.systemQty)))") {
                    setBatchLineActual(id: target.id, value: target.systemQty)
                    batchQtyEditTarget = nil
                }
                Button("Hủy", role: .cancel) {
                    batchQtyEditTarget = nil
                }
            } message: { target in
                Text("\(target.name)\nTồn hệ thống: \(NHFormat.qty(target.systemQty))")
            }
            // Swipe-left delete confirmation in Batch
            .alert(
                "Xóa món khỏi phiếu kiểm?",
                isPresented: Binding(
                    get: { pendingDeleteBatchLine != nil },
                    set: { if !$0 { pendingDeleteBatchLine = nil } }
                ),
                presenting: pendingDeleteBatchLine
            ) { target in
                Button("Không", role: .cancel) { pendingDeleteBatchLine = nil }
                Button("Xóa", role: .destructive) {
                    batchLines.removeAll(where: { $0.id == target.id })
                    saveBatchDraftToDisk()
                    Haptics.light()
                    pendingDeleteBatchLine = nil
                }
            } message: { target in
                Text("Xóa \"\(target.name)\" khỏi danh sách kiểm hàng loạt?")
            }
            // Clear entire batch confirmation
            .alert("Xóa toàn bộ phiếu đang kiểm?", isPresented: $showClearBatchConfirm) {
                Button("Không", role: .cancel) {}
                Button("Xóa hết", role: .destructive) {
                    batchLines.removeAll()
                    batchNote = ""
                    saveBatchDraftToDisk()
                    Haptics.light()
                }
            } message: {
                Text("Tất cả \(batchLines.count) mặt hàng đang kiểm dở sẽ bị xóa khỏi danh sách tạm.")
            }
            // Final Submit Batch confirmation
            .alert("Xác nhận cân bằng kho?", isPresented: $showBatchSubmitConfirm) {
                Button("Hủy", role: .cancel) {}
                Button("Cân bằng ngay") {
                    Task { await submitBatchStockTake() }
                }
            } message: {
                let diffCount = batchCountedLines.filter { abs($0.diffQty) > 0.0001 }.count
                Text("Sẽ cập nhật tồn kho cho \(batchCountedLines.count) mặt hàng đã đếm (\(diffCount) món có chênh lệch, giá trị lệch: \(NHFormat.moneyVND(batchDiffValue))).")
            }
        }
    }

    // MARK: - Tab 0: Kiểm nhanh 1-1

    private func quickCheckTab(_ t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(t.muted)
                        TextField("Quét mã hoặc nhập SKU / tên sản phẩm...", text: $quickSearch)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit {
                                openExactOrSingleQuickMatch()
                            }
                        if !quickSearch.isEmpty {
                            Button { quickSearch = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(t.muted)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 11))

                    Button {
                        showQuickScanner = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "barcode.viewfinder")
                                .font(.system(size: 18, weight: .bold))
                            Text("Quét")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(t.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                }

                Toggle(isOn: $autoReopenScanner) {
                    Text("Tự mở lại Camera sau khi bấm OK cập nhật")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.ink)
                }
                .tint(t.accent)
            }
            .padding(12)
            .background(t.surface)

            Divider().overlay(t.line)

            if !quickSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let matches = quickFilteredProducts
                if matches.isEmpty {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 34))
                            .foregroundColor(t.muted)
                        Text("Không tìm thấy sản phẩm khớp \"\(quickSearch)\"")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.muted)
                    }
                    Spacer()
                } else {
                    List(matches) { p in
                        let locName = store.locations.first(where: { $0.id == p.location_id })?.name
                        HStack(spacing: 10) {
                            NHProductThumb(imageURL: p.image_url, size: 44, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(t.ink)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(p.code)
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(t.muted)
                                    if let loc = locName, !loc.isEmpty {
                                        Text("Kệ: \(loc)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(t.accent)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(t.accentSoft)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                    }
                                }
                            }
                            Spacer(minLength: 6)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Tồn: \(NHFormat.qty(p.stock_qty))")
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundColor(p.stock_qty <= 0 ? t.danger : t.accent)
                                    .monospacedDigit()
                                Text(p.unitDisplay)
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.light()
                            quickTargetProduct = p
                        }
                        .listRowBackground(t.surface)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                }
            } else {
                // Idle view: quick instructions + recently checked items in this session
                if quickSessionLogs.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "barcode.viewfinder")
                            .font(.system(size: 46))
                            .foregroundColor(t.accent.opacity(0.65))
                        Text("Kiểm kho nhanh từng món 1-1")
                            .font(.headline)
                            .foregroundColor(t.ink)
                        Text("Quét mã vạch hoặc gõ SKU / tên hàng phía trên.\nChọn đúng sản phẩm sẽ bật ngay bảng nhập số lượng để cập nhật kho.")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                        Button {
                            showQuickScanner = true
                        } label: {
                            Label("Mở Camera quét mã ngay", systemImage: "barcode.viewfinder")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t))
                    }
                    Spacer()
                } else {
                    List {
                        Section("Vừa cập nhật trong phiên này (\(quickSessionLogs.count))") {
                            ForEach(quickSessionLogs) { log in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(log.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(t.ink)
                                            .lineLimit(2)
                                        Text("\(log.code) · \(log.docCode) · \(log.timeText)")
                                            .font(.caption2)
                                            .foregroundColor(t.muted)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 3) {
                                        Text("\(NHFormat.qty(log.oldQty)) → \(NHFormat.qty(log.newQty)) \(log.unit)")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(t.ink)
                                            .monospacedDigit()
                                        let d = log.diff
                                        Text(d == 0 ? "Khớp tồn" : (d > 0 ? "+\(NHFormat.qty(d))" : NHFormat.qty(d)))
                                            .font(.caption2.weight(.heavy))
                                            .foregroundColor(d == 0 ? t.muted : (d > 0 ? t.success : t.danger))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(d == 0 ? t.surface2 : (d > 0 ? t.successSoft : t.dangerSoft))
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if let live = store.products.first(where: { $0.id == log.productId }) {
                                        quickTargetProduct = live
                                    }
                                }
                                .listRowBackground(t.surface)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                }
            }
        }
    }

    // MARK: - Tab 1: Kiểm hàng loạt (theo phiếu)

    private func batchCheckTab(_ t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            // Top Controls
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        showBatchScanner = true
                    } label: {
                        Label(batchScanAddOneMode ? "Quét +1" : "Quét mã", systemImage: "barcode.viewfinder")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))

                    Button {
                        showBatchProductPicker = true
                    } label: {
                        Label("Chọn hàng", systemImage: "plus.circle.fill")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))

                    Menu {
                        Section("Lọc nhanh để kiểm") {
                            Button {
                                loadNegativeStockIntoBatch()
                            } label: {
                                Label("Hàng tồn âm (≤ 0)", systemImage: "exclamationmark.triangle")
                            }
                        }
                        if !store.locations.isEmpty {
                            Section("Nạp theo Vị trí kệ") {
                                ForEach(store.locations) { loc in
                                    Button("Kệ: \(loc.name)") {
                                        loadLocationIntoBatch(loc.id, name: loc.name)
                                    }
                                }
                            }
                        }
                        if !store.categories.isEmpty {
                            Section("Nạp theo Nhóm hàng") {
                                ForEach(store.categories) { cat in
                                    Button("Nhóm: \(cat.name)") {
                                        loadCategoryIntoBatch(cat.id, name: cat.name)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tray.and.arrow.down.fill")
                            Text("Nạp nhanh")
                                .lineLimit(1)
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.line, lineWidth: 1))
                    }

                    Spacer()

                    if !batchLines.isEmpty {
                        Button {
                            showClearBatchConfirm = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.danger)
                                .frame(width: 32, height: 32)
                                .background(t.dangerSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Scan mode toggle + Filter pills
                HStack(spacing: 6) {
                    Button {
                        batchScanAddOneMode.toggle()
                        Haptics.light()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: batchScanAddOneMode ? "checkmark.circle.fill" : "circle")
                                .font(.caption2)
                            Text("Bắn mã tự +1")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundColor(batchScanAddOneMode ? .white : t.muted)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(batchScanAddOneMode ? t.accent : t.surface2)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            let diffC = batchLines.filter { $0.isCounted && abs($0.diffQty) > 0.0001 }.count
                            let okC = batchLines.filter { $0.isCounted && abs($0.diffQty) <= 0.0001 }.count
                            let unC = batchLines.filter { !$0.isCounted }.count
                            batchFilterChip("Tất cả (\(batchLines.count))", tag: 0, t: t)
                            batchFilterChip("Lệch (\(diffC))", tag: 1, t: t)
                            batchFilterChip("Khớp (\(okC))", tag: 2, t: t)
                            batchFilterChip("Chưa đếm (\(unC))", tag: 3, t: t)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(t.surface)

            Divider().overlay(t.line)

            if batchLines.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "checklist")
                        .font(.system(size: 42))
                        .foregroundColor(t.muted.opacity(0.6))
                    Text("Phiếu kiểm kho đang trống")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                    Text("Quét mã, chọn nhiều hàng hoặc dùng \"Nạp nhanh\" theo kệ / nhóm hàng / hàng tồn âm.\nPhiếu đang kiểm tự lưu trên máy, bán hàng xong quay lại vẫn còn.")
                        .font(.caption)
                        .foregroundColor(t.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                Spacer()
            } else {
                List {
                    ForEach(visibleBatchLines) { line in
                        batchLineRow(line, t: t)
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                            .listRowBackground(t.surface)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    pendingDeleteBatchLine = line
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                                .tint(t.danger)
                            }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(t.bg)
            }

            // Bottom Summary & Balance Dock
            VStack(spacing: 8) {
                Divider().overlay(t.line)
                if !batchLines.isEmpty {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Đã đếm: \(batchCountedLines.count)/\(batchLines.count) · SL: \(NHFormat.qty(batchTotalActual))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.ink)
                            HStack(spacing: 8) {
                                Text("Tăng: +\(NHFormat.qty(batchDiffUp))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.success)
                                Text("Giảm: \(NHFormat.qty(batchDiffDown))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.danger)
                                Text("GT lệch: \(NHFormat.moneyVND(batchDiffValue))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.accent)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)

                    HStack(spacing: 8) {
                        TextField("Ghi chú phiếu kiểm...", text: $batchNote)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 9))

                        Button {
                            showBatchSubmitConfirm = true
                        } label: {
                            if isSubmittingBatch {
                                ProgressView().tint(.white)
                            } else {
                                Label("Cân bằng (\(batchCountedLines.count))", systemImage: "checkmark.seal.fill")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                        .disabled(isSubmittingBatch || batchCountedLines.isEmpty)
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }
            .background(t.surface)
        }
    }

    private func batchFilterChip(_ label: String, tag: Int, t: NHThemeId) -> some View {
        let active = batchFilter == tag
        return Button(label) {
            batchFilter = tag
            Haptics.light()
        }
        .font(.caption2.weight(.bold))
        .foregroundColor(active ? .white : t.ink)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(active ? t.secondaryFill : t.surface2)
        .clipShape(Capsule())
        .buttonStyle(.plain)
    }

    private func batchLineRow(_ line: BatchStockTakeLine, t: NHThemeId) -> some View {
        let diff = line.diffQty
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                        .lineLimit(2)
                    Text("\(line.code) · \(line.unit) · Tồn HT: \(NHFormat.qty(line.systemQty))")
                        .font(.caption2)
                        .foregroundColor(t.muted)
                }
                Spacer()
                if !line.isCounted {
                    Text("Chưa đếm")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.muted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(t.surface2)
                        .clipShape(Capsule())
                } else if abs(diff) <= 0.0001 {
                    Text("Khớp tồn")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.success)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(t.successSoft)
                        .clipShape(Capsule())
                } else {
                    Text(diff > 0 ? "+\(NHFormat.qty(diff))" : NHFormat.qty(diff))
                        .font(.caption2.weight(.heavy))
                        .foregroundColor(diff > 0 ? t.success : t.danger)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(diff > 0 ? t.successSoft : t.dangerSoft)
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Button {
                        let cur = line.actualQty ?? line.systemQty
                        setBatchLineActual(id: line.id, value: max(0, cur - 1))
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title2)
                            .foregroundColor(t.muted)
                            .frame(width: 34, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        batchQtyEditText = line.actualQty.map { NHFormat.qty($0) } ?? ""
                        batchQtyEditTarget = BatchQtyEditTarget(
                            id: line.id,
                            name: line.name,
                            systemQty: line.systemQty,
                            currentActual: line.actualQty
                        )
                    } label: {
                        Text(line.actualQty.map { NHFormat.qty($0) } ?? "Nhập")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(line.isCounted ? t.ink : t.accent)
                            .monospacedDigit()
                            .frame(minWidth: 52, minHeight: 30)
                            .padding(.horizontal, 6)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(line.isCounted ? t.accent.opacity(0.45) : t.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let cur = line.actualQty ?? 0
                        setBatchLineActual(id: line.id, value: cur + 1)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundColor(t.accent)
                            .frame(width: 34, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button("Khớp tồn") {
                    setBatchLineActual(id: line.id, value: line.systemQty)
                }
                .font(.caption2.weight(.bold))
                .foregroundColor(t.accent)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(t.accentSoft)
                .clipShape(Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Tab 2: Lịch sử phiếu kiểm kho (KK...)

    private func historyTab(_ t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(t.muted)
                TextField("Tìm mã KK, tên hàng, ghi chú...", text: $historySearch)
                    .autocorrectionDisabled()
                if !historySearch.isEmpty {
                    Button { historySearch = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(t.muted)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(t.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(t.surface)

            Divider().overlay(t.line)

            if isLoadingHistory && historyRecords.isEmpty {
                Spacer()
                ProgressView("Đang tải lịch sử kiểm kho...")
                Spacer()
            } else if filteredHistory.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundColor(t.muted)
                    Text("Chưa có phiếu kiểm kho nào")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.muted)
                }
                Spacer()
            } else {
                List(filteredHistory) { rec in
                    let up = rec.total_diff_up ?? 0
                    let down = rec.total_diff_down ?? 0
                    let itemCount = rec.items?.count ?? 0
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(rec.code)
                                .font(.subheadline.weight(.heavy))
                                .foregroundColor(t.accent)
                            Spacer()
                            Text(NHFormat.formatDateTimeVN(rec.created_at))
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }

                        HStack(spacing: 8) {
                            Text("\(itemCount) món · SL thực: \(NHFormat.qty(rec.total_actual_qty ?? 0))")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.ink)
                            Spacer()
                            if up > 0 {
                                Text("+\(NHFormat.qty(up))")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundColor(t.success)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(t.successSoft)
                                    .clipShape(Capsule())
                            }
                            if down < 0 {
                                Text(NHFormat.qty(down))
                                    .font(.caption2.weight(.heavy))
                                    .foregroundColor(t.danger)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(t.dangerSoft)
                                    .clipShape(Capsule())
                            }
                            if up == 0 && down == 0 {
                                Text("Khớp")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.muted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(t.surface2)
                                    .clipShape(Capsule())
                            }
                        }

                        if let firstNames = rec.items?.prefix(2).compactMap({ $0.product_name }), !firstNames.isEmpty {
                            let extra = itemCount > 2 ? " (+\(itemCount - 2) món)" : ""
                            Text(firstNames.joined(separator: ", ") + extra)
                                .font(.caption2)
                                .foregroundColor(t.muted)
                                .lineLimit(1)
                        }

                        if let note = rec.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Ghi chú: \(note)")
                                .font(.caption2.italic())
                                .foregroundColor(t.muted)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedHistoryRecord = rec
                    }
                    .listRowBackground(t.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(t.bg)
                .refreshable {
                    await loadHistory()
                }
            }
        }
    }

    // MARK: - Actions & Persistence

    private func openExactOrSingleQuickMatch() {
        let q = quickSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let exact = store.findProductByBarcode(q) {
            Haptics.light()
            quickTargetProduct = exact
            return
        }
        let matches = quickFilteredProducts
        if matches.count == 1 {
            Haptics.light()
            quickTargetProduct = matches[0]
        }
    }

    private func handleQuickBarcodeScanned(_ code: String) {
        if let prod = store.findProductByBarcode(code) {
            Haptics.success()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                quickTargetProduct = prod
            }
        } else {
            quickSearch = code
            store.showToast("Không thấy mã \(code) — thử tìm theo tên", isError: true)
        }
    }

    private func handleBatchBarcodeScanned(_ code: String) {
        guard let prod = store.findProductByBarcode(code) else {
            store.showToast("Không tìm thấy sản phẩm mã: \(code)", isError: true)
            return
        }
        if let idx = batchLines.firstIndex(where: { $0.productId == prod.id }) {
            if batchScanAddOneMode {
                let nextVal = (batchLines[idx].actualQty ?? 0) + 1
                batchLines[idx].actualQty = nextVal
                saveBatchDraftToDisk()
                store.showToast("\(prod.displayName): \(NHFormat.qty(nextVal))")
            } else {
                let line = batchLines[idx]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    batchQtyEditText = line.actualQty.map { NHFormat.qty($0) } ?? ""
                    batchQtyEditTarget = BatchQtyEditTarget(id: line.id, name: line.name, systemQty: line.systemQty, currentActual: line.actualQty)
                }
            }
        } else {
            let line = BatchStockTakeLine(
                id: UUID(),
                productId: prod.id,
                code: prod.code,
                name: prod.displayName,
                unit: prod.unitDisplay,
                imageUrl: prod.image_url,
                systemQty: prod.stock_qty,
                actualQty: batchScanAddOneMode ? 1 : nil,
                costPrice: prod.cost_price ?? 0,
                salePrice: prod.sale_price,
                locationId: prod.location_id
            )
            batchLines.insert(line, at: 0)
            saveBatchDraftToDisk()
            if batchScanAddOneMode {
                store.showToast("Đã thêm \(prod.displayName) (SL: 1)")
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    batchQtyEditText = ""
                    batchQtyEditTarget = BatchQtyEditTarget(id: line.id, name: line.name, systemQty: line.systemQty, currentActual: nil)
                }
            }
        }
    }

    private func addProductsToBatch(_ prods: [Product]) {
        var added = 0
        for p in prods {
            if batchLines.contains(where: { $0.productId == p.id }) { continue }
            batchLines.append(BatchStockTakeLine(
                id: UUID(),
                productId: p.id,
                code: p.code,
                name: p.displayName,
                unit: p.unitDisplay,
                imageUrl: p.image_url,
                systemQty: p.stock_qty,
                actualQty: nil,
                costPrice: p.cost_price ?? 0,
                salePrice: p.sale_price,
                locationId: p.location_id
            ))
            added += 1
        }
        if added > 0 {
            saveBatchDraftToDisk()
            store.showToast("Đã thêm \(added) mặt hàng vào phiếu kiểm")
        }
    }

    private func loadNegativeStockIntoBatch() {
        let negs = store.products.filter { ($0.is_active ?? 1) != 0 && $0.stock_qty <= 0 }.prefix(120)
        addProductsToBatch(Array(negs))
    }

    private func loadLocationIntoBatch(_ locId: Int, name: String) {
        let list = store.products.filter { ($0.is_active ?? 1) != 0 && $0.location_id == locId }
        if list.isEmpty {
            store.showToast("Kệ \(name) chưa có hàng hóa nào", isError: true)
            return
        }
        addProductsToBatch(list)
    }

    private func loadCategoryIntoBatch(_ catId: Int, name: String) {
        let list = store.products.filter { ($0.is_active ?? 1) != 0 && $0.category_id == catId }
        if list.isEmpty {
            store.showToast("Nhóm \(name) chưa có hàng hóa nào", isError: true)
            return
        }
        addProductsToBatch(list)
    }

    private func setBatchLineActual(id: UUID, value: Double) {
        if let idx = batchLines.firstIndex(where: { $0.id == id }) {
            batchLines[idx].actualQty = max(0, value)
            saveBatchDraftToDisk()
            Haptics.light()
        }
    }

    private func submitBatchStockTake() async {
        let counted = batchCountedLines
        guard !counted.isEmpty else { return }
        isSubmittingBatch = true
        defer { isSubmittingBatch = false }

        let payload = StockTakeCreatePayload(
            idempotency_key: "ios_st_batch_\(UUID().uuidString)",
            status: "Đã cân bằng kho",
            created_by: store.isStaffMode ? "Nhân viên" : "Trình Nam Hùng",
            note: batchNote.trimmingCharacters(in: .whitespacesAndNewlines),
            items: counted.map { line in
                StockTakeCreateItemPayload(
                    product_id: line.productId,
                    actual_qty: line.actualQty ?? line.systemQty,
                    cost_price: nil,
                    sale_price: nil,
                    location_id: line.locationId
                )
            }
        )

        do {
            let res = try await store.submitStockTake(payload)
            let docCode = res.code ?? "KK"
            // Remove counted items, keep uncounted items if any
            let countedIds = Set(counted.map { $0.id })
            batchLines.removeAll(where: { countedIds.contains($0.id) })
            if batchLines.isEmpty { batchNote = "" }
            saveBatchDraftToDisk()
            store.showToast("Đã cân bằng kho phiếu \(docCode) (\(counted.count) món)!")
            await loadHistory()
            if batchLines.isEmpty {
                activeTab = 2
            }
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadHistory() async {
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        if let list = try? await store.fetchStockTakes() {
            historyRecords = list
        }
    }

    private var batchDraftFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("nh_stock_take_batch_draft.json")
    }

    private func saveBatchDraftToDisk() {
        let snapshot = batchLines
        let url = batchDraftFileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadBatchDraftFromDisk() {
        guard batchLines.isEmpty,
              let data = try? Data(contentsOf: batchDraftFileURL),
              let saved = try? JSONDecoder().decode([BatchStockTakeLine].self, from: data) else { return }
        // Refresh latest systemQty from store.products
        let byId = Dictionary(store.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        batchLines = saved.map { line in
            var copy = line
            if let live = byId[line.productId] {
                copy.systemQty = live.stock_qty
                copy.costPrice = live.cost_price ?? line.costPrice
                copy.salePrice = live.sale_price
            }
            return copy
        }
    }
}

// MARK: - Quick 1-1 Quantity Sheet (Instant Server Stock Balance)

private struct QuickStockCheckSheet: View {
    let product: Product
    let onBalanced: (String, Double, Double) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var inputMode: Int = 0 // 0 = Ghi đè thực tế, 1 = Cộng thêm vào tồn
    @State private var qtyText: String = ""
    @State private var salePriceText: String
    @State private var selectedLocationId: Int?
    @State private var noteText: String = ""
    @State private var isSaving: Bool = false
    @State private var errorMsg: String? = nil
    @FocusState private var qtyFocused: Bool

    init(product: Product, onBalanced: @escaping (String, Double, Double) -> Void) {
        self.product = product
        self.onBalanced = onBalanced
        _salePriceText = State(initialValue: NHFormat.money(product.sale_price))
        _selectedLocationId = State(initialValue: product.location_id)
    }

    private var hasTypedQty: Bool {
        !qtyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var parsedInput: Double {
        let clean = qtyText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        return Double(clean) ?? 0
    }

    private var parsedSalePrice: Double {
        let clean = salePriceText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: ".", with: "")
        return max(0, Double(clean) ?? product.sale_price)
    }

    private var salePriceChanged: Bool {
        !store.isStaffMode && Int(parsedSalePrice.rounded()) != Int(product.sale_price.rounded())
    }

    private var finalActualQty: Double {
        if !hasTypedQty {
            return max(0, product.stock_qty)
        }
        if inputMode == 1 {
            return max(0, product.stock_qty + parsedInput)
        }
        return max(0, parsedInput)
    }

    private var diffQty: Double {
        finalActualQty - product.stock_qty
    }

    private var canSubmit: Bool {
        hasTypedQty || salePriceChanged || selectedLocationId != product.location_id
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        NHProductThumb(imageURL: product.image_url, size: 54, cornerRadius: 10)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(product.displayName)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(product.code) · \(product.unitDisplay)")
                                .font(.caption)
                                .foregroundColor(t.muted)
                            HStack(spacing: 6) {
                                Text("Tồn hệ thống:")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                Text(NHFormat.qty(product.stock_qty))
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundColor(product.stock_qty <= 0 ? t.danger : t.accent)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                Section("Nhập số lượng thực tế") {
                    Picker("Cách nhập", selection: $inputMode) {
                        Text("Ghi đè thực tế").tag(0)
                        Text("Cộng thêm (+)").tag(1)
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 10) {
                        Button {
                            let cur = parsedInput
                            let next = max(0, cur - 1)
                            qtyText = NHFormat.qty(next)
                            Haptics.light()
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title)
                                .foregroundColor(t.muted)
                        }
                        .buttonStyle(.plain)

                        TextField(inputMode == 0 ? "Nhập tồn thực tế..." : "Nhập số lượng cộng thêm...", text: $qtyText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.center)
                            .font(.title2.weight(.heavy))
                            .foregroundColor(t.ink)
                            .focused($qtyFocused)
                            .padding(.vertical, 8)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button {
                            let next = parsedInput + 1
                            qtyText = NHFormat.qty(next)
                            Haptics.light()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title)
                                .foregroundColor(t.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    // Quick add chips
                    HStack(spacing: 6) {
                        ForEach([1, 5, 10, 20], id: \.self) { step in
                            Button("+\(step)") {
                                qtyText = NHFormat.qty(parsedInput + Double(step))
                                Haptics.light()
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.ink)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .buttonStyle(.plain)
                        }
                        if inputMode == 0 {
                            Button("Khớp") {
                                qtyText = NHFormat.qty(max(0, product.stock_qty))
                                Haptics.light()
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.accent)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(t.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        Text("Tồn sau cập nhật")
                            .foregroundColor(t.muted)
                        Spacer()
                        Text("\(NHFormat.qty(finalActualQty)) \(product.unitDisplay)")
                            .font(.headline.weight(.heavy))
                            .foregroundColor(t.ink)
                            .monospacedDigit()
                        Text(abs(diffQty) <= 0.0001 ? "(Khớp)" : (diffQty > 0 ? "(+\(NHFormat.qty(diffQty)))" : "(\(NHFormat.qty(diffQty)))"))
                            .font(.caption.weight(.heavy))
                            .foregroundColor(abs(diffQty) <= 0.0001 ? t.muted : (diffQty > 0 ? t.success : t.danger))
                    }
                }

                Section("Giá bán & Thông tin bổ sung") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Giá bán")
                                .foregroundColor(t.ink)
                            if !store.isStaffMode, let cost = product.cost_price, cost > 0 {
                                Text("Giá vốn: \(NHFormat.moneyVND(cost))")
                                    .font(.caption2)
                                    .foregroundColor(t.costText)
                            }
                        }
                        Spacer()
                        if store.isStaffMode {
                            Text(NHFormat.moneyVND(product.sale_price))
                                .font(.headline.weight(.bold))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                        } else {
                            TextField("0", text: $salePriceText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .font(.headline.weight(.heavy))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                                .moneyInputFormat($salePriceText)
                            Text("đ")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.muted)
                        }
                    }
                    if salePriceChanged {
                        HStack {
                            Text("Đổi giá bán")
                                .font(.caption)
                                .foregroundColor(t.muted)
                            Spacer()
                            Text("\(NHFormat.moneyVND(product.sale_price)) → \(NHFormat.moneyVND(parsedSalePrice))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                        }
                    }

                    if !store.locations.isEmpty {
                        Picker("Vị trí kệ", selection: $selectedLocationId) {
                            Text("Chưa xếp kệ").tag(Int?.none)
                            ForEach(store.locations) { loc in
                                Text(loc.name).tag(Int?.some(loc.id))
                            }
                        }
                    }
                    TextField("Ghi chú kiểm kho...", text: $noteText)
                }

                if let err = errorMsg {
                    Section {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.danger)
                    }
                }

                Section {
                    Button {
                        Task { await saveNow() }
                    } label: {
                        if isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Label("OK — Cập nhật kho ngay", systemImage: "checkmark.circle.fill")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(isSaving || !canSubmit)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Kiểm kho 1-1")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    qtyFocused = true
                }
            }
        }
        .tint(t.accent)
    }

    private func saveNow() async {
        guard canSubmit else { return }
        isSaving = true
        errorMsg = nil
        defer { isSaving = false }

        let targetQty = finalActualQty
        let newSalePrice: Double? = store.isStaffMode ? nil : parsedSalePrice
        let payload = StockTakeCreatePayload(
            idempotency_key: "ios_st_1x1_\(UUID().uuidString)",
            status: "Đã cân bằng kho",
            created_by: store.isStaffMode ? "Nhân viên" : "Trình Nam Hùng",
            note: noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Kiểm nhanh 1-1" : noteText.trimmingCharacters(in: .whitespacesAndNewlines),
            items: [
                StockTakeCreateItemPayload(
                    product_id: product.id,
                    actual_qty: targetQty,
                    cost_price: nil,
                    sale_price: newSalePrice,
                    location_id: selectedLocationId
                )
            ]
        )

        do {
            let res = try await store.submitStockTake(payload)
            let code = res.code ?? "KK"
            let priceSuffix = salePriceChanged ? " · Giá \(NHFormat.moneyVND(parsedSalePrice))" : ""
            store.showToast("Đã cập nhật \(product.displayName) → \(NHFormat.qty(targetQty))\(priceSuffix) (\(code))")
            onBalanced(code, product.stock_qty, targetQty)
            dismiss()
        } catch {
            errorMsg = error.localizedDescription
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Multi-Select Product Picker for Batch Stock Take

private struct StockTakeMultiPickerSheet: View {
    let alreadyInBatchIds: Set<Int>
    let onPicked: ([Product]) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var selectedIds: [Int] = []

    private var filtered: [Product] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var res: [Product] = []
        res.reserveCapacity(80)
        for p in store.products {
            if (p.is_active ?? 1) == 0 { continue }
            if !q.isEmpty {
                guard let hay = store.productSearchIndex[p.id],
                      NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) else { continue }
            }
            res.append(p)
            if res.count >= 80 { break }
        }
        return res
    }

    private func toggle(_ p: Product) {
        if let idx = selectedIds.firstIndex(of: p.id) {
            selectedIds.remove(at: idx)
        } else {
            selectedIds.append(p.id)
        }
        Haptics.light()
    }

    private func confirm() {
        guard !selectedIds.isEmpty else { dismiss(); return }
        let byId = Dictionary(store.products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picked = selectedIds.compactMap { byId[$0] }
        onPicked(picked)
        dismiss()
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundColor(t.muted)
                    TextField("Tìm tên hàng, mã SKU, mã vạch...", text: $searchText)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(t.muted)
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
                    let isSel = selectedIds.contains(p.id)
                    let already = alreadyInBatchIds.contains(p.id)
                    HStack(spacing: 10) {
                        Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(isSel ? t.accent : t.muted.opacity(0.45))
                            .frame(width: 26)
                        NHProductThumb(imageURL: p.image_url, size: 40, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(p.code) · Tồn: \(NHFormat.qty(p.stock_qty)) \(p.unitDisplay)")
                                .font(.caption)
                                .foregroundColor(p.stock_qty <= 0 ? t.danger : t.muted)
                        }
                        Spacer(minLength: 6)
                        if already {
                            Text("Đã có")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(t.muted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(t.surface2)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { toggle(p) }
                    .listRowBackground(isSel ? t.accentSoft.opacity(0.35) : t.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(t.bg)

                if !selectedIds.isEmpty {
                    VStack(spacing: 8) {
                        Divider().overlay(t.line)
                        HStack(spacing: 10) {
                            Button("Bỏ chọn") { selectedIds.removeAll() }
                                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                            Button { confirm() } label: {
                                Label("Thêm \(selectedIds.count) hàng vào phiếu", systemImage: "checkmark.circle.fill")
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                    .background(t.surface)
                }
            }
            .navigationTitle("Chọn hàng kiểm kho")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(selectedIds.isEmpty ? "Xong" : "Thêm (\(selectedIds.count))") { confirm() }
                        .fontWeight(.bold)
                }
            }
        }
        .tint(t.accent)
    }
}

// MARK: - Stock Take History Detail + Print/Share Sheet

private struct StockTakeDetailSheet: View {
    let record: StockTakeRecord

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var showPrintSheet = false

    private func buildPrintableHTML() -> String {
        let storeName = (store.settings.store_name ?? "CỬA HÀNG NAM HÙNG")
            .replacingOccurrences(of: "<", with: "&lt;")
        let items = record.items ?? []
        let rows = items.enumerated().map { idx, it in
            let diff = it.diff_qty ?? 0
            let diffStr = diff > 0 ? "+\(NHFormat.qty(diff))" : NHFormat.qty(diff)
            let diffColor = diff > 0 ? "#15803d" : (diff < 0 ? "#dc2626" : "#64748b")
            let name = (it.product_name ?? "").replacingOccurrences(of: "<", with: "&lt;")
            let code = (it.product_code ?? "").replacingOccurrences(of: "<", with: "&lt;")
            let unit = (it.unit ?? "").replacingOccurrences(of: "<", with: "&lt;")
            return """
            <tr>
              <td style="border:1px solid #cbd5e1;padding:5px;text-align:center;">\(idx + 1)</td>
              <td style="border:1px solid #cbd5e1;padding:5px;"><b>\(name)</b><div style="font-size:10px;color:#64748b;">\(code) · \(unit)</div></td>
              <td style="border:1px solid #cbd5e1;padding:5px;text-align:right;">\(NHFormat.qty(it.system_qty ?? 0))</td>
              <td style="border:1px solid #cbd5e1;padding:5px;text-align:right;font-weight:700;">\(NHFormat.qty(it.actual_qty ?? 0))</td>
              <td style="border:1px solid #cbd5e1;padding:5px;text-align:right;font-weight:800;color:\(diffColor);">\(diffStr)</td>
            </tr>
            """
        }.joined()

        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>body{font-family:-apple-system,Helvetica,Arial,sans-serif;margin:0;padding:12px;color:#0f172a;background:#fff;font-size:12px;}table{width:100%;border-collapse:collapse;margin-top:8px;}</style>
        </head><body>
          <div style="text-align:center;font-weight:800;font-size:15px;">\(storeName)</div>
          <div style="text-align:center;font-weight:800;font-size:16px;margin:6px 0;">PHIẾU KIỂM KHO \(record.code)</div>
          <div style="text-align:center;font-size:11px;color:#475569;">Ngày: \(NHFormat.formatDateTimeVN(record.created_at)) · Người kiểm: \(record.created_by ?? "Chủ CH")</div>
          \((record.note ?? "").isEmpty ? "" : "<div style=\"margin-top:4px;text-align:center;font-size:11px;\">Ghi chú: \(record.note!)</div>")
          <table>
            <thead>
              <tr style="background:#f1f5f9;">
                <th style="border:1px solid #cbd5e1;padding:5px;width:32px;">#</th>
                <th style="border:1px solid #cbd5e1;padding:5px;text-align:left;">Hàng hóa</th>
                <th style="border:1px solid #cbd5e1;padding:5px;text-align:right;">Tồn cũ</th>
                <th style="border:1px solid #cbd5e1;padding:5px;text-align:right;">Thực tế</th>
                <th style="border:1px solid #cbd5e1;padding:5px;text-align:right;">Lệch</th>
              </tr>
            </thead>
            <tbody>\(rows)</tbody>
          </table>
          <div style="margin-top:10px;display:flex;justify-content:space-between;font-weight:700;">
            <span>Tổng SL thực tế: \(NHFormat.qty(record.total_actual_qty ?? 0))</span>
            <span>Tăng: +\(NHFormat.qty(record.total_diff_up ?? 0)) · Giảm: \(NHFormat.qty(record.total_diff_down ?? 0))</span>
          </div>
          <div style="margin-top:4px;text-align:right;font-weight:800;color:#002f87;">Giá trị lệch: \(NHFormat.moneyVND(record.total_diff_value ?? 0))</div>
        </body></html>
        """
    }

    var body: some View {
        let t = theme.themeId
        let items = record.items ?? []
        NavigationStack {
            List {
                Section("Tổng quan phiếu \(record.code)") {
                    HStack {
                        Text("Thời gian")
                        Spacer()
                        Text(NHFormat.formatDateTimeVN(record.created_at)).foregroundColor(t.muted)
                    }
                    HStack {
                        Text("Người kiểm")
                        Spacer()
                        Text(record.created_by ?? "Chủ CH").fontWeight(.semibold)
                    }
                    HStack {
                        Text("Tổng SL thực tế")
                        Spacer()
                        Text(NHFormat.qty(record.total_actual_qty ?? 0)).fontWeight(.bold)
                    }
                    HStack {
                        Text("SL lệch tăng / giảm")
                        Spacer()
                        Text("+\(NHFormat.qty(record.total_diff_up ?? 0)) / \(NHFormat.qty(record.total_diff_down ?? 0))")
                            .fontWeight(.bold)
                            .foregroundColor(t.accent)
                    }
                    HStack {
                        Text("Giá trị chênh lệch")
                        Spacer()
                        Text(NHFormat.moneyVND(record.total_diff_value ?? 0))
                            .fontWeight(.heavy)
                            .foregroundColor((record.total_diff_value ?? 0) >= 0 ? t.success : t.danger)
                    }
                    if let note = record.note, !note.isEmpty {
                        Text("Ghi chú: \(note)")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    }
                }

                Section("Chi tiết hàng hóa (\(items.count))") {
                    ForEach(items, id: \.stableId) { it in
                        let diff = it.diff_qty ?? 0
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.product_name ?? "")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(t.ink)
                                    .lineLimit(2)
                                Text("\(it.product_code ?? "") · \(it.unit ?? "")")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(NHFormat.qty(it.system_qty ?? 0)) → \(NHFormat.qty(it.actual_qty ?? 0))")
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                Text(diff == 0 ? "Khớp" : (diff > 0 ? "+\(NHFormat.qty(diff))" : NHFormat.qty(diff)))
                                    .font(.caption2.weight(.heavy))
                                    .foregroundColor(diff == 0 ? t.muted : (diff > 0 ? t.success : t.danger))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Phiếu \(record.code)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showPrintSheet = true
                    } label: {
                        Label("In / Chia sẻ", systemImage: "printer")
                    }
                    .fontWeight(.bold)
                }
            }
            .sheet(isPresented: $showPrintSheet) {
                ReceiptPreviewSheet(
                    title: "Phiếu kiểm kho \(record.code)",
                    jobName: "KiemKho_\(record.code)",
                    invoice: nil,
                    returnInvoice: nil,
                    customHTML: buildPrintableHTML()
                )
            }
        }
        .tint(t.accent)
    }
}
