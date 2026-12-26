import Foundation
import SwiftUI
import UIKit
import Network

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct ZaloReceiptContext {
    let source: String
    let customerId: Int?
    let customerPhone: String?
    let customerName: String?
    let fallbackText: String
    let meta: [String: Any]
}

@MainActor
final class AppStore: ObservableObject {
    @Published var products: [Product] = []
    @Published var customers: [Customer] = []
    @Published var invoices: [Invoice] = []
    @Published var returnInvoices: [ReturnInvoice] = []
    @Published var categories: [CategoryItem] = []
    @Published var brands: [NamedItem] = []
    @Published var locations: [NamedItem] = []
    @Published var suppliers: [SupplierItem] = []
    @Published var priceBooks: [PriceBookItem] = []
    @Published var settings: StoreSettings = .empty
    @Published var notifications: [NotificationItem] = []
    @Published var aiPendingCount: Int = 0
    @Published var zaloBrowserStatus: String = ""
    @Published var zaloPendingCount: Int = 0
    @Published var zaloQuickSendEnabled: Bool = true
    @Published var latestIosRelease: IOSAppLatestResponse? = nil
    @Published var isCheckingAppUpdate: Bool = false
    @Published var selectedPrintTemplate: String = UserDefaults.standard.string(forKey: "nh_ios_print_tpl") ?? "A" {
        didSet { UserDefaults.standard.set(selectedPrintTemplate, forKey: "nh_ios_print_tpl") }
    }

    @Published var posTabs: [PosTab] = [PosTab.empty(index: 1)]
    @Published var activePosTabId: UUID = UUID()
    @Published var savedDrafts: [SavedPosDraft] = []
    @Published var pendingOfflineInvoices: [PendingOfflineInvoice] = []
    @Published var isSyncingOfflineQueue: Bool = false
    @Published var requestedTabRaw: String? = nil

    @Published var isSyncing: Bool = false
    @Published var isConnected: Bool = false
    @Published var lastSyncText: String = "Chưa đồng bộ"
    @Published var toast: ToastMessage?

    @Published var serverURL: String = APIClient.shared.baseURL
    @Published var isStaffMode: Bool = (APIClient.shared.appRole == "staff")
    @Published var remotePrintHealth: RemotePrintHealthResponse? = nil

    // Fast normalized search lookup tables (built off Main Thread!)
    private(set) var productSearchIndex: [Int: String] = [:]
    private(set) var productBaseNameNorm: [Int: String] = [:]
    private(set) var childUnitsByMaster: [Int: [Product]] = [:]
    private(set) var customerSearchIndex: [Int: String] = [:]
    @Published private(set) var productsRevision: Int = 0

    private var lastProductsVer: String = ""
    private var lastCustomersVer: String = ""
    private var lastMetadataVer: String = ""
    private var lastMutSeq: Int = -1
    private var cacheHydrationTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var reconnectTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    // 2-Way Realtime POS Parked Tabs Sync (Web PC <-> iPhone App via /api/pos-drafts & SSE)
    private let posClientId: String = "ios_\(UUID().uuidString.prefix(8))"
    private var posDraftRev: Int = 0
    private var posDraftHydratedOnce: Bool = false
    private var remotePosMode: String = "ban_nhanh"
    private var remotePosBarcodeMode: Bool = false
    private var posDraftPushTask: Task<Void, Never>?
    private var posDraftSseTask: Task<Void, Never>?
    private var notifSseTask: Task<Void, Never>?
    private var seenZaloResultIds: Set<String> = []
    private var isApplyingRemoteDrafts: Bool = false

    var activePosTabIndex: Int {
        posTabs.firstIndex(where: { $0.id == activePosTabId }) ?? 0
    }

    var activePosTab: PosTab {
        get {
            if posTabs.isEmpty { return PosTab.empty(index: 1) }
            return posTabs[activePosTabIndex]
        }
        set {
            guard !posTabs.isEmpty else { return }
            posTabs[activePosTabIndex] = newValue
            savePosTabsToDisk()
        }
    }

    init() {
        loadFastBootDataSynchronously()
        loadSyncVersionsFromDefaults()
        if posTabs.isEmpty {
            let first = PosTab.empty(index: 1)
            posTabs = [first]
            activePosTabId = first.id
        } else if !posTabs.contains(where: { $0.id == activePosTabId }) {
            activePosTabId = posTabs[0].id
        }
        APIClient.shared.onActiveBaseURLChanged = { [weak self] newURL in
            Task { @MainActor in
                guard let self else { return }
                if self.serverURL != newURL {
                    self.serverURL = newURL
                    let label = newURL.contains("100.113.") ? "Tailscale" : (newURL.contains("192.168.") || newURL.contains("pos.namhung") ? "LAN" : newURL)
                    self.showToast("Đã tự chuyển kết nối sang \(label)")
                    self.restartPosDraftSSE()
                    self.restartNotifSSE()
                }
            }
        }
        startNetworkMonitor()
        startBackgroundCacheHydration()
    }

    // MARK: - Toast

