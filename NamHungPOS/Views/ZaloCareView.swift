import SwiftUI
import UIKit

// MARK: - Zalo Hub API Models

struct ZaloStateResponse: Codable {
    let ok: Bool?
    let browser: ZaloBrowserInfo?
    let config: ZaloConfig?
    let queue: [ZaloQueueItem]?
    let tasks: [ZaloTaskItem]?
    let logs: [ZaloLogItem]?
    let error: String?
}

struct ZaloBrowserInfo: Codable {
    let status: String?
    let detail: String?
}

struct ZaloConfig: Codable {
    var features: [String: Bool]?
    var rules: ZaloRules?
    var customerZaloMap: [ZaloCareCustomer]?
    var testTargetChat: String?
}

struct ZaloRules: Codable {
    var orderTargetChat: String?
    var orderSendImage: Bool?
    var orderSendTextWithImage: Bool?
    var orderCustomerMessage: String?
    var returnCustomerMessage: String?
    var debtPaymentCustomerMessage: String?
    var orderSendToCustomer: Bool?
    var orderMinAmount: Double?
    var dailyReportTime: String?
    var dailyReportTargetChat: String?
    var reportIncludeRevenue: Bool?
    var reportIncludePayment: Bool?
    var reportIncludeDebt: Bool?
    var reportIncludeCashbook: Bool?
    var tingtingTargetChat: String?
    var tingtingCutoffTime: String?
    var tingtingSendZeroReport: Bool?
    var tingtingToken: String?
    var importTargetChat: String?
    var importOnlyWhenPriceChanged: Bool?
    var lowStockTargetChat: String?
    var lowStockThreshold: Double?
}

struct ZaloCareCustomer: Codable, Identifiable, Equatable {
    var id: String { "\(customer_id ?? 0)_\(customer_name ?? "")" }
    var customer_id: Int?
    var customer_code: String?
    var customer_name: String?
    var phone: String?
    var debt: Double?
    var zalo_target: String?
    var zalo_name: String?
    var enabled: Bool?
    var auto_send: Bool?

    var isActive: Bool {
        enabled ?? auto_send ?? false
    }

