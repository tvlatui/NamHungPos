import SwiftUI
import PhotosUI
import UIKit

// MARK: - Web-Exact Ghi Tay Status & Row Model (Cloned 1:1 from public/ghitay.js)

private enum GhiTayMatchStatus {
    case matched
    case choose
    case unknown
}

private struct GhiTayReviewRow: Identifiable {
    let id = UUID()
    var rawText: String
    var normalizedText: String
    var qty: Double
    var unit: String
    var status: GhiTayMatchStatus
    var matchedProductId: Int?
    var chooseKind: String? // "pipe" | "panasonic" | "alias_multi" | nil
    var optionIds: [Int]
    var ruleNote: String
    var savedAsRule: Bool = false
}

/// 3a: Cloned 1:1 from public/ghitay.js — 3 clean tabs (Nhập / Duyệt đơn / Quy tắc) + ALL 6 Nam Hùng domain rules!
struct POSGhiTaySheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    // 0: Nhập / Ảnh, 1: Duyệt đơn, 2: Quy tắc
    @State private var activeTab: Int = 0
    @State private var rawInputText: String = UserDefaults.standard.string(forKey: "nh_ios_ghitay_draft") ?? ""
    @State private var rows: [GhiTayReviewRow] = []
    @State private var aliases: [GhiTayAliasRule] = []

    // AI Photo OCR
    @State private var showCamera = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isRunningOCR = false

    // Manual product override picker
    @State private var pickingRowId: UUID? = nil

    // Alias editor state
    @State private var newAliasKeys = ""
    @State private var newAliasTarget = ""
    @State private var newAliasSKU = ""
    @State private var isSavingAliases = false

    private static let defaultAliases: [GhiTayAliasRule] = [
        GhiTayAliasRule(id: "def_rn", aliases: "rn, r ngoai, ren ng", target: "ren ngoài", sku: ""),
        GhiTayAliasRule(id: "def_rt", aliases: "rt, r trong, ren tr", target: "ren trong", sku: ""),
        GhiTayAliasRule(id: "def_ct1", aliases: "ct1, ct 1, cong tac 1c, cong tac don", target: "công tắc 1 chiều", sku: ""),
        GhiTayAliasRule(id: "def_ct2", aliases: "ct2, ct 2, cong tac 2c", target: "công tắc 2 chiều", sku: ""),
        GhiTayAliasRule(id: "def_oc2", aliases: "oc2, o cam doi, o cam 2c, o doi", target: "ổ cắm 2", sku: ""),
        GhiTayAliasRule(id: "def_oc3", aliases: "oc3, o cam 3c, o 3", target: "ổ cắm 3", sku: ""),
        GhiTayAliasRule(id: "def_b20", aliases: "b20, bong 20, den 20", target: "bóng 20w", sku: "LBD220T"),
        GhiTayAliasRule(id: "def_b30", aliases: "b30, bong 30, den 30", target: "bóng 30w", sku: "LBD230T")
    ]

    private var matchedRowsCount: Int {
        rows.filter { $0.matchedProductId != nil && $0.qty > 0 }.count
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mục Ghi tay", selection: $activeTab) {
                    Text("1. Nhập / Ảnh").tag(0)
                    Text("2. Duyệt (\(rows.count))").tag(1)
                    Text("3. Quy tắc (\(aliases.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if activeTab == 0 {
                    inputTab(t: t)
                } else if activeTab == 1 {
                    reviewTab(t: t)
                } else {
                    aliasesTab(t: t)
                }
            }
            .background(t.bg)
            .navigationTitle("Ghi tay & AI đọc toa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .fontWeight(.bold)
                    .foregroundColor(t.accent)
                }
            }
            .task {
                aliases = Self.defaultAliases
                if let serverRules = try? await store.fetchGhiTayAliases(), !serverRules.isEmpty {
                    aliases = serverRules
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraPickerSheet { img in
                    if let raw = img.jpegData(compressionQuality: 0.85),
                       let dataUrl = NHImageEncoder.jpegDataURL(from: raw, maxDimension: 1400, quality: 0.80) {
                        Task { await runOCR(images: [dataUrl]) }
                    } else {
                        store.showToast("Không xử lý được ảnh vừa chụp!", isError: true)
                    }
                }
            }
            .onChange(of: photoItems) { newItems in
                guard !newItems.isEmpty else { return }
                isRunningOCR = true
                Task {
                    var dataUrls: [String] = []
                    for item in newItems.prefix(4) {
                        if let raw = try? await item.loadTransferable(type: Data.self),
                           let url = NHImageEncoder.jpegDataURL(from: raw, maxDimension: 1400, quality: 0.80) {
                            dataUrls.append(url)
                        }
                    }
                    photoItems = []
                    if !dataUrls.isEmpty {
                        await runOCR(images: dataUrls)
                    } else {
                        isRunningOCR = false
                        store.showToast("Không đọc được ảnh đã chọn từ thư viện!", isError: true)
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { pickingRowId != nil },
                set: { if !$0 { pickingRowId = nil } }
            )) {
                let initialQ = rows.first(where: { $0.id == pickingRowId })?.rawText ?? ""
                GhiTayProductPickerSheet(initialQuery: initialQ) { chosen in
                    if let rid = pickingRowId, let idx = rows.firstIndex(where: { $0.id == rid }) {
                        rows[idx].matchedProductId = chosen.id
                        rows[idx].status = .matched
                        rows[idx].ruleNote = "Đã chọn tay"
                    }
                    pickingRowId = nil
                }
            }
        }
    }

    // MARK: - Tab 0: Clean Input + AI Photo OCR

    private func inputTab(t: NHThemeId) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                // AI Photo OCR Card
                VStack(alignment: .leading, spacing: 8) {
                    Text("Chụp hoặc tải ảnh toa viết tay (AI đọc tự động)")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.muted)
                    HStack(spacing: 8) {
                        Button {
                            showCamera = true
                        } label: {
                            Label("Chụp ảnh", systemImage: "camera.fill")
                                .lineLimit(1)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                        .disabled(isRunningOCR)

                        PhotosPicker(selection: $photoItems, maxSelectionCount: 4, matching: .images) {
                            Label("Thư viện", systemImage: "photo.on.rectangle")
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 34)
                                .background(t.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .disabled(isRunningOCR)

                        Button {
                            pasteClipboardImage()
                        } label: {
                            Label("Dán ảnh", systemImage: "doc.on.clipboard")
                                .lineLimit(1)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                        .disabled(isRunningOCR)
                    }
                    if isRunningOCR {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("AI đang đọc toa giấy viết tay...")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.accent)
                        }
                    }
                }
                .padding(12)
                .background(t.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))

                // Fast Text Entry Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Nhập nhanh toa hàng (mỗi dòng 1 món hoặc ngăn dấu phẩy)")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.muted)
                        Spacer()
                        if !rawInputText.isEmpty {
                            Button("Xóa") {
                                rawInputText = ""
                                UserDefaults.standard.set("", forKey: "nh_ios_ghitay_draft")
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.danger)
                        }
                    }

                    TextEditor(text: $rawInputText)
                        .font(.body)
                        .frame(minHeight: 160, maxHeight: 240)
                        .padding(8)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))
                        .onChange(of: rawInputText) { v in
                            UserDefaults.standard.set(v, forKey: "nh_ios_ghitay_draft")
                        }

                    Text("VD: 10 co 27 · 5 nối 60 · 2 bóng 30w · 3 ổ cắm đôi · 4 ống 27 · 2 co ren ngoài 21")
                        .font(.caption2)
                        .foregroundColor(t.muted)

                    Button {
                        runWebExactParsing(fromText: rawInputText)
                        activeTab = 1
                        Haptics.medium()
                    } label: {
                        Label("Phân tích & Khớp kho →", systemImage: "sparkles")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(rawInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(12)
                .background(t.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
            }
            .padding(14)
        }
    }

    // MARK: - Tab 1: Structured Review List (Matched / Choose / Unknown)

    private func reviewTab(t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            if rows.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "text.badge.checkmark")
                        .font(.system(size: 40))
                        .foregroundColor(t.muted)
                    Text("Chưa có dòng nào để duyệt")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                    Button("Quay lại nhập toa") { activeTab = 0 }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                    Spacer()
                }
            } else {
                // Compact Status Counters
                let matchedC = rows.filter { $0.status == .matched }.count
                let chooseC = rows.filter { $0.status == .choose }.count
                let unknownC = rows.filter { $0.status == .unknown }.count
                HStack(spacing: 8) {
                    statusCounter("Khớp: \(matchedC)", color: t.success, bg: t.successSoft)
                    statusCounter("Chọn: \(chooseC)", color: t.accent, bg: t.accentSoft)
                    statusCounter("Chưa rõ: \(unknownC)", color: t.danger, bg: t.dangerSoft)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach($rows) { $row in
                            reviewRowCard($row, t: t)
                        }

                        // Submit button cleanly at bottom of list
                        Button {
                            addAllMatchedToCart()
                        } label: {
                            Label("Thêm \(matchedRowsCount) món đã khớp vào giỏ", systemImage: "cart.badge.plus")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        .disabled(matchedRowsCount == 0)
                        .padding(.top, 6)
                    }
                    .padding(14)
                }
            }
        }
    }

    private func reviewRowCard(_ rowBinding: Binding<GhiTayReviewRow>, t: NHThemeId) -> some View {
        let row = rowBinding.wrappedValue
        let matchedProd = row.matchedProductId.flatMap { pid in store.products.first(where: { $0.id == pid }) }
        let borderCol: Color = row.status == .matched ? t.success.opacity(0.45)
            : (row.status == .choose ? t.accent.opacity(0.55) : t.danger.opacity(0.5))

        return VStack(alignment: .leading, spacing: 8) {
            // Header: Raw handwritten text + rule badge + delete
            HStack(spacing: 6) {
                Text("\"\(row.rawText)\"")
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.ink)
                    .lineLimit(1)
                if !row.ruleNote.isEmpty {
                    Text(row.ruleNote)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(row.status == .matched ? t.success : (row.status == .choose ? t.accent : t.danger))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(row.status == .matched ? t.successSoft : (row.status == .choose ? t.accentSoft : t.dangerSoft))
                        .clipShape(Capsule())
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    rows.removeAll(where: { $0.id == row.id })
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundColor(t.danger)
                }
                .buttonStyle(.plain)
            }

            // Matched Product Display + Qty Controls + Find/Save Rule Buttons
            HStack(spacing: 8) {
                if let p = matchedProd {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.displayName)
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                            .lineLimit(2)
                        Text("\(p.code) · \(NHFormat.moneyVND(p.price(for: store.activePosTab.priceBookId)))/\(p.unitDisplay)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.accent)
                            .monospacedDigit()
                    }
                } else {
                    Text(row.status == .choose ? "Chọn nhanh 1 sản phẩm bên dưới:" : "Chưa khớp tự động — bấm Tìm để chọn")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(row.status == .choose ? t.accent : t.danger)
                }

                Spacer(minLength: 4)

                // Qty controls
                HStack(spacing: 4) {
                    Button {
                        rowBinding.wrappedValue.qty = max(1, row.qty - 1)
                        Haptics.light()
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title3)
                            .foregroundColor(t.muted)
                    }
                    .buttonStyle(.plain)

                    Text(NHFormat.qty(row.qty))
                        .font(.subheadline.weight(.bold))
                        .frame(minWidth: 26)
                        .monospacedDigit()

                    Button {
                        rowBinding.wrappedValue.qty += 1
                        Haptics.light()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundColor(t.accent)
                    }
                    .buttonStyle(.plain)
                }

                Button("Tìm") {
                    pickingRowId = row.id
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
            }

            // Option Pills (for Pipe series, Panasonic Wide/Full, Multi-Alias, or Candidates)
            if !row.optionIds.isEmpty {
                let optProds = row.optionIds.compactMap { oid in store.products.first(where: { $0.id == oid }) }
                if !optProds.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(optProds) { opt in
                                let isPicked = row.matchedProductId == opt.id
                                Button {
                                    rowBinding.wrappedValue.matchedProductId = opt.id
                                    rowBinding.wrappedValue.status = .matched
                                    Haptics.light()
                                } label: {
                                    Text(formatOptionLabel(opt, chooseKind: row.chooseKind))
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(isPicked ? .white : t.ink)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(isPicked ? t.accent : t.surface2)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // Quick "Lưu thành quy tắc" after manual pick
            if let p = matchedProd, row.ruleNote == "Đã chọn tay" && !row.savedAsRule {
                Button {
                    saveQuickAlias(rawKey: row.rawText, product: p, rowId: row.id)
                } label: {
                    Label("Lưu quy tắc: \"\(row.rawText)\" → \(p.code)", systemImage: "bookmark.fill")
                }
                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
            }
        }
        .padding(11)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(borderCol, lineWidth: 1.2))
    }

    private func statusCounter(_ text: String, color: Color, bg: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(bg)
            .clipShape(Capsule())
    }

    // MARK: - Tab 2: Alias Rules Manager

    private func aliasesTab(t: NHThemeId) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Thêm quy tắc viết tắt mới")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                    TextField("Từ viết tắt (ngăn dấu phẩy, VD: co27, c27)", text: $newAliasKeys)
                        .padding(9)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    TextField("Tên hàng thay thế (VD: Co PVC Bình Minh 27)", text: $newAliasTarget)
                        .padding(9)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    TextField("Hoặc Mã SKU chính xác (VD: C27D)", text: $newAliasSKU)
                        .textInputAutocapitalization(.characters)
                        .padding(9)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    Button {
                        addAndSaveAlias()
                    } label: {
                        if isSavingAliases { ProgressView().tint(.white) }
                        else { Label("Lưu quy tắc", systemImage: "plus.circle.fill") }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                    .disabled(isSavingAliases || newAliasKeys.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (newAliasTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && newAliasSKU.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
                .padding(12)
                .background(t.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))

                ForEach(aliases) { rule in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rule.aliases)
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.accent)
                            Text("→ \(rule.target.isEmpty ? "SKU: \(rule.sku)" : rule.target)\(rule.sku.isEmpty ? "" : " [\(rule.sku)]")")
                                .font(.caption)
                                .foregroundColor(t.ink)
                        }
                        Spacer()
                        Button {
                            deleteAlias(rule.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(t.danger)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(11)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))
                }
            }
            .padding(14)
        }
    }

    // MARK: - Web-Exact Domain Parser & 6-Rule Matcher (public/ghitay.js)

    private func pasteClipboardImage() {
        let pb = UIPasteboard.general
        if let img = pb.image,
           let raw = img.jpegData(compressionQuality: 0.85),
           let dataUrl = NHImageEncoder.jpegDataURL(from: raw, maxDimension: 1400, quality: 0.80) {
            Haptics.light()
            Task { await runOCR(images: [dataUrl]) }
            return
        }
        if let imgData = pb.data(forPasteboardType: "public.png") ?? pb.data(forPasteboardType: "public.jpeg"),
           let dataUrl = NHImageEncoder.jpegDataURL(from: imgData, maxDimension: 1400, quality: 0.80) {
            Haptics.light()
            Task { await runOCR(images: [dataUrl]) }
            return
        }
        store.showToast("Bộ nhớ tạm chưa có ảnh nào (hãy sao chép ảnh trước)", isError: true)
    }

    private func runOCR(images: [String]) async {
        isRunningOCR = true
        defer { isRunningOCR = false }
        do {
            let items = try await store.runGhiTayOCR(images: images, text: rawInputText.isEmpty ? nil : rawInputText)
            if items.isEmpty {
                store.showToast("AI không đọc được dòng hàng nào từ ảnh!", isError: true)
                return
            }
            let textBlock = items.map { it in
                let q = NHFormat.qty(it.qty ?? 1)
                let u = (it.unit ?? "").isEmpty ? "" : " \(it.unit!)"
                return "\(q)\(u) \(it.raw_text ?? "")"
            }.joined(separator: "\n")
            rawInputText = rawInputText.isEmpty ? textBlock : "\(rawInputText)\n\(textBlock)"
            UserDefaults.standard.set(rawInputText, forKey: "nh_ios_ghitay_draft")
            rows = items.map { matchSingleItem(rawText: $0.raw_text ?? "", qty: max(0.01, $0.qty ?? 1), unit: $0.unit ?? "") }
            activeTab = 1
            store.showToast("AI đã bóc tách \(items.count) dòng hàng!")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func runWebExactParsing(fromText text: String) {
        let parsedItems = parseQuickTextLines(text)
        rows = parsedItems.map { matchSingleItem(rawText: $0.0, qty: $0.1, unit: $0.2) }
    }

    /// Cloned from `parseQuickTextLines` in public/ghitay.js
    private func parseQuickTextLines(_ raw: String) -> [(String, Double, String)] {
        let normalized = raw.replacingOccurrences(of: "\r", with: "\n")
        // Split on newlines, semicolons, or commas NOT followed by digit
        var chunks: [String] = []
        var cur = ""
        let chars = Array(normalized)
        for i in 0..<chars.count {
            let ch = chars[i]
            if ch == "\n" || ch == ";" {
                let s = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { chunks.append(s) }
                cur = ""
            } else if ch == "," && (i + 1 >= chars.count || !chars[i + 1].isNumber) {
                let s = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { chunks.append(s) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let tail = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { chunks.append(tail) }

        let unitSet: Set<String> = ["cai", "cay", "met", "m", "cuon", "bo", "hop", "bich", "tui", "lo", "chai", "kg", "g", "lang", "soi", "tam", "vien"]
        var result: [(String, Double, String)] = []

        for chunk in chunks {
            var line = chunk.trimmingCharacters(in: CharacterSet(charactersIn: "-•*+ "))
            // Strip numbered prefix like "1. " or "2) "
            if let range = line.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) {
                line = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            guard !line.isEmpty else { continue }

            var qty: Double = 1
            var unit: String = ""
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)

            // Pattern 1: Leading qty ("10 co 27", "2.5m ong 27", "x5 bong 30w", "10 cái co 27")
            if parts.count >= 2 {
                let p0 = parts[0].replacingOccurrences(of: "x", with: "", options: .caseInsensitive)
                let numAndUnit = p0.range(of: #"^(\d+(?:[.,]\d+)?)([a-zA-Z\p{L}]*)$"#, options: .regularExpression)
                if numAndUnit != nil {
                    let digitsPart = String(p0.prefix(while: { $0.isNumber || $0 == "." || $0 == "," })).replacingOccurrences(of: ",", with: ".")
                    let unitSuffix = String(p0.dropFirst(digitsPart.count))
                    if let qVal = Double(digitsPart), qVal > 0 {
                        var rest = Array(parts.dropFirst())
                        var uCand = unitSuffix
                        if uCand.isEmpty, let nextW = rest.first, rest.count >= 2, unitSet.contains(NHFormat.normalizeVN(nextW)) {
                            uCand = nextW
                            rest.removeFirst()
                        }
                        let restJoined = rest.joined(separator: " ")
                        if restJoined.rangeOfCharacter(from: .letters) != nil {
                            qty = qVal
                            unit = uCand
                            line = restJoined
                            result.append((line, max(0.01, qty), unit))
                            continue
                        }
                    }
                }
            }

            // Pattern 2: Trailing qty ("co 27 x 10", "co 27 - 10", "co 27 10 cái")
            if let regex = try? NSRegularExpression(pattern: #"^(.+?)\s*(?:[x×\*]|sl|so luong|:|-)\s*(\d+(?:[.,]\d+)?)\s*([a-zA-Z\p{L}]*)$"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(m.range(at: 1), in: line),
               let r2 = Range(m.range(at: 2), in: line) {
                let qStr = String(line[r2]).replacingOccurrences(of: ",", with: ".")
                if let qVal = Double(qStr), qVal > 0 {
                    line = String(line[r1]).trimmingCharacters(in: .whitespaces)
                    qty = qVal
                    if let r3 = Range(m.range(at: 3), in: line) { unit = String(line[r3]) }
                }
            } else if parts.count >= 3,
                      unitSet.contains(NHFormat.normalizeVN(parts[parts.count - 1])),
                      let qVal = Double(parts[parts.count - 2].replacingOccurrences(of: ",", with: ".")), qVal > 0 {
                qty = qVal
                unit = parts[parts.count - 1]
                line = parts.dropLast(2).joined(separator: " ")
            }

            result.append((line, max(0.01, qty), unit))
        }
        return result
    }

    private func extractPipeSizes(_ norm: String) -> (primary: Int, secondary: Int?, isReducer: Bool)? {
        let valid: Set<Int> = [16, 20, 21, 25, 27, 32, 34, 42, 49, 60, 76, 90, 114, 140, 168, 220]
        if let rx = try? NSRegularExpression(pattern: #"\b(\d{2,3})\s*(?:\/|-|x|ve|xuong)\s*(\d{2,3})\b"#),
           let m = rx.firstMatch(in: norm, range: NSRange(norm.startIndex..., in: norm)),
           let r1 = Range(m.range(at: 1), in: norm),
           let r2 = Range(m.range(at: 2), in: norm),
           let n1 = Int(norm[r1]), let n2 = Int(norm[r2]), valid.contains(n1), valid.contains(n2) {
            return (n1, n2, true)
        }
        let tokens = norm.components(separatedBy: CharacterSet.alphanumerics.inverted)
        let foundSizes = tokens.compactMap { Int($0) }.filter { valid.contains($0) }
        if foundSizes.count >= 2 && foundSizes[0] != foundSizes[1] {
            return (max(foundSizes[0], foundSizes[1]), min(foundSizes[0], foundSizes[1]), true)
        }
        if let first = foundSizes.first {
            return (first, nil, false)
        }
        return nil
    }

    private func matchSingleItem(rawText: String, qty: Double, unit: String) -> GhiTayReviewRow {
        let activeProds = store.products.filter { ($0.is_active ?? 1) != 0 && $0.master_product_id == nil }
        var byCode: [String: Product] = [:]
        for p in store.products where (p.is_active ?? 1) != 0 {
            byCode[p.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()] = p
        }

        // Apply custom alias expansion (Pass 1 exact match, Pass 2 token expand)
        var aliasedText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normOrig = NHFormat.normalizeVN(aliasedText)
        var directSkus: [String] = []
        var seenSkus = Set<String>()

        for rule in aliases {
            let keys = rule.aliases.split(separator: ",").map { NHFormat.normalizeVN(String($0).trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
            if keys.contains(normOrig) {
                let rSku = rule.sku.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if !rSku.isEmpty && !seenSkus.contains(rSku) {
                    seenSkus.insert(rSku)
                    directSkus.append(rSku)
                }
                if !rule.target.isEmpty { aliasedText = rule.target }
            }
        }

        if directSkus.isEmpty {
            for rule in aliases {
                let rSku = rule.sku.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let isBuiltin = rule.id.hasPrefix("def_")
                if !rSku.isEmpty && !isBuiltin { continue }
                let keys = rule.aliases.split(separator: ",").map { NHFormat.normalizeVN(String($0).trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
                for tok in keys {
                    let curNorm = NHFormat.normalizeVN(aliasedText)
                    if curNorm == tok || curNorm.hasPrefix("\(tok) ") || curNorm.hasSuffix(" \(tok)") || curNorm.contains(" \(tok) ") {
                        if !rSku.isEmpty && curNorm == tok && !seenSkus.contains(rSku) {
                            seenSkus.insert(rSku)
                            directSkus.append(rSku)
                        }
                        if !rule.target.isEmpty {
                            aliasedText = curNorm.replacingOccurrences(of: tok, with: rule.target)
                        }
                    }
                }
            }
        }

        let norm = NHFormat.normalizeVN(aliasedText)
        func makeRow(_ status: GhiTayMatchStatus, prodId: Int? = nil, chooseKind: String? = nil, options: [Int] = [], note: String) -> GhiTayReviewRow {
            GhiTayReviewRow(rawText: rawText, normalizedText: aliasedText, qty: qty, unit: unit, status: status, matchedProductId: prodId, chooseKind: chooseKind, optionIds: options, ruleNote: note)
        }

        // Rule 0a: Saved alias SKU(s)
        if !directSkus.isEmpty {
            let resolved = directSkus.compactMap { byCode[$0] }
            if resolved.count == 1 {
                return makeRow(.matched, prodId: resolved[0].id, note: "Quy tắc đã lưu")
            } else if resolved.count > 1 {
                return makeRow(.choose, chooseKind: "alias_multi", options: resolved.map(\.id), note: "Chọn (\(resolved.count) quy tắc)")
            }
        }

        // Rule 0b: Exact typed SKU
        let exactUpper = rawText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let p = byCode[exactUpper] {
            return makeRow(.matched, prodId: p.id, note: "Khớp mã SKU")
        }

        // Rule 1: Bóng đèn 12/15/20/30/40/50W -> LBD2{watt}T / V
        if norm.contains("bong") || norm.contains("den") || norm.contains("bulb") || norm.contains("led") || norm.hasSuffix("w") {
            for watt in ["12", "15", "20", "30", "40", "50"] {
                if norm.range(of: "\\b\(watt)w?\\b", options: .regularExpression) != nil {
                    let isYellow = norm.range(of: #"\b(vang|asv|am)\b"#, options: .regularExpression) != nil
                    let sku = "LBD2\(watt)\(isYellow ? "V" : "T")"
                    if let p = byCode[sku] {
                        return makeRow(.matched, prodId: p.id, note: "Luật bóng đèn → \(sku)")
                    }
                }
            }
        }

        // Rule 2: Panasonic (Công tắc / Ổ cắm / Mặt / Hạt) -> Wide / Full
        let hasOtherBrand = norm.range(of: #"\b(sino|vanlock|mpe|lioa|schneider|roman|utens|comet|dien quang|rang dong)\b"#, options: .regularExpression) != nil
        let isSwitchSocket = norm.range(of: #"\b(cong tac|o cam|mat kin|mat mcb|mat \d|hat )\b"#, options: .regularExpression) != nil
        if isSwitchSocket && !hasOtherBrand {
            let panaProds = activeProds.filter { NHFormat.normalizeVN("\($0.code) \($0.name)").contains("pana") }
            var cands: [Product] = []
            if norm.contains("cong tac") {
                if norm.range(of: #"\b(2|doi|hai)\b"#, options: .regularExpression) != nil {
                    cands = panaProds.filter { $0.code.uppercased().hasPrefix("CT2") || NHFormat.normalizeVN($0.name).contains("2") }
                } else if norm.range(of: #"\b(1|don|mot)\b"#, options: .regularExpression) != nil {
                    cands = panaProds.filter { $0.code.uppercased().hasPrefix("CT1") || NHFormat.normalizeVN($0.name).contains("1") }
                } else {
                    cands = panaProds.filter { $0.code.uppercased().hasPrefix("CT") || NHFormat.normalizeVN($0.name).contains("cong tac") }
                }
            } else if norm.contains("o cam") {
                if norm.range(of: #"\b(3|ba)\b"#, options: .regularExpression) != nil {
                    cands = panaProds.filter { $0.code.uppercased().hasPrefix("OCAM3") }
                } else if norm.range(of: #"\b(2|doi|hai)\b"#, options: .regularExpression) != nil {
                    cands = panaProds.filter { $0.code.uppercased().hasPrefix("OCAM2") }
                } else {
                    cands = panaProds.filter { $0.code.uppercased().hasPrefix("OCAM") || NHFormat.normalizeVN($0.name).contains("o cam") }
                }
            } else if norm.contains("mat") {
                cands = panaProds.filter { NHFormat.normalizeVN($0.name).contains("mat") || $0.code.uppercased().hasPrefix("MAT") }
            }
            if norm.contains("wide") {
                let w = cands.filter { $0.code.uppercased().contains("WPANA") || NHFormat.normalizeVN($0.name).contains("wide") }
                if !w.isEmpty { cands = w }
            } else if norm.contains("full") {
                let f = cands.filter { $0.code.uppercased().contains("FPANA") || NHFormat.normalizeVN($0.name).contains("full") }
                if !f.isEmpty { cands = f }
            }
            if cands.count == 1 {
                return makeRow(.matched, prodId: cands[0].id, chooseKind: "panasonic", options: cands.map(\.id), note: "Panasonic")
            } else if cands.count > 1 {
                return makeRow(.choose, chooseKind: "panasonic", options: Array(cands.prefix(8)).map(\.id), note: "Panasonic Wide / Full")
            }
        }

        // Rule 3: Ống nước -> choose pipe series for size
        let isFittingWord = norm.range(of: #"\b(co|noi|te|chu t|loi|bit|chu y|giam|van|rac co|ren|kep|cum|dinh|moc|keo)\b"#, options: .regularExpression) != nil
        if norm.range(of: #"\bong\b"#, options: .regularExpression) != nil && !isFittingWord,
           let sz = extractPipeSizes(norm) {
            let szStr = String(sz.primary)
            let pipeOpts = activeProds.filter { p in
                let pn = NHFormat.normalizeVN(p.name)
                let pc = p.code.uppercased()
                guard pn.contains("ong") || pc.hasPrefix("DH\(szStr)") else { return false }
                if pn.range(of: #"\b(dinh|moc|cum|kep|bao on|ruot ga)\b"#, options: .regularExpression) != nil && !norm.contains("ruot ga") { return false }
                return pc.hasPrefix("DH\(szStr)") || pn.range(of: "\\b(d|phi)?\(szStr)\\b", options: .regularExpression) != nil
            }.sorted { a, b in
                let aDh = a.code.uppercased().hasPrefix("DH") ? 0 : 1
                let bDh = b.code.uppercased().hasPrefix("DH") ? 0 : 1
                return aDh != bDh ? aDh < bDh : a.sale_price > b.sale_price
            }
            if !pipeOpts.isEmpty {
                return makeRow(pipeOpts.count == 1 ? .matched : .choose, prodId: pipeOpts.count == 1 ? pipeOpts[0].id : nil, chooseKind: "pipe", options: Array(pipeOpts.prefix(10)).map(\.id), note: "Ống size \(szStr)")
            }
        }

        // Rule 4: Hàng ren (ưu tiên Thau — SKU kết thúc T)
        if norm.range(of: #"\bren\b"#, options: .regularExpression) != nil, let sz = extractPipeSizes(norm) {
            let isOut = norm.contains("ngoai") || norm.range(of: #"\brn\b"#, options: .regularExpression) != nil
            let isIn = norm.contains("trong") || norm.range(of: #"\brt\b"#, options: .regularExpression) != nil
            let wantsPlastic = norm.contains("nhua") || norm.contains("pvc")
            let fType = norm.range(of: #"\bco\b"#, options: .regularExpression) != nil ? "C"
                : (norm.range(of: #"\b(te|chu t)\b"#, options: .regularExpression) != nil ? "T"
                : (norm.range(of: #"\bbit\b"#, options: .regularExpression) != nil ? "B"
                : (norm.range(of: #"\bnoi\b"#, options: .regularExpression) != nil ? "N" : "")))
            let szStr = sz.isReducer ? "\(sz.primary)\(sz.secondary!)" : "\(sz.primary)"
            let dir = isOut ? "RN" : (isIn ? "RT" : "")
            if !fType.isEmpty && !dir.isEmpty {
                let cands = wantsPlastic ? ["\(fType)\(dir)\(szStr)", "\(fType)\(dir)\(szStr)T"] : ["\(fType)\(dir)\(szStr)T", "\(fType)\(dir)\(szStr)"]
                for sku in cands {
                    if let p = byCode[sku] {
                        let isThau = p.code.uppercased().hasSuffix("T") || NHFormat.normalizeVN(p.name).contains("thau")
                        return makeRow(.matched, prodId: p.id, note: isThau ? "Hàng ren → Thau (\(p.code))" : "Hàng ren (\(p.code))")
                    }
                }
            }
        }

        // Rule 5: Phụ kiện PVC (21..49 -> Dày D; 60..114 -> Mỏng M)
        let fitPrefix: String = norm.contains("te cong") ? "TC"
            : (norm.range(of: #"\b(chu y|y)\b"#, options: .regularExpression) != nil ? "Y"
            : (norm.range(of: #"\bloi\b"#, options: .regularExpression) != nil ? "L"
            : (norm.range(of: #"\bco\b"#, options: .regularExpression) != nil ? "C"
            : (norm.range(of: #"\bnoi\b"#, options: .regularExpression) != nil ? "N"
            : (norm.range(of: #"\b(te|chu t)\b"#, options: .regularExpression) != nil ? "T"
            : (norm.range(of: #"\bbit\b"#, options: .regularExpression) != nil ? "B" : ""))))))
        if !fitPrefix.isEmpty, let sz = extractPipeSizes(norm) {
            let explicitThin = norm.contains("mong")
            let explicitThick = norm.contains("day")
            let suffix = explicitThin ? "M" : (explicitThick ? "D" : (sz.primary >= 60 && sz.primary <= 114 ? "M" : "D"))
            let altSuffix = suffix == "D" ? "M" : "D"
            let szCode = sz.isReducer ? "\(sz.primary)\(sz.secondary!)" : "\(sz.primary)"
            var tryCodes = ["\(fitPrefix)\(szCode)\(suffix)"]
            if fitPrefix == "C" { tryCodes.append("CO\(szCode)\(suffix)") }
            tryCodes.append("\(fitPrefix)\(szCode)\(altSuffix)")
            tryCodes.append("\(fitPrefix)\(szCode)")
            for sku in tryCodes {
                if let p = byCode[sku] {
                    let lbl = sku.hasSuffix("D") ? "Dày (D)" : (sku.hasSuffix("M") ? "Mỏng (M)" : p.code)
                    return makeRow(.matched, prodId: p.id, note: "Phụ kiện \(sz.primary) → \(lbl)")
                }
            }
        }

        // Rule 6: Fuzzy fallback (shows candidate pills instead of random bad guesses)
        var fuzzyHits: [Product] = []
        for p in activeProds {
            if let hay = store.productSearchIndex[p.id],
               NHFormat.matchesMultiTokens(haystackNormalized: hay, query: aliasedText) {
                fuzzyHits.append(p)
                if fuzzyHits.count >= 6 { break }
            }
        }
        if fuzzyHits.count == 1 {
            return makeRow(.matched, prodId: fuzzyHits[0].id, note: "Khớp tên hàng")
        }
        if !fuzzyHits.isEmpty {
            return makeRow(.choose, options: fuzzyHits.map(\.id), note: "Chọn sản phẩm (\(fuzzyHits.count))")
        }
        return makeRow(.unknown, note: "Chưa rõ — bấm Tìm")
    }

    private func formatOptionLabel(_ p: Product, chooseKind: String?) -> String {
        if chooseKind == "panasonic" {
            let up = p.code.uppercased()
            let nm = NHFormat.normalizeVN(p.name)
            let series = (up.contains("WPANA") || nm.contains("wide")) ? "[WIDE] " : ((up.contains("FPANA") || nm.contains("full")) ? "[FULL] " : "")
            return "\(series)\(p.displayName) · \(NHFormat.money(p.sale_price))đ"
        }
        return "\(p.displayName) (\(p.code)) · \(NHFormat.money(p.sale_price))đ"
    }

    private func addAllMatchedToCart() {
        var added = 0
        for r in rows {
            if let pid = r.matchedProductId, r.qty > 0,
               let prod = store.products.first(where: { $0.id == pid }) {
                store.addProductToCart(prod, qty: r.qty)
                added += 1
            }
        }
        if added > 0 {
            UserDefaults.standard.set("", forKey: "nh_ios_ghitay_draft")
            store.showToast("Đã thêm \(added) món vào giỏ hàng POS")
            dismiss()
        }
    }

    private func saveQuickAlias(rawKey: String, product: Product, rowId: UUID) {
        let rule = GhiTayAliasRule(
            id: "al_\(Int(Date().timeIntervalSince1970))",
            aliases: rawKey.trimmingCharacters(in: .whitespacesAndNewlines),
            target: product.displayName,
            sku: product.code
        )
        let next = [rule] + aliases
        Task {
            if let saved = try? await store.saveGhiTayAliases(next) {
                aliases = saved
                if let idx = rows.firstIndex(where: { $0.id == rowId }) {
                    rows[idx].savedAsRule = true
                }
            }
        }
    }

    private func addAndSaveAlias() {
        let rule = GhiTayAliasRule(
            id: "al_\(Int(Date().timeIntervalSince1970))",
            aliases: newAliasKeys.trimmingCharacters(in: .whitespacesAndNewlines),
            target: newAliasTarget.trimmingCharacters(in: .whitespacesAndNewlines),
            sku: newAliasSKU.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        )
        let next = [rule] + aliases
        isSavingAliases = true
        Task {
            defer { isSavingAliases = false }
            if let saved = try? await store.saveGhiTayAliases(next) {
                aliases = saved
                newAliasKeys = ""
                newAliasTarget = ""
                newAliasSKU = ""
            }
        }
    }

    private func deleteAlias(_ id: String) {
        let next = aliases.filter { $0.id != id }
        Task {
            if let saved = try? await store.saveGhiTayAliases(next) {
                aliases = saved
            }
        }
    }
}

private struct GhiTayProductPickerSheet: View {
    let initialQuery: String
    let onPicked: (Product) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String

    init(initialQuery: String, onPicked: @escaping (Product) -> Void) {
        self.initialQuery = initialQuery
        self.onPicked = onPicked
        _searchText = State(initialValue: initialQuery)
    }

    private var filtered: [Product] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var res: [Product] = []
        for p in store.products {
            if !q.isEmpty {
                guard let hay = store.productSearchIndex[p.id],
                      NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) else { continue }
            }
            res.append(p)
            if res.count >= 60 { break }
        }
        return res
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            List(filtered) { p in
                Button {
                    onPicked(p)
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        NHProductThumb(imageURL: p.image_url, size: 40, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(p.code) · \(NHFormat.moneyVND(p.sale_price))/\(p.unitDisplay)")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "Tìm sản phẩm trong kho...")
            .navigationTitle("Chọn sản phẩm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
            }
        }
    }
}