    func showToast(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        toast = ToastMessage(text: text, isError: isError)
        if isError { Haptics.error() } else { Haptics.success() }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if !Task.isCancelled {
                self.toast = nil
            }
        }
    }

    // MARK: - Connection & Sync

    func updateServerURL(_ url: String) {
        let clean = APIClient.normalizeServerURL(url)
        APIClient.shared.baseURL = clean
        serverURL = clean
        lastMutSeq = -1
        lastProductsVer = ""
        lastCustomersVer = ""
        lastMetadataVer = ""
        saveSyncVersionsToDefaults()
        posDraftRev = 0
        posDraftHydratedOnce = false
        restartPosDraftSSE()
        restartNotifSSE()
    }

    func switchToStaffMode() {
        APIClient.shared.appRole = "staff"
        APIClient.shared.adminToken = ""
        isStaffMode = true
        lastProductsVer = ""
        saveSyncVersionsToDefaults()
        showToast("Đã chuyển sang ca Nhân viên")
        Task { await syncAll(force: true) }
    }

    func unlockOwnerMode(pin: String) async -> Bool {
        do {
            struct PinBody: Encodable { let pin: String }
            let res: AuthVerifyResponse = try await APIClient.shared.request("/api/auth/verify-pin", method: "POST", body: PinBody(pin: pin))
            if res.ok == true, let token = res.admin_token {
                APIClient.shared.appRole = "admin"
                APIClient.shared.adminToken = token
                isStaffMode = false
                lastProductsVer = ""
                saveSyncVersionsToDefaults()
                showToast("Đã mở quyền Chủ cửa hàng")
                await syncAll(force: true)
                return true
            }
            showToast(res.error ?? "Mã PIN không chính xác", isError: true)
            return false
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func testConnection(url: String) async -> (Bool, String) {
        struct CheckBody: Encodable { let nonce: String }
        struct CheckResponse: Decodable { let ok: Bool?; let method: String?; let echo: String? }
        let normalized = APIClient.normalizeServerURL(url)
        do {
            let ver: DataVersionResponse = try await APIClient.shared.request("/api/data-version", overrideBase: normalized)
            let nonce = "nh_\(Int(Date().timeIntervalSince1970))"
            let writeCheck: CheckResponse = try await APIClient.shared.request(
                "/api/connection-check",
                method: "POST",
                body: CheckBody(nonce: nonce),
                overrideBase: normalized
            )
            guard writeCheck.ok == true && writeCheck.echo == nonce else {
                return (false, "Cảnh báo: Đọc được server nhưng kiểm tra GHI (POST) không khớp! Không nên dùng địa chỉ này.")
            }
            let pCnt = ver.product_count ?? 0
            let cCnt = ver.customer_count ?? 0
            return (true, "Đọc & Ghi (POST) OK · \(pCnt) hàng hóa · \(cCnt) khách hàng")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - In-App Update & SideStore OTA Check

    var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.7.1"
    }

    var currentAppBuild: Int {
        Int((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "0") ?? 0
    }

    private func compareSemVer(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va < vb ? -1 : 1 }
        }
        return 0
    }

    var hasAppUpdate: Bool {
        guard let rel = latestIosRelease, rel.available == true, let remoteVer = rel.version, !remoteVer.isEmpty else {
            return false
        }
        let cmp = compareSemVer(currentAppVersion, remoteVer)
        if cmp < 0 { return true }
        if cmp == 0, let rb = rel.build, rb > currentAppBuild, currentAppBuild > 0 {
            return true
        }
        return false
    }

    func checkAppUpdate(silent: Bool = true) async {
        isCheckingAppUpdate = true
        defer { isCheckingAppUpdate = false }
        do {
            let path = silent ? "/api/ios-app/latest" : "/api/ios-app/latest?sync=1"
            let res: IOSAppLatestResponse = try await APIClient.shared.request(path)
            latestIosRelease = res
            if !silent {
                if res.available != true {
                    showToast("Máy chủ chưa có gói cập nhật .ipa nào")
                } else if hasAppUpdate {
                    showToast("Có bản mới v\(res.version ?? "") (Build \(res.build ?? 0))!")
                } else {
                    showToast("App đang ở phiên bản mới nhất (v\(currentAppVersion))")
                }
            }
        } catch {
            if !silent {
                showToast("Không kiểm tra được bản cập nhật: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func syncAll(force: Bool = false) async {
        // Wait for fast background cache hydration before comparing versions (prevents re-downloading 7,500+ cached products on launch!)
        if let hydrate = cacheHydrationTask {
            await hydrate.value
            cacheHydrationTask = nil
        }

        if isSyncing {
            if !force { return }
            for _ in 0..<25 {
                if !isSyncing { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            if isSyncing { return }
        }
        isSyncing = true
        defer { isSyncing = false }

        do {
            // Auto-push any offline-queued invoices first so server state & stock are up-to-date!
            if !pendingOfflineInvoices.isEmpty {
                await syncPendingOfflineInvoices(silent: false)
            }
            let ver: DataVersionResponse = try await APIClient.shared.request("/api/data-version")
            isConnected = true
            aiPendingCount = ver.ai_pending_count ?? 0

            let needProducts = force || products.isEmpty || (ver.products_ver ?? "") != lastProductsVer
            let needCustomers = force || customers.isEmpty || (ver.customers_ver ?? "") != lastCustomersVer
            let needMetadata = force || categories.isEmpty || (ver.metadata_ver ?? "") != lastMetadataVer
            let needInvoices = force || invoices.isEmpty || (ver.mut_seq ?? 0) != lastMutSeq
            let needSettings = force || settings.store_name == nil

            async let pTask: [Product]? = needProducts ? fetchProductsSafe() : nil
            async let cTask: [Customer]? = needCustomers ? fetchCustomersSafe() : nil
            async let mTask: MetadataResponse? = needMetadata ? fetchMetadataSafe() : nil
            async let iTask: [Invoice]? = needInvoices ? fetchInvoicesSafe() : nil
            async let rTask: [ReturnInvoice]? = needInvoices ? fetchReturnsSafe() : nil
            async let sTask: StoreSettings? = needSettings ? fetchSettingsSafe() : nil
            async let nTask: [NotificationItem]? = fetchNotificationsSafe()
            async let draftsTask: Void = fetchPosDraftsFromServer(force: !posDraftHydratedOnce)
            async let savedDraftsTask: Void = fetchSavedDraftsFromServer()
            async let zaloTask: Void = refreshZaloSummary()

            if let loadedP = await pTask {
                let built = await Self.buildProductIndicesAsync(products: loadedP)
                products = loadedP
                productSearchIndex = built.searchIndex
                productBaseNameNorm = built.baseNameNorm
                childUnitsByMaster = built.childUnits
                productsRevision += 1
                lastProductsVer = ver.products_ver ?? ""
                saveCache(loadedP, filename: "products.json")
            }
            if let loadedC = await cTask {
                let cIdx = await Self.buildCustomerIndexAsync(customers: loadedC)
                customers = loadedC
                customerSearchIndex = cIdx
                lastCustomersVer = ver.customers_ver ?? ""
                saveCache(loadedC, filename: "customers.json")
            }
            if let loadedM = await mTask {
                categories = loadedM.categories ?? []
                brands = loadedM.brands ?? []
                locations = loadedM.locations ?? []
                suppliers = loadedM.suppliers ?? []
                priceBooks = loadedM.priceBooks ?? []
                lastMetadataVer = ver.metadata_ver ?? ""
                saveCache(loadedM, filename: "metadata.json")
            }
            if let loadedI = await iTask {
                invoices = loadedI
                saveCache(loadedI, filename: "invoices.json")
            }
            if let loadedR = await rTask {
                returnInvoices = loadedR
                saveCache(loadedR, filename: "returns.json")
            }
            if let loadedS = await sTask {
                settings = loadedS
                saveCache(loadedS, filename: "settings.json")
                Task { await ReceiptLogoCache.shared.prefetchIfNeeded(logoPath: loadedS.logo_url) }
            }
            if let loadedN = await nTask {
                notifications = loadedN
            }

            _ = await (draftsTask, savedDraftsTask, zaloTask)
            lastMutSeq = ver.mut_seq ?? lastMutSeq
            saveSyncVersionsToDefaults()

            if posDraftSseTask == nil {
                startPosDraftSSE()
            }
            if notifSseTask == nil {
                startNotifSSE()
            }
            let df = DateFormatter()
            df.dateFormat = "HH:mm:ss"
            lastSyncText = "Đồng bộ lúc \(df.string(from: Date()))"
        } catch {
            isConnected = false
            if force {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func fetchProductsSafe() async -> [Product]? {
        let res: ProductsResponse? = try? await APIClient.shared.request("/api/products")
        return res?.products
    }

    private func fetchCustomersSafe() async -> [Customer]? {
        let res: CustomersResponse? = try? await APIClient.shared.request("/api/customers")
        return res?.customers
    }

    private func fetchMetadataSafe() async -> MetadataResponse? {
        try? await APIClient.shared.request("/api/metadata")
    }

    private func fetchInvoicesSafe() async -> [Invoice]? {
        let res: InvoicesResponse? = try? await APIClient.shared.request("/api/invoices")
        return res?.invoices
    }

    private func fetchReturnsSafe() async -> [ReturnInvoice]? {
        let res: ReturnsResponse? = try? await APIClient.shared.request("/api/returns")
        return res?.returns
    }

    private func fetchSettingsSafe() async -> StoreSettings? {
        let res: SettingsResponse? = try? await APIClient.shared.request("/api/settings")
        return res?.settings
    }

    private func fetchNotificationsSafe() async -> [NotificationItem]? {
        let res: NotificationsResponse? = try? await APIClient.shared.request("/api/notifications")
        return res?.notifications
    }

    // MARK: - Background Search & Index Builders (Zero Main-Thread Blocking)

    private struct BuiltProductIndices {
        let searchIndex: [Int: String]
        let baseNameNorm: [Int: String]
        let childUnits: [Int: [Product]]
    }

    nonisolated private static func computeProductIndices(products: [Product]) -> BuiltProductIndices {
        var idx: [Int: String] = [:]
        var baseNorm: [Int: String] = [:]
        var childUnits: [Int: [Product]] = [:]
        var childTextByMaster: [Int: String] = [:]

        idx.reserveCapacity(products.count)
        baseNorm.reserveCapacity(products.count)

        for p in products {
            if let mid = p.master_product_id {
                childUnits[mid, default: []].append(p)
                childTextByMaster[mid, default: ""] += " \(p.code) \(p.barcode ?? "") \(p.unitDisplay)"
            }
        }
        for (mid, list) in childUnits where list.count > 1 {
            childUnits[mid] = list.sorted { ($0.conversion_value ?? 1) < ($1.conversion_value ?? 1) }
        }
        for p in products {
            let extra = childTextByMaster[p.id] ?? ""
            let raw = "\(p.displayName) \(p.code) \(p.barcode ?? "") \(p.category_name ?? "") \(p.brand_name ?? "") \(p.location_name ?? "") \(p.unitDisplay)\(extra)"
            idx[p.id] = NHFormat.normalizeVN(raw)
            let base = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty {
                baseNorm[p.id] = NHFormat.normalizeVN(base)
            }
        }
        return BuiltProductIndices(searchIndex: idx, baseNameNorm: baseNorm, childUnits: childUnits)
    }

    nonisolated private static func buildProductIndicesAsync(products: [Product]) async -> BuiltProductIndices {
        await Task.detached(priority: .userInitiated) {
            computeProductIndices(products: products)
        }.value
    }

    nonisolated private static func computeCustomerIndex(customers: [Customer]) -> [Int: String] {
        var idx: [Int: String] = [:]
        idx.reserveCapacity(customers.count)
        for c in customers {
            let raw = "\(c.name) \(c.code) \(c.phone ?? "") \(c.address ?? "")"
            idx[c.id] = NHFormat.normalizeVN(raw)
        }
        return idx
    }

    nonisolated private static func buildCustomerIndexAsync(customers: [Customer]) async -> [Int: String] {
        await Task.detached(priority: .userInitiated) {
            computeCustomerIndex(customers: customers)
        }.value
    }

    func childUnits(of masterId: Int) -> [Product] {
        childUnitsByMaster[masterId] ?? []
    }

    func masterProduct(of product: Product) -> Product? {
        guard let mid = product.master_product_id else { return nil }
        return products.first(where: { $0.id == mid })
    }

    func findProductByBarcode(_ code: String) -> Product? {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return nil }
        return products.first {
            ($0.barcode ?? "").lowercased() == clean || $0.code.lowercased() == clean
        }
    }

    func customer(for id: Int?) -> Customer? {
        guard let id else { return nil }
        return customers.first(where: { $0.id == id })
    }

    // MARK: - POS Multi-Tab Operations

    func addPosTab() {
        let nextNum = (posTabs.count) + 1
        let tab = PosTab.empty(index: nextNum)
        posTabs.append(tab)
        activePosTabId = tab.id
        savePosTabsToDisk(pushToServer: true)
        Haptics.light()
    }

    func removePosTab(_ tabId: UUID) {
        posTabs.removeAll(where: { $0.id == tabId })
        if posTabs.isEmpty {
            let fresh = PosTab.empty(index: 1)
            posTabs = [fresh]
            activePosTabId = fresh.id
        } else if !posTabs.contains(where: { $0.id == activePosTabId }) {
            activePosTabId = posTabs[0].id
        }
        savePosTabsToDisk(pushToServer: true, forcePush: true)
        Haptics.light()
    }

    func addProductToCart(_ product: Product, qty: Double = 1) {
        var tab = activePosTab
        if let idx = tab.items.firstIndex(where: { $0.productId == product.id }) {
            tab.items[idx].qty += qty
        } else {
            let price = product.price(for: tab.priceBookId)
            let item = PosCartItem(
                productId: product.id,
                code: product.code,
                name: product.displayName,
                unit: product.unitDisplay,
                imageUrl: product.image_url,
                stockQty: product.stock_qty,
                costPrice: product.cost_price ?? 0,
                basePrice: price,
                qty: qty,
                discountMode: settings.default_discount_mode ?? "vnd",
                discountValue: 0,
                note: ""
            )
            tab.items.append(item)
        }
        activePosTab = tab
        Haptics.light()
    }

    func updateCartItem(_ itemId: UUID, mutate: (inout PosCartItem) -> Void) {
        var tab = activePosTab
        guard let idx = tab.items.firstIndex(where: { $0.id == itemId }) else { return }
        mutate(&tab.items[idx])
        if tab.items[idx].qty <= 0 {
            tab.items.remove(at: idx)
        }
        activePosTab = tab
    }

    func removeCartItem(_ itemId: UUID) {
        var tab = activePosTab
        tab.items.removeAll(where: { $0.id == itemId })
        activePosTab = tab
        Haptics.light()
    }

    func setPosCustomer(_ customerId: Int?) {
        var tab = activePosTab
        tab.customerId = customerId
        activePosTab = tab
    }

    func setPosPriceBook(_ priceBookId: Int) {
        var tab = activePosTab
        tab.priceBookId = priceBookId
        for i in tab.items.indices {
            if let prod = products.first(where: { $0.id == tab.items[i].productId }) {
                tab.items[i].basePrice = prod.price(for: priceBookId)
            }
        }
        activePosTab = tab
    }

    func completeActiveSale(amountPaid: Double, paymentMethod: String, orderDiscount: Double, surcharge: Double, note: String) async throws -> Invoice? {
        let tab = activePosTab
        guard !tab.items.isEmpty else {
            throw APIError.serverError("Giỏ hàng đang trống!")
        }
        let payable = max(0, (tab.subtotal - orderDiscount + surcharge).rounded())
        let debtAdded = max(0, payable - amountPaid)
        if debtAdded > 0 && tab.customerId == nil {
            throw APIError.serverError("Bán ghi nợ cần chọn khách hàng cụ thể (không dùng cho Khách lẻ)!")
        }

        let payload = InvoiceCreatePayload(
            idempotency_key: "ios_\(UUID().uuidString)",
            customer_id: tab.customerId,
            price_book_id: tab.priceBookId,
            seller_name: isStaffMode ? "Nhân viên" : "Chủ CH",
            discount: orderDiscount,
            surcharge: surcharge,
            amount_paid: amountPaid,
            payment_method: paymentMethod,
            sale_mode: "Bán nhanh",
            note: note,
            items: tab.items.map {
                InvoiceCreateItemPayload(
                    product_id: $0.productId,
                    code: $0.code,
                    name: $0.name,
                    unit: $0.unit,
                    qty: $0.qty,
                    unit_price: $0.basePrice,
                    discount: $0.discountPerUnit,
                    discount2: $0.discount2,
                    disc_mode: $0.discountMode,
                    disc_value: $0.discountValue,
                    note: $0.note
                )
            }
        )

        let editingId = tab.editingInvoiceId
        let path = editingId != nil ? "/api/invoices/\(editingId!)" : "/api/invoices"
        let method = editingId != nil ? "PUT" : "POST"

        let res: SingleInvoiceResponse
        do {
            res = try await APIClient.shared.request(path, method: method, body: payload)
        } catch let apiErr as APIError {
            // True Offline Fallback for NEW sales: save locally to durable queue + show instant receipt!
            if editingId == nil, case .networkError = apiErr {
                isConnected = false
                let cust = customer(for: tab.customerId)
                let oldD = (cust?.debt ?? 0) + pendingOfflineDebt(for: tab.customerId)
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd HH:mm:ss"
                let codeDf = DateFormatter()
                codeDf.dateFormat = "HHmmss"
                let localCode = "OFF-\(codeDf.string(from: Date()))"
                let pending = PendingOfflineInvoice(
                    id: payload.idempotency_key,
                    localCode: localCode,
                    createdAt: df.string(from: Date()),
                    customerName: cust?.name ?? "Khách lẻ",
                    customerCode: cust?.code,
                    customerPhone: cust?.phone,
                    customerAddress: cust?.address,
                    oldDebtSnapshot: oldD,
                    subtotal: tab.subtotal,
                    totalPayable: payable,
                    debtAdded: debtAdded,
                    payload: payload,
                    lastError: nil
                )
                pendingOfflineInvoices.append(pending)
                saveOfflineInvoicesToDisk()

                // Clear active tab cleanly so cashier can ring up the next customer offline!
                if posTabs.count > 1 {
                    posTabs.removeAll(where: { $0.id == tab.id })
                    activePosTabId = posTabs[0].id
                    savePosTabsToDisk(pushToServer: false)
                } else {
                    var cleared = PosTab.empty(index: 1)
                    cleared.id = tab.id
                    posTabs[activePosTabIndex] = cleared
                    savePosTabsToDisk(pushToServer: false)
                }
                showToast("Đang ngoại tuyến · Đã lưu \(localCode) chờ đồng bộ!")
                return pending.toPreviewInvoice()
            }
            if editingId != nil, case .networkError = apiErr {
                throw APIError.serverError("Đang ngoại tuyến — không thể sửa hóa đơn cũ khi chưa kết nối máy chủ!")
            }
            throw apiErr
        }
        guard res.invoice != nil || res.id != nil || editingId != nil else {
            throw APIError.serverError("Máy chủ không xác nhận lưu hóa đơn (kiểm tra lại địa chỉ máy chủ HTTPS trong Cài đặt)!")
        }
        let createdInv: Invoice
        if let inv = res.invoice {
            createdInv = inv
        } else if let invId = res.id ?? editingId,
                  let fetched: SingleInvoiceResponse = try? await APIClient.shared.request("/api/invoices/\(invId)"),
                  let inv = fetched.invoice {
            createdInv = inv
        } else {
            // Guaranteed non-nil fallback so ReceiptPreviewSheet ALWAYS opens even if GET /api/invoices/:id blips!
            let cust = customer(for: tab.customerId)
            let oldD = cust?.debt ?? 0
            let newD = oldD + debtAdded
            let changeAmt = max(0, amountPaid - payable)
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            createdInv = Invoice(
                id: res.id ?? editingId ?? Int(Date().timeIntervalSince1970),
                code: res.code ?? tab.editingInvoiceCode ?? "HD",
                customer_id: cust?.id,
                customer_code: cust?.code,
                customer_name: cust?.name ?? "Khách lẻ",
                customer_phone: cust?.phone,
                customer_address: cust?.address,
                price_book_id: tab.priceBookId,
                price_book_name: nil,
                seller_name: isStaffMode ? "Nhân viên" : "Chủ CH",
                status: "Hoàn thành",
                subtotal: tab.subtotal,
                discount: orderDiscount,
                surcharge: surcharge,
                total_payable: payable,
                amount_paid: amountPaid,
                debt_added: debtAdded,
                old_debt: oldD,
                new_debt: newD,
                change_amount: changeAmt,
                payment_method: paymentMethod,
                note: note,
                created_at: df.string(from: Date()),
                return_code: nil,
                items: tab.items.enumerated().map { idx, it in
                    InvoiceItem(
                        id: idx + 1,
                        invoice_id: res.id ?? editingId ?? 0,
                        product_id: it.productId,
                        product_code: it.code,
                        product_name: it.name,
                        unit: it.unit,
                        qty: it.qty,
                        unit_price: it.basePrice,
                        discount: it.discountPerUnit,
                        discount2: it.discount2,
                        line_total: it.lineTotal,
                        note: it.note
                    )
                }
            )
        }

        // Clear current tab (or remove if multiple parked tabs exist, matching Web)
        if posTabs.count > 1 {
            posTabs.removeAll(where: { $0.id == tab.id })
            activePosTabId = posTabs[0].id
            savePosTabsToDisk(pushToServer: false)
        } else {
            var cleared = PosTab.empty(index: 1)
            cleared.id = tab.id
            posTabs[activePosTabIndex] = cleared
            savePosTabsToDisk(pushToServer: false)
        }
        await pushPosDraftsToServer(force: true)
        if editingId != nil {
            showToast("Đã cập nhật hóa đơn \(createdInv.code)")
        } else if let rp = res.remote_print, rp.attempted == true {
            if rp.ok == true {
                showToast("Đã thanh toán \(createdInv.code) · Đã in \(rp.printer ?? "Canon LBP2900")")
            } else {
                showToast("Đã lưu \(createdInv.code), lỗi in Canon: \(rp.error ?? "máy in ngoại tuyến")", isError: true)
            }
        } else {
            showToast("Đã thanh toán hóa đơn \(createdInv.code)")
        }
        await syncAll(force: true)
        return createdInv
    }

    // MARK: - Remote Canon LBP2900 Print Server (via Linux Backend)

    @discardableResult
    func fetchRemotePrintHealth() async -> RemotePrintHealthResponse? {
        do {
            let res: RemotePrintHealthResponse = try await APIClient.shared.request("/api/remote-print/health")
            remotePrintHealth = res
            return res
        } catch {
            let err = RemotePrintHealthResponse(
                ok: false,
                online: false,
                via: nil,
                printer: "Canon LBP2900",
                status: "Offline",
                jobCount: nil,
                configured: nil,
                auto_on_paid: remotePrintHealth?.auto_on_paid,
                paper: remotePrintHealth?.paper,
                copies: remotePrintHealth?.copies,
                error: error.localizedDescription
            )
            remotePrintHealth = err
            return err
        }
    }

    private struct RemotePrintConfigBody: Encodable {
        let auto_on_paid: Bool?
        let paper: String?
    }

    private struct RemotePrintTestBody: Encodable {
        let paper: String
    }

    private struct RemotePrintInvoiceBody: Encodable {
        let paper: String
        let copies: Int
        let html: String?
    }

    private struct RemotePrintHTMLBody: Encodable {
        let html: String
        let paper: String
        let copies: Int
        let title: String
    }

    func updateRemotePrintConfig(autoOnPaid: Bool? = nil, paper: String? = nil) async {
        let body = RemotePrintConfigBody(auto_on_paid: autoOnPaid, paper: paper)
        do {
            let res: RemotePrintConfigResponse = try await APIClient.shared.request("/api/remote-print/config", method: "PUT", body: body)
            if let cur = remotePrintHealth {
                remotePrintHealth = RemotePrintHealthResponse(
                    ok: cur.ok,
                    online: cur.online,
                    via: cur.via,
                    printer: cur.printer,
                    status: cur.status,
                    jobCount: cur.jobCount,
                    configured: res.configured ?? cur.configured,
                    auto_on_paid: res.auto_on_paid ?? cur.auto_on_paid,
                    paper: res.paper ?? cur.paper,
                    copies: res.copies ?? cur.copies,
                    error: cur.error
                )
            }
            showToast("Đã lưu cấu hình máy in Canon")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func testRemotePrinter(paper: String? = nil) async {
        let usePaper = paper ?? remotePrintHealth?.paper ?? "A5"
        do {
            let res: RemotePrintActionResponse = try await APIClient.shared.request(
                "/api/remote-print/test",
                method: "POST",
                body: RemotePrintTestBody(paper: usePaper)
            )
            if res.ok == true {
                showToast("Đã gửi phiếu in thử ra \(res.printer ?? "Canon LBP2900")")
                _ = await fetchRemotePrintHealth()
            } else {
                showToast("Lỗi in thử: \(res.error ?? "không phản hồi")", isError: true)
            }
        } catch {
            showToast("Lỗi in thử: \(error.localizedDescription)", isError: true)
        }
    }

    @discardableResult
    func remotePrintInvoice(id: Int, paper: String? = nil, copies: Int = 1, html: String? = nil) async -> Bool {
        let usePaper = paper ?? remotePrintHealth?.paper ?? "A5"
        let cleanHtml = (html ?? "").isEmpty ? nil : html
        let body = RemotePrintInvoiceBody(paper: usePaper, copies: max(1, copies), html: cleanHtml)
        do {
            let res: RemotePrintActionResponse = try await APIClient.shared.request(
                "/api/remote-print/invoice/\(id)",
                method: "POST",
                body: body
            )
            if res.ok == true {
                showToast("Đã in \(res.invoice_code ?? "hóa đơn") ra \(res.printer ?? "Canon LBP2900")")
                return true
            }
            showToast("Lỗi in Canon: \(res.error ?? "không phản hồi")", isError: true)
            return false
        } catch {
            showToast("Lỗi in Canon: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    @discardableResult
    func remotePrintHTML(html: String, paper: String? = nil, copies: Int = 1, title: String = "Hóa đơn") async -> Bool {
        let usePaper = paper ?? remotePrintHealth?.paper ?? "A5"
        let body = RemotePrintHTMLBody(html: html, paper: usePaper, copies: max(1, copies), title: title)
        do {
            let res: RemotePrintActionResponse = try await APIClient.shared.request(
                "/api/remote-print/html",
                method: "POST",
                body: body
            )
            if res.ok == true {
                showToast("Đã gửi in ra \(res.printer ?? "Canon LBP2900")")
                return true
            }
            showToast("Lỗi in Canon: \(res.error ?? "không phản hồi")", isError: true)
            return false
        } catch {
            showToast("Lỗi in Canon: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    /// Copy an invoice into a fresh POS tab (or current empty tab) and navigate to POS
    func openInvoiceInPos(_ invoice: Invoice, isEditMode: Bool) {
        let mappedItems: [PosCartItem] = (invoice.items ?? []).map { it in
            let prod = it.product_id.flatMap { pid in products.first(where: { $0.id == pid }) }
            return PosCartItem(
                productId: it.product_id ?? 0,
                code: it.product_code ?? prod?.code ?? "",
                name: it.product_name,
                unit: it.unit ?? prod?.unitDisplay ?? "Cái",
                imageUrl: prod?.image_url,
                stockQty: prod?.stock_qty ?? 0,
                costPrice: prod?.cost_price ?? 0,
                basePrice: it.unit_price,
                qty: it.qty,
                discountMode: "vnd",
                discountValue: it.discount ?? 0,
                note: it.note ?? ""
            )
        }

        let targetTabId: UUID
        if isEditMode, let existing = posTabs.first(where: { $0.editingInvoiceId == invoice.id }) {
            targetTabId = existing.id
            activePosTabId = existing.id
        } else if activePosTab.items.isEmpty && activePosTab.editingInvoiceId == nil {
            targetTabId = activePosTab.id
        } else {
            let nextNum = posTabs.count + 1
            let fresh = PosTab.empty(index: nextNum)
            posTabs.append(fresh)
            targetTabId = fresh.id
            activePosTabId = fresh.id
        }

        if let idx = posTabs.firstIndex(where: { $0.id == targetTabId }) {
            posTabs[idx].title = isEditMode ? "Sửa \(invoice.code)" : "Chép \(invoice.code)"
            posTabs[idx].customerId = invoice.customer_id
            posTabs[idx].priceBookId = invoice.price_book_id ?? 1
            posTabs[idx].items = mappedItems
            posTabs[idx].orderDiscount = invoice.discount ?? 0
            posTabs[idx].surcharge = invoice.surcharge ?? 0
            posTabs[idx].paymentMethod = invoice.payment_method ?? "Tiền mặt"
            posTabs[idx].note = invoice.note ?? ""
            posTabs[idx].editingInvoiceId = isEditMode ? invoice.id : nil
            posTabs[idx].editingInvoiceCode = isEditMode ? invoice.code : nil
            savePosTabsToDisk()
        }

        requestedTabRaw = "pos"
        showToast(isEditMode ? "Đang mở sửa HĐ \(invoice.code) tại Bán hàng" : "Đã sao chép HĐ \(invoice.code) ra Bán hàng")
    }

    func updateInvoicePayment(id: Int, amountPaid: Double, method: String, note: String) async throws {
        struct PayEditBody: Encodable {
            let amount_paid: Double
            let payment_method: String
            let note: String
        }
        _ = try await APIClient.shared.requestRaw(
            "/api/invoices/\(id)/payment",
            method: "PUT",
            body: encodeToDict(PayEditBody(amount_paid: amountPaid, payment_method: method, note: note))
        )
        showToast("Đã cập nhật thanh toán hóa đơn")
        await syncAll(force: true)
    }

    func cancelReturnInvoice(id: Int) async throws {
        _ = try await APIClient.shared.requestRaw("/api/returns/\(id)/cancel", method: "POST", body: [:])
        showToast("Đã hủy phiếu đổi/trả hàng")
        await syncAll(force: true)
    }

    // MARK: - Product CRUD, Variants, Merge, Images & Stock Cards

    /// Always reloads the full product catalog immediately and rebuilds search index off Main Thread!
    func forceReloadProducts() async {
        if let loadedP = await fetchProductsSafe() {
            let built = await Self.buildProductIndicesAsync(products: loadedP)
            products = loadedP
            productSearchIndex = built.searchIndex
            productBaseNameNorm = built.baseNameNorm
            childUnitsByMaster = built.childUnits
            productsRevision += 1
            saveCache(loadedP, filename: "products.json")
        }
    }

    /// Fast customer-only refresh (< 20ms) — avoids downloading 7,500+ products when only customer/debt changed!
    func refreshCustomersOnly() async {
        async let cTask = fetchCustomersSafe()
        async let nTask = fetchNotificationsSafe()
        if let loadedC = await cTask {
            let cIdx = await Self.buildCustomerIndexAsync(customers: loadedC)
            customers = loadedC
            customerSearchIndex = cIdx
            saveCache(loadedC, filename: "customers.json")
        }
        if let loadedN = await nTask {
            notifications = loadedN
        }
    }

    func saveProduct(editingId: Int?, payload: ProductUpsertPayload, pendingImageUrl: String? = nil, pendingImageDataUrl: String? = nil) async throws {
        var savedId: Int? = editingId
        if let id = editingId {
            _ = try await APIClient.shared.requestRaw("/api/products/\(id)", method: "PUT", body: encodeToDict(payload))
            showToast("Đã cập nhật hàng hóa")
        } else {
            let data = try await APIClient.shared.requestRaw("/api/products", method: "POST", body: encodeToDict(payload))
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let newId = obj["id"] as? Int, newId > 0 else {
                throw APIError.serverError("Máy chủ không xác nhận tạo hàng hóa mới (kiểm tra lại địa chỉ máy chủ trong Cài đặt)!")
            }
            savedId = newId
            showToast("Đã thêm hàng hóa mới")
        }
        if let pid = savedId, (pendingImageDataUrl != nil || (pendingImageUrl != nil && !(pendingImageUrl ?? "").isEmpty)) {
            _ = try? await setProductImage(productId: pid, imageUrl: pendingImageUrl, imageDataUrl: pendingImageDataUrl, silent: true)
        }
        await forceReloadProducts()
    }

    func createBatchVariants(payload: BatchVariantsPayload) async throws -> BatchVariantsResponse {
        let res: BatchVariantsResponse = try await APIClient.shared.request("/api/products/batch-variants", method: "POST", body: payload)
        let total = res.created ?? payload.variants.count
        showToast("Đã tạo \(total) SKU hàng hóa mới")
        await forceReloadProducts()
        return res
    }

    func mergeProductGroup(payload: MergeGroupPayload) async throws -> MergeGroupResponse {
        let res: MergeGroupResponse = try await APIClient.shared.request("/api/products/merge-group", method: "POST", body: payload)
        showToast("Đã gộp \(res.updated_count ?? payload.items.count) hàng hóa thành nhóm")
        await forceReloadProducts()
        return res
    }

    func deleteProduct(id: Int) async throws {
        _ = try await APIClient.shared.requestRaw("/api/products/\(id)", method: "DELETE")
        products.removeAll(where: { $0.id == id || $0.master_product_id == id })
        productsRevision += 1
        showToast("Đã xóa hàng hóa")
        await forceReloadProducts()
    }

    func bulkDeleteProducts(ids: [Int]) async throws {
        guard !ids.isEmpty else { return }
        _ = try await APIClient.shared.requestRaw("/api/products/bulk-delete", method: "POST", body: ["ids": ids])
        let idSet = Set(ids)
        products.removeAll(where: { idSet.contains($0.id) })
        productsRevision += 1
        showToast("Đã xóa \(ids.count) hàng hóa")
        await forceReloadProducts()
    }

    func fetchProductStockCards(productId: Int) async throws -> [StockCardItem] {
        let res: StockCardsResponse = try await APIClient.shared.request("/api/products/\(productId)/stock-cards")
        return res.stock_cards ?? []
    }

    func searchProductImages(query: String) async throws -> ImageSearchResponse {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return ImageSearchResponse(query: "", images: [], items: [], rate_limited: false)
        }
        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        return try await APIClient.shared.request("/api/products/image-search?q=\(encoded)")
    }

    func setProductImage(productId: Int, imageUrl: String?, imageDataUrl: String?, silent: Bool = false) async throws -> String {
        var body: [String: Any] = [:]
        if let dataUrl = imageDataUrl, !dataUrl.isEmpty {
            body["image_data"] = dataUrl
        } else if let url = imageUrl {
            body["image_url"] = url
        }
        let data = try await APIClient.shared.requestRaw("/api/products/\(productId)/image", method: "POST", body: body)
        let res = try? JSONDecoder().decode(ProductImageUpdateResponse.self, from: data)
        if !silent {
            showToast("Đã cập nhật ảnh sản phẩm")
            await syncAll(force: true)
        }
        return res?.image_url ?? (imageUrl ?? "")
    }

    func autoFillProductImage(productId: Int) async throws -> String? {
        let res: AutoImageResponse = try await APIClient.shared.request("/api/products/\(productId)/auto-image?fill_missing=1", method: "POST")
        if res.rate_limited == true {
            showToast("Đang giới hạn tìm ảnh, thử lại sau vài giây", isError: true)
            return nil
        }
        if let url = res.image_url, !url.isEmpty {
            showToast("Đã tự động điền ảnh sản phẩm")
            await syncAll(force: true)
            return url
        }
        showToast("Không tìm thấy ảnh phù hợp cho sản phẩm này", isError: true)
        return nil
    }

    func updateProductPriceBookPrice(productId: Int, priceBookId: Int, value: Double) async throws {
        let field = priceBookId == 1 ? "sale_price" : "price_book"
        let payload = PriceBookUpdatePayload(product_id: productId, price_book_id: priceBookId, field: field, value: value)
        _ = try await APIClient.shared.requestRaw("/api/price-books/update-price", method: "PUT", body: encodeToDict(payload))
        showToast("Đã cập nhật bảng giá")
        await syncAll(force: true)
    }

    // MARK: - Barcode Config & 203 DPI LAN TSPL Label Printing

    var barcodeConfig: BarcodePrintConfig {
        BarcodePrintConfig.decode(from: settings.barcode_config_json)
    }

    func saveBarcodeConfig(_ cfg: BarcodePrintConfig) async {
        struct Wrapper: Encodable { let config: BarcodePrintConfig }
        if let data = try? JSONEncoder().encode(cfg),
           let str = String(data: data, encoding: .utf8) {
            settings.barcode_config_json = str
            saveCache(settings, filename: "settings.json")
        }
        _ = try? await APIClient.shared.requestRaw("/api/barcode-config", method: "PUT", body: encodeToDict(Wrapper(config: cfg)))
    }

    func printLabelsTSPL(rowsBase64: [String], hostOverride: String? = nil, portOverride: Int? = nil) async throws -> TSPLPrintResponse {
        struct Body: Encodable {
            let host: String
            let port: Int
            let rows: [String]
        }
        let host = (hostOverride ?? settings.label_printer_host ?? "192.168.1.5").trimmingCharacters(in: .whitespacesAndNewlines)
        let port = portOverride ?? settings.label_printer_port ?? 9100
        let res: TSPLPrintResponse = try await APIClient.shared.request(
            "/api/print-labels-tspl",
            method: "POST",
            body: Body(host: host, port: port, rows: rowsBase64)
        )
        showToast("Đã in \(res.printed_rows ?? rowsBase64.count) hàng tem tới \(res.printer ?? host)")
        return res
    }

    // MARK: - Native AI Purchase Import

    func fetchAIPendingInvoices() async throws -> [AIPendingSummary] {
        let res: AIPendingListResponse = try await APIClient.shared.request("/api/ai/pending-invoices")
        let list = res.pending ?? []
        aiPendingCount = list.count
        return list
    }

    func fetchAIPendingDetail(id: Int) async throws -> AIPendingDetailInner? {
        let res: AIPendingDetailResponse = try await APIClient.shared.request("/api/ai/pending-invoices/\(id)")
        return res.pending
    }

    func deleteAIPendingInvoice(id: Int) async throws {
        _ = try await APIClient.shared.requestRaw("/api/ai/pending-invoices/\(id)", method: "DELETE")
        aiPendingCount = max(0, aiPendingCount - 1)
        showToast("Đã xóa đơn AI chờ duyệt")
    }

    /// Saves live review progress (including per-line `verified` checkmarks) back to server pending invoice
    func saveAIPendingDraft(pendingId: Int?, draft: [String: Any], images: [String]) async throws -> Int? {
        if let pid = pendingId {
            _ = try await APIClient.shared.requestRaw("/api/ai/pending-invoices/\(pid)", method: "PUT", body: ["draft": draft])
            return pid
        } else {
            let data = try await APIClient.shared.requestRaw("/api/ai/pending-invoices", method: "POST", body: ["draft": draft, "images": images])
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let newId = obj["pending_id"] as? Int {
                aiPendingCount += 1
                return newId
            }
            return nil
        }
    }

    func parseAIPurchaseInvoice(imageDataList: [String]?, invoiceUrl: String?) async throws -> AIParsedInvoice {
        struct ParseBody: Encodable {
            let image_data_list: [String]?
            let invoice_url: String?
        }
        let res: AIParsedInvoice = try await APIClient.shared.request(
            "/api/ai/parse-purchase-invoice",
            method: "POST",
            body: ParseBody(image_data_list: imageDataList, invoice_url: invoiceUrl)
        )
        return res
    }

    func confirmAIPurchaseImport(payload: AIConfirmImportPayload) async throws -> AIConfirmImportResponse {
        let res: AIConfirmImportResponse = try await APIClient.shared.request(
            "/api/ai/confirm-purchase-import",
            method: "POST",
            body: payload
        )
        guard res.ok == true || !(res.po_code ?? res.code ?? "").isEmpty else {
            throw APIError.serverError("Máy chủ không xác nhận duyệt nhập kho. Vui lòng kiểm tra lại!")
        }
        let codeStr = res.po_code ?? res.code ?? ""
        showToast("Đã duyệt nhập kho \(codeStr) thành công!")
        await syncAll(force: true)
        return res
    }

    // MARK: - POS Ghi Tay (Aliases + AI OCR) & Sales Returns

    func fetchGhiTayAliases() async throws -> [GhiTayAliasRule] {
        let res: GhiTayAliasesResponse = try await APIClient.shared.request("/api/pos-ghitay/aliases")
        return res.aliases ?? []
    }

    func saveGhiTayAliases(_ rules: [GhiTayAliasRule]) async throws -> [GhiTayAliasRule] {
        struct Body: Encodable { let aliases: [GhiTayAliasRule] }
        let res: GhiTayAliasesResponse = try await APIClient.shared.request(
            "/api/pos-ghitay/aliases",
            method: "PUT",
            body: Body(aliases: rules)
        )
        showToast("Đã lưu \(rules.count) quy tắc viết tắt")
        return res.aliases ?? rules
    }

    func runGhiTayOCR(images: [String], text: String?) async throws -> [GhiTayOCRItem] {
        struct Body: Encodable {
            let images: [String]
            let text: String?
        }
        let res: GhiTayOCRResponse = try await APIClient.shared.request(
            "/api/pos-ghitay/ocr",
            method: "POST",
            body: Body(images: images, text: text)
        )
        return res.items ?? []
    }

    func searchReturnInvoices(query: String, invoiceId: Int? = nil, includeReturned: Bool = true) async throws -> [ReturnSearchInvoice] {
        var params: [String] = []
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty, let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            params.append("q=\(encoded)")
        }
        if let invId = invoiceId {
            params.append("invoice_id=\(invId)")
        }
        if includeReturned {
            params.append("include_returned=1")
        }
        let path = params.isEmpty ? "/api/returns/search" : "/api/returns/search?\(params.joined(separator: "&"))"
        let res: ReturnSearchResponse = try await APIClient.shared.request(path)
        return res.invoices ?? []
    }

    func submitReturnInvoice(_ payload: ReturnCreatePayload) async throws -> ReturnCreateResponse {
        let res: ReturnCreateResponse = try await APIClient.shared.request("/api/returns", method: "POST", body: payload)
        guard res.ok == true || !(res.return_code ?? "").isEmpty else {
            throw APIError.serverError("Máy chủ không xác nhận tạo phiếu đổi/trả hàng. Dữ liệu CHƯA được lưu!")
        }
        showToast("Đã tạo phiếu \(res.return_code ?? "") thành công!")
        await syncAll(force: true)
        return res
    }

    // MARK: - Customer CRUD & Debt

    func saveCustomer(editingId: Int?, payload: CustomerUpsertPayload) async throws -> Customer? {
        let res: CustomerSingleResponse
        if let id = editingId {
            res = try await APIClient.shared.request("/api/customers/\(id)", method: "PUT", body: payload)
            guard res.customer != nil || res.ok == true else {
                throw APIError.serverError("Máy chủ không xác nhận cập nhật khách hàng!")
            }
            showToast("Đã cập nhật thông tin khách hàng")
        } else {
            res = try await APIClient.shared.request("/api/customers", method: "POST", body: payload)
            guard res.customer != nil || res.ok == true else {
                throw APIError.serverError("Máy chủ không xác nhận thêm khách hàng mới!")
            }
            showToast("Đã thêm khách hàng mới")
        }
        await refreshCustomersOnly()
        return res.customer
    }

    func deleteCustomer(id: Int) async throws {
        _ = try await APIClient.shared.requestRaw("/api/customers/\(id)", method: "DELETE")
        customers.removeAll(where: { $0.id == id })
        for i in posTabs.indices where posTabs[i].customerId == id {
            posTabs[i].customerId = nil
        }
        savePosTabsToDisk()
        showToast("Đã xóa khách hàng")
        await refreshCustomersOnly()
    }

    func payCustomerDebt(customerId: Int, amount: Double, method: String, note: String) async throws -> PayDebtResponse {
        struct PayBody: Encodable {
            let idempotency_key: String
            let amount: Double
            let payment_method: String
            let note: String
        }
        let body = PayBody(
            idempotency_key: "ios_pay_\(UUID().uuidString)",
            amount: amount,
            payment_method: method,
            note: note
        )
        let res: PayDebtResponse = try await APIClient.shared.request("/api/customers/\(customerId)/pay-debt", method: "POST", body: body)
        guard res.ok == true || res.paid_amount != nil || res.new_debt != nil else {
            throw APIError.serverError("Máy chủ không xác nhận phiếu thu nợ! Dữ liệu CHƯA được lưu.")
        }
        showToast("Đã thu nợ \(NHFormat.moneyVND(res.paid_amount ?? amount))")
        await refreshCustomersOnly()
        return res
    }

    func adjustCustomerDebt(customerId: Int, newDebt: Double, note: String) async throws {
        struct AdjBody: Encodable {
            let new_debt: Double
            let note: String
        }
        _ = try await APIClient.shared.requestRaw("/api/customers/\(customerId)/adjust-debt", method: "POST", body: encodeToDict(AdjBody(new_debt: newDebt, note: note)))
        showToast("Đã điều chỉnh công nợ")
        await refreshCustomersOnly()
    }

    func cancelInvoice(id: Int) async throws {
        _ = try await APIClient.shared.requestRaw("/api/invoices/\(id)/cancel", method: "POST", body: [:])
        showToast("Đã hủy hóa đơn và hoàn kho")
        await syncAll(force: true)
    }

    func saveSettings(_ payload: StoreSettingsUpdatePayload) async throws {
        let res: SettingsResponse = try await APIClient.shared.request("/api/settings", method: "PUT", body: payload)
        settings = res.settings
        saveCache(res.settings, filename: "settings.json")
        showToast("Đã lưu cài đặt hệ thống")
    }

    // MARK: - Local Disk Persistence

    private func cacheURL(_ filename: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return dir.appendingPathComponent("nh_\(filename)")
    }

    private func docsURL(_ filename: String) -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return dir.appendingPathComponent("nh_\(filename)")
    }

    private func saveCache<T: Encodable>(_ value: T, filename: String) {
        let url = cacheURL(filename)
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(value) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadCache<T: Decodable>(_ type: T.Type, filename: String) -> T? {
        guard let data = try? Data(contentsOf: cacheURL(filename)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func savePosTabsToDisk(pushToServer: Bool = true, forcePush: Bool = false) {
        let tabs = posTabs
        let url = docsURL("pos_tabs.json")
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(tabs) {
                try? data.write(to: url, options: .atomic)
            }
        }
        if pushToServer && !isApplyingRemoteDrafts {
            schedulePosDraftPush(force: forcePush)
        }
    }

    // MARK: - 2-Way Realtime POS Parked Tabs Sync (/api/pos-drafts & SSE Stream)

    private func parseFlexibleInt(_ val: Any?) -> Int? {
        if let n = val as? Int { return n }
        if let n = val as? Int64 { return Int(n) }
        if let n = val as? Double { return Int(n) }
        if let s = val as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            return Int(trimmed)
        }
        return nil
    }

    private func parseFlexibleInt64(_ val: Any?) -> Int64? {
        if let n = val as? Int64 { return n }
        if let n = val as? Int { return Int64(n) }
        if let n = val as? Double { return Int64(n) }
        if let s = val as? String {
            return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private func parseFlexibleDouble(_ val: Any?, fallback: Double = 0) -> Double {
        if let n = val as? Double { return n }
        if let n = val as? Int { return Double(n) }
        if let n = val as? NSNumber { return n.doubleValue }
        if let s = val as? String {
            return Double(s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? fallback
        }
        return fallback
    }

    private func decodeRemotePosTabs(from draftsDict: [String: Any]) -> (tabs: [PosTab], activeServerTabId: Int64?) {
        guard let rawTabs = draftsDict["posTabs"] as? [[String: Any]], !rawTabs.isEmpty else {
            return ([], nil)
        }
        // Preserve existing UUIDs for matching serverTabId so SwiftUI keeps smooth focus & scroll
        var uuidByServerId: [Int64: UUID] = [:]
        for existing in posTabs {
            uuidByServerId[existing.serverTabId] = existing.id
        }

        var mappedTabs: [PosTab] = []
        mappedTabs.reserveCapacity(rawTabs.count)

        for (idx, rt) in rawTabs.enumerated() {
            let sId = parseFlexibleInt64(rt["id"]) ?? Int64(Date().timeIntervalSince1970 * 1000) + Int64(idx)
            let title = (rt["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanTitle = (title == nil || title!.isEmpty) ? "Hóa đơn \(idx + 1)" : title!
            let custId = parseFlexibleInt(rt["customer_id"])
            let pbId = parseFlexibleInt(rt["price_book_id"]) ?? 1
            let orderDisc = parseFlexibleDouble(rt["discount"], fallback: 0)
            let surch = parseFlexibleDouble(rt["surcharge"], fallback: 0)
            let payMethod = (rt["payment_method"] as? String) ?? "Tiền mặt"
            let noteStr = (rt["note"] as? String) ?? ""
            let editId = parseFlexibleInt(rt["editing_invoice_id"])
            let editCode = rt["editing_invoice_code"] as? String
            let seller = (rt["seller_name"] as? String) ?? "Trình Nam Hùng"
            let channel = (rt["sale_channel"] as? String) ?? "Bán trực tiếp"
            let sLabel = (rt["surcharge_label"] as? String) ?? "Phí giao hàng/ Phụ phí"
            let shipAddr = (rt["ship_address"] as? String) ?? ""

            var items: [PosCartItem] = []
            if let rawItems = rt["items"] as? [[String: Any]] {
                for ri in rawItems {
                    guard let pid = parseFlexibleInt(ri["product_id"]) else { continue }
                    let localProd = products.first(where: { $0.id == pid })
                    let code = (ri["code"] as? String) ?? localProd?.code ?? ""
                    let name = (ri["name"] as? String) ?? localProd?.displayName ?? ""
                    let unit = (ri["unit"] as? String) ?? localProd?.unitDisplay ?? "Cái"
                    let stock = parseFlexibleDouble(ri["stock_qty"], fallback: localProd?.stock_qty ?? 0)
                    let qty = parseFlexibleDouble(ri["qty"], fallback: 1)
                    let baseP = parseFlexibleDouble(ri["unit_price"], fallback: localProd?.price(for: pbId) ?? 0)
                    let dMode = (ri["discMode"] as? String) ?? "vnd"
                    let dVal = parseFlexibleDouble(ri["discValue"], fallback: parseFlexibleDouble(ri["discount"], fallback: 0))
                    let d2 = parseFlexibleDouble(ri["discount2"], fallback: 0)
                    let d2Mode = (ri["disc2Mode"] as? String) ?? "pct"
                    let d2Val = parseFlexibleDouble(ri["disc2Value"], fallback: 0)
                    let itNote = (ri["note"] as? String) ?? ""

                    var ci = PosCartItem(
                        productId: pid,
                        code: code,
                        name: name,
                        unit: unit,
                        imageUrl: localProd?.image_url,
                        stockQty: stock,
                        costPrice: localProd?.cost_price ?? 0,
                        basePrice: baseP,
                        qty: qty,
                        discountMode: dMode,
                        discountValue: dVal,
                        note: itNote
                    )
                    ci.discount2 = d2
                    ci.disc2Mode = d2Mode
                    ci.disc2Value = d2Val
                    if ri["ck1_pct"] != nil { ci.ck1Pct = parseFlexibleDouble(ri["ck1_pct"]) }
                    if ri["ck2_pct"] != nil { ci.ck2Pct = parseFlexibleDouble(ri["ck2_pct"]) }
                    if ri["ck_vnd"] != nil { ci.ckVnd = parseFlexibleDouble(ri["ck_vnd"]) }
                    if let cki = ri["_ck_init"] as? Bool { ci.ckInit = cki }
                    items.append(ci)
                }
            }

            var tab = PosTab(
                id: uuidByServerId[sId] ?? UUID(),
                title: cleanTitle,
                customerId: custId,
                priceBookId: pbId,
                items: items,
                orderDiscount: orderDisc,
                surcharge: surch,
                paymentMethod: payMethod,
                note: noteStr,
                editingInvoiceId: editId,
                editingInvoiceCode: editCode
            )
            tab.serverTabId = sId
            tab.sellerName = seller
            tab.saleChannel = channel
            tab.surchargeLabel = sLabel
            tab.shipAddress = shipAddr
            mappedTabs.append(tab)
        }

        let activeSId = parseFlexibleInt64(draftsDict["activePosTabId"])
        return (mappedTabs, activeSId)
    }

    private func encodePosTabsForServer(force: Bool) -> [String: Any] {
        let activeServerId = activePosTab.serverTabId
        let encodedTabs: [[String: Any]] = posTabs.map { tab in
            let encodedItems: [[String: Any]] = tab.items.map { it in
                var dict: [String: Any] = [
                    "product_id": it.productId,
                    "code": it.code,
                    "name": it.name,
                    "unit": it.unit,
                    "stock_qty": it.stockQty,
                    "qty": it.qty,
                    "unit_price": it.basePrice,
                    "orig_unit_price": it.basePrice,
                    "discount": it.discountPerUnit,
                    "discount2": it.discount2,
                    "note": it.note,
                    "discMode": it.discountMode,
                    "discValue": it.discountValue,
                    "disc2Mode": it.disc2Mode,
                    "disc2Value": it.disc2Value
                ]
                if let c1 = it.ck1Pct { dict["ck1_pct"] = c1 }
                if let c2 = it.ck2Pct { dict["ck2_pct"] = c2 }
                if let cv = it.ckVnd { dict["ck_vnd"] = cv }
                if let ci = it.ckInit { dict["_ck_init"] = ci }
                return dict
            }
            var tDict: [String: Any] = [
                "id": tab.serverTabId,
                "name": tab.title,
                "customer_id": tab.customerId != nil ? tab.customerId! : "",
                "price_book_id": tab.priceBookId,
                "seller_name": tab.sellerName,
                "sale_channel": tab.saleChannel,
                "items": encodedItems,
                "discount": tab.orderDiscount,
                "surcharge": tab.surcharge,
                "surcharge_label": tab.surchargeLabel,
                "amount_paid": NSNull(),
                "payment_method": tab.paymentMethod,
                "note": tab.note,
                "ship_address": tab.shipAddress
            ]
            if let eid = tab.editingInvoiceId { tDict["editing_invoice_id"] = eid }
            if let ecode = tab.editingInvoiceCode { tDict["editing_invoice_code"] = ecode }
            return tDict
        }
        return [
            "clientId": posClientId,
            "base_rev": posDraftRev,
            "force": force,
            "posTabs": encodedTabs,
            "activePosTabId": activeServerId,
            "posMode": remotePosMode,
            "posBarcodeMode": remotePosBarcodeMode,
            "barcodeQueue": []
        ]
    }

    private func applyRemotePosDrafts(_ draftsDict: [String: Any], rev: Int, isLiveRemoteUpdate: Bool) {
        if let mode = draftsDict["posMode"] as? String, !mode.isEmpty {
            remotePosMode = mode
        }
        if let bMode = draftsDict["posBarcodeMode"] as? Bool {
            remotePosBarcodeMode = bMode
        }
        let decoded = decodeRemotePosTabs(from: draftsDict)
        guard !decoded.tabs.isEmpty else {
            if rev > posDraftRev { posDraftRev = rev }
            posDraftHydratedOnce = true
            return
        }

        let prevActiveServerId = activePosTab.serverTabId
        isApplyingRemoteDrafts = true
        posTabs = decoded.tabs
        if isLiveRemoteUpdate, let same = decoded.tabs.first(where: { $0.serverTabId == prevActiveServerId }) {
            activePosTabId = same.id
        } else if let targetSId = decoded.activeServerTabId,
                  let target = decoded.tabs.first(where: { $0.serverTabId == targetSId }) {
            activePosTabId = target.id
        } else {
            activePosTabId = decoded.tabs[0].id
        }
        if rev > posDraftRev { posDraftRev = rev }
        posDraftHydratedOnce = true
        savePosTabsToDisk(pushToServer: false)
        isApplyingRemoteDrafts = false
    }

    func fetchPosDraftsFromServer(force: Bool = false) async {
        do {
            let data = try await APIClient.shared.requestRaw("/api/pos-drafts", method: "GET")
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let remoteRev = parseFlexibleInt(json["rev"]) ?? 0
            guard let drafts = json["drafts"] as? [String: Any] else {
                posDraftHydratedOnce = true
                return
            }
            if force || !posDraftHydratedOnce || remoteRev > posDraftRev {
                applyRemotePosDrafts(drafts, rev: remoteRev, isLiveRemoteUpdate: posDraftHydratedOnce)
            }
        } catch {
            // Keep offline local tabs untouched if server unreachable
        }
    }

    private func schedulePosDraftPush(force: Bool = false) {
        posDraftPushTask?.cancel()
        let task = Task { [weak self] in
            if !force {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.pushPosDraftsToServer(force: force)
            if !Task.isCancelled {
                self.posDraftPushTask = nil
            }
        }
        posDraftPushTask = task
    }

    private func pushPosDraftsToServer(force: Bool) async {
        // Never overwrite server drafts before initial hydration unless explicitly forced
        if !posDraftHydratedOnce && !force {
            await fetchPosDraftsFromServer(force: true)
            return
        }
        let body = encodePosTabsForServer(force: force)
        do {
            let data = try await APIClient.shared.requestRaw("/api/pos-drafts", method: "POST", body: body)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if let ok = json["ok"] as? Bool, ok, let newRev = parseFlexibleInt(json["rev"]) {
                posDraftRev = max(posDraftRev, newRev)
            } else if let stale = json["stale"] as? Bool, stale,
                      let remoteRev = parseFlexibleInt(json["rev"]),
                      let drafts = json["drafts"] as? [String: Any] {
                applyRemotePosDrafts(drafts, rev: remoteRev, isLiveRemoteUpdate: true)
            }
        } catch {
            // Offline: stays safely saved on disk
        }
    }

    func restartPosDraftSSE() {
        posDraftSseTask?.cancel()
        posDraftSseTask = nil
        startPosDraftSSE()
    }

    func restartNotifSSE() {
        notifSseTask?.cancel()
        notifSseTask = nil
        startNotifSSE()
    }

    private func startNotifSSE() {
        notifSseTask?.cancel()
        notifSseTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let (session, req) = APIClient.shared.makeSSERequest("/api/notifications/stream") else {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    continue
                }
                do {
                    let (bytes, resp) = try await session.bytes(for: req)
                    if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        continue
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data:") else { continue }
                        let payloadStr = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let rawData = payloadStr.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
                            continue
                        }
                        if (obj["type"] as? String) == "zalo_send_result" {
                            let qid = (obj["queue_id"] as? String) ?? ""
                            if !qid.isEmpty {
                                if self.seenZaloResultIds.contains(qid) { continue }
                                self.seenZaloResultIds.insert(qid)
                                if self.seenZaloResultIds.count > 100 {
                                    self.seenZaloResultIds.removeAll()
                                }
                            }
                            let isOk = (obj["ok"] as? Bool) ?? true
                            let msg = ((obj["message"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            self.showToast(msg.isEmpty ? (isOk ? "Đã gửi Zalo thành công" : "Gửi Zalo thất bại") : msg, isError: !isOk)
                            Task { await self.refreshZaloSummary() }
                        }
                    }
                } catch {
                    // Connection dropped or app backgrounded — retry cleanly
                }
                if !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                }
            }
        }
    }

    func refreshZaloSummary() async {
        if let state: ZaloStateResponse = try? await APIClient.shared.request("/api/zalo-hub/proxy/api/state") {
            zaloBrowserStatus = state.browser?.status ?? ""
            let q = state.queue ?? []
            zaloPendingCount = q.filter { $0.status == "pending_approval" || $0.status == "failed" }.count
            zaloQuickSendEnabled = state.config?.features?["posQuickSendButton"] ?? false
        }
    }

    @discardableResult
    func sendReceiptImageToZalo(context: ZaloReceiptContext, image: UIImage?) async -> Bool {
        var imageDataUrl = ""
        if let img = image, let png = img.pngData() {
            imageDataUrl = "data:image/png;base64,\(png.base64EncodedString())"
        }
        var body: [String: Any] = [
            "source": context.source,
            "customer_phone": context.customerPhone ?? "",
            "imageDataUrl": imageDataUrl,
            "text": imageDataUrl.isEmpty ? context.fallbackText : "",
            "meta": context.meta
        ]
        if let cid = context.customerId, cid > 0 {
            body["customer_id"] = cid
        }
        do {
            let data = try await APIClient.shared.requestRaw("/api/zalo-hub/quick-send", method: "POST", body: body)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let ok = obj["ok"] as? Bool, !ok {
                    let err = (obj["error"] as? String) ?? "Không gửi được sang Zalo Hub"
                    showToast(err, isError: true)
                    return false
                }
                let target = ((obj["target"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                showToast(target.isEmpty ? "Đã xếp hàng gửi Zalo" : "Đã gửi Zalo → \(target)")
                Task { await self.refreshZaloSummary() }
                return true
            }
            showToast("Đã gửi sang Zalo Hub")
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    private func startPosDraftSSE() {
        posDraftSseTask?.cancel()
        posDraftSseTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let (session, req) = APIClient.shared.makeSSERequest("/api/pos-drafts/stream") else {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    continue
                }
                do {
                    let (bytes, resp) = try await session.bytes(for: req)
                    if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        continue
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data:") else { continue }
                        let payloadStr = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let rawData = payloadStr.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
                            continue
                        }
                        let cid = (obj["clientId"] as? String) ?? ""
                        let remoteRev = self.parseFlexibleInt(obj["rev"]) ?? 0
                        if cid == self.posClientId { continue }
                        if let drafts = obj["drafts"] as? [String: Any], remoteRev > self.posDraftRev {
                            // Wait briefly if a local push is scheduled so we don't clobber active typing
                            if self.posDraftPushTask == nil || !self.posDraftHydratedOnce {
                                self.applyRemotePosDrafts(drafts, rev: remoteRev, isLiveRemoteUpdate: true)
                            }
                        }
                    }
                } catch {
                    // Connection dropped or app backgrounded — retry cleanly
                }
                if !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
    }

    private func saveSavedDraftsToDisk() {
        let list = savedDrafts
        let url = docsURL("saved_pos_drafts.json")
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(list) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func fetchSavedDraftsFromServer() async {
        if let res: SavedPosDraftsResponse = try? await APIClient.shared.request("/api/saved-drafts"),
           let list = res.drafts {
            savedDrafts = list
            saveSavedDraftsToDisk()
        }
    }

    func saveActiveTabAsDraft() async -> SavedPosDraft? {
        let tab = activePosTab
        guard !tab.items.isEmpty else {
            showToast("Giỏ hàng đang trống", isError: true)
            return nil
        }
        let custName = customer(for: tab.customerId)?.name ?? "Khách lẻ"
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy HH:mm"
        let nowStr = df.string(from: Date())
        let draft = SavedPosDraft(
            id: "nhap_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))",
            title: custName == "Khách lẻ" ? "Đơn nháp \(nowStr)" : custName,
            savedAt: nowStr,
            customerId: tab.customerId,
            customerName: custName,
            priceBookId: tab.priceBookId,
            items: tab.items,
            orderDiscount: tab.orderDiscount,
            surcharge: tab.surcharge,
            paymentMethod: tab.paymentMethod,
            note: tab.note
        )

        savedDrafts.removeAll(where: { $0.id == draft.id })
        savedDrafts.insert(draft, at: 0)
        if savedDrafts.count > 100 { savedDrafts = Array(savedDrafts.prefix(100)) }
        saveSavedDraftsToDisk()

        // Sync to server so saved drafts persist across reinstalls/devices
        struct SaveBody: Encodable { let draft: SavedPosDraft }
        let _: SavedPosDraftsResponse? = try? await APIClient.shared.request("/api/saved-drafts", method: "POST", body: SaveBody(draft: draft))

        // Reset current POS tab so user can immediately sell the next order
        if posTabs.count > 1 {
            posTabs.removeAll(where: { $0.id == tab.id })
            activePosTabId = posTabs[0].id
            savePosTabsToDisk(pushToServer: false)
        } else {
            var cleared = PosTab.empty(index: 1)
            cleared.id = tab.id
            posTabs[activePosTabIndex] = cleared
            savePosTabsToDisk(pushToServer: false)
        }
        await pushPosDraftsToServer(force: true)
        showToast("Đã lưu đơn nháp (\(custName) · \(NHFormat.moneyVND(draft.totalPayable)))")
        return draft
    }

    func restoreSavedDraftToPos(_ draft: SavedPosDraft) {
        let targetTabId: UUID
        if activePosTab.items.isEmpty && activePosTab.editingInvoiceId == nil {
            targetTabId = activePosTab.id
        } else {
            let fresh = PosTab.empty(index: posTabs.count + 1)
            posTabs.append(fresh)
            targetTabId = fresh.id
            activePosTabId = fresh.id
        }

        if let idx = posTabs.firstIndex(where: { $0.id == targetTabId }) {
            posTabs[idx].title = draft.customerName == "Khách lẻ" ? "Đơn nháp" : draft.customerName
            posTabs[idx].customerId = draft.customerId
            posTabs[idx].priceBookId = draft.priceBookId
            posTabs[idx].items = draft.items
            posTabs[idx].orderDiscount = draft.orderDiscount
            posTabs[idx].surcharge = draft.surcharge
            posTabs[idx].paymentMethod = draft.paymentMethod
            posTabs[idx].note = draft.note
            posTabs[idx].editingInvoiceId = nil
            posTabs[idx].editingInvoiceCode = nil
            savePosTabsToDisk()
        }

        savedDrafts.removeAll(where: { $0.id == draft.id })
        saveSavedDraftsToDisk()
        Task {
            let enc = draft.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? draft.id
            _ = try? await APIClient.shared.requestRaw("/api/saved-drafts/\(enc)", method: "DELETE")
        }
        showToast("Đã mở đơn nháp ra Bán hàng")
    }

    func deleteSavedDraft(id: String) {
        savedDrafts.removeAll(where: { $0.id == id })
        saveSavedDraftsToDisk()
        Task {
            let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
            _ = try? await APIClient.shared.requestRaw("/api/saved-drafts/\(enc)", method: "DELETE")
        }
        showToast("Đã xóa đơn nháp")
    }

    private func savedDraftTimestamp(_ d: SavedPosDraft, fallbackIdx: Int) -> TimeInterval {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "dd/MM/yyyy HH:mm"
        if let dt = df.date(from: d.savedAt.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return dt.timeIntervalSince1970
        }
        // Fallback: extract unix epoch from id like "nhap_1796552944_abc123"
        if d.id.hasPrefix("nhap_") {
            let parts = d.id.split(separator: "_")
            if parts.count >= 2, let raw = Double(parts[1]) {
                return raw > 1e12 ? raw / 1000.0 : raw
            }
        }
        // savedDrafts is newest-first so higher index means older
        return Double(Int.max - fallbackIdx)
    }

    func priceBookName(for id: Int) -> String {
        priceBooks.first(where: { $0.id == id })?.name ?? "Bảng giá chung"
    }

    func oldestSavedDraft(among ids: Set<String>) -> SavedPosDraft? {
        let indexed = savedDrafts.enumerated().filter { ids.contains($0.element.id) }
        guard !indexed.isEmpty else { return nil }
        return indexed.min { a, b in
            let ta = savedDraftTimestamp(a.element, fallbackIdx: a.offset)
            let tb = savedDraftTimestamp(b.element, fallbackIdx: b.offset)
            if ta != tb { return ta < tb }
            return a.offset > b.offset
        }?.element
    }

    func mergeSavedDrafts(ids: Set<String>) async -> SavedPosDraft? {
        let indexed = savedDrafts.enumerated().filter { ids.contains($0.element.id) }
        guard indexed.count >= 2 else {
            showToast("Chọn ít nhất 2 đơn nháp để gộp", isError: true)
            return nil
        }
        // Sort OLDEST first so price book follows the oldest selected draft!
        let sorted = indexed.sorted { a, b in
            let ta = savedDraftTimestamp(a.element, fallbackIdx: a.offset)
            let tb = savedDraftTimestamp(b.element, fallbackIdx: b.offset)
            if ta != tb { return ta < tb }
            return a.offset > b.offset
        }.map { $0.element }

        let oldest = sorted[0]
        let targetPbId = oldest.priceBookId
        let pbName = priceBookName(for: targetPbId)

        var chosenCustId = oldest.customerId
        var chosenCustName = oldest.customerName
        if chosenCustId == nil, let firstNamed = sorted.first(where: { $0.customerId != nil }) {
            chosenCustId = firstNamed.customerId
            chosenCustName = firstNamed.customerName
        }

        var mergedItems: [PosCartItem] = []
        var totalOrderDisc: Double = 0
        var totalSurcharge: Double = 0
        var notes: [String] = []

        for draft in sorted {
            totalOrderDisc += draft.orderDiscount
            totalSurcharge += draft.surcharge
            let n = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty && !notes.contains(n) {
                notes.append(n)
            }
            let needReprice = draft.priceBookId != targetPbId
            for rawIt in draft.items {
                var it = rawIt
                if needReprice, let prod = products.first(where: { $0.id == it.productId }) {
                    it.basePrice = prod.price(for: targetPbId)
                }
                let itNote = it.note.trimmingCharacters(in: .whitespacesAndNewlines)
                if let matchIdx = mergedItems.firstIndex(where: { m in
                    m.productId == it.productId
                    && m.unit == it.unit
                    && m.basePrice == it.basePrice
                    && m.discountMode == it.discountMode
                    && m.discountValue == it.discountValue
                    && m.discount2 == it.discount2
                    && m.note.trimmingCharacters(in: .whitespacesAndNewlines) == itNote
                }) {
                    mergedItems[matchIdx].qty = ((mergedItems[matchIdx].qty + it.qty) * 10000).rounded() / 10000
                } else {
                    it.id = UUID()
                    mergedItems.append(it)
                }
            }
        }

        let merged = SavedPosDraft(
            id: oldest.id,
            title: chosenCustName == "Khách lẻ" ? oldest.title : chosenCustName,
            savedAt: oldest.savedAt,
            customerId: chosenCustId,
            customerName: chosenCustName,
            priceBookId: targetPbId,
            items: mergedItems,
            orderDiscount: totalOrderDisc,
            surcharge: totalSurcharge,
            paymentMethod: oldest.paymentMethod,
            note: notes.joined(separator: " | ")
        )

        let absorbedIds = sorted.dropFirst().map { $0.id }
        savedDrafts.removeAll(where: { ids.contains($0.id) })
        savedDrafts.insert(merged, at: 0)
        saveSavedDraftsToDisk()

        struct SaveBody: Encodable { let draft: SavedPosDraft }
        let _: SavedPosDraftsResponse? = try? await APIClient.shared.request("/api/saved-drafts", method: "POST", body: SaveBody(draft: merged))
        for aid in absorbedIds {
            let enc = aid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? aid
            _ = try? await APIClient.shared.requestRaw("/api/saved-drafts/\(enc)", method: "DELETE")
        }

        showToast("Đã gộp \(sorted.count) đơn nháp · \(pbName)")
        return merged
    }

    // MARK: - Stock Takes (Kiểm kho & Cân bằng)

    func fetchStockTakes() async throws -> [StockTakeRecord] {
        let res: StockTakesListResponse = try await APIClient.shared.request("/api/stock-takes")
        return res.stockTakes ?? []
    }

    func submitStockTake(_ payload: StockTakeCreatePayload) async throws -> StockTakeCreateResponse {
        let res: StockTakeCreateResponse = try await APIClient.shared.request("/api/stock-takes", method: "POST", body: payload)
        guard res.id != nil || !(res.code ?? "").isEmpty else {
            throw APIError.serverError("Máy chủ không xác nhận lưu phiếu kiểm kho! Dữ liệu CHƯA được cập nhật.")
        }
        await forceReloadProducts()
        return res
    }

    // MARK: - Purchase Orders (Lịch sử nhập hàng NCC & AI)

    func fetchPurchaseOrders() async throws -> [PurchaseOrderRecord] {
        let res: PurchaseOrdersListResponse = try await APIClient.shared.request("/api/purchase-orders")
        return res.purchase_orders ?? []
    }

    func fetchPurchaseOrderDetail(id: Int) async throws -> PurchaseOrderRecord? {
        let res: PurchaseOrderSingleResponse = try await APIClient.shared.request("/api/purchase-orders/\(id)")
        return res.purchase_order
    }

    func cancelPurchaseOrder(id: Int, code: String) async throws {
        _ = try await APIClient.shared.requestRaw("/api/purchase-orders/\(id)/cancel", method: "POST", body: [:])
        await forceReloadProducts()
        showToast("Đã hủy phiếu nhập \(code)")
    }

    // MARK: - Persisted Sync Versions & Async Disk Cache Hydration

    private var syncVersionScopeKey: String {
        "\(serverURL)|\(isStaffMode ? "staff" : "owner")"
    }

    private func loadSyncVersionsFromDefaults() {
        let ud = UserDefaults.standard
        if ud.string(forKey: "nh_sync_scope") == syncVersionScopeKey {
            lastProductsVer = ud.string(forKey: "nh_sync_products_ver") ?? ""
            lastCustomersVer = ud.string(forKey: "nh_sync_customers_ver") ?? ""
            lastMetadataVer = ud.string(forKey: "nh_sync_metadata_ver") ?? ""
            lastMutSeq = ud.object(forKey: "nh_sync_mut_seq") as? Int ?? -1
        } else {
            lastProductsVer = ""
            lastCustomersVer = ""
            lastMetadataVer = ""
            lastMutSeq = -1
        }
    }

    private func saveSyncVersionsToDefaults() {
        let ud = UserDefaults.standard
        ud.set(syncVersionScopeKey, forKey: "nh_sync_scope")
        ud.set(lastProductsVer, forKey: "nh_sync_products_ver")
        ud.set(lastCustomersVer, forKey: "nh_sync_customers_ver")
        ud.set(lastMetadataVer, forKey: "nh_sync_metadata_ver")
        ud.set(lastMutSeq, forKey: "nh_sync_mut_seq")
    }

    /// Loads ONLY tiny (< 10 KB) UI-critical files synchronously so first frame renders in < 16ms!
    private func loadFastBootDataSynchronously() {
        if let s = loadCache(StoreSettings.self, filename: "settings.json") {
            settings = s
        }
        if let data = try? Data(contentsOf: docsURL("pos_tabs.json")),
           let tabs = try? JSONDecoder().decode([PosTab].self, from: data),
           !tabs.isEmpty {
            posTabs = tabs
            activePosTabId = tabs[0].id
        }
        if let data = try? Data(contentsOf: docsURL("saved_pos_drafts.json")),
           let drafts = try? JSONDecoder().decode([SavedPosDraft].self, from: data) {
            savedDrafts = drafts
        }
        if let data = try? Data(contentsOf: docsURL("offline_invoices.json")),
           let pending = try? JSONDecoder().decode([PendingOfflineInvoice].self, from: data) {
            pendingOfflineInvoices = pending
        }
    }

    // MARK: - Offline Sales Queue & Automatic LAN <-> Tailscale Reconnect

    func pendingOfflineDebt(for customerId: Int?) -> Double {
        guard let cid = customerId else { return 0 }
        return pendingOfflineInvoices
            .filter { $0.payload.customer_id == cid }
            .reduce(0) { $0 + $1.debtAdded }
    }

    private func saveOfflineInvoicesToDisk() {
        let list = pendingOfflineInvoices
        let url = docsURL("offline_invoices.json")
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(list) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func removePendingOfflineInvoice(id: String) {
        pendingOfflineInvoices.removeAll(where: { $0.id == id })
        saveOfflineInvoicesToDisk()
        showToast("Đã xóa đơn chờ đồng bộ")
    }

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Debounce rapid Wi-Fi / VPN handoffs (e.g. Tailscale tunnel coming up)
                self.reconnectTask?.cancel()
                self.reconnectTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled, let self else { return }
                    if !self.isConnected || !self.pendingOfflineInvoices.isEmpty {
                        await self.reconnectAndSyncAll(silent: true)
                    }
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "site.namhung.netmonitor", qos: .utility))
        pathMonitor = monitor
    }

    /// Probes LAN & Tailscale candidates, switches automatically if reachable, and flushes offline sales queue!
    func reconnectAndSyncAll(silent: Bool = false) async {
        if let liveURL = await APIClient.shared.probeAndSwitchBestServer() {
            if serverURL != liveURL {
                serverURL = liveURL
            }
            isConnected = true
            await syncPendingOfflineInvoices(silent: silent)
            await syncAll(force: false)
        } else {
            isConnected = false
            if !silent {
                showToast("Chưa kết nối được máy chủ LAN hoặc Tailscale", isError: true)
            }
        }
    }

    func syncPendingOfflineInvoices(silent: Bool = false) async {
        guard !isSyncingOfflineQueue, !pendingOfflineInvoices.isEmpty else { return }
        isSyncingOfflineQueue = true
        defer { isSyncingOfflineQueue = false }

        var syncedCount = 0
        var remaining: [PendingOfflineInvoice] = []
        var networkDropped = false

        for var item in pendingOfflineInvoices {
            if networkDropped {
                remaining.append(item)
                continue
            }
            do {
                let _: SingleInvoiceResponse = try await APIClient.shared.request("/api/invoices", method: "POST", body: item.payload)
                syncedCount += 1
            } catch let err as APIError {
                switch err {
                case .networkError(let msg):
                    item.lastError = msg
                    remaining.append(item)
                    networkDropped = true
                    isConnected = false
                case .serverError(let msg):
                    // 409 idempotency_key conflict means server ALREADY created this invoice!
                    if msg.contains("đang được xử lý") || msg.contains("trùng") {
                        syncedCount += 1
                    } else {
                        item.lastError = msg
                        remaining.append(item)
                    }
                default:
                    item.lastError = err.localizedDescription
                    remaining.append(item)
                }
            } catch {
                item.lastError = error.localizedDescription
                remaining.append(item)
                networkDropped = true
            }
        }

        pendingOfflineInvoices = remaining
        saveOfflineInvoicesToDisk()

        if syncedCount > 0 {
            showToast("Đã đồng bộ \(syncedCount) hóa đơn offline lên máy chủ!")
            // Refresh invoices/customers/products cleanly
            if !isSyncing {
                Task { await self.syncAll(force: false) }
            }
        } else if !silent && !remaining.isEmpty {
            showToast(remaining.first?.lastError ?? "Chưa thể đồng bộ hóa đơn offline", isError: true)
        }
    }

    /// Loads heavy JSON caches (7,500+ products, customers, invoices, returns, metadata)
    /// AND computes all search/grouping indices completely OFF the Main Thread!
    private func startBackgroundCacheHydration() {
        let pURL = cacheURL("products.json")
        let cURL = cacheURL("customers.json")
        let iURL = cacheURL("invoices.json")
        let rURL = cacheURL("returns.json")
        let mURL = cacheURL("metadata.json")

        cacheHydrationTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> (
                products: [Product]?,
                pIndices: BuiltProductIndices?,
                customers: [Customer]?,
                cIndex: [Int: String]?,
                invoices: [Invoice]?,
                returns: [ReturnInvoice]?,
                metadata: MetadataResponse?
            ) in
                let dec = JSONDecoder()
                let prods: [Product]? = (try? Data(contentsOf: pURL)).flatMap { try? dec.decode([Product].self, from: $0) }
                let pIdx = prods.map { Self.computeProductIndices(products: $0) }
                let custs: [Customer]? = (try? Data(contentsOf: cURL)).flatMap { try? dec.decode([Customer].self, from: $0) }
                let cIdx = custs.map { Self.computeCustomerIndex(customers: $0) }
                let invs: [Invoice]? = (try? Data(contentsOf: iURL)).flatMap { try? dec.decode([Invoice].self, from: $0) }
                let rets: [ReturnInvoice]? = (try? Data(contentsOf: rURL)).flatMap { try? dec.decode([ReturnInvoice].self, from: $0) }
                let meta: MetadataResponse? = (try? Data(contentsOf: mURL)).flatMap { try? dec.decode(MetadataResponse.self, from: $0) }
                return (prods, pIdx, custs, cIdx, invs, rets, meta)
            }.value

            guard let self else { return }
            if let prods = loaded.products, self.products.isEmpty {
                self.products = prods
                if let built = loaded.pIndices {
                    self.productSearchIndex = built.searchIndex
                    self.productBaseNameNorm = built.baseNameNorm
                    self.childUnitsByMaster = built.childUnits
                }
                self.productsRevision += 1
            }
            if let custs = loaded.customers, self.customers.isEmpty {
                self.customers = custs
                if let cIdx = loaded.cIndex {
                    self.customerSearchIndex = cIdx
                }
            }
            if let invs = loaded.invoices, self.invoices.isEmpty {
                self.invoices = invs
            }
            if let rets = loaded.returns, self.returnInvoices.isEmpty {
                self.returnInvoices = rets
            }
            if let m = loaded.metadata, self.categories.isEmpty {
                self.categories = m.categories ?? []
                self.brands = m.brands ?? []
                self.locations = m.locations ?? []
                self.suppliers = m.suppliers ?? []
                self.priceBooks = m.priceBooks ?? []
            }
        }
    }

    private func encodeToDict<T: Encodable>(_ val: T) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(val),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }
}
