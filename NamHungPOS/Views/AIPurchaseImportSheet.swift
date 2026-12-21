import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Editable Draft Row for AI Purchase Import Review

private struct AIImportExtraUnitDraft: Identifiable {
    let id = UUID()
    var dbId: Int? = nil
    var code: String = ""
    var name: String = ""
    var unitName: String = "Cái"
    var mode: String = "split" // "split" | "merge"
    var factorText: String = "10"
    var oldCostPrice: Double = 0
    var oldSalePrice: Double = 0
    var salePriceText: String = "0"
    var fromDb: Bool = false
    var codeAuto: Bool = true
    var nameAuto: Bool = true

    var factorNum: Double {
        let f = Double(factorText.replacingOccurrences(of: ",", with: ".")) ?? 0
        return f > 0 ? f : 1
    }
    var conversionValue: Double {
        mode == "split" ? (1.0 / factorNum) : factorNum
    }
    var salePriceNum: Double {
        Double(salePriceText.replacingOccurrences(of: ",", with: "")) ?? 0
    }
}

private struct AIImportLineDraft: Identifiable {
    let id = UUID()
    var matchedProductId: Int?
    var matchedProductName: String
    var createNew: Bool
    var createSameAttr: Bool = false
    var showAttrEditor: Bool = false
    var keepProductName: Bool = true
    var attrName: String = "LOẠI"
    var attrValue: String = ""
    var refProductId: Int? = nil
    var refProductName: String = ""
    var rawName: String
    var name: String
    var code: String
    var unit: String
    var qtyText: String
    var convText: String = ""
    var importPriceText: String
    var salePriceText: String
    var oldCostPrice: Double = 0
    var oldSalePrice: Double = 0
    var confidence: Double = 0
    var memoryMatched: Bool = false
    var verified: Bool = false
    var note: String
    var extraUnits: [AIImportExtraUnitDraft] = []
    var rawCode: String = ""
    var rawUnit: String = ""
    var detectedInnerUnit: String? = nil

    var qtyNum: Double {
        Double(qtyText.replacingOccurrences(of: ",", with: ".")) ?? 0
    }
    var importPriceNum: Double {
        Double(importPriceText.replacingOccurrences(of: ",", with: "")) ?? 0
    }
    var salePriceNum: Double {
        Double(salePriceText.replacingOccurrences(of: ",", with: "")) ?? 0
    }
    var lineTotal: Double {
        (qtyNum * importPriceNum).rounded()
    }
}

// MARK: - Auto-parse unit & conversion from "(Hộp (20))", "(Chai (12c))", "(Hộp 12 cái)", "(Cuộn 100m)", "(Lốc)", "(Bịch 500g)"

private enum AIUnitSpecParser {
    private static let knownUnitsMap: [String: String] = [
        "cai": "Cái", "chiec": "Chiếc", "con": "Con", "vien": "Viên", "mui": "Mũi",
        "goi": "Gói", "lo": "Lọ", "chai": "Chai", "lon": "Lon", "ong": "Ống",
        "to": "Tờ", "met": "Mét", "m": "Mét", "hop": "Hộp", "thung": "Thùng",
        "bich": "Bịch", "bao": "Bao", "bo": "Bộ", "doi": "Đôi", "cap": "Cặp",
        "cuon": "Cuộn", "cay": "Cây", "tam": "Tấm", "loc": "Lốc", "vi": "Vỉ",
        "tui": "Túi", "cuc": "Cục", "thanh": "Thanh", "kg": "Kg", "ky": "Kg",
        "lang": "Lạng", "lit": "Lít", "binh": "Bình", "can": "Can", "xo": "Xô",
        "hu": "Hũ", "day": "Dây", "soi": "Sợi", "cu": "Cuộn", "set": "Set"
    ]
    private static let innerUnitMap: [String: String] = {
        var map = knownUnitsMap
        map["c"] = "Cái"
        map["pcs"] = "Cái"
        map["sp"] = "Cái"
        map["h"] = "Hộp"
        map["b"] = "Bịch"
        map["th"] = "Thùng"
        return map
    }()
    // Measurement/electrical suffixes NEVER treated as countable sale units (e.g. 12V, 220V, 175g, 500g, 50ml)
    private static let measureSuffixes: Set<String> = [
        "g", "gr", "gam", "kg", "ky", "mg", "ml", "l", "lit",
        "mm", "cm", "w", "kw", "v", "volt", "a", "mah", "hz",
        "in", "inch", "t", "ly", "li", "f", "p", "k"
    ]