    var resolvedTarget: String {
        let t = (zalo_target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let n = (zalo_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { return n }
        return (phone ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ZaloQueueItem: Codable, Identifiable {
    let id: String
    let source: String?
    let target: String?
    let actualTarget: String?
    let text: String?
    let rawText: String?
    let imageFile: String?
    let hasImage: Bool?
    let status: String?
    let note: String?
    let createdAt: String?
    let sentAt: String?
    let error: String?
}

struct ZaloTaskMatchedItem: Codable, Identifiable {
    var id: String { "\(product_id ?? 0)_\(code ?? "")_\(raw_name ?? "")" }
    let product_id: Int?
    let code: String?
    let name: String?
    let raw_name: String?
    let qty: Double?
    let unit: String?
    let sale_price: Double?
    let matched: Bool?
}

struct ZaloTaskItem: Codable, Identifiable {
    let id: String
    let chatName: String?
    let category: String?
    let summary: String?
    let suggestedReply: String?
    let status: String?
    let createdAt: String?
    let items: [ZaloTaskMatchedItem]?
}

struct ZaloLogItem: Codable, Identifiable {
    var id: String { "\(at ?? "")_\(title ?? "")_\(detail ?? "")" }
    let at: String?
    let level: String?
    let title: String?
    let detail: String?
}

struct ZaloConversationItem: Codable, Identifiable {
    var id: String { name }
    let name: String
    let preview: String?
}

struct ZaloConversationsResponse: Codable {
    let ok: Bool?
    let conversations: [ZaloConversationItem]?
    let error: String?
}

struct ZaloCustomerCareStatus: Codable {
    let ok: Bool?
    let inCare: Bool?
    let target: String?
    let autoSendActive: Bool?
    let autoSendInvoice: Bool?
    let autoSendReturn: Bool?
    let autoSendDebtPayment: Bool?
    let quickSendEnabled: Bool?
}

struct TingTingStatusResponse: Codable {
    let ok: Bool?
    let todayStr: String?
    let dateStr: String?
    let summarySent: Bool?
    let stats: TingTingStats?
    let transactions: [TingTingTx]?
    let heartbeat: TingTingHeartbeat?
    let priorPending: [TingTingPriorDay]?
}

struct TingTingStats: Codable {
    let count: Int?
    let total: Double?
    let beforeCount: Int?
    let beforeTotal: Double?
    let afterCount: Int?
    let afterTotal: Double?
}

struct TingTingTx: Codable, Identifiable {
    let id: String
    let timeStr: String?
    let amount: Double?
    let phase: String?
    let content: String?
}

struct TingTingHeartbeat: Codable {
    let online: Bool?
    let device: String?
    let at: String?
}

struct TingTingPriorDay: Codable, Identifiable {
    var id: String { dateStr }
    let dateStr: String
    let count: Int?
    let total: Double?
}

// MARK: - Main Native Zalo CSKH Control Panel

struct ZaloCareView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int = 0 // 0: Khách hàng, 1: Báo cáo, 2: Cảnh báo, 3: Nhật ký
    @State private var logSubTab: Int = 0 // 0: Hàng đợi, 1: Tác vụ AI, 2: Thao tác

    @State private var isLoading: Bool = false
    @State private var isSaving: Bool = false
    @State private var loadError: String? = nil

    @State private var browserStatus: String = "starting"
    @State private var browserDetail: String = ""
    @State private var features: [String: Bool] = [:]
    @State private var rules: [String: Any] = [:]
    @State private var careList: [ZaloCareCustomer] = []
    @State private var targetDrafts: [String: String] = [:]
    @State private var queue: [ZaloQueueItem] = []
    @State private var tasks: [ZaloTaskItem] = []
    @State private var logs: [ZaloLogItem] = []
    @State private var scannedConvs: [String] = []
    @State private var taskReplyDrafts: [String: String] = [:]

    // Customer search & filters
    @State private var posCustSearch: String = ""
    @State private var careSearch: String = ""
    @State private var careFilter: String = "all" // all | active | inactive | missing
    @State private var queueFilter: String = "all" // all | action | sent

    // Editable templates & rules drafts
    @State private var msgInvoice: String = ""
    @State private var msgReturn: String = ""
    @State private var msgDebt: String = ""
    @State private var orderTargetChat: String = ""
    @State private var orderMinAmountText: String = "0"
    @State private var dailyReportTargetChat: String = ""
    @State private var dailyReportTime: String = "20:00"
    @State private var tingtingTargetChat: String = ""
    @State private var tingtingCutoffTime: String = "18:00"
    @State private var tingtingToken: String = ""
    @State private var importTargetChat: String = ""
    @State private var lowStockTargetChat: String = ""
    @State private var lowStockThresholdText: String = "5"

    // TingTing state
    @State private var tingting: TingTingStatusResponse? = nil
    @State private var tingtingDate: Date = Date()
    @State private var tingtingPreview: String = ""

    // Quick alert composer
    @State private var alertTarget: String = ""
    @State private var alertMessage: String = ""

    // Modals
    @State private var showZaloWebSheet: Bool = false
    @State private var confirmRestartBrowser: Bool = false
    @State private var previewImageItem: ZaloQueueItem? = nil

    private var pendingQueueCount: Int {
        queue.filter { $0.status == "pending_approval" || $0.status == "failed" }.count
    }

    private var sentQueueCount: Int {
        queue.filter { $0.status == "sent" }.count
    }

    private var activeCareCount: Int {
        careList.filter(\.isActive).count
    }

    private var missingTargetCareCount: Int {
        careList.filter { $0.resolvedTarget.isEmpty }.count
    }

    private var isLoggedIn: Bool {
        browserStatus == "logged_in"
    }

    private var statusLabel: String {
        switch browserStatus {
        case "logged_in": return "Online"
        case "qr_required": return "Cần QR"
        case "error": return "Lỗi"
        default: return "Đang nối"
        }
    }

    private var isStaff: Bool { store.isStaffMode }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                statusAndToolbar(t)

                Divider().overlay(t.line)

                Picker("Mục", selection: $tab) {
                    Text("Khách").tag(0)
                    Text("Báo cáo").tag(1)
                    Text("Cảnh báo").tag(2)
                    Text(pendingQueueCount > 0 ? "Nhật ký · \(pendingQueueCount)" : "Nhật ký").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if isStaff {
                    staffLockedBanner(t)
                }

                if let err = loadError, careList.isEmpty && queue.isEmpty && logs.isEmpty {
                    errorState(err, t: t)
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            switch tab {
                            case 0: customersTab(t)
                            case 1: reportsTab(t)
                            case 2: alertsTab(t)
                            default: logsTab(t)
                            }
                        }
                        .padding(12)
                        .padding(.bottom, 20)
                    }
                    .refreshable {
                        await loadAll(silent: false)
                    }
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle("CSKH Zalo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("✕") { dismiss() }
                        .font(.body.weight(.bold))
                        .foregroundColor(t.ink)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadAll(silent: false) }
                    } label: {
                        if isLoading || isSaving {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundColor(t.accent)
                        }
                    }
                }
            }
            .task {
                await loadAll(silent: false)
            }
            .task(id: tab) {
                guard tab == 3 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    if Task.isCancelled { break }
                    await loadAll(silent: true)
                }
            }
            .sheet(isPresented: $showZaloWebSheet) {
                WebSheetView(destination: WebRouteDestination(title: "Zalo Web", path: "https://zalo.namhung.site"))
            }
            .sheet(item: $previewImageItem) { q in
                ZaloQueueImageSheet(item: q)
            }
            .alert("Khởi động lại Zalo Web?", isPresented: $confirmRestartBrowser) {
                Button("Hủy", role: .cancel) {}
                Button("Khởi động lại", role: .destructive) {
                    Task { await runSimplePost("/api/zalo-hub/proxy/api/browser/restart", successMsg: "Đang khởi động lại Zalo Web") }
                }
            }
        }
    }

    // MARK: - Top Status & Control Strip

    private func statusAndToolbar(_ t: NHThemeId) -> some View {
        let dotColor: Color = isLoggedIn ? t.success : (browserStatus == "qr_required" || browserStatus == "error" ? t.danger : t.warning)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 9, height: 9)
                    Text(statusLabel)
                        .font(.caption.weight(.bold))
                        .foregroundColor(dotColor)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(dotColor.opacity(0.12))
                .clipShape(Capsule())

                if !browserDetail.isEmpty {
                    Text(browserDetail)
                        .font(.caption)
                        .foregroundColor(t.muted)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(careList.filter(\.isActive).count)/\(careList.count) KH")
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.ink)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                kpiPill(
                    title: "Đang bật",
                    value: "\(activeCareCount)/\(careList.count)",
                    color: t.info,
                    t: t
                ) {
                    tab = 0
                    careFilter = "active"
                }
                kpiPill(
                    title: "Cần xử lý",
                    value: "\(pendingQueueCount)",
                    color: pendingQueueCount > 0 ? t.danger : t.muted,
                    t: t
                ) {
                    tab = 3
                    logSubTab = 0
                    queueFilter = "action"
                }
                kpiPill(
                    title: "Đã gửi",
                    value: "\(sentQueueCount)",
                    color: t.success,
                    t: t
                ) {
                    tab = 3
                    logSubTab = 0
                    queueFilter = "sent"
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    toolbarChip("Kiểm tra", t: t) {
                        Task { await checkBrowserStatus() }
                    }
                    toolbarChip("Quét chat", t: t) {
                        Task { await scanConversations() }
                    }
                    toolbarChip("Mở Zalo Web", accent: true, t: t) {
                        showZaloWebSheet = true
                    }
                    toolbarChip("Khởi động lại", danger: true, t: t) {
                        confirmRestartBrowser = true
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(t.surface)
    }

    private func kpiPill(title: String, value: String, color: Color, t: NHThemeId, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(t.muted)
                Text(value)
                    .font(.subheadline.weight(.heavy))
                    .foregroundColor(color)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(t.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private func toolbarChip(_ title: String, accent: Bool = false, danger: Bool = false, t: NHThemeId, action: @escaping () -> Void) -> some View {
        let fg: Color = danger ? t.danger : (accent ? .white : t.ink)
        let bg: Color = danger ? t.dangerSoft : (accent ? t.accent : t.surface2)
        return Button {
            Haptics.light()
            action()
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundColor(fg)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(bg)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isStaff && danger)
    }

    private func staffLockedBanner(_ t: NHThemeId) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundColor(t.warning)
            Text("Chế độ xem Nhân viên")
                .font(.caption.weight(.bold))
                .foregroundColor(t.ink)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(t.warning.opacity(0.14))
    }

    private func errorState(_ msg: String, t: NHThemeId) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundColor(t.danger)
            Text(msg)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(t.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("Thử lại") {
                Task { await loadAll(silent: false) }
            }
            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
            Spacer()
        }
    }

    // MARK: - Tab 0: Khách hàng CSKH & Tự động gửi

    private var filteredCareList: [ZaloCareCustomer] {
        let q = careSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = q.isEmpty ? [] : NHFormat.searchTokens(from: q)
        return careList.filter { item in
            switch careFilter {
            case "active":
                if !item.isActive { return false }
            case "inactive":
                if item.isActive { return false }
            case "missing":
                if !item.resolvedTarget.isEmpty { return false }
            default:
                break
            }
            if !tokens.isEmpty {
                let hay = NHFormat.normalizeVN("\(item.customer_name ?? "") \(item.customer_code ?? "") \(item.phone ?? "") \(item.resolvedTarget)")
                if !NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens) {
                    return false
                }
            }
            return true
        }
    }

    private func cleanVnPhone(_ raw: String) -> String {
        var digits = raw.filter(\.isNumber)
        if digits.hasPrefix("84") && digits.count >= 11 && digits.count <= 12 {
            digits = "0" + digits.dropFirst(2)
        }
        if digits.hasPrefix("0") && digits.count >= 9 && digits.count <= 11 {
            return digits
        }
        return ""
    }

    private func careIndex(for item: ZaloCareCustomer) -> Int? {
        if let cid = item.customer_id, cid > 0,
           let idx = careList.firstIndex(where: { $0.customer_id == cid }) {
            return idx
        }
        return careList.firstIndex(where: { $0.id == item.id })
    }

    private func careFilterChip(_ label: String, key: String, count: Int, t: NHThemeId) -> some View {
        let active = careFilter == key
        return Button {
            Haptics.light()
            careFilter = key
        } label: {
            Text("\(label) · \(count)")
                .font(.caption2.weight(.bold))
                .foregroundColor(active ? .white : t.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? t.accent : t.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var posCustomerMatches: [Customer] {
        let q = posCustSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let existingIds = Set(careList.compactMap(\.customer_id))
        let tokens = NHFormat.searchTokens(from: q)
        return store.customers.filter { c in
            guard !existingIds.contains(c.id) else { return false }
            guard let hay = store.customerSearchIndex[c.id] else { return false }
            return NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens)
        }.prefix(8).map { $0 }
    }

    private func customersTab(_ t: NHThemeId) -> some View {
        VStack(spacing: 12) {
            // 1. Add customer from POS
            sectionCard("Thêm khách hàng POS", t: t) {
                HStack(spacing: 8) {
                    TextField("Tìm tên hoặc SĐT khách POS", text: $posCustSearch)
                        .font(.subheadline)
                        .foregroundColor(t.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    if !posCustSearch.isEmpty {
                        Button("✕") { posCustSearch = "" }
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.muted)
                    }
                }

                if !posCustSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if posCustomerMatches.isEmpty {
                        Text("Không tìm thấy khách phù hợp")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .padding(.top, 4)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(posCustomerMatches) { cust in
                                Button {
                                    Task { await addCareCustomer(cust) }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(cust.name)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundColor(t.ink)
                                            Text([cust.code, cust.phone ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption)
                                                .foregroundColor(t.muted)
                                        }
                                        Spacer()
                                        Text("Thêm")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(t.accent)
                                            .clipShape(Capsule())
                                    }
                                    .padding(.vertical, 8)
                                }
                                .buttonStyle(.plain)
                                .disabled(isStaff)
                                Divider().overlay(t.line)
                            }
                        }
                    }
                }
            }

            // 2. Care List
            sectionCard("Danh sách chăm sóc · \(careList.count)", t: t) {
                if !careList.isEmpty {
                    HStack(spacing: 8) {
                        TextField("Lọc danh sách chăm sóc", text: $careSearch)
                            .font(.caption)
                            .foregroundColor(t.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        if !careSearch.isEmpty {
                            Button("✕") { careSearch = "" }
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.muted)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            careFilterChip("Tất cả", key: "all", count: careList.count, t: t)
                            careFilterChip("Đang bật", key: "active", count: activeCareCount, t: t)
                            careFilterChip("Đang tắt", key: "inactive", count: careList.count - activeCareCount, t: t)
                            if missingTargetCareCount > 0 {
                                careFilterChip("Thiếu Zalo", key: "missing", count: missingTargetCareCount, t: t)
                            }
                        }
                    }
                }

                let visibleCare = filteredCareList
                if visibleCare.isEmpty {
                    Text(careList.isEmpty ? "Chưa có khách hàng nào" : "Không có khách phù hợp")
                        .font(.caption)
                        .foregroundColor(t.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 10)
                } else {
                    VStack(spacing: 10) {
                        ForEach(visibleCare) { item in
                            if let idx = careIndex(for: item) {
                                careCustomerRow(idx: idx, item: item, t: t)
                                if item.id != visibleCare.last?.id {
                                    Divider().overlay(t.line)
                                }
                            }
                        }
                    }
                }
            }

            // 3. Auto-send feature toggles
            sectionCard("Tự động gửi khách hàng", t: t) {
                featureToggleRow("Hoàn thành hóa đơn", key: "autoSendCompletedOrder", alsoOrderSendToCustomer: true, t: t)
                Divider().overlay(t.line)
                featureToggleRow("Sửa hóa đơn", key: "autoSendEditedOrder", alsoOrderSendToCustomer: true, t: t)
                Divider().overlay(t.line)
                featureToggleRow("Trả hàng & đổi trả", key: "autoSendReturn", t: t)
                Divider().overlay(t.line)
                featureToggleRow("Phiếu thu nợ", key: "autoSendDebtPayment", t: t)
                Divider().overlay(t.line)
                ruleToggleRow("Gửi dạng ảnh phiếu", key: "orderSendImage", defaultVal: true, t: t)
                Divider().overlay(t.line)
                featureToggleRow("Nút Gửi Zalo trên POS", key: "posQuickSendButton", t: t)
                Divider().overlay(t.line)
                HStack(spacing: 8) {
                    Button("Thử trả hàng") {
                        Task { await runSimplePost("/api/zalo-hub/proxy/api/test/latest-return", successMsg: "Đã xếp hàng phiếu trả mới nhất") }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                    .disabled(isStaff)
                    Button("Thử thu nợ") {
                        Task { await runSimplePost("/api/zalo-hub/proxy/api/test/latest-debt-payment", successMsg: "Đã xếp hàng phiếu thu mới nhất") }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                    .disabled(isStaff)
                }
            }

            // 4. Message Templates
            sectionCard("Mẫu tin nhắn", t: t) {
                templateEditor(
                    "Tin nhắn hóa đơn",
                    text: $msgInvoice,
                    ruleKey: "orderCustomerMessage",
                    tokens: ["{khach}", "{ma_don}", "{tong_tien}", "{no_moi}"],
                    t: t
                )
                Divider().overlay(t.line)
                templateEditor(
                    "Tin nhắn trả hàng",
                    text: $msgReturn,
                    ruleKey: "returnCustomerMessage",
                    tokens: ["{khach}", "{ma_phieu}", "{loai}", "{tong_tra}", "{no_moi}"],
                    t: t
                )
                Divider().overlay(t.line)
                templateEditor(
                    "Tin nhắn thu nợ",
                    text: $msgDebt,
                    ruleKey: "debtPaymentCustomerMessage",
                    tokens: ["{khach}", "{ma_phieu}", "{so_tien}", "{no_moi}"],
                    t: t
                )
            }
        }
    }

    private func duplicateTargetOwner(idx: Int, target: String) -> String? {
        let key = NHFormat.normalizeVN(target)
        guard !key.isEmpty else { return nil }
        for (i, other) in careList.enumerated() where i != idx {
            if NHFormat.normalizeVN(other.resolvedTarget) == key {
                return other.customer_name ?? ""
            }
        }
        return nil
    }

    private func careCustomerRow(idx: Int, item: ZaloCareCustomer, t: NHThemeId) -> some View {
        let draftKey = item.id
        let draftVal = targetDrafts[draftKey] ?? item.resolvedTarget
        let isDirty = draftVal.trimmingCharacters(in: .whitespacesAndNewlines) != item.resolvedTarget
        let dup = duplicateTargetOwner(idx: idx, target: draftVal)
        let active = item.isActive

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.customer_name ?? "Khách hàng")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                    HStack(spacing: 6) {
                        Text((item.phone ?? "").isEmpty ? "Chưa có SĐT" : (item.phone ?? ""))
                            .font(.caption)
                            .foregroundColor(t.muted)
                        if let dup {
                            Text("Trùng: \(dup)")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(t.danger)
                        }
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { active },
                    set: { newVal in
                        Task { await toggleCareCustomer(idx: idx, enabled: newVal) }
                    }
                ))
                .labelsHidden()
                .disabled(isStaff)
            }

            HStack(spacing: 6) {
                TextField("Tên Zalo / SĐT", text: Binding(
                    get: { targetDrafts[draftKey] ?? item.resolvedTarget },
                    set: { targetDrafts[draftKey] = $0 }
                ))
                .font(.caption.weight(.semibold))
                .foregroundColor(dup != nil ? t.danger : t.ink)
                .padding(.horizontal, 9)
                .frame(height: 34)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(dup != nil ? t.danger : t.line, lineWidth: 1))
                .disabled(isStaff)

                if !scannedConvs.isEmpty {
                    Menu {
                        ForEach(scannedConvs, id: \.self) { name in
                            Button(name) {
                                targetDrafts[draftKey] = name
                                Task { await updateCareTarget(idx: idx, newTarget: name) }
                            }
                        }
                    } label: {
                        Text("Chọn")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.info)
                            .padding(.horizontal, 9)
                            .frame(height: 34)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                if isDirty {
                    Button("Lưu") {
                        Task { await updateCareTarget(idx: idx, newTarget: draftVal) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(t.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .disabled(isStaff)
                }

                Button("Gửi thử") {
                    Task { await testCustomerInvoice(item: item, target: draftVal) }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.info)
                .padding(.horizontal, 9)
                .frame(height: 34)
                .background(t.info.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .disabled(isStaff)

                Button("Xóa") {
                    Task { await removeCareCustomer(idx: idx) }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.danger)
                .padding(.horizontal, 9)
                .frame(height: 34)
                .background(t.dangerSoft)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .disabled(isStaff)
            }
        }
    }

    // MARK: - Tab 1: Báo cáo & TingTing VietinBank

    private func reportsTab(_ t: NHThemeId) -> some View {
        let hb = tingting?.heartbeat
        let st = tingting?.stats
        let txs = tingting?.transactions ?? []
        let prior = tingting?.priorPending ?? []

        return VStack(spacing: 12) {
            // TingTing VietinBank
            sectionCard("TingTing VietinBank", trailing: (hb?.online == true ? "Android Online" : "Android Offline"), trailingColor: (hb?.online == true ? t.success : t.warning), t: t) {
                featureToggleRow("Tự báo chuyển khoản TingTing", key: "tingtingBankReport", t: t)
                Divider().overlay(t.line)
                targetFieldRow("Nhóm nhận", text: $tingtingTargetChat, ruleKey: "tingtingTargetChat", t: t)
                Divider().overlay(t.line)
                HStack {
                    Text("Giờ chốt danh sách")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(t.ink)
                    Spacer()
                    TextField("18:00", text: $tingtingCutoffTime)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                        .frame(width: 78)
                        .onSubmit {
                            Task { await saveRulesPatch(["tingtingCutoffTime": tingtingCutoffTime.trimmingCharacters(in: .whitespaces)]) }
                        }
                    Button("Lưu") {
                        Task { await saveRulesPatch(["tingtingCutoffTime": tingtingCutoffTime.trimmingCharacters(in: .whitespaces)]) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
                    .disabled(isStaff)
                }
                Divider().overlay(t.line)
                ruleToggleRow("Báo 0đ khi không có giao dịch", key: "tingtingSendZeroReport", defaultVal: true, t: t)

                if !tingtingToken.isEmpty {
                    Divider().overlay(t.line)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("App Android TingTing")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(t.ink)
                            if let at = hb?.at, !at.isEmpty {
                                Text("\(hb?.device ?? "Android") · \(at)")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                        }
                        Spacer()
                        Button("Copy Token") {
                            UIPasteboard.general.string = tingtingToken
                            Haptics.light()
                            store.showToast("Đã sao chép Token")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.info)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(t.info.opacity(0.12))
                        .clipShape(Capsule())
                    }
                }

                if !prior.isEmpty {
                    Divider().overlay(t.line)
                    ForEach(prior) { p in
                        HStack {
                            Text("\(p.dateStr) · \(p.count ?? 0) GD · \(NHFormat.moneyVND(p.total ?? 0))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.warning)
                            Spacer()
                            Button("Gửi bổ sung") {
                                Task { await runTingTingSummary(mode: "live", dateStr: p.dateStr) }
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(t.warning)
                            .clipShape(Capsule())
                            .disabled(isStaff)
                        }
                    }
                }

                Divider().overlay(t.line)
                HStack {
                    Text("Ngày xem")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(t.ink)
                    Spacer()
                    DatePicker("", selection: $tingtingDate, displayedComponents: .date)
                        .labelsHidden()
                        .onChange(of: tingtingDate) { _ in
                            Task { await loadTingTingStatus() }
                        }
                }

                HStack(spacing: 8) {
                    miniStatBox("Trước chốt", value: NHFormat.money(st?.beforeTotal ?? 0), sub: "\(st?.beforeCount ?? 0) GD", color: t.info, t: t)
                    miniStatBox("Sau chốt", value: NHFormat.money(st?.afterTotal ?? 0), sub: "\(st?.afterCount ?? 0) GD", color: t.warning, t: t)
                    miniStatBox("Tổng ngày", value: NHFormat.money(st?.total ?? 0), sub: "\(st?.count ?? 0) GD", color: t.success, t: t)
                }

                HStack(spacing: 8) {
                    Button("Xem trước") { Task { await runTingTingSummary(mode: "preview", dateStr: formattedYMD(tingtingDate)) } }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                    Button("Gửi Cloud") { Task { await runTingTingSummary(mode: "test_chat", dateStr: formattedYMD(tingtingDate)) } }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                        .disabled(isStaff)
                    Button("Gửi nhóm") { Task { await runTingTingSummary(mode: "live", dateStr: formattedYMD(tingtingDate)) } }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                        .disabled(isStaff)
                }

                if !tingtingPreview.isEmpty {
                    Text(tingtingPreview)
                        .font(.caption)
                        .foregroundColor(t.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if !txs.isEmpty {
                    Divider().overlay(t.line)
                    ForEach(txs) { tx in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(tx.timeStr ?? "") · +\(NHFormat.moneyVND(tx.amount ?? 0))")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.success)
                                    .monospacedDigit()
                                if let content = tx.content, !content.isEmpty {
                                    Text(content)
                                        .font(.caption2)
                                        .foregroundColor(t.muted)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            Button("Xóa") {
                                Task { await deleteTingTingTx(tx.id) }
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundColor(t.danger)
                            .disabled(isStaff)
                        }
                    }
                }
            }

            // Báo cáo doanh thu cuối ngày
            sectionCard("Báo cáo cuối ngày", t: t) {
                featureToggleRow("Tự gửi báo cáo cuối ngày", key: "dailyEndOfDayReport", t: t)
                Divider().overlay(t.line)
                targetFieldRow("Gửi vào", text: $dailyReportTargetChat, ruleKey: "dailyReportTargetChat", t: t)
                Divider().overlay(t.line)
                HStack {
                    Text("Giờ gửi")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(t.ink)
                    Spacer()
                    TextField("20:00", text: $dailyReportTime)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                        .frame(width: 78)
                    Button("Lưu") {
                        Task { await saveRulesPatch(["dailyReportTime": dailyReportTime.trimmingCharacters(in: .whitespaces)]) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
                    .disabled(isStaff)
                }
                Divider().overlay(t.line)
                ruleToggleRow("Doanh thu & số đơn", key: "reportIncludeRevenue", defaultVal: true, t: t)
                Divider().overlay(t.line)
                ruleToggleRow("Tiền mặt & chuyển khoản", key: "reportIncludePayment", defaultVal: true, t: t)
                Divider().overlay(t.line)
                ruleToggleRow("Công nợ phát sinh", key: "reportIncludeDebt", defaultVal: true, t: t)
                Divider().overlay(t.line)
                ruleToggleRow("Sổ quỹ Thu / Chi", key: "reportIncludeCashbook", defaultVal: true, t: t)
                Button("Gửi thử báo cáo") {
                    Task { await runSimplePost("/api/zalo-hub/proxy/api/test/daily-report", successMsg: "Đã xếp hàng báo cáo cuối ngày") }
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                .disabled(isStaff)
            }

            // Báo cáo chốt đơn nhóm
            sectionCard("Báo cáo chốt đơn", t: t) {
                featureToggleRow("Tự báo nhóm khi chốt đơn", key: "autoSendOrderToGroup", t: t)
                Divider().overlay(t.line)
                targetFieldRow("Gửi vào", text: $orderTargetChat, ruleKey: "orderTargetChat", t: t)
                Divider().overlay(t.line)
                HStack {
                    Text("Đơn từ")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(t.ink)
                    Spacer()
                    TextField("0", text: $orderMinAmountText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                        .frame(width: 110)
                        .onChange(of: orderMinAmountText) { newVal in
                            let formatted = NHFormat.formatMoneyInput(newVal)
                            if formatted != newVal { orderMinAmountText = formatted }
                        }
                    Button("Lưu") {
                        let val = NHFormat.parseMoney(orderMinAmountText)
                        Task { await saveRulesPatch(["orderMinAmount": val]) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
                    .disabled(isStaff)
                }
                Button("Gửi thử đơn mới nhất") {
                    Task { await runSimplePost("/api/zalo-hub/proxy/api/test/latest-invoice", successMsg: "Đã xếp hàng hóa đơn mới nhất") }
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                .disabled(isStaff)
            }
        }
    }

    // MARK: - Tab 2: Cảnh báo & Gửi nhanh

    private func alertsTab(_ t: NHThemeId) -> some View {
        VStack(spacing: 12) {
            sectionCard("Cảnh báo nhập hàng", t: t) {
                featureToggleRow("Bật cảnh báo nhập hàng", key: "autoNotifyImportPriceChange", t: t)
                Divider().overlay(t.line)
                targetFieldRow("Gửi vào", text: $importTargetChat, ruleKey: "importTargetChat", t: t)
                Divider().overlay(t.line)
                ruleToggleRow("Chỉ báo khi đổi giá nhập", key: "importOnlyWhenPriceChanged", defaultVal: false, t: t)
                Button("Gửi thử nhập hàng") {
                    Task { await runSimplePost("/api/zalo-hub/proxy/api/test/latest-import", successMsg: "Đã xếp hàng cảnh báo nhập hàng") }
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                .disabled(isStaff)
            }

            sectionCard("Cảnh báo tồn kho thấp", t: t) {
                featureToggleRow("Bật cảnh báo tồn kho", key: "lowStockAlert", t: t)
                Divider().overlay(t.line)
                targetFieldRow("Gửi vào", text: $lowStockTargetChat, ruleKey: "lowStockTargetChat", t: t)
                Divider().overlay(t.line)
                HStack {
                    Text("Ngưỡng tồn ≤")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(t.ink)
                    Spacer()
                    TextField("5", text: $lowStockThresholdText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                        .frame(width: 72)
                    Button("Lưu") {
                        let val = max(0, Double(lowStockThresholdText.filter(\.isNumber)) ?? 5)
                        Task { await saveRulesPatch(["lowStockThreshold": val]) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
                    .disabled(isStaff)
                }
                Button("Gửi thử tồn thấp") {
                    Task { await runSimplePost("/api/zalo-hub/proxy/api/test/low-stock-alert", successMsg: "Đã xếp hàng cảnh báo tồn thấp") }
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                .disabled(isStaff)
            }

            sectionCard("Cảnh báo phiên Zalo", t: t) {
                featureToggleRow("Báo khi cần quét lại QR", key: "qrExpiredAlert", t: t)
            }

            sectionCard("Gửi thông báo nhanh", t: t) {
                HStack(spacing: 6) {
                    TextField("SĐT hoặc tên nhóm Zalo", text: $alertTarget)
                        .font(.subheadline)
                        .foregroundColor(t.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    if !scannedConvs.isEmpty {
                        Menu {
                            ForEach(scannedConvs, id: \.self) { name in
                                Button(name) { alertTarget = name }
                            }
                        } label: {
                            Text("Chọn")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.info)
                                .padding(.horizontal, 10)
                                .frame(height: 38)
                                .background(t.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
                TextEditor(text: $alertMessage)
                    .font(.subheadline)
                    .foregroundColor(t.ink)
                    .frame(minHeight: 74)
                    .padding(4)
                    .scrollContentBackground(.hidden)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                HStack(spacing: 8) {
                    Button("Hàng đợi") {
                        Task { await sendQuickAlert(forceLive: false) }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                    .disabled(isStaff)
                    Button("Gửi ngay") {
                        Task { await sendQuickAlert(forceLive: true) }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                    .disabled(isStaff)
                }
            }
        }
    }

    // MARK: - Tab 3: Nhật ký, Hàng đợi & Tác vụ AI

    private var filteredQueue: [ZaloQueueItem] {
        switch queueFilter {
        case "action":
            return queue.filter { $0.status == "pending_approval" || $0.status == "failed" || $0.status == "simulated" }
        case "sent":
            return queue.filter { $0.status == "sent" }
        default:
            return queue
        }
    }

    private func queueSourceLabel(_ source: String?) -> String? {
        let s = (source ?? "").lowercased()
        if s.contains("invoice") { return "Hóa đơn" }
        if s.contains("return") { return "Trả hàng" }
        if s.contains("debt") || s.contains("payment") { return "Thu nợ" }
        if s.contains("daily_report") { return "Báo cáo" }
        if s.contains("tingting") { return "TingTing" }
        if s.contains("import") { return "Nhập hàng" }
        if s.contains("low_stock") { return "Tồn thấp" }
        if s.contains("manual") { return "Thủ công" }
        return nil
    }

    private func queueFilterChip(_ label: String, key: String, count: Int, t: NHThemeId) -> some View {
        let active = queueFilter == key
        return Button {
            Haptics.light()
            queueFilter = key
        } label: {
            Text("\(label) · \(count)")
                .font(.caption2.weight(.bold))
                .foregroundColor(active ? .white : t.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? t.accent : t.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func logsTab(_ t: NHThemeId) -> some View {
        VStack(spacing: 10) {
            Picker("Nhật ký", selection: $logSubTab) {
                Text("Hàng đợi · \(queue.count)").tag(0)
                Text("Tác vụ AI · \(tasks.count)").tag(1)
                Text("Thao tác · \(logs.count)").tag(2)
            }
            .pickerStyle(.segmented)

            if logSubTab == 0 {
                if !queue.isEmpty {
                    HStack(spacing: 6) {
                        queueFilterChip("Tất cả", key: "all", count: queue.count, t: t)
                        queueFilterChip("Cần xử lý", key: "action", count: pendingQueueCount, t: t)
                        queueFilterChip("Đã gửi", key: "sent", count: sentQueueCount, t: t)
                        Spacer()
                    }
                }
                let visibleQueue = filteredQueue
                if visibleQueue.isEmpty {
                    emptyCard(queue.isEmpty ? "Hàng đợi trống" : "Không có mục phù hợp", t: t)
                } else {
                    ForEach(visibleQueue) { q in
                        queueCard(q, t: t)
                    }
                }
            } else if logSubTab == 1 {
                if tasks.isEmpty {
                    emptyCard("Chưa có tác vụ AI", t: t)
                } else {
                    ForEach(tasks) { task in
                        taskCard(task, t: t)
                    }
                }
            } else {
                sectionCard("Lịch sử thao tác", t: t) {
                    if logs.isEmpty {
                        Text("Chưa có nhật ký")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(logs.enumerated()), id: \.offset) { idx, l in
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(l.title ?? "")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(l.level == "error" ? t.danger : (l.level == "warn" ? t.warning : t.ink))
                                        if let d = l.detail, !d.isEmpty {
                                            Text(d)
                                                .font(.caption2)
                                                .foregroundColor(t.muted)
                                                .lineLimit(3)
                                        }
                                    }
                                    Spacer()
                                    Text(l.at ?? "")
                                        .font(.caption2)
                                        .foregroundColor(t.muted)
                                        .monospacedDigit()
                                }
                                .padding(.vertical, 7)
                                if idx < logs.count - 1 {
                                    Divider().overlay(t.line)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func queueCard(_ q: ZaloQueueItem, t: NHThemeId) -> some View {
        let st = q.status ?? "queued"
        let (label, color): (String, Color) = {
            switch st {
            case "sent": return ("Đã gửi", t.success)
            case "failed": return ("Lỗi", t.danger)
            case "pending_approval": return ("Chờ duyệt", t.warning)
            case "simulated": return ("Mô phỏng", t.info)
            default: return ("Đang gửi", t.accent)
            }
        }()
        let canSend = (st == "pending_approval" || st == "simulated" || st == "failed")
        let bodyText = (q.rawText ?? q.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceTag = queueSourceLabel(q.source)
        let actualTgt = (q.actualTarget ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption2.weight(.heavy))
                    .foregroundColor(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(color.opacity(0.14))
                    .clipShape(Capsule())
                if let sourceTag {
                    Text(sourceTag)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(t.muted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(t.surface2)
                        .clipShape(Capsule())
                }
                Spacer()
                Text(q.sentAt ?? q.createdAt ?? "")
                    .font(.caption2)
                    .foregroundColor(t.muted)
                    .monospacedDigit()
            }

            HStack(spacing: 4) {
                Text(q.target ?? "")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.ink)
                    .lineLimit(1)
                if !actualTgt.isEmpty && actualTgt != (q.target ?? "") {
                    Text("→ \(actualTgt)")
                        .font(.caption)
                        .foregroundColor(t.muted)
                        .lineLimit(1)
                }
            }

            if let err = q.error, !err.isEmpty {
                Text(err)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(t.danger)
            }

            if !bodyText.isEmpty {
                Text(bodyText)
                    .font(.caption)
                    .foregroundColor(t.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                if let img = q.imageFile, !img.isEmpty {
                    Button("Xem ảnh") {
                        previewImageItem = q
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.info)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(t.info.opacity(0.12))
                    .clipShape(Capsule())
                }
                if canSend {
                    Button("Gửi ngay") {
                        Task { await queueAction(id: q.id, action: "approve") }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(t.success)
                    .clipShape(Capsule())
                    .disabled(isStaff)
                }
                Spacer()
                Button("Xóa") {
                    Task { await queueAction(id: q.id, action: "delete") }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.danger)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(t.dangerSoft)
                .clipShape(Capsule())
                .disabled(isStaff)
            }
        }
        .padding(12)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
    }

    private func taskCard(_ task: ZaloTaskItem, t: NHThemeId) -> some View {
        let items = task.items ?? []
        let hasMatched = items.contains { ($0.product_id ?? 0) > 0 }
        let replyBinding = Binding<String>(
            get: { taskReplyDrafts[task.id] ?? (task.suggestedReply ?? "") },
            set: { taskReplyDrafts[task.id] = $0 }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(task.chatName ?? "")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.ink)
                Spacer()
                Text(task.createdAt ?? "")
                    .font(.caption2)
                    .foregroundColor(t.muted)
            }
            if let summary = task.summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(t.ink)
            }
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(items) { it in
                        Text("• \(it.matched == true ? (it.name ?? "") : (it.raw_name ?? "")) × \(NHFormat.qty(it.qty ?? 1)) \(it.unit ?? "")")
                            .font(.caption2)
                            .foregroundColor(t.muted)
                    }
                }
            }
            if !(task.suggestedReply ?? "").isEmpty {
                TextField("Nội dung trả lời", text: replyBinding)
                    .font(.caption)
                    .padding(8)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 7) {
                if hasMatched {
                    Button("Đẩy Đơn Nháp") {
                        Task { await taskAction(id: task.id, action: "push-draft") }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(t.accent)
                    .clipShape(Capsule())
                    .disabled(isStaff)
                }
                if !(task.suggestedReply ?? "").isEmpty {
                    Button("Gửi trả lời") {
                        Task { await taskAction(id: task.id, action: "send-reply", body: ["text": replyBinding.wrappedValue]) }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(t.success)
                    .clipShape(Capsule())
                    .disabled(isStaff)
                }
                Button("Xong") {
                    Task { await taskAction(id: task.id, action: "done") }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(t.surface2)
                .clipShape(Capsule())
                .disabled(isStaff)
                Spacer()
                Button("Xóa") {
                    Task { await taskAction(id: task.id, action: "delete") }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.danger)
                .disabled(isStaff)
            }
        }
        .padding(12)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
    }

    // MARK: - Reusable Components

    private func sectionCard<Content: View>(
        _ title: String,
        trailing: String? = nil,
        trailingColor: Color? = nil,
        t: NHThemeId,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title.uppercased())
                    .font(.caption2.weight(.heavy))
                    .foregroundColor(t.muted)
                Spacer()
                if let trailing, !trailing.isEmpty {
                    Text(trailing)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(trailingColor ?? t.accent)
                }
            }
            content()
        }
        .padding(12)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
    }

    private func emptyCard(_ text: String, t: NHThemeId) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundColor(t.muted)
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(t.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
    }

    private func miniStatBox(_ label: String, value: String, sub: String, color: Color, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(t.muted)
            Text(value)
                .font(.caption.weight(.heavy))
                .foregroundColor(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(t.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(t.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func featureToggleRow(_ label: String, key: String, alsoOrderSendToCustomer: Bool = false, t: NHThemeId) -> some View {
        Toggle(isOn: Binding(
            get: {
                if alsoOrderSendToCustomer {
                    return (features[key] ?? false) && ((rules["orderSendToCustomer"] as? Bool) ?? true)
                }
                return features[key] ?? false
            },
            set: { newVal in
                features[key] = newVal
                var payload: [String: Any] = ["features": [key: newVal]]
                if alsoOrderSendToCustomer {
                    let anyOrderSend = (features["autoSendCompletedOrder"] ?? false) || (features["autoSendEditedOrder"] ?? false)
                    rules["orderSendToCustomer"] = anyOrderSend
                    payload["rules"] = ["orderSendToCustomer": anyOrderSend]
                }
                Task { await saveConfigPayload(payload, toastMsg: "Đã lưu") }
            }
        )) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundColor(t.ink)
        }
        .disabled(isStaff)
    }

    private func ruleToggleRow(_ label: String, key: String, defaultVal: Bool, t: NHThemeId) -> some View {
        Toggle(isOn: Binding(
            get: { (rules[key] as? Bool) ?? defaultVal },
            set: { newVal in
                Task { await saveRulesPatch([key: newVal]) }
            }
        )) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundColor(t.ink)
        }
        .disabled(isStaff)
    }

    private func targetFieldRow(_ label: String, text: Binding<String>, ruleKey: String, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(t.ink)
                Spacer()
                TextField("Tên nhóm / SĐT", text: text)
                    .multilineTextAlignment(.trailing)
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.ink)
                    .frame(maxWidth: 160)
                if !scannedConvs.isEmpty {
                    Menu {
                        ForEach(scannedConvs, id: \.self) { name in
                            Button(name) {
                                text.wrappedValue = name
                                Task { await saveRulesPatch([ruleKey: name]) }
                            }
                        }
                    } label: {
                        Text("Chọn")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.info)
                    }
                }
                Button("Lưu") {
                    Task { await saveRulesPatch([ruleKey: text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)]) }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.accent)
                .disabled(isStaff)
            }
        }
    }

    private func templateEditor(_ label: String, text: Binding<String>, ruleKey: String, tokens: [String] = [], t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.ink)
                Spacer()
                Button("Lưu") {
                    Task { await saveRulesPatch([ruleKey: text.wrappedValue]) }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(t.accent)
                .disabled(isStaff)
            }
            if !tokens.isEmpty && !isStaff {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(tokens, id: \.self) { tok in
                            Button(tok) {
                                Haptics.light()
                                let cur = text.wrappedValue
                                text.wrappedValue = cur.isEmpty || cur.hasSuffix(" ") ? "\(cur)\(tok)" : "\(cur) \(tok)"
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(t.info)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(t.info.opacity(0.11))
                            .clipShape(Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            TextEditor(text: text)
                .font(.caption)
                .foregroundColor(t.ink)
                .frame(minHeight: 54)
                .padding(4)
                .scrollContentBackground(.hidden)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .disabled(isStaff)
        }
    }

    // MARK: - Networking

    private func formattedYMD(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh") ?? .current
        return f.string(from: date)
    }

    private func loadAll(silent: Bool) async {
        if !silent { isLoading = true }
        loadError = nil
        defer { isLoading = false }
        do {
            let state: ZaloStateResponse = try await APIClient.shared.request("/api/zalo-hub/proxy/api/state")
            applyState(state)
            await loadTingTingStatus()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func applyState(_ state: ZaloStateResponse) {
        browserStatus = state.browser?.status ?? "starting"
        browserDetail = state.browser?.detail ?? ""
        queue = state.queue ?? []
        tasks = state.tasks ?? []
        logs = state.logs ?? []
        store.zaloBrowserStatus = browserStatus
        store.zaloPendingCount = pendingQueueCount
        if let cfg = state.config {
            features = cfg.features ?? [:]
            store.zaloQuickSendEnabled = features["posQuickSendButton"] ?? false
            careList = cfg.customerZaloMap ?? []
            var nextDrafts: [String: String] = [:]
            for c in careList {
                nextDrafts[c.id] = c.resolvedTarget
            }
            targetDrafts = nextDrafts
            if let r = cfg.rules {
                var rd: [String: Any] = [:]
                rd["orderTargetChat"] = r.orderTargetChat ?? ""
                rd["orderSendImage"] = r.orderSendImage ?? true
                rd["orderSendTextWithImage"] = r.orderSendTextWithImage ?? false
                rd["orderCustomerMessage"] = r.orderCustomerMessage ?? ""
                rd["returnCustomerMessage"] = r.returnCustomerMessage ?? ""
                rd["debtPaymentCustomerMessage"] = r.debtPaymentCustomerMessage ?? ""
                rd["orderSendToCustomer"] = r.orderSendToCustomer ?? true
                rd["orderMinAmount"] = r.orderMinAmount ?? 0
                rd["dailyReportTime"] = r.dailyReportTime ?? "20:00"
                rd["dailyReportTargetChat"] = r.dailyReportTargetChat ?? ""
                rd["reportIncludeRevenue"] = r.reportIncludeRevenue ?? true
                rd["reportIncludePayment"] = r.reportIncludePayment ?? true
                rd["reportIncludeDebt"] = r.reportIncludeDebt ?? true
                rd["reportIncludeCashbook"] = r.reportIncludeCashbook ?? true
                rd["tingtingTargetChat"] = r.tingtingTargetChat ?? ""
                rd["tingtingCutoffTime"] = r.tingtingCutoffTime ?? "18:00"
                rd["tingtingSendZeroReport"] = r.tingtingSendZeroReport ?? true
                rd["importTargetChat"] = r.importTargetChat ?? ""
                rd["importOnlyWhenPriceChanged"] = r.importOnlyWhenPriceChanged ?? false
                rd["lowStockTargetChat"] = r.lowStockTargetChat ?? ""
                rd["lowStockThreshold"] = r.lowStockThreshold ?? 5
                rules = rd

                msgInvoice = r.orderCustomerMessage ?? ""
                msgReturn = r.returnCustomerMessage ?? ""
                msgDebt = r.debtPaymentCustomerMessage ?? ""
                orderTargetChat = r.orderTargetChat ?? ""
                orderMinAmountText = NHFormat.money(r.orderMinAmount ?? 0)
                dailyReportTargetChat = r.dailyReportTargetChat ?? ""
                dailyReportTime = r.dailyReportTime ?? "20:00"
                tingtingTargetChat = r.tingtingTargetChat ?? ""
                tingtingCutoffTime = r.tingtingCutoffTime ?? "18:00"
                tingtingToken = r.tingtingToken ?? ""
                importTargetChat = r.importTargetChat ?? ""
                lowStockTargetChat = r.lowStockTargetChat ?? ""
                lowStockThresholdText = String(Int(r.lowStockThreshold ?? 5))
            }
        }
    }

    private func loadTingTingStatus() async {
        let d = formattedYMD(tingtingDate)
        if let res: TingTingStatusResponse = try? await APIClient.shared.request("/api/zalo-hub/proxy/api/tingting/status?date=\(d)") {
            tingting = res
        }
    }

    private func saveConfigPayload(_ payload: [String: Any], toastMsg: String? = nil) async {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await APIClient.shared.requestRaw("/api/zalo-hub/proxy/api/config", method: "POST", body: payload)
            if let toastMsg { store.showToast(toastMsg) }
        } catch {
            store.showToast(error.localizedDescription, isError: true)
            await loadAll(silent: true)
        }
    }

    private func saveRulesPatch(_ patch: [String: Any]) async {
        for (k, v) in patch { rules[k] = v }
        await saveConfigPayload(["rules": patch], toastMsg: "Đã lưu")
    }

    private func serializeCareList(_ list: [ZaloCareCustomer]) -> [[String: Any]] {
        list.map { c in
            [
                "customer_id": c.customer_id ?? 0,
                "customer_code": c.customer_code ?? "",
                "customer_name": c.customer_name ?? "",
                "phone": c.phone ?? "",
                "debt": c.debt ?? 0,
                "zalo_target": c.zalo_target ?? c.resolvedTarget,
                "zalo_name": c.zalo_name ?? c.resolvedTarget,
                "enabled": c.isActive,
                "auto_send": c.isActive
            ]
        }
    }

    private func addCareCustomer(_ cust: Customer) async {
        let validPhone = cleanVnPhone(cust.phone ?? "")
        let hasValidPhone = !validPhone.isEmpty
        let entry = ZaloCareCustomer(
            customer_id: cust.id,
            customer_code: cust.code,
            customer_name: cust.name,
            phone: cust.phone ?? "",
            debt: cust.debt,
            zalo_target: validPhone,
            zalo_name: validPhone,
            enabled: hasValidPhone,
            auto_send: hasValidPhone
        )
        careList.insert(entry, at: 0)
        targetDrafts[entry.id] = entry.resolvedTarget
        posCustSearch = ""
        careFilter = "all"
        let msg = hasValidPhone ? "Đã thêm & bật \(cust.name)" : "Đã thêm \(cust.name) · Điền tên Zalo rồi bật"
        await saveConfigPayload(["customerZaloMap": serializeCareList(careList)], toastMsg: msg)
    }

    private func toggleCareCustomer(idx: Int, enabled: Bool) async {
        guard careList.indices.contains(idx) else { return }
        careList[idx].enabled = enabled
        careList[idx].auto_send = enabled
        await saveConfigPayload(["customerZaloMap": serializeCareList(careList)], toastMsg: enabled ? "Đã bật" : "Đã tắt")
    }

    private func updateCareTarget(idx: Int, newTarget: String) async {
        guard careList.indices.contains(idx) else { return }
        let clean = newTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        careList[idx].zalo_target = clean
        careList[idx].zalo_name = clean
        targetDrafts[careList[idx].id] = clean
        await saveConfigPayload(["customerZaloMap": serializeCareList(careList)], toastMsg: "Đã lưu tên Zalo")
    }

    private func removeCareCustomer(idx: Int) async {
        guard careList.indices.contains(idx) else { return }
        let removed = careList.remove(at: idx)
        await saveConfigPayload(["customerZaloMap": serializeCareList(careList)], toastMsg: "Đã xóa \(removed.customer_name ?? "")")
    }

    private func testCustomerInvoice(item: ZaloCareCustomer, target: String) async {
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTarget.isEmpty else {
            store.showToast("Chưa nhập tên Zalo", isError: true)
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await APIClient.shared.requestRaw(
                "/api/zalo-hub/proxy/api/test/customer-invoice",
                method: "POST",
                body: ["customer_id": item.customer_id ?? 0, "target": cleanTarget]
            )
            store.showToast("Đã xếp hàng gửi thử")
            await loadAll(silent: true)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func checkBrowserStatus() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let data = try await APIClient.shared.requestRaw("/api/zalo-hub/proxy/api/browser/check", method: "POST", body: [:])
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let s = obj["status"] as? String { browserStatus = s }
                if let d = obj["detail"] as? String { browserDetail = d }
            }
            store.showToast(statusLabel)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func scanConversations() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let res: ZaloConversationsResponse = try await APIClient.shared.request("/api/zalo-hub/proxy/api/zalo/conversations")
            let names = (res.conversations ?? [])
                .map { $0.name.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            scannedConvs = Array(NSOrderedSet(array: names)) as? [String] ?? names
            store.showToast("Đã quét \(scannedConvs.count) chat")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func runSimplePost(_ path: String, successMsg: String) async {
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await APIClient.shared.requestRaw(path, method: "POST", body: [:])
            store.showToast(successMsg)
            await loadAll(silent: true)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func runTingTingSummary(mode: String, dateStr: String) async {
        isSaving = true
        defer { isSaving = false }
        do {
            let data = try await APIClient.shared.requestRaw(
                "/api/zalo-hub/proxy/api/tingting/test-summary",
                method: "POST",
                body: ["mode": mode, "dateStr": dateStr]
            )
            if mode == "preview",
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msgs = obj["messages"] as? [String] {
                tingtingPreview = msgs.joined(separator: "\n\n")
            } else {
                store.showToast(mode == "test_chat" ? "Đã gửi thử Cloud" : "Đã xếp hàng gửi nhóm")
                await loadAll(silent: true)
            }
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteTingTingTx(_ id: String) async {
        do {
            _ = try await APIClient.shared.requestRaw("/api/zalo-hub/proxy/api/tingting/tx/\(id)", method: "DELETE")
            await loadTingTingStatus()
            store.showToast("Đã xóa giao dịch")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func sendQuickAlert(forceLive: Bool) async {
        let tgt = alertTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let txt = alertMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tgt.isEmpty, !txt.isEmpty else {
            store.showToast("Nhập người nhận và nội dung", isError: true)
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await APIClient.shared.requestRaw(
                "/api/zalo-hub/proxy/api/zalo/quick-send",
                method: "POST",
                body: ["target": tgt, "text": txt, "forceLive": forceLive]
            )
            alertMessage = ""
            store.showToast(forceLive ? "Đã gửi nhanh" : "Đã đưa vào hàng đợi")
            await loadAll(silent: true)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func queueAction(id: String, action: String) async {
        do {
            let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
            _ = try await APIClient.shared.requestRaw("/api/zalo-hub/proxy/api/queue/\(encoded)/\(action)", method: "POST", body: [:])
            await loadAll(silent: true)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func taskAction(id: String, action: String, body: [String: Any]? = nil) async {
        do {
            let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
            _ = try await APIClient.shared.requestRaw("/api/zalo-hub/proxy/api/tasks/\(encoded)/\(action)", method: "POST", body: body ?? [:])
            await loadAll(silent: true)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Queue Preview Image Sheet

private struct ZaloQueueImageSheet: View {
    let item: ZaloQueueItem
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var loadedImage: UIImage? = nil
    @State private var isLoading: Bool = true
    @State private var errorMsg: String? = nil

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            ZStack {
                t.bg.ignoresSafeArea()
                if isLoading {
                    ProgressView()
                } else if let img = loadedImage {
                    ScrollView([.vertical, .horizontal]) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .padding(12)
                    }
                } else {
                    VStack(spacing: 10) {
                        Text(errorMsg ?? "Không tải được ảnh")
                            .font(.subheadline)
                            .foregroundColor(t.muted)
                        Button("Thử lại") {
                            Task { await loadImage() }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                    }
                }
            }
            .navigationTitle(item.target ?? "Ảnh gửi Zalo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("✕") { dismiss() }
                        .font(.body.weight(.bold))
                        .foregroundColor(t.ink)
                }
            }
            .task {
                await loadImage()
            }
        }
    }

    private func loadImage() async {
        guard let imgName = item.imageFile, !imgName.isEmpty else {
            isLoading = false
            errorMsg = "Không có ảnh"
            return
        }
        isLoading = true
        errorMsg = nil
        defer { isLoading = false }
        do {
            let data = try await APIClient.shared.requestBinary("/api/zalo-hub/proxy/api/queue-img/\(imgName)")
            if let ui = UIImage(data: data) {
                loadedImage = ui
            } else {
                errorMsg = "Dữ liệu ảnh không hợp lệ"
            }
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}
