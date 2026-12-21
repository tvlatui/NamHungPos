import SwiftUI
import Speech
import AVFoundation

// MARK: - Voice Sale Models

struct VoiceSaleCandidate: Codable, Identifiable, Hashable {
    let id: Int
    let code: String?
    let name: String?
    let base_unit: String?
    let sale_price: Double?
    let stock_qty: Double?
}

struct VoiceSaleParsedItem: Codable, Identifiable, Hashable {
    var id = UUID()
    let raw_phrase: String
    let phrase_norm: String?
    var product_id: Int?
    var code: String?
    var name: String
    var unit: String?
    var qty: Double
    var unit_price: Double
    var stock_qty: Double?
    var confidence: Double?
    var memory_matched: Bool?
    let candidates: [VoiceSaleCandidate]?

    enum CodingKeys: String, CodingKey {
        case raw_phrase, phrase_norm, product_id, code, name, unit, qty, unit_price, stock_qty, confidence, memory_matched, candidates
    }
}

struct VoiceSaleParseResponse: Codable {
    let ok: Bool?
    let raw_text: String?
    let items: [VoiceSaleParsedItem]?
}

struct VoiceSaleParkResponse: Codable {
    let ok: Bool?
    let rev: Int?
    let tab_id: Int64?
    let tab_name: String?
    let item_count: Int?
}

// MARK: - Native Speech Recognizer Helper (vi-VN)

@MainActor
final class VoiceSaleSpeechController: ObservableObject {
    @Published var isListening = false
    @Published var errorMessage: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var prefixText = ""

    func toggle(currentText: String, onTranscript: @escaping (String) -> Void) {
        if isListening {
            stop()
            return
        }
        start(prefix: currentText, onTranscript: onTranscript)
    }

    func stop() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
    }

    private func start(prefix: String, onTranscript: @escaping (String) -> Void) {
        errorMessage = nil
        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                guard let self else { return }
                guard authStatus == .authorized else {
                    self.errorMessage = "Chưa cấp quyền nhận diện giọng nói"
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard granted else {
                            self.errorMessage = "Chưa cấp quyền micro"
                            return
                        }
                        self.beginSession(prefix: prefix, onTranscript: onTranscript)
                    }
                }
            }
        }
    }

    private func beginSession(prefix: String, onTranscript: @escaping (String) -> Void) {
        stop()
        prefixText = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Nhận diện giọng nói tạm thời không sẵn sàng"
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            recognitionRequest = req

            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true

            recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, err in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let result {
                        let spoken = result.bestTranscription.formattedString
                        let combined = self.prefixText.isEmpty ? spoken : "\(self.prefixText), \(spoken)"
                        onTranscript(combined)
                    }
                    if err != nil || (result?.isFinal == true) {
                        self.stop()
                    }
                }
            }
        } catch {
            stop()
            errorMessage = "Không thể bật micro: \(error.localizedDescription)"
        }
    }
}

// MARK: - Voice Sale Sheet (Syncs straight to Web POS tabs via pos_drafts SSE)