    static func stripVn(_ s: String) -> String {
        let folded = s.folding(options: .diacriticInsensitive, locale: Locale(identifier: "vi"))
        return folded.replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "Đ", with: "D")
    }

    static func titleCase(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: Locale(identifier: "vi"))
            .capitalized(with: Locale(identifier: "vi"))
    }

    static func cleanFallbackUnit(_ raw: String) -> String {
        let base = raw.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if base.isEmpty { return "" }
        let key = stripVn(base).lowercased()
        if let mapped = knownUnitsMap[key] { return mapped }
        return titleCase(base)
    }

    struct ParsedSpec {
        let raw: String
        let outer: String
        let factor: Double
        let innerUnit: String
    }

    struct ExtractedUnitAndConv {
        let unit: String?
        let factor: Double?
        let innerUnit: String?
    }

    private static func buildParsedSpec(raw: String, outerRaw: String, facRaw: String, sufRaw: String, requireKnownOuter: Bool, requireKnownInner: Bool) -> ParsedSpec? {
        let outerTrim = outerRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let outerKey = stripVn(outerTrim).lowercased()
        let outerUnit: String
        if let known = knownUnitsMap[outerKey] {
            outerUnit = known
        } else if requireKnownOuter {
            return nil
        } else {
            outerUnit = titleCase(outerTrim)
        }
        let fac = Double(facRaw.replacingOccurrences(of: ",", with: ".")) ?? 0
        guard fac > 1 && fac <= 10000 else { return nil }
        let sufKey = stripVn(sufRaw.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        if !sufKey.isEmpty && measureSuffixes.contains(sufKey) { return nil }
        let inner: String
        if sufKey.isEmpty {
            inner = "Cái"
        } else if let mapped = innerUnitMap[sufKey] {
            inner = mapped
        } else if requireKnownInner {
            return nil
        } else {
            inner = titleCase(sufRaw)
        }
        return ParsedSpec(raw: raw, outer: outerUnit, factor: fac, innerUnit: inner)
    }

    static func parseSpec(from text: String, isUnitField: Bool = false) -> ParsedSpec? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let nsRange = NSRange(text.startIndex..., in: text)

        // 1. Nested parens: "(Hộp (20))", "(Chai (12c))", "(Cuộn (22met))", "(Thùng(8H))" or unit field "HỘP (20)"
        let nestedPattern = isUnitField
            ? #"^\s*([A-Za-zÀ-ỹĐđ][A-Za-zÀ-ỹĐđ ]{0,15}?)\s*\(\s*(\d+(?:[.,]\d+)?)\s*([A-Za-zÀ-ỹĐđ]{0,6})\s*\)\s*$"#
            : #"\(\s*([A-Za-zÀ-ỹĐđ][A-Za-zÀ-ỹĐđ ]{0,15}?)\s*\(\s*(\d+(?:[.,]\d+)?)\s*([A-Za-zÀ-ỹĐđ]{0,6})\s*\)\s*\)"#
        if let regex = try? NSRegularExpression(pattern: nestedPattern) {
            let matches = regex.matches(in: text, range: nsRange)
            for m in matches.reversed() {
                if let rRaw = Range(m.range(at: 0), in: text),
                   let rOuter = Range(m.range(at: 1), in: text),
                   let rFac = Range(m.range(at: 2), in: text),
                   let rSuf = Range(m.range(at: 3), in: text),
                   let spec = buildParsedSpec(
                       raw: String(text[rRaw]),
                       outerRaw: String(text[rOuter]),
                       facRaw: String(text[rFac]),
                       sufRaw: String(text[rSuf]),
                       requireKnownOuter: false,
                       requireKnownInner: false
                   ) {
                    return spec
                }
            }
        }

        // 2. Single paren: "(Hộp 12 cái)", "(Hộp 100c)", "(Thùng 50 chai)", "(Cây 10 cuộn)", "(Cuộn 100m)", "(Hộp/20)", "(Bịch x 50)", "(Thùng-24)"
        let singlePattern = isUnitField
            ? #"^\s*([A-Za-zÀ-ỹĐđ]+)(?:[\s/xX×\-]+)(\d+(?:[.,]\d+)?)\s*([A-Za-zÀ-ỹĐđ]{0,6})\s*$"#
            : #"\(\s*([A-Za-zÀ-ỹĐđ]+)(?:[\s/xX×\-]+)(\d+(?:[.,]\d+)?)\s*([A-Za-zÀ-ỹĐđ]{0,6})\s*\)"#
        if let regex = try? NSRegularExpression(pattern: singlePattern) {
            let matches = regex.matches(in: text, range: nsRange)
            for m in matches.reversed() {
                if let rRaw = Range(m.range(at: 0), in: text),
                   let rOuter = Range(m.range(at: 1), in: text),
                   let rFac = Range(m.range(at: 2), in: text),
                   let rSuf = Range(m.range(at: 3), in: text),
                   let spec = buildParsedSpec(
                       raw: String(text[rRaw]),
                       outerRaw: String(text[rOuter]),
                       facRaw: String(text[rFac]),
                       sufRaw: String(text[rSuf]),
                       requireKnownOuter: true,
                       requireKnownInner: true
                   ) {
                    return spec
                }
            }
        }

        return nil
    }

    static func extractUnitAndConv(name: String, fallbackUnit: String) -> ExtractedUnitAndConv {
        // Priority 1: Nested or single conversion spec inside name
        if let spec = parseSpec(from: name, isUnitField: false) {
            return ExtractedUnitAndConv(unit: spec.outer, factor: spec.factor, innerUnit: spec.innerUnit)
        }
        // Priority 2: Conversion spec inside fallbackUnit (e.g. "HỘP (20)")
        if let spec = parseSpec(from: fallbackUnit, isUnitField: true) {
            return ExtractedUnitAndConv(unit: spec.outer, factor: spec.factor, innerUnit: spec.innerUnit)
        }
        // Priority 3: Unit + measurement or pure unit paren in name, e.g. "(Bịch 500g)", "(Chai 600ml)", "(Lốc)", "(Kg)", "(Cái)"
        var p3Unit: String? = nil
        let nsRange = NSRange(name.startIndex..., in: name)
        let unitParenPattern = #"\(\s*([A-Za-zÀ-ỹĐđ]+)(?:\s+\d+(?:[.,]\d+)?\s*[A-Za-zÀ-ỹĐđ]{0,6})?\s*\)"#
        if let regex = try? NSRegularExpression(pattern: unitParenPattern) {
            for m in regex.matches(in: name, range: nsRange).reversed() {
                if let rWord = Range(m.range(at: 1), in: name) {
                    let key = stripVn(String(name[rWord])).lowercased()
                    if let known = knownUnitsMap[key] {
                        p3Unit = known
                        break
                    }
                }
            }
        }
        // Priority 4: Standalone conversion paren in name, e.g. "(12c)", "(20 cái)", "(100m)", "(20)"
        let cleanFallback = cleanFallbackUnit(fallbackUnit)
        let standalonePattern = #"\(\s*(\d+(?:[.,]\d+)?)\s*([A-Za-zÀ-ỹĐđ]{0,6})\s*\)"#
        if let regex = try? NSRegularExpression(pattern: standalonePattern) {
            for m in regex.matches(in: name, range: nsRange).reversed() {
                if let rFac = Range(m.range(at: 1), in: name),
                   let rSuf = Range(m.range(at: 2), in: name) {
                    let fac = Double(String(name[rFac]).replacingOccurrences(of: ",", with: ".")) ?? 0
                    guard fac > 1 && fac <= 10000 else { continue }
                    let sufKey = stripVn(String(name[rSuf]).trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
                    if !sufKey.isEmpty && measureSuffixes.contains(sufKey) { continue }
                    let inner: String
                    if sufKey.isEmpty {
                        guard fac == fac.rounded() else { continue }
                        inner = "Cái"
                    } else if let mapped = innerUnitMap[sufKey] {
                        inner = mapped
                    } else {
                        continue
                    }
                    let unitOut = p3Unit ?? (cleanFallback.isEmpty ? nil : cleanFallback)
                    return ExtractedUnitAndConv(unit: unitOut, factor: fac, innerUnit: inner)
                }
            }
        }
        let unitOut = p3Unit ?? (cleanFallback.isEmpty ? nil : cleanFallback)
        return ExtractedUnitAndConv(unit: unitOut, factor: nil, innerUnit: nil)
    }

    static func detectExtraUnit(for line: AIImportLineDraft) -> (unitName: String, mode: String, factor: Double, name: String)? {
        let curName = line.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates: [(String, Bool, Bool)] = [
            (curName, false, true),
            (line.rawName, false, false),
            (line.matchedProductName, false, false),
            (line.unit, true, false)
        ]
        var found: ParsedSpec? = nil
        var inCurName = false
        for (txt, isUnit, isCur) in candidates {
            if let s = parseSpec(from: txt, isUnitField: isUnit) {
                found = s
                inCurName = isCur
                break
            }
        }
        guard let spec = found else { return nil }
        let baseRaw = line.unit.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let baseKey = stripVn(baseRaw).lowercased()
        let outerKey = stripVn(spec.outer).lowercased()
        let innerKey = stripVn(spec.innerUnit).lowercased()
        var mode = "split"
        var unitName = spec.innerUnit
        if !baseKey.isEmpty && baseKey != outerKey && baseKey == innerKey {
            mode = "merge"
            unitName = spec.outer
        }
        var autoName = ""
        if inCurName && curName.contains(spec.raw) {
            autoName = curName.replacingOccurrences(of: spec.raw, with: "(\(unitName))")
                .replacingOccurrences(of: "  ", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (unitName, mode, spec.factor, autoName)
    }

    static func skuSuffixCandidates(unitName: String) -> [String] {
        let plain = stripVn(unitName).uppercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
        let words = plain.split(separator: " ").map(String.init)
        guard let w0 = words.first, !w0.isEmpty else { return ["U"] }
        var cands: [String] = [String(w0.prefix(1))]
        if words.count > 1, let w1First = words[1].first {
            cands.append("\(w0.prefix(1))\(w1First)")
        }
        if w0.count > 1 { cands.append(String(w0.prefix(2))) }
        if w0.count > 2, let last = w0.last { cands.append("\(w0.prefix(1))\(last)") }
        var seen = Set<String>()
        return cands.filter { seen.insert($0).inserted }
    }

    static func buildAutoSku(mainSku: String, unitName: String, existingCodes: Set<String>) -> String {
        let cleanMain = mainSku.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMain.isEmpty, !unitName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        let lowerExisting = Set(existingCodes.map { $0.lowercased() })
        let cands = skuSuffixCandidates(unitName: unitName)
        for suf in cands {
            let cand = "\(cleanMain)\(suf)"
            if !lowerExisting.contains(cand.lowercased()) { return cand }
        }
        for n in 2..<100 {
            let cand = "\(cleanMain)\(cands[0])\(n)"
            if !lowerExisting.contains(cand.lowercased()) { return cand }
        }
        return ""
    }
}

private struct AIUploadPage: Identifiable {
    let id = UUID()
    let dataUrl: String
    let label: String
    let thumbnail: UIImage?
    let isPdf: Bool
}

// MARK: - Full Native SwiftUI AI Purchase Import Sheet

struct AIPurchaseImportSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    // Mode: 0 = Quét mới (Ảnh / PDF / Link), 1 = Đơn chờ duyệt (Zalo / Treo)
    @State private var activeTab: Int = 0
    // Input Sub-mode: 0 = Ảnh, 1 = PDF, 2 = Link
    @State private var inputKind: Int = 0

    @State private var uploadedPages: [AIUploadPage] = []
    @State private var invoiceUrlText: String = ""
    @State private var showCamera = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPdfImporter = false

    @State private var isParsing = false
    @State private var parseError: String?

    // Pending Zalo / Draft list
    @State private var pendingList: [AIPendingSummary] = []
    @State private var isLoadingPending = false

    // Review Stage State (non-nil when user is reviewing parsed items!)
    @State private var isReviewing = false
    @State private var activePendingId: Int? = nil
    @State private var savedPreviewImages: [String] = []
    @State private var selectedSupplierId: Int? = nil
    @State private var supplierName: String = ""
    @State private var supplierPhone: String = ""
    @State private var invoiceDate: String = ""
    @State private var noteText: String = ""
    @State private var paymentMethod: String = "Tiền mặt"
    @State private var amountPaidText: String = ""
    @State private var userEditedPaid = false
    @State private var paperSubtotal: Double = 0
    @State private var paperOldDebt: Double = 0
    @State private var paperPaid: Double = 0
    @State private var paperFinalDebt: Double = 0
    @State private var filterMode: Int = 0 // 0 = Tất cả, 1 = Chưa duyệt, 2 = Đã duyệt
    @State private var lines: [AIImportLineDraft] = []

    // Multi-select lines to merge same attributes
    @State private var selectedLineIds: Set<UUID> = []
    @State private var mergeDialogRequest: AIMergeAttrDialogRequest? = nil

    // Match product picker for a specific line
    @State private var matchingLineId: UUID? = nil
    @State private var isConfirming = false
    @State private var isSavingDraft = false
    @State private var isKeyboardVisible = false
    @State private var fullScreenImageUrl: String? = nil

    private var subtotal: Double {
        lines.reduce(0) { $0 + $1.lineTotal }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Group {
                if isReviewing {
                    reviewStageView(t: t)
                } else {
                    inputAndPendingStageView(t: t)
                }
            }
            .background(t.bg)
            .navigationTitle(isReviewing ? "Duyệt toa nhập AI" : "Nhập hàng bằng AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if isReviewing {
                        Button {
                            isReviewing = false
                        } label: {
                            Label("Quay lại", systemImage: "chevron.left")
                        }
                    } else {
                        Button("Đóng") { dismiss() }
                    }
                }
            }
            .task {
                await loadPending()
            }
            .sheet(isPresented: $showCamera) {
                CameraPickerSheet { image in
                    if let raw = image.jpegData(compressionQuality: 0.85),
                       let dataUrl = NHImageEncoder.jpegDataURL(from: raw, maxDimension: 1600, quality: 0.82) {
                        if uploadedPages.count < 8 {
                            uploadedPages.append(AIUploadPage(
                                dataUrl: dataUrl,
                                label: "Ảnh chụp \(uploadedPages.count + 1)",
                                thumbnail: image,
                                isPdf: false
                            ))
                        }
                    }
                }
            }
            .onChange(of: photoItems) { newItems in
                guard !newItems.isEmpty else { return }
                Task { await handlePickedPhotos(newItems) }
            }
            .fileImporter(
                isPresented: $showPdfImporter,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: false
            ) { result in
                handlePickedPdf(result)
            }
            .sheet(isPresented: Binding(
                get: { matchingLineId != nil },
                set: { if !$0 { matchingLineId = nil } }
            )) {
                AIProductMatchPickerSheet { prod in
                    if let lid = matchingLineId, let idx = lines.firstIndex(where: { $0.id == lid }) {
                        lines[idx].matchedProductId = prod.id
                        lines[idx].matchedProductName = prod.displayName
                        lines[idx].createNew = false
                        lines[idx].createSameAttr = false
                        lines[idx].attrName = ""
                        lines[idx].attrValue = ""
                        lines[idx].refProductId = nil
                        lines[idx].refProductName = ""
                        lines[idx].name = prod.displayName
                        lines[idx].code = prod.code
                        lines[idx].unit = prod.unitDisplay
                        lines[idx].oldCostPrice = prod.cost_price ?? 0
                        lines[idx].oldSalePrice = prod.sale_price
                        lines[idx].confidence = 100
                        lines[idx].memoryMatched = false
                        lines[idx].keepProductName = true
                        if prod.sale_price > 0 {
                            lines[idx].salePriceText = NHFormat.money(prod.sale_price)
                        }
                    }
                    matchingLineId = nil
                    Task { await persistPendingDraft(silent: true) }
                }
            }
            .sheet(item: $mergeDialogRequest) { req in
                AIMergeAttributesSheet(request: req) { mergedUpdates in
                    for upd in mergedUpdates {
                        if let idx = lines.firstIndex(where: { $0.id == upd.lineId }) {
                            lines[idx].matchedProductId = nil
                            lines[idx].matchedProductName = ""
                            lines[idx].createNew = true
                            lines[idx].createSameAttr = true
                            lines[idx].attrName = upd.attrName
                            lines[idx].attrValue = upd.attrValue
                            lines[idx].refProductId = upd.refProductId
                            lines[idx].refProductName = upd.refProductName
                            lines[idx].name = upd.baseName
                            if !upd.unit.isEmpty {
                                lines[idx].unit = upd.unit
                            }
                            lines[idx].code = upd.code
                            lines[idx].importPriceText = upd.importPriceText
                            lines[idx].salePriceText = upd.salePriceText
                        }
                    }
                    selectedLineIds.removeAll()
                    store.showToast("Đã gộp \(mergedUpdates.count) dòng thành hàng cùng thuộc tính")
                }
            }
            .sheet(isPresented: Binding(
                get: { fullScreenImageUrl != nil },
                set: { if !$0 { fullScreenImageUrl = nil } }
            )) {
                if let urlStr = fullScreenImageUrl {
                    NavigationStack {
                        ScrollView([.horizontal, .vertical]) {
                            AsyncImage(url: APIClient.shared.resolvedImageURL(urlStr)) { phase in
                                if case .success(let img) = phase {
                                    img.resizable().scaledToFit()
                                } else {
                                    ProgressView().padding(40)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .background(Color.black)
                        .navigationTitle("Ảnh toa gốc")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button("Đóng") { fullScreenImageUrl = nil }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Stage 1: Input (Image / PDF / Link) & Pending Zalo Drafts

    private func inputAndPendingStageView(t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            Picker("Chế độ", selection: $activeTab) {
                Text("Quét toa mới").tag(0)
                Text("Chờ duyệt (\(pendingList.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(12)
            .background(t.surface)

            Divider().overlay(t.line)

            if activeTab == 0 {
                ScrollView {
                    VStack(spacing: 14) {
                        // Input Source Selector: Ảnh | PDF | Link
                        HStack(spacing: 8) {
                            sourceButton("Ảnh toa", icon: "camera.fill", idx: 0, t: t)
                            sourceButton("File PDF", icon: "doc.richtext.fill", idx: 1, t: t)
                            sourceButton("Đường link", icon: "link", idx: 2, t: t)
                        }

                        if inputKind == 0 {
                            photoInputCard(t: t)
                        } else if inputKind == 1 {
                            pdfInputCard(t: t)
                        } else {
                            linkInputCard(t: t)
                        }

                        if let parseError {
                            Text(parseError)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.danger)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(t.dangerSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            Task { await runAIParse() }
                        } label: {
                            if isParsing {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.white)
                                    Text("AI đang đọc hóa đơn...")
                                }
                            } else {
                                Label("Phân tích hóa đơn bằng AI", systemImage: "sparkles")
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        .disabled(isParsing || !canRunParse)

                        // Quick manual blank review button
                        Button {
                            openBlankReview()
                        } label: {
                            Label("Hoặc tạo phiếu nhập thủ công", systemImage: "square.and.pencil")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, fullWidth: true))
                    }
                    .padding(14)
                }
            } else {
                pendingListView(t: t)
            }
        }
    }

    private func sourceButton(_ title: String, icon: String, idx: Int, t: NHThemeId) -> some View {
        Button {
            inputKind = idx
            parseError = nil
            Haptics.light()
        } label: {
            Label(title, systemImage: icon)
        }
        .buttonStyle(NHActionButtonStyle(role: inputKind == idx ? .primary : .outline, theme: t, compact: true, fullWidth: true))
    }

    private func photoInputCard(t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chụp hoặc tải ảnh toa nhập hàng (tối đa 8 trang)")
                .font(.subheadline.weight(.bold))
                .foregroundColor(t.ink)

            HStack(spacing: 10) {
                Button {
                    showCamera = true
                } label: {
                    Label("Chụp Camera", systemImage: "camera.fill")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))

                PhotosPicker(selection: $photoItems, maxSelectionCount: 8, matching: .images) {
                    Label("Chọn Thư viện", systemImage: "photo.on.rectangle.angled")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 34)
                        .background(t.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
            }

            if !uploadedPages.filter({ !$0.isPdf }).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(uploadedPages.filter { !$0.isPdf }) { page in
                            ZStack(alignment: .topTrailing) {
                                if let uiImg = page.thumbnail {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 84, height: 108)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))
                                }
                                Button {
                                    uploadedPages.removeAll(where: { $0.id == page.id })
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(t.danger)
                                        .background(Color.white.clipShape(Circle()))
                                }
                                .offset(x: 5, y: -5)
                            }
                            .padding(.top, 6)
                        }
                    }
                }
            } else {
                Text("Chưa có ảnh nào. Hỗ trợ toa viết tay, toa in nhiệt, hóa đơn giấy hoặc ảnh chụp màn hình.")
                    .font(.caption)
                    .foregroundColor(t.muted)
            }
        }
        .padding(14)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
    }

    private func pdfInputCard(t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chọn file PDF hóa đơn điện tử từ Tệp (Files)")
                .font(.subheadline.weight(.bold))
                .foregroundColor(t.ink)

            Button {
                showPdfImporter = true
            } label: {
                Label("Chọn file PDF...", systemImage: "doc.badge.plus")
            }
            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))

            let pdfs = uploadedPages.filter { $0.isPdf }
            if !pdfs.isEmpty {
                ForEach(pdfs) { pdf in
                    HStack {
                        Image(systemName: "doc.richtext.fill")
                            .foregroundColor(t.danger)
                        Text(pdf.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            uploadedPages.removeAll(where: { $0.id == pdf.id })
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(t.danger)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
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

    private func linkInputCard(t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dán đường link hóa đơn điện tử / báo giá")
                .font(.subheadline.weight(.bold))
                .foregroundColor(t.ink)

            TextField("https://...", text: $invoiceUrlText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            HStack {
                Button {
                    if let clip = UIPasteboard.general.string {
                        invoiceUrlText = clip
                    }
                } label: {
                    Label("Dán từ bộ nhớ tạm", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                Spacer()
            }
        }
        .padding(14)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
    }

    private func pendingListView(t: NHThemeId) -> some View {
        Group {
            if isLoadingPending {
                VStack {
                    Spacer()
                    ProgressView("Đang tải đơn chờ duyệt...")
                    Spacer()
                }
            } else if pendingList.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "tray")
                        .font(.system(size: 40))
                        .foregroundColor(t.muted)
                    Text("Không có đơn AI nào đang chờ duyệt")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                    Button {
                        Task { await loadPending() }
                    } label: {
                        Label("Tải lại", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                    Spacer()
                }
            } else {
                List {
                    ForEach(pendingList) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.supplier_name ?? "Toa nhập AI")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.ink)
                                Spacer()
                                Text(NHFormat.moneyVND(item.calc_subtotal ?? item.paper_subtotal ?? 0))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                            }
                            HStack(spacing: 8) {
                                Text("\(item.item_count ?? 0) món")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(t.accentSoft)
                                    .clipShape(Capsule())
                                if let src = item.chat_label, !src.isEmpty {
                                    Text(src)
                                        .font(.caption)
                                        .foregroundColor(t.muted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(NHFormat.formatDateTimeVN(item.created_at))
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Task { await openPendingDraft(id: item.id) }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                Task {
                                    try? await store.deleteAIPendingInvoice(id: item.id)
                                    await loadPending()
                                }
                            } label: {
                                Label("Xóa", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await loadPending()
                }
            }
        }
    }

    // MARK: - Stage 2: Line-by-Line Review & Confirm Import

    private func reviewStageView(t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    // Original scanned images strip
                    if !savedPreviewImages.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(savedPreviewImages, id: \.self) { urlStr in
                                    Button {
                                        fullScreenImageUrl = urlStr
                                    } label: {
                                        AsyncImage(url: APIClient.shared.resolvedImageURL(urlStr)) { phase in
                                            if case .success(let img) = phase {
                                                img.resizable().scaledToFill()
                                            } else {
                                                t.surface2
                                            }
                                        }
                                        .frame(width: 72, height: 92)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.line, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Supplier & Payment Meta Card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Thông tin phiếu nhập")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)

                        if !store.suppliers.isEmpty {
                            Picker("Nhà cung cấp", selection: $selectedSupplierId) {
                                Text("NCC lẻ / Tự nhập tên").tag(Int?.none)
                                ForEach(store.suppliers) { sup in
                                    Text(sup.name).tag(Int?.some(sup.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .onChange(of: selectedSupplierId) { newId in
                                if let sup = store.suppliers.first(where: { $0.id == newId }) {
                                    supplierName = sup.name
                                    supplierPhone = sup.phone ?? ""
                                }
                            }
                        }

                        TextField("Tên nhà cung cấp", text: $supplierName)
                            .padding(9)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        TextField("Ghi chú phiếu nhập...", text: $noteText)
                            .padding(9)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        HStack(spacing: 8) {
                            Picker("Thanh toán", selection: $paymentMethod) {
                                Text("Tiền mặt").tag("Tiền mặt")
                                Text("Chuyển khoản").tag("Chuyển khoản")
                                Text("Ghi nợ").tag("Ghi nợ")
                            }
                            .pickerStyle(.menu)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .frame(height: 36)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                            TextField("Đã trả NCC", text: $amountPaidText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .padding(.horizontal, 8)
                                .frame(height: 36)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .moneyInputFormat($amountPaidText)
                                .onChange(of: amountPaidText) { _ in userEditedPaid = true }

                            Button("Trả đủ") {
                                amountPaidText = NHFormat.money(subtotal)
                                userEditedPaid = true
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        }
                    }
                    .padding(12)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))

                    // Items Header & Status Filter Pills
                    VStack(spacing: 8) {
                        HStack {
                            let doneCount = lines.filter(\.verified).count
                            Text("Hàng nhập · \(doneCount)/\(lines.count)")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            Button {
                                lines.append(AIImportLineDraft(
                                    matchedProductId: nil,
                                    matchedProductName: "",
                                    createNew: true,
                                    rawName: "",
                                    name: "",
                                    code: "",
                                    unit: "Cái",
                                    qtyText: "1",
                                    importPriceText: "0",
                                    salePriceText: "0",
                                    note: ""
                                ))
                            } label: {
                                Text("+ Thêm dòng")
                                    .font(.caption.weight(.bold))
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        }

                        if !lines.isEmpty {
                            let doneCount = lines.filter(\.verified).count
                            let todoCount = lines.count - doneCount
                            HStack(spacing: 6) {
                                aiFilterPill("Tất cả · \(lines.count)", tag: 0, t: t)
                                aiFilterPill("Chưa duyệt · \(todoCount)", tag: 1, t: t)
                                aiFilterPill("Đã duyệt · \(doneCount)", tag: 2, t: t)
                                Spacer()
                            }
                        }
                    }

                    // Editable Lines (LazyVStack prevents lag on 25-40+ item invoices)
                    LazyVStack(spacing: 10) {
                        ForEach(lines.filter { shouldShowLine($0) }) { line in
                            if let idx = lines.firstIndex(where: { $0.id == line.id }) {
                                aiLineCardView(idx: idx, t: t)
                            }
                        }
                    }

                    // Paper Reconciliation Card
                    if hasPaperReconcileInfo {
                        paperReconcileCardView(t: t)
                    }

                    // Summary & Confirm Import Card AT THE END OF THE SCROLL LIST (never floats above keyboard!)
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tổng tiền nhập (\(lines.count) món)")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                Text(NHFormat.moneyVND(subtotal))
                                    .font(.title3.weight(.heavy))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Button {
                                Task { await persistPendingDraft(silent: false) }
                            } label: {
                                if isSavingDraft {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Label("Lưu treo", systemImage: "tray.and.arrow.down")
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                            .disabled(isSavingDraft || lines.isEmpty)
                        }

                        Button {
                            Task { await confirmImport() }
                        } label: {
                            if isConfirming {
                                ProgressView().tint(.white)
                            } else {
                                Label("Duyệt nhập kho (\(lines.count) món)", systemImage: "checkmark.circle.fill")
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        .disabled(isConfirming || lines.isEmpty)
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
                }
                .padding(14)
            }
            // Show bottom bar ONLY when items are selected AND keyboard is hidden (when keyboard is open, buttons live inside the keyboard toolbar!)
            if !selectedLineIds.isEmpty && !isKeyboardVisible {
                VStack(spacing: 0) {
                    Divider().overlay(t.line)
                    HStack(spacing: 8) {
                        Button("Bỏ chọn") {
                            selectedLineIds.removeAll()
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))

                        Button {
                            let chosen = lines.filter { selectedLineIds.contains($0.id) }
                            if chosen.count >= 2 {
                                mergeDialogRequest = AIMergeAttrDialogRequest(lines: chosen)
                            }
                        } label: {
                            Text("Gộp \(selectedLineIds.count) SP")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                        .disabled(selectedLineIds.count < 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(t.surface)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if !selectedLineIds.isEmpty {
                    Button("Bỏ chọn") {
                        selectedLineIds.removeAll()
                    }
                    .foregroundColor(t.muted)
                    Button("Gộp \(selectedLineIds.count) SP") {
                        dismissKeyboard()
                        let chosen = lines.filter { selectedLineIds.contains($0.id) }
                        if chosen.count >= 2 {
                            mergeDialogRequest = AIMergeAttrDialogRequest(lines: chosen)
                        }
                    }
                    .fontWeight(.bold)
                    .foregroundColor(t.accent)
                    .disabled(selectedLineIds.count < 2)
                }
                Spacer()
                Button("Xong") {
                    dismissKeyboard()
                }
                .fontWeight(.bold)
                .foregroundColor(t.accent)
            }
        }
    }

    // MARK: - Line Card, Filter Pills & Paper Reconciliation

    private func shouldShowLine(_ line: AIImportLineDraft) -> Bool {
        if filterMode == 1 { return !line.verified }
        if filterMode == 2 { return line.verified }
        return true
    }

    private func aiFilterPill(_ title: String, tag: Int, t: NHThemeId) -> some View {
        let active = filterMode == tag
        return Button {
            filterMode = tag
            Haptics.light()
        } label: {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundColor(active ? .white : t.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? t.accent : t.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var hasPaperReconcileInfo: Bool {
        paperSubtotal > 0 || paperOldDebt > 0 || paperPaid > 0 || paperFinalDebt > 0 || selectedSupplierId != nil
    }

    private var currentPaidNum: Double {
        if paymentMethod == "Ghi nợ" { return 0 }
        if userEditedPaid {
            return max(0, (Double(amountPaidText.replacingOccurrences(of: ",", with: "")) ?? subtotal).rounded())
        }
        return subtotal
    }

    private func paperReconcileCardView(t: NHThemeId) -> some View {
        let sup = selectedSupplierId.flatMap { sid in store.suppliers.first(where: { $0.id == sid }) }
        let sysOld = (sup?.debt ?? 0).rounded()
        let paidVal = currentPaidNum
        let debtDelta = sup != nil ? (subtotal - paidVal).rounded() : max(0, (subtotal - paidVal).rounded())
        let sysTotalBeforePay = sysOld + subtotal
        let sysNew = sysOld + debtDelta
        let refSub = paperSubtotal > 0 ? paperSubtotal : subtotal
        let finalIsBeforePay = paperFinalDebt > 0 && (
            abs(paperFinalDebt - (paperOldDebt + refSub)) < 100 ||
            (sup != nil && abs(paperFinalDebt - sysTotalBeforePay) < 100)
        )
        let finalIsAfterPay = paperFinalDebt > 0 && paperPaid > 0 && !finalIsBeforePay &&
            abs(paperFinalDebt - (paperOldDebt + refSub - paperPaid)) < 100

        var diffs: [String] = []
        if paperSubtotal > 0 && abs(paperSubtotal - subtotal) >= 100 {
            let d = subtotal - paperSubtotal
            diffs.append("Tiền hàng: Toa \(NHFormat.money(paperSubtotal)) vs Bảng \(NHFormat.money(subtotal)) · Lệch \(d > 0 ? "+" : "")\(NHFormat.money(d))")
        }
        if sup != nil && paperOldDebt > 0 && abs(paperOldDebt - sysOld) >= 100 {
            let d = sysOld - paperOldDebt
            diffs.append("Nợ cũ: Toa \(NHFormat.money(paperOldDebt)) vs HT \(NHFormat.money(sysOld)) · Lệch \(d > 0 ? "+" : "")\(NHFormat.money(d))")
        }
        if paperFinalDebt > 0 {
            let target: Double
            let label: String
            if finalIsBeforePay {
                target = sup != nil ? sysTotalBeforePay : (paperOldDebt + subtotal)
                label = "Tổng trước TT"
            } else if finalIsAfterPay {
                target = sup != nil ? sysNew : (paperOldDebt + subtotal - paidVal)
                label = "Nợ sau TT"
            } else {
                let tBefore = sup != nil ? sysTotalBeforePay : (paperOldDebt + subtotal)
                let tAfter = sup != nil ? sysNew : (paperOldDebt + subtotal - paidVal)
                target = abs(paperFinalDebt - tBefore) <= abs(paperFinalDebt - tAfter) ? tBefore : tAfter
                label = "Nợ cuối"
            }
            if abs(paperFinalDebt - target) >= 100 {
                let d = target - paperFinalDebt
                diffs.append("\(label): Toa \(NHFormat.money(paperFinalDebt)) vs HT \(NHFormat.money(target)) · Lệch \(d > 0 ? "+" : "")\(NHFormat.money(d))")
            }
        }
        let hasWarn = !diffs.isEmpty

        return VStack(alignment: .leading, spacing: 4) {
            Text(hasWarn ? "Cảnh báo lệch số liệu" : "Đối chiếu toa giấy khớp")
                .font(.caption.weight(.bold))
                .foregroundColor(hasWarn ? t.danger : t.success)
            if paperSubtotal > 0 {
                Text("Tiền hàng toa: \(NHFormat.money(paperSubtotal))")
                    .font(.caption2).foregroundColor(t.ink)
            }
            if paperOldDebt > 0 {
                Text("Nợ cũ toa: \(NHFormat.money(paperOldDebt))")
                    .font(.caption2).foregroundColor(t.ink)
            }
            if paperFinalDebt > 0 {
                Text("\(finalIsBeforePay ? "Tổng trước TT toa" : "Nợ cuối toa"): \(NHFormat.money(paperFinalDebt))")
                    .font(.caption2.weight(.semibold)).foregroundColor(t.accent)
            }
            if paperPaid > 0 {
                Text("TT ghi trên toa: \(NHFormat.money(paperPaid))")
                    .font(.caption2.weight(.semibold)).foregroundColor(t.success)
            }
            if let sup {
                Text("\(sup.name): Nợ cũ \(NHFormat.money(sysOld)) + Đơn \(NHFormat.money(subtotal)) − Trả \(NHFormat.money(paidVal)) → Sau phiếu \(NHFormat.money(sysNew))")
                    .font(.caption2).foregroundColor(t.muted)
            }
            if hasWarn {
                Divider().overlay(t.danger.opacity(0.3)).padding(.vertical, 2)
                ForEach(diffs, id: \.self) { msg in
                    Text(msg)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.danger)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hasWarn ? t.dangerSoft : t.successSoft.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(hasWarn ? t.danger.opacity(0.7) : t.success.opacity(0.5), lineWidth: 1))
    }

    private func aiLineCardView(idx: Int, t: NHThemeId) -> some View {
        let line = lines[idx]
        let isChecked = selectedLineIds.contains(line.id)
        let isMatched = !line.createNew && line.matchedProductId != nil
        let confNum = isMatched ? (line.memoryMatched ? 100 : Int((line.confidence > 0 ? line.confidence : 100).rounded())) : Int(line.confidence.rounded())
        let confText = isMatched ? "\(confNum)%" : "Mới"
        let confColor: Color = !isMatched ? t.muted : (confNum >= 85 ? t.success : (confNum >= 50 ? t.accent : t.danger))
        let hasPaperDiff = !line.rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 6) {
            // Main Line Card
            VStack(alignment: .leading, spacing: 8) {
                // Header Row 1: Select + Row# + Clear Status Buttons (Tìm / Tạo mới) + Verify + Delete
                let isMatchedActive = !line.createNew && !line.createSameAttr && line.matchedProductId != nil
                let isNewActive = !isMatchedActive

                HStack(spacing: 6) {
                    Button {
                        if isChecked { selectedLineIds.remove(line.id) }
                        else { selectedLineIds.insert(line.id) }
                        Haptics.light()
                    } label: {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19))
                            .foregroundColor(isChecked ? t.accent : t.muted.opacity(0.6))
                    }
                    .buttonStyle(.plain)

                    Text("\(idx + 1)")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.muted)
                        .frame(minWidth: 15)

                    Button {
                        matchingLineId = line.id
                    } label: {
                        Text(isMatchedActive ? "Tìm kho" : "Tìm")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(isMatchedActive ? .white : t.ink)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(isMatchedActive ? t.success : t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)

                    Button {
                        switchLineToCreateNew(idx: idx)
                    } label: {
                        Text("Tạo mới")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(isNewActive ? .white : t.ink)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(isNewActive ? t.accent : t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        lines[idx].verified.toggle()
                        Haptics.light()
                        Task { await persistPendingDraft(silent: false) }
                    } label: {
                        Image(systemName: line.verified ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundColor(line.verified ? t.success : t.muted)
                    }
                    .buttonStyle(.plain)

                    Button {
                        selectedLineIds.remove(line.id)
                        lines.remove(at: idx)
                        Task { await persistPendingDraft(silent: true) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 15))
                            .foregroundColor(t.danger)
                    }
                    .buttonStyle(.plain)
                }

                // Header Row 2: Quick toggles (Thuộc tính / + ĐVT)
                HStack(spacing: 6) {
                    Button {
                        lines[idx].createSameAttr.toggle()
                        if lines[idx].createSameAttr {
                            lines[idx].showAttrEditor = true
                            lines[idx].matchedProductId = nil
                            lines[idx].createNew = true
                            if lines[idx].attrName.isEmpty { lines[idx].attrName = "LOẠI" }
                        }
                        Haptics.light()
                    } label: {
                        Text("Thuộc tính")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(line.createSameAttr ? .white : t.accent)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(line.createSameAttr ? t.accent : t.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)

                    Button {
                        addExtraUnit(toLineAt: idx)
                    } label: {
                        Text("+ ĐVT khác")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(t.accent)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }

                // Unified Name Cell: % pill + editable name + ALWAYS visible "Trên toa" raw name!
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(confText)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(confColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(confColor.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 5))

                        TextField("Tên hàng hóa", text: $lines[idx].name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                    }

                    if hasPaperDiff {
                        Text("Trên toa: \(line.rawName)")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 9))

                // Attribute Editor Row (when Same Attribute toggled ON or has attribute value)
                if line.createSameAttr || line.showAttrEditor || !line.attrValue.isEmpty {
                    HStack(spacing: 6) {
                        TextField("Tên TT", text: $lines[idx].attrName)
                            .font(.caption.weight(.bold))
                            .frame(width: 78)
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))

                        TextField("Giá trị thuộc tính", text: $lines[idx].attrValue)
                            .font(.caption.weight(.semibold))
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))

                        if !line.refProductName.isEmpty {
                            Text(line.refProductName)
                                .font(.caption2)
                                .foregroundColor(t.muted)
                                .lineLimit(1)
                        }
                    }
                }

                // Compact SKU / Unit / Qty / Conv row
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SKU")
                            .font(.caption2).foregroundColor(t.muted)
                        TextField("Tự tạo", text: $lines[idx].code)
                            .textInputAutocapitalization(.characters)
                            .font(.caption.weight(.bold))
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .onChange(of: lines[idx].code) { _ in
                                refreshAutoExtraUnitSkus(forLineAt: idx)
                            }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ĐVT")
                            .font(.caption2).foregroundColor(t.muted)
                        TextField("Cái", text: $lines[idx].unit)
                            .font(.caption.weight(.semibold))
                            .frame(width: 58)
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SL")
                            .font(.caption2).foregroundColor(t.muted)
                        TextField("1", text: $lines[idx].qtyText)
                            .keyboardType(.decimalPad)
                            .font(.caption.weight(.bold))
                            .frame(width: 48)
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quy đổi")
                            .font(.caption2).foregroundColor(t.muted)
                        HStack(spacing: 3) {
                            TextField("12", text: $lines[idx].convText)
                                .keyboardType(.decimalPad)
                                .font(.caption.weight(.bold))
                                .frame(width: 42)
                                .padding(7)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                            Button {
                                applyQuickDividerConversion(idx: idx)
                            } label: {
                                Text("÷")
                                    .font(.caption.weight(.heavy))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 28)
                                    .background(t.secondaryFill)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .disabled((Double(line.convText.replacingOccurrences(of: ",", with: ".")) ?? 0) <= 1)
                        }
                    }
                }

                // Import Price / Sale Price / Line Total row (with Vốn cũ & Bán cũ)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Giá nhập")
                            .font(.caption2).foregroundColor(t.muted)
                        TextField("0", text: $lines[idx].importPriceText)
                            .keyboardType(.numberPad)
                            .font(.caption.weight(.bold))
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .moneyInputFormat($lines[idx].importPriceText)
                        if line.oldCostPrice > 0 {
                            Text("Vốn cũ: \(NHFormat.money(line.oldCostPrice))")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(t.muted)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Giá bán")
                            .font(.caption2).foregroundColor(t.muted)
                        TextField("0", text: $lines[idx].salePriceText)
                            .keyboardType(.numberPad)
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.accent)
                            .padding(7)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .moneyInputFormat($lines[idx].salePriceText)
                        if line.oldSalePrice > 0 {
                            Text("Bán cũ: \(NHFormat.money(line.oldSalePrice))")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(t.muted)
                        }
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Thành tiền")
                            .font(.caption2).foregroundColor(t.muted)
                        Text(NHFormat.money(line.lineTotal))
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                            .monospacedDigit()
                            .padding(.top, 6)
                    }
                }
            }
            .padding(12)
            .background(line.verified ? t.successSoft.opacity(0.45) : t.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(line.verified ? t.success.opacity(0.6) : t.line, lineWidth: line.verified ? 1.4 : 1))

            // Indented Extra Unit Sub-Cards (Chia nhỏ / Gộp lớn)
            ForEach(Array(lines[idx].extraUnits.indices), id: \.self) { euIdx in
                aiExtraUnitSubCard(lineIdx: idx, euIdx: euIdx, t: t)
            }
        }
    }

    private func aiExtraUnitSubCard(lineIdx: Int, euIdx: Int, t: NHThemeId) -> some View {
        let parent = lines[lineIdx]
        let eu = parent.extraUnits[euIdx]
        let isSplit = eu.mode == "split"
        let baseUnit = parent.unit.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Cái"
        let euCost = isSplit ? (parent.importPriceNum / eu.factorNum).rounded() : (parent.importPriceNum * eu.factorNum).rounded()
        let euQty = isSplit ? ((parent.qtyNum * eu.factorNum) * 1000).rounded() / 1000 : ((parent.qtyNum / eu.factorNum) * 1000).rounded() / 1000

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("↳ \(eu.fromDb ? "ĐVT phụ" : "ĐVT mới")")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(t.accent)
                TextField("Tên SP ĐVT phụ", text: $lines[lineIdx].extraUnits[euIdx].name)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .onChange(of: lines[lineIdx].extraUnits[euIdx].name) { _ in
                        lines[lineIdx].extraUnits[euIdx].nameAuto = false
                    }
                Button {
                    lines[lineIdx].extraUnits.remove(at: euIdx)
                    Task { await persistPendingDraft(silent: true) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundColor(t.danger)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 5) {
                Button {
                    lines[lineIdx].extraUnits[euIdx].mode = isSplit ? "merge" : "split"
                    let newCost = (lines[lineIdx].extraUnits[euIdx].mode == "split")
                        ? (parent.importPriceNum / eu.factorNum).rounded()
                        : (parent.importPriceNum * eu.factorNum).rounded()
                    if !eu.fromDb && newCost > 0 {
                        lines[lineIdx].extraUnits[euIdx].salePriceText = NHFormat.money(max(1000, ((newCost * 1.25) / 1000.0).rounded() * 1000.0))
                    }
                    Haptics.light()
                } label: {
                    Text(isSplit ? "Chia nhỏ" : "Gộp lớn")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(isSplit ? .white : t.accent)
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .background(isSplit ? t.accent : t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)

                if isSplit {
                    Text("1 \(baseUnit) =").font(.caption2.weight(.bold)).foregroundColor(t.ink)
                    TextField("10", text: $lines[lineIdx].extraUnits[euIdx].factorText)
                        .keyboardType(.decimalPad)
                        .font(.caption2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .frame(width: 40, height: 24)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    TextField("Cái", text: $lines[lineIdx].extraUnits[euIdx].unitName)
                        .font(.caption2.weight(.bold))
                        .frame(width: 54, height: 24)
                        .padding(.horizontal, 4)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .onChange(of: lines[lineIdx].extraUnits[euIdx].unitName) { newVal in
                            onExtraUnitNameChanged(lineIdx: lineIdx, euIdx: euIdx, newUnitName: newVal)
                        }
                } else {
                    Text("1").font(.caption2.weight(.bold)).foregroundColor(t.ink)
                    TextField("Thùng", text: $lines[lineIdx].extraUnits[euIdx].unitName)
                        .font(.caption2.weight(.bold))
                        .frame(width: 56, height: 24)
                        .padding(.horizontal, 4)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .onChange(of: lines[lineIdx].extraUnits[euIdx].unitName) { newVal in
                            onExtraUnitNameChanged(lineIdx: lineIdx, euIdx: euIdx, newUnitName: newVal)
                        }
                    Text("=").font(.caption2.weight(.bold)).foregroundColor(t.ink)
                    TextField("10", text: $lines[lineIdx].extraUnits[euIdx].factorText)
                        .keyboardType(.decimalPad)
                        .font(.caption2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .frame(width: 40, height: 24)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(baseUnit).font(.caption2.weight(.bold)).foregroundColor(t.ink)
                }

                Spacer()
                Text("SKU:")
                    .font(.caption2).foregroundColor(t.muted)
                TextField("Tự động", text: $lines[lineIdx].extraUnits[euIdx].code)
                    .textInputAutocapitalization(.characters)
                    .font(.caption2.weight(.bold))
                    .frame(width: 68, height: 24)
                    .padding(.horizontal, 4)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 8) {
                Text("+\(NHFormat.qty(euQty))")
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
                Spacer()
                Text("Vốn: \(NHFormat.money(euCost))")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(t.muted)
                Text("Bán:")
                    .font(.caption2).foregroundColor(t.muted)
                TextField("0", text: $lines[lineIdx].extraUnits[euIdx].salePriceText)
                    .keyboardType(.numberPad)
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 82)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .moneyInputFormat($lines[lineIdx].extraUnits[euIdx].salePriceText)
            }
        }
        .padding(10)
        .padding(.leading, 8)
        .background(t.accentSoft.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(t.accent.opacity(0.35), lineWidth: 1)
        )
        .padding(.leading, 14)
    }

    private func applyQuickDividerConversion(idx: Int) {
        let line = lines[idx]
        guard let factor = Double(line.convText.replacingOccurrences(of: ",", with: ".")), factor > 1 else { return }
        let newQty = line.qtyNum * factor
        let newImport = (line.importPriceNum / factor).rounded()
        let suggestedSale: Double
        if line.oldSalePrice > newImport && line.oldSalePrice > 0 {
            suggestedSale = max(1000, (line.oldSalePrice / 1000.0).rounded() * 1000.0)
        } else if newImport > 0 {
            suggestedSale = max(1000, ((newImport * 1.25) / 1000.0).rounded() * 1000.0)
        } else {
            suggestedSale = 0
        }
        lines[idx].qtyText = NHFormat.qty(newQty)
        lines[idx].importPriceText = NHFormat.money(newImport)
        if suggestedSale > 0 { lines[idx].salePriceText = NHFormat.money(suggestedSale) }
        if let inner = line.detectedInnerUnit, !inner.isEmpty {
            lines[idx].unit = inner
        } else {
            let lowerU = line.unit.lowercased()
            if lowerU.contains("thùng") || lowerU.contains("hộp") || lowerU.contains("lốc") || lowerU.contains("bịch") || lowerU.contains("bao") || lowerU.contains("cuộn") {
                lines[idx].unit = "Cái"
            }
        }
        lines[idx].detectedInnerUnit = nil
        lines[idx].convText = ""
        Haptics.success()
        store.showToast("Đã quy đổi ×\(NHFormat.qty(factor))")
    }

    private func switchLineToCreateNew(idx: Int) {
        guard lines.indices.contains(idx) else { return }
        let prevOldSale = lines[idx].oldSalePrice
        let prevSale = lines[idx].salePriceNum

        lines[idx].matchedProductId = nil
        lines[idx].matchedProductName = ""
        lines[idx].createNew = true
        lines[idx].createSameAttr = false
        lines[idx].attrValue = ""
        lines[idx].refProductId = nil
        lines[idx].refProductName = ""
        lines[idx].showAttrEditor = false
        lines[idx].confidence = 0
        lines[idx].memoryMatched = false
        lines[idx].oldCostPrice = 0
        lines[idx].oldSalePrice = 0

        lines[idx].extraUnits.removeAll { $0.fromDb }
        lines[idx].code = lines[idx].rawCode
        refreshAutoExtraUnitSkus(forLineAt: idx)

        let paperName = lines[idx].rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !paperName.isEmpty {
            lines[idx].name = paperName
        }

        if prevOldSale > 0 && prevSale == prevOldSale {
            let imp = lines[idx].importPriceNum
            let suggested = imp > 0 ? max(1000, ((imp * 1.25) / 1000.0).rounded() * 1000.0) : 0
            lines[idx].salePriceText = NHFormat.money(suggested)
        }

        let extracted = AIUnitSpecParser.extractUnitAndConv(name: lines[idx].name, fallbackUnit: lines[idx].rawUnit)
        var toastParts: [String] = []
        if let u = extracted.unit, !u.isEmpty {
            lines[idx].unit = u
            toastParts.append("ĐVT: \(u)")
        }
        if let f = extracted.factor, f > 1 {
            lines[idx].convText = NHFormat.qty(f)
            lines[idx].detectedInnerUnit = extracted.innerUnit
            toastParts.append("Quy đổi: \(NHFormat.qty(f))")
        } else {
            lines[idx].convText = ""
            lines[idx].detectedInnerUnit = nil
        }

        Haptics.light()
        if !toastParts.isEmpty {
            store.showToast(toastParts.joined(separator: " · "))
        }
        Task { await persistPendingDraft(silent: true) }
    }

    private func existingAllSkuCodes(excludingLine lineIdx: Int? = nil, excludingEu euIdx: Int? = nil) -> Set<String> {
        var set = Set(store.products.map { $0.code })
        for (i, l) in lines.enumerated() {
            if !l.code.isEmpty { set.insert(l.code) }
            for (j, e) in l.extraUnits.enumerated() {
                if !(lineIdx == i && euIdx == j) && !e.code.isEmpty { set.insert(e.code) }
            }
        }
        return set
    }

    private func addExtraUnit(toLineAt idx: Int) {
        let line = lines[idx]
        let smallUnits: Set<String> = ["cái", "chiếc", "con", "viên", "mũi", "lạng", "gói", "lọ", "chai", "ống", "tờ", "mét", "m", "cm"]
        let baseLow = line.unit.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        var mode = smallUnits.contains(baseLow) ? "merge" : "split"
        var unitName = mode == "split" ? "Cái" : "Thùng"
        var factor: Double = 10
        var autoName = ""

        if let parsed = AIUnitSpecParser.detectExtraUnit(for: line) {
            let dup = line.extraUnits.contains {
                $0.unitName.lowercased() == parsed.unitName.lowercased() && $0.factorNum == parsed.factor
            }
            if !dup {
                mode = parsed.mode
                unitName = parsed.unitName
                factor = parsed.factor
                autoName = parsed.name
            }
        }

        let imp = line.importPriceNum
        let euCost = mode == "split" ? (imp / factor).rounded() : (imp * factor).rounded()
        let euSale = euCost > 0 ? max(1000, ((euCost * 1.25) / 1000.0).rounded() * 1000.0) : 0
        let autoSku = AIUnitSpecParser.buildAutoSku(
            mainSku: line.code,
            unitName: unitName,
            existingCodes: existingAllSkuCodes()
        )
        lines[idx].extraUnits.append(AIImportExtraUnitDraft(
            code: autoSku,
            name: autoName,
            unitName: unitName,
            mode: mode,
            factorText: NHFormat.qty(factor),
            salePriceText: NHFormat.money(euSale),
            fromDb: false,
            codeAuto: true,
            nameAuto: true
        ))
        Haptics.light()
    }

    private func onExtraUnitNameChanged(lineIdx: Int, euIdx: Int, newUnitName: String) {
        let eu = lines[lineIdx].extraUnits[euIdx]
        guard !eu.fromDb else { return }
        if eu.codeAuto {
            let nextSku = AIUnitSpecParser.buildAutoSku(
                mainSku: lines[lineIdx].code,
                unitName: newUnitName,
                existingCodes: existingAllSkuCodes(excludingLine: lineIdx, excludingEu: euIdx)
            )
            lines[lineIdx].extraUnits[euIdx].code = nextSku
        }
        if eu.nameAuto {
            let curName = lines[lineIdx].name
            if let spec = AIUnitSpecParser.parseSpec(from: curName, isUnitField: false), curName.contains(spec.raw) {
                lines[lineIdx].extraUnits[euIdx].name = curName.replacingOccurrences(of: spec.raw, with: "(\(newUnitName))")
                    .replacingOccurrences(of: "  ", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func refreshAutoExtraUnitSkus(forLineAt idx: Int) {
        guard lines.indices.contains(idx), !lines[idx].extraUnits.isEmpty else { return }
        for euIdx in lines[idx].extraUnits.indices {
            if !lines[idx].extraUnits[euIdx].fromDb && lines[idx].extraUnits[euIdx].codeAuto {
                lines[idx].extraUnits[euIdx].code = AIUnitSpecParser.buildAutoSku(
                    mainSku: lines[idx].code,
                    unitName: lines[idx].extraUnits[euIdx].unitName,
                    existingCodes: existingAllSkuCodes(excludingLine: idx, excludingEu: euIdx)
                )
            }
        }
    }

    private var canRunParse: Bool {
        if inputKind == 0 { return uploadedPages.contains(where: { !$0.isPdf }) }
        if inputKind == 1 { return uploadedPages.contains(where: { $0.isPdf }) }
        return !invoiceUrlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func loadPending() async {
        isLoadingPending = true
        defer { isLoadingPending = false }
        if let list = try? await store.fetchAIPendingInvoices() {
            pendingList = list
        }
    }

    private func handlePickedPhotos(_ newItems: [PhotosPickerItem]) async {
        for item in newItems {
            guard uploadedPages.count < 8 else { break }
            if let rawData = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: rawData),
               let dataUrl = NHImageEncoder.jpegDataURL(from: rawData, maxDimension: 1600, quality: 0.82) {
                uploadedPages.append(AIUploadPage(
                    dataUrl: dataUrl,
                    label: "Ảnh \(uploadedPages.count + 1)",
                    thumbnail: img,
                    isPdf: false
                ))
            }
        }
        photoItems = []
    }

    private func handlePickedPdf(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            parseError = "Không đọc được file PDF đã chọn."
            return
        }
        let dataUrl = "data:application/pdf;base64,\(data.base64EncodedString())"
        uploadedPages.removeAll(where: { $0.isPdf })
        uploadedPages.append(AIUploadPage(dataUrl: dataUrl, label: url.lastPathComponent, thumbnail: nil, isPdf: true))
        parseError = nil
    }

    private func runAIParse() async {
        guard !isParsing else { return }
        isParsing = true
        parseError = nil
        defer { isParsing = false }
        do {
            let parsed: AIParsedInvoice
            if inputKind == 2 {
                parsed = try await store.parseAIPurchaseInvoice(
                    imageDataList: nil,
                    invoiceUrl: invoiceUrlText.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            } else {
                let targetPages = inputKind == 1
                    ? uploadedPages.filter { $0.isPdf }.map(\.dataUrl)
                    : uploadedPages.filter { !$0.isPdf }.map(\.dataUrl)
                parsed = try await store.parseAIPurchaseInvoice(imageDataList: targetPages, invoiceUrl: nil)
            }
            populateReview(from: parsed, pendingId: parsed.pending_id, images: parsed.saved_images ?? [])
        } catch {
            parseError = error.localizedDescription
        }
    }

    private func openPendingDraft(id: Int) async {
        isLoadingPending = true
        defer { isLoadingPending = false }
        do {
            if let detail = try await store.fetchAIPendingDetail(id: id), let parsed = detail.parsed {
                populateReview(from: parsed, pendingId: detail.id, images: detail.images ?? [])
            }
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func openBlankReview() {
        activePendingId = nil
        savedPreviewImages = []
        selectedSupplierId = nil
        supplierName = ""
        supplierPhone = ""
        invoiceDate = ""
        noteText = "Nhập hàng thủ công"
        paymentMethod = "Tiền mặt"
        amountPaidText = ""
        userEditedPaid = false
        paperSubtotal = 0
        paperOldDebt = 0
        paperPaid = 0
        paperFinalDebt = 0
        filterMode = 0
        lines = [
            AIImportLineDraft(
                matchedProductId: nil,
                matchedProductName: "",
                createNew: true,
                rawName: "",
                name: "",
                code: "",
                unit: "Cái",
                qtyText: "1",
                importPriceText: "0",
                salePriceText: "0",
                note: ""
            )
        ]
        isReviewing = true
    }

    private func populateReview(from parsed: AIParsedInvoice, pendingId: Int?, images: [String]) {
        activePendingId = pendingId
        savedPreviewImages = images
        selectedSupplierId = parsed.supplier_id
        supplierName = parsed.supplier_name ?? ""
        supplierPhone = parsed.supplier_phone ?? ""
        invoiceDate = parsed.invoice_date ?? ""
        noteText = parsed.note ?? "Nhập hàng AI"
        paymentMethod = "Tiền mặt"
        userEditedPaid = false
        paperSubtotal = parsed.paper_subtotal ?? 0
        paperOldDebt = parsed.paper_old_debt ?? 0
        paperPaid = parsed.paper_paid ?? 0
        paperFinalDebt = parsed.paper_final_debt ?? 0
        filterMode = 0

        lines = (parsed.items ?? []).map { it in
            let isSameAttr = it.create_same_attr ?? false
            let isMatched = (it.matched_product_id != nil) && (it.create_new != true) && !isSameAttr
            let displayName = isMatched
                ? (it.matched_db_name ?? it.matched_name ?? it.name ?? it.raw_name ?? "")
                : (it.name ?? it.raw_name ?? "")
            let sku = isMatched ? (it.matched_code ?? it.sku_code ?? "") : (it.sku_code ?? it.raw_code ?? "")
            let imp = it.import_price ?? 0
            let rawSale = (it.sale_price ?? 0) > 0 ? (it.sale_price ?? 0) : (it.suggested_sale_price ?? it.old_sale_price ?? 0)
            let sale = rawSale > 0 ? rawSale : (imp > 0 ? max(1000, ((imp * 1.25) / 1000.0).rounded() * 1000.0) : 0)
            let attrN = (it.attr_name ?? it.new_attr_name ?? "LOẠI").trimmingCharacters(in: .whitespacesAndNewlines)
            let attrV = (it.attr_value ?? it.new_attr_value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let eus: [AIImportExtraUnitDraft] = (it.extra_units ?? []).map { eu in
                let mode = (eu.mode == "split" || eu.mode == "merge") ? eu.mode! : ((eu.conversion_value ?? 1) < 1 ? "split" : "merge")
                let fac: Double = (eu.factor ?? 0) > 0 ? eu.factor! : (mode == "split" && (eu.conversion_value ?? 0) > 0 ? (1.0 / eu.conversion_value!).rounded() : max(1, eu.conversion_value ?? 1))
                return AIImportExtraUnitDraft(
                    dbId: eu.id,
                    code: eu.code ?? "",
                    name: eu.name ?? "",
                    unitName: (eu.unit_name ?? "").isEmpty ? "Cái" : (eu.unit_name ?? "Cái"),
                    mode: mode,
                    factorText: NHFormat.qty(fac),
                    oldCostPrice: eu.old_cost_price ?? 0,
                    oldSalePrice: eu.old_sale_price ?? 0,
                    salePriceText: NHFormat.money(eu.sale_price ?? eu.old_sale_price ?? 0),
                    fromDb: (eu.from_db ?? false) || (eu.id != nil),
                    codeAuto: (eu.code ?? "").isEmpty,
                    nameAuto: (eu.name ?? "").isEmpty
                )
            }
            let rawNameStr = it.raw_name ?? displayName
            let rawCodeStr = it.raw_code ?? ""
            let rawUnitStr = it.unit ?? ""
            let extracted = AIUnitSpecParser.extractUnitAndConv(name: rawNameStr, fallbackUnit: rawUnitStr)
            let cleanedFallback = AIUnitSpecParser.cleanFallbackUnit(rawUnitStr)
            let resolvedUnit: String
            if !isMatched {
                resolvedUnit = extracted.unit ?? (cleanedFallback.isEmpty ? "Cái" : cleanedFallback)
            } else {
                resolvedUnit = rawUnitStr.isEmpty ? "Cái" : rawUnitStr
            }
            let initConvText = (extracted.factor ?? 0) > 1 ? NHFormat.qty(extracted.factor!) : ""
            return AIImportLineDraft(
                matchedProductId: isMatched ? it.matched_product_id : nil,
                matchedProductName: it.matched_db_name ?? it.matched_name ?? "",
                createNew: !isMatched,
                createSameAttr: isSameAttr,
                showAttrEditor: isSameAttr || !attrV.isEmpty,
                keepProductName: it.keep_product_name ?? true,
                attrName: attrN.isEmpty ? "LOẠI" : attrN,
                attrValue: attrV,
                refProductId: it.ref_product_id,
                refProductName: it.ref_base_name ?? "",
                rawName: rawNameStr,
                name: displayName,
                code: sku,
                unit: resolvedUnit,
                qtyText: NHFormat.qty(it.qty ?? 1),
                convText: initConvText,
                importPriceText: NHFormat.money(imp),
                salePriceText: NHFormat.money(sale),
                oldCostPrice: it.old_cost_price ?? 0,
                oldSalePrice: it.old_sale_price ?? 0,
                confidence: it.confidence ?? 0,
                memoryMatched: it.memory_matched ?? false,
                verified: it.verified ?? false,
                note: it.note ?? "",
                extraUnits: eus,
                rawCode: rawCodeStr,
                rawUnit: rawUnitStr,
                detectedInnerUnit: (extracted.factor ?? 0) > 1 ? extracted.innerUnit : nil
            )
        }
        let tot = lines.reduce(0) { $0 + $1.lineTotal }
        amountPaidText = NHFormat.money(parsed.paper_paid ?? tot)
        isReviewing = true
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func persistPendingDraft(silent: Bool) async {
        isSavingDraft = true
        defer { isSavingDraft = false }
        let itemsDicts: [[String: Any]] = lines.map { l in
            var d: [String: Any] = [
                "raw_name": l.rawName,
                "name": l.name,
                "sku_code": l.code,
                "unit": l.unit,
                "qty": l.qtyNum,
                "import_price": l.importPriceNum,
                "sale_price": l.salePriceNum,
                "old_cost_price": l.oldCostPrice,
                "old_sale_price": l.oldSalePrice,
                "confidence": l.confidence,
                "memory_matched": l.memoryMatched,
                "create_new": l.createNew || l.createSameAttr || l.matchedProductId == nil,
                "create_same_attr": l.createSameAttr,
                "new_attr_name": l.attrName,
                "new_attr_value": l.attrValue,
                "keep_product_name": l.keepProductName,
                "verified": l.verified,
                "note": l.note
            ]
            if let refId = l.refProductId {
                d["ref_product_id"] = refId
                d["ref_base_name"] = l.refProductName
            }
            if !l.extraUnits.isEmpty {
                d["extra_units"] = l.extraUnits.map { eu -> [String: Any] in
                    var ed: [String: Any] = [
                        "code": eu.code,
                        "name": eu.name,
                        "unit_name": eu.unitName,
                        "mode": eu.mode,
                        "factor": eu.factorNum,
                        "conversion_value": eu.conversionValue,
                        "sale_price": eu.salePriceNum,
                        "from_db": eu.fromDb
                    ]
                    if let dbId = eu.dbId { ed["id"] = dbId }
                    return ed
                }
            }
            if let mid = l.matchedProductId, !l.createNew, !l.createSameAttr {
                d["matched_product_id"] = mid
                d["matched_name"] = l.matchedProductName
            }
            return d
        }
        var draft: [String: Any] = [
            "supplier_name": supplierName.isEmpty ? "Toa nhập AI" : supplierName,
            "supplier_phone": supplierPhone,
            "invoice_date": invoiceDate,
            "note": noteText,
            "paper_subtotal": paperSubtotal > 0 ? paperSubtotal : subtotal,
            "paper_old_debt": paperOldDebt,
            "paper_paid": paperPaid,
            "paper_final_debt": paperFinalDebt,
            "amount_paid": currentPaidNum,
            "items": itemsDicts
        ]
        if let sid = selectedSupplierId {
            draft["supplier_id"] = sid
        }
        do {
            if let savedId = try await store.saveAIPendingDraft(pendingId: activePendingId, draft: draft, images: savedPreviewImages) {
                activePendingId = savedId
            }
            if !silent {
                let doneCnt = lines.filter(\.verified).count
                store.showToast("Đã lưu tiến độ duyệt (\(doneCnt)/\(lines.count) dòng)")
            }
        } catch {
            if !silent {
                store.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func confirmImport() async {
        guard !isConfirming else { return }
        let validLines = lines.filter { $0.qtyNum > 0 && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !validLines.isEmpty else {
            store.showToast("Vui lòng nhập ít nhất 1 dòng hàng hợp lệ", isError: true)
            return
        }
        isConfirming = true
        defer { isConfirming = false }

        let paidVal: Double
        if paymentMethod == "Ghi nợ" {
            paidVal = 0
        } else if userEditedPaid {
            paidVal = Double(amountPaidText.replacingOccurrences(of: ",", with: "")) ?? subtotal
        } else {
            paidVal = subtotal
        }

        let payload = AIConfirmImportPayload(
            pending_id: activePendingId,
            supplier_id: selectedSupplierId,
            supplier_name: supplierName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Nhà cung cấp lẻ" : supplierName.trimmingCharacters(in: .whitespacesAndNewlines),
            supplier_phone: supplierPhone.trimmingCharacters(in: .whitespacesAndNewlines),
            note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
            payment_method: paymentMethod,
            amount_paid: paidVal,
            items: validLines.map { l in
                AIConfirmItemPayload(
                    product_id: (l.createNew || l.createSameAttr) ? nil : l.matchedProductId,
                    create_new: l.createNew || l.createSameAttr || l.matchedProductId == nil,
                    create_same_attr: l.createSameAttr,
                    attr_name: l.attrName,
                    attr_value: l.attrValue,
                    ref_product_id: l.refProductId,
                    name: l.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    raw_name: l.rawName,
                    code: l.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                    unit: l.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Cái" : l.unit.trimmingCharacters(in: .whitespacesAndNewlines),
                    qty: l.qtyNum,
                    import_price: l.importPriceNum,
                    sale_price: l.salePriceNum,
                    keep_product_name: !l.createSameAttr && l.keepProductName,
                    note: l.note,
                    extra_units: l.extraUnits.isEmpty ? nil : l.extraUnits.map { eu in
                        AIExtraUnitPayload(
                            id: eu.dbId,
                            code: eu.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                            name: eu.name.trimmingCharacters(in: .whitespacesAndNewlines),
                            unit_name: eu.unitName.trimmingCharacters(in: .whitespacesAndNewlines),
                            mode: eu.mode,
                            factor: eu.factorNum,
                            conversion_value: eu.conversionValue,
                            sale_price: eu.salePriceNum
                        )
                    }
                )
            }
        )
        do {
            _ = try await store.confirmAIPurchaseImport(payload: payload)
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Product Match Picker for AI Import Review

private struct AIProductMatchPickerSheet: View {
    let onPicked: (Product) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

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
                        NHProductThumb(imageURL: p.image_url, size: 42, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(2)
                            Text("\(p.code) · Tồn: \(NHFormat.qty(p.stock_qty)) · Bán: \(NHFormat.money(p.sale_price))")
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "Tìm sản phẩm trong kho để khớp...")
            .navigationTitle("Chọn sản phẩm khớp kho")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
            }
        }
    }
}

// MARK: - AI Import Multi-Select Attribute Merge Sheet (with Existing Product Picker or Default Create New)

private struct AIMergeAttrDialogRequest: Identifiable {
    let id = UUID()
    let lines: [AIImportLineDraft]
}

private struct AIMergeLineUpdate {
    let lineId: UUID
    let baseName: String
    let unit: String
    let attrName: String
    let attrValue: String
    let refProductId: Int?
    let refProductName: String
    let code: String
    let importPriceText: String
    let salePriceText: String
}

private struct AIMergeRowDraft: Identifiable {
    let id: UUID
    let originalName: String
    var attrValue: String
    var code: String
    var importPriceText: String
    var salePriceText: String
}

private struct AIMergeAttributesSheet: View {
    let request: AIMergeAttrDialogRequest
    let onApply: ([AIMergeLineUpdate]) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedExistingProduct: Product? = nil
    @State private var showExistingProductPicker = false
    @State private var baseName: String = ""
    @State private var commonUnit: String = "Cái"
    @State private var attrName: String = "Phân loại"
    @State private var skuPrefix: String = ""
    @State private var rows: [AIMergeRowDraft] = []

    private let quickAttrNames = ["Phân loại", "Kích cỡ", "Màu sắc", "Quy cách", "Công suất"]
    private let quickUnits = ["Cái", "Hộp", "Mét", "Cuộn", "Bộ", "Cây", "Kg"]

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // 1. Existing Product Selection vs Default Create New
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Gộp vào hàng có sẵn hay Tạo mới")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Spacer()
                            Text(selectedExistingProduct == nil ? "Mặc định: Tạo mới" : "Theo hàng có sẵn")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(selectedExistingProduct == nil ? t.accent : t.success)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(selectedExistingProduct == nil ? t.accentSoft : t.successSoft)
                                .clipShape(Capsule())
                        }

                        if let existing = selectedExistingProduct {
                            HStack(spacing: 10) {
                                NHProductThumb(imageURL: existing.image_url, size: 42, cornerRadius: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(existing.name)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundColor(t.ink)
                                    Text("SKU gốc: \(existing.code) · Kế thừa nhóm/ảnh/vị trí")
                                        .font(.caption2)
                                        .foregroundColor(t.muted)
                                }
                                Spacer()
                                Button("Tạo mới") {
                                    selectedExistingProduct = nil
                                }
                                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                            }
                            .padding(10)
                            .background(t.successSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            showExistingProductPicker = true
                        } label: {
                            Label(selectedExistingProduct == nil ? "Chọn hàng đã có sẵn trong kho" : "Đổi hàng có sẵn khác", systemImage: "shippingbox.fill")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // 2. Common Name, Attribute Name & Optional SKU Prefix
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tên hàng hóa chung *")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            TextField("VD: Ống nhựa PVC Bình Minh", text: $baseName)
                                .padding(10)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }

                        // Đơn Vị Tính chung trên vùng thông tin chung
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Đơn Vị Tính (ĐVT)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            TextField("Cái, Hộp, Mét...", text: $commonUnit)
                                .padding(10)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickUnits, id: \.self) { u in
                                        Button(u) { commonUnit = u }
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(commonUnit == u ? .white : t.ink)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(commonUnit == u ? t.accent : t.surface2)
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Tên phân loại / thuộc tính")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            TextField("Phân loại", text: $attrName)
                                .padding(10)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(quickAttrNames, id: \.self) { label in
                                        Button(label) { attrName = label }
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

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tiền tố SKU chung (tùy chọn)")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(t.muted)
                            HStack(spacing: 8) {
                                TextField("VD: ONGPVC", text: $skuPrefix)
                                    .textInputAutocapitalization(.characters)
                                    .padding(9)
                                    .background(t.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                Button {
                                    autoFillSKUs()
                                } label: {
                                    Label("Đánh SKU", systemImage: "wand.and.stars")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                                .disabled(skuPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }
                    .padding(14)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))

                    // 3. Individual Merged Rows
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Chi tiết \(rows.count) phân loại")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)

                        ForEach($rows) { $row in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(row.originalName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.muted)
                                    .lineLimit(2)

                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(attrName.isEmpty ? "Thuộc tính *" : "\(attrName) *")
                                            .font(.caption2).foregroundColor(t.muted)
                                        TextField("VD: Phi 21", text: $row.attrValue)
                                            .font(.subheadline.weight(.bold))
                                            .padding(8)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("SKU (trống = tự tạo)")
                                            .font(.caption2).foregroundColor(t.muted)
                                        TextField("Tự tạo", text: $row.code)
                                            .textInputAutocapitalization(.characters)
                                            .font(.subheadline.weight(.bold))
                                            .padding(8)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }

                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Giá nhập")
                                            .font(.caption2).foregroundColor(t.muted)
                                        TextField("0", text: $row.importPriceText)
                                            .keyboardType(.numberPad)
                                            .font(.caption.weight(.bold))
                                            .padding(7)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .moneyInputFormat($row.importPriceText)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Giá bán")
                                            .font(.caption2).foregroundColor(t.muted)
                                        TextField("0", text: $row.salePriceText)
                                            .keyboardType(.numberPad)
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(t.accent)
                                            .padding(7)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .moneyInputFormat($row.salePriceText)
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
                        applyMerge()
                    } label: {
                        Label("Xác nhận gộp \(rows.count) sản phẩm", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rows.isEmpty)
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Gộp hàng cùng thuộc tính")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
            }
            .onAppear {
                if rows.isEmpty { seedFromRequest() }
            }
            .sheet(isPresented: $showExistingProductPicker) {
                AIProductMatchPickerSheet { picked in
                    selectedExistingProduct = picked
                    baseName = picked.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    commonUnit = picked.unitDisplay
                    if let firstAttr = picked.realAttributes.first?.name, !firstAttr.isEmpty {
                        attrName = firstAttr
                    }
                    extractAttrValues(usingBase: baseName)
                }
            }
        }
    }

    private func seedFromRequest() {
        let names = request.lines.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        let common = longestCommonWordPrefix(names)
        baseName = common.isEmpty ? (names.first ?? "") : common
        if let firstU = request.lines.first?.unit, !firstU.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commonUnit = firstU
        }
        rows = request.lines.enumerated().map { idx, l in
            var val = l.attrValue
            if val.isEmpty {
                let n = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !baseName.isEmpty && n.lowercased().hasPrefix(baseName.lowercased()) {
                    val = String(n.dropFirst(baseName.count)).trimmingCharacters(in: CharacterSet(charactersIn: " -–/()"))
                }
                if val.isEmpty { val = "Loại \(idx + 1)" }
            }
            return AIMergeRowDraft(
                id: l.id,
                originalName: l.name,
                attrValue: val,
                code: l.code,
                importPriceText: l.importPriceText,
                salePriceText: l.salePriceText
            )
        }
    }

    private func extractAttrValues(usingBase b: String) {
        let cleanB = b.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanB.isEmpty else { return }
        for i in rows.indices {
            let orig = rows[i].originalName.trimmingCharacters(in: .whitespacesAndNewlines)
            if orig.lowercased().hasPrefix(cleanB.lowercased()) {
                let diff = String(orig.dropFirst(cleanB.count)).trimmingCharacters(in: CharacterSet(charactersIn: " -–/()"))
                if !diff.isEmpty {
                    rows[i].attrValue = diff
                }
            }
        }
    }

    private func autoFillSKUs() {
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

    private func applyMerge() {
        let cleanBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUnit = commonUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Cái" : commonUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAttrName = attrName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Phân loại" : attrName.trimmingCharacters(in: .whitespacesAndNewlines)
        let updates: [AIMergeLineUpdate] = rows.enumerated().map { idx, r in
            let cleanVal = r.attrValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return AIMergeLineUpdate(
                lineId: r.id,
                baseName: cleanBase,
                unit: cleanUnit,
                attrName: cleanAttrName,
                attrValue: cleanVal.isEmpty ? "Loại \(idx + 1)" : cleanVal,
                refProductId: selectedExistingProduct?.id,
                refProductName: selectedExistingProduct?.name ?? "",
                code: r.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                importPriceText: r.importPriceText,
                salePriceText: r.salePriceText
            )
        }
        onApply(updates)
        dismiss()
    }

    private func longestCommonWordPrefix(_ strings: [String]) -> String {
        guard strings.count >= 2 else { return strings.first ?? "" }
        let lists = strings.map { $0.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
        guard let first = lists.first else { return "" }
        var out: [String] = []
        for i in 0..<first.count {
            let w = first[i]
            if lists.allSatisfy({ $0.count > i && $0[i].lowercased() == w.lowercased() }) {
                out.append(w)
            } else { break }
        }
        return out.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–/"))
    }
}