struct VoiceSaleSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var speech = VoiceSaleSpeechController()
    @State private var spokenText: String = ""
    @State private var items: [VoiceSaleParsedItem] = []
    @State private var isParsing = false
    @State private var isParking = false
    @State private var swappingIndex: Int? = nil

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 12) {
                        // Input card
                        VStack(alignment: .leading, spacing: 10) {
                            TextEditor(text: $spokenText)
                                .frame(minHeight: 74, maxHeight: 120)
                                .padding(6)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    Group {
                                        if spokenText.isEmpty {
                                            Text("5 cái van 21, 2 cuộn băng keo điện")
                                                .font(.subheadline)
                                                .foregroundColor(t.muted)
                                                .padding(.leading, 12)
                                                .padding(.top, 14)
                                                .allowsHitTesting(false)
                                        }
                                    },
                                    alignment: .topLeading
                                )

                            if let err = speech.errorMessage {
                                Text(err)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.danger)
                            }

                            HStack(spacing: 8) {
                                Button {
                                    speech.toggle(currentText: spokenText) { updated in
                                        spokenText = updated
                                    }
                                    Haptics.light()
                                } label: {
                                    Label(speech.isListening ? "Dừng" : "Thu âm", systemImage: speech.isListening ? "stop.fill" : "mic.fill")
                                }
                                .buttonStyle(NHActionButtonStyle(role: speech.isListening ? .danger : .secondary, theme: t, compact: true, fullWidth: true))

                                Button {
                                    Task { await parseVoice() }
                                } label: {
                                    if isParsing {
                                        ProgressView().tint(.white)
                                    } else {
                                        Text("Tách đơn")
                                    }
                                }
                                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                                .disabled(isParsing || spokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(12)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))

                        // Parsed items
                        ForEach(Array(items.indices), id: \.self) { idx in
                            let item = items[idx]
                            let isMem = item.memory_matched == true
                            let badgeText = isMem ? "Đã nhớ" : "\(Int((item.confidence ?? 0).rounded()))%"
                            let badgeColor: Color = isMem ? t.success : t.accent

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 6) {
                                    Text(badgeText)
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundColor(badgeColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(badgeColor.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 5))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(t.ink)
                                        Text("Đọc: \(item.raw_phrase)\(item.code.map { $0.isEmpty ? "" : " · \($0)" } ?? "")")
                                            .font(.caption)
                                            .foregroundColor(t.muted)
                                    }
                                    Spacer()
                                    Button("Đổi") {
                                        swappingIndex = idx
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.accent)
                                    .buttonStyle(.plain)

                                    Button {
                                        items.remove(at: idx)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 14))
                                            .foregroundColor(t.danger)
                                    }
                                    .buttonStyle(.plain)
                                }

                                HStack(spacing: 8) {
                                    HStack(spacing: 4) {
                                        Text("SL").font(.caption2).foregroundColor(t.muted)
                                        TextField("1", value: $items[idx].qty, format: .number)
                                            .keyboardType(.decimalPad)
                                            .font(.caption.weight(.bold))
                                            .frame(width: 54)
                                            .padding(6)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    HStack(spacing: 4) {
                                        Text("Giá").font(.caption2).foregroundColor(t.muted)
                                        TextField("0", value: $items[idx].unit_price, format: .number)
                                            .keyboardType(.numberPad)
                                            .font(.caption.weight(.bold))
                                            .frame(width: 92)
                                            .padding(6)
                                            .background(t.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    Spacer()
                                    Text(NHFormat.money((item.qty * item.unit_price).rounded()))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundColor(t.ink)
                                        .monospacedDigit()
                                }
                            }
                            .padding(12)
                            .background(t.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
                        }
                    }
                    .padding(14)
                }

                // Bottom actions
                VStack(spacing: 0) {
                    Divider().overlay(t.line)
                    HStack(spacing: 8) {
                        Button {
                            addToLocalCart()
                        } label: {
                            Text("Đưa vào giỏ")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                        .disabled(validItems.isEmpty)

                        Button {
                            Task { await parkToWebPOS() }
                        } label: {
                            if isParking {
                                ProgressView().tint(.white)
                            } else {
                                Text("Treo lên POS")
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                        .disabled(isParking || validItems.isEmpty)
                    }
                    .padding(12)
                    .background(t.surface)
                }
            }
            .background(t.bg)
            .navigationTitle("Bán hàng giọng nói")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        speech.stop()
                        dismiss()
                    }
                }
            }
            .onDisappear { speech.stop() }
            .sheet(isPresented: Binding(
                get: { swappingIndex != nil },
                set: { if !$0 { swappingIndex = nil } }
            )) {
                VoiceSaleProductPickerSheet { prod in
                    if let idx = swappingIndex, items.indices.contains(idx) {
                        items[idx].product_id = prod.id
                        items[idx].code = prod.code
                        items[idx].name = prod.displayName
                        items[idx].unit = prod.unitDisplay
                        items[idx].unit_price = prod.sale_price
                        items[idx].stock_qty = prod.stock_qty
                        items[idx].confidence = 100
                        items[idx].memory_matched = true
                        let phrase = items[idx].raw_phrase
                        let unit = prod.unitDisplay
                        Task { await learnAlias(phrase: phrase, productId: prod.id, unit: unit) }
                    }
                    swappingIndex = nil
                }
            }
        }
    }

    private var validItems: [VoiceSaleParsedItem] {
        items.filter { ($0.product_id ?? 0) > 0 && $0.qty > 0 }
    }

    private func parseVoice() async {
        speech.stop()
        let clean = spokenText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isParsing = true
        defer { isParsing = false }
        do {
            let body: [String: Any] = ["text": clean]
            let data = try JSONSerialization.data(withJSONObject: body)
            let res: VoiceSaleParseResponse = try await APIClient.shared.request("/api/voice-sale/parse", method: "POST", rawBody: data)
            items = res.items ?? []
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func learnAlias(phrase: String, productId: Int, unit: String) async {
        let body: [String: Any] = ["phrase": phrase, "product_id": productId, "unit": unit]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        struct OkRes: Codable { let ok: Bool? }
        _ = try? await APIClient.shared.request("/api/voice-sale/learn", method: "POST", rawBody: data) as OkRes
        store.showToast("Đã ghi nhớ \"\(phrase)\"")
    }

    private func addToLocalCart() {
        var added = 0
        for item in validItems {
            if let pid = item.product_id, let prod = store.products.first(where: { $0.id == pid }) {
                store.addProductToCart(prod, qty: item.qty)
                added += 1
            }
        }
        store.showToast("Đã thêm \(added) món vào giỏ")
        dismiss()
    }

    private func parkToWebPOS() async {
        isParking = true
        defer { isParking = false }
        let itemsPayload: [[String: Any]] = validItems.map { it in
            [
                "product_id": it.product_id ?? 0,
                "code": it.code ?? "",
                "name": it.name,
                "unit": it.unit ?? "Cái",
                "qty": it.qty,
                "unit_price": it.unit_price,
                "raw_phrase": it.raw_phrase,
                "confidence": it.confidence ?? 0,
                "memory_matched": it.memory_matched ?? false
            ]
        }
        let body: [String: Any] = [
            "raw_text": spokenText.trimmingCharacters(in: .whitespacesAndNewlines),
            "items": itemsPayload
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: body)
            let res: VoiceSaleParkResponse = try await APIClient.shared.request("/api/voice-sale/park-to-pos", method: "POST", rawBody: data)
            Haptics.success()
            store.showToast("Đã treo tab \(res.tab_name ?? "Giọng nói") lên POS")
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct VoiceSaleProductPickerSheet: View {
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
            if res.count >= 50 { break }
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        Text("\(p.code) · \(NHFormat.money(p.sale_price)) · Tồn \(NHFormat.qty(p.stock_qty))")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $searchText, prompt: "Tìm sản phẩm")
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
