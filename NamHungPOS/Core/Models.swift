import Foundation

// MARK: - API Envelope Models

struct DataVersionResponse: Codable {
    let ok: Bool?
    let mut_seq: Int?
    let role: String?
    let products_ver: String?
    let customers_ver: String?
    let metadata_ver: String?
    let product_count: Int?
    let customer_count: Int?
    let ai_pending_count: Int?
}

struct ProductsResponse: Codable {
    let products: [Product]
}

struct CustomersResponse: Codable {
    let customers: [Customer]
}

struct InvoicesResponse: Codable {
    let invoices: [Invoice]
    let total_count: Int?
    let matched_count: Int?
}

struct RemotePrintResult: Codable {
    let attempted: Bool?
    let ok: Bool?
    let jobId: String?
    let printer: String?
    let paper: String?
    let error: String?
}

struct RemotePrintHealthResponse: Codable {
    let ok: Bool?
    let online: Bool?
    let via: String?
    let printer: String?
    let status: String?
    let jobCount: Int?
    let configured: Bool?
    let auto_on_paid: Bool?
    let paper: String?
    let copies: Int?
    let error: String?
}

struct RemotePrintConfigResponse: Codable {
    let ok: Bool?
    let configured: Bool?
    let auto_on_paid: Bool?
    let paper: String?
    let copies: Int?
    let error: String?
}

struct RemotePrintActionResponse: Codable {
    let ok: Bool?
    let jobId: String?
    let printer: String?
    let paper: String?
    let invoice_code: String?
    let error: String?
}

struct SingleInvoiceResponse: Codable {
    let invoice: Invoice?
    let id: Int?
    let code: String?
    let remote_print: RemotePrintResult?
}

struct SettingsResponse: Codable {
    let settings: StoreSettings
}

struct MetadataResponse: Codable {
    let categories: [CategoryItem]?
    let brands: [NamedItem]?
    let locations: [NamedItem]?
    let priceBooks: [PriceBookItem]?
    let suppliers: [SupplierItem]?
}

struct NotificationsResponse: Codable {
    let ok: Bool?
    let latest_id: Int?
    let notifications: [NotificationItem]?
}

struct AuthVerifyResponse: Codable {
    let ok: Bool?
    let role: String?
    let admin_token: String?
    let error: String?
}

struct APIErrorPayload: Codable {
    let error: String?
    let message: String?
}

// MARK: - Domain Models

struct ProductAttribute: Codable, Hashable {
    let name: String?
    let value: String?
}

struct PriceHistoryEntry: Codable, Hashable {
    let old_price: Double?
    let new_price: Double?
    let changed_at: String?
}

struct RecentStockAdd: Codable, Hashable {
    let added_qty: Double?
    let doc_type: String?
    let created_at: String?
}

struct Product: Codable, Identifiable, Hashable {
    let id: Int
    let code: String
    let barcode: String?
    let name: String
    let category_id: Int?
    let brand_id: Int?
    let location_id: Int?
    let base_unit: String?
    let master_product_id: Int?
    let conversion_value: Double?
    let cost_price: Double?
    let last_import_price: Double?
    let sale_price: Double
    let stock_qty: Double
    let min_stock: Double?
    let max_stock: Double?
    let description: String?
    let image_url: String?
    let is_active: Int?
    let category_name: String?
    let brand_name: String?
    let location_name: String?
    let attributes: [ProductAttribute]?
    let price_books: [String: Double]?
    let price_history: [String: PriceHistoryEntry]?
    let recent_stock_add: RecentStockAdd?

    var unitDisplay: String {
        let u = (base_unit ?? "Cái").trimmingCharacters(in: .whitespacesAndNewlines)
        return u.isEmpty ? "Cái" : u
    }

    var realAttributes: [ProductAttribute] {
        (attributes ?? []).filter {
            let n = ($0.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let v = ($0.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return n != "đvt quy đổi" && !v.isEmpty
        }
    }

    var displayName: String {
        let vals = realAttributes
            .compactMap { $0.value?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if vals.isEmpty { return name }
        let suffix = vals.joined(separator: " - ")
        if name.lowercased().contains(suffix.lowercased()) {
            return name
        }
        return "\(name) - \(suffix)"
    }

    func price(for priceBookId: Int?) -> Double {
        if let pbId = priceBookId, pbId > 1,
           let custom = price_books?[String(pbId)], custom > 0 {
            return custom
        }
        return sale_price
    }
}

struct Customer: Codable, Identifiable, Hashable {
    let id: Int
    let code: String
    let name: String
    let phone: String?
    let address: String?
    let group_name: String?
    let debt: Double
    let total_sales: Double?
    let note: String?
    let created_at: String?
}

struct CustomerSingleResponse: Codable {
    let ok: Bool?
    let customer: Customer?
}

struct PayDebtResponse: Codable {
    let ok: Bool?
    let code: String?
    let paid_amount: Double?
    let new_debt: Double?
}

struct CustomerHistoryResponse: Codable {
    let customer: Customer?
    let history: [CustomerHistoryEntry]?
    let invoices: [Invoice]?
    let returns: [ReturnInvoice]?
}

struct CustomerHistoryEntry: Codable, Identifiable, Hashable {
    let id: Int?
    let kind: String?
    let subkind: String?
    let doc_type: String?
    let code: String?
    let created_at: String?
    let amount: Double?
    let paid: Double?
    let total_buy_more: Double?
    let total_return: Double?
    let net_amount: Double?
    let debt_change: Double?
    let payment_method: String?
    let note: String?

    var stableId: String {
        "\(kind ?? "doc")_\(id ?? 0)_\(code ?? "")"
    }
}

struct InvoiceItem: Codable, Identifiable, Hashable {
    let id: Int?
    let invoice_id: Int?
    let product_id: Int?
    let product_code: String?
    let product_name: String
    let unit: String?
    let qty: Double
    let unit_price: Double
    let discount: Double?
    let discount2: Double?
    let line_total: Double
    let note: String?

    var stableId: String {
        "\(id ?? 0)_\(product_id ?? 0)_\(product_name)"
    }
}

struct Invoice: Codable, Identifiable, Hashable {
    let id: Int
    let code: String
    let customer_id: Int?
    let customer_code: String?
    let customer_name: String?
    let customer_phone: String?
    let customer_address: String?
    let price_book_id: Int?
    let price_book_name: String?
    let seller_name: String?
    let status: String?
    let subtotal: Double?
    let discount: Double?
    let surcharge: Double?
    let total_payable: Double
    let amount_paid: Double?
    let debt_added: Double?
    let old_debt: Double?
    let new_debt: Double?
    let change_amount: Double?
    let payment_method: String?
    let note: String?
    let created_at: String?
    let return_code: String?
    let items: [InvoiceItem]?
    var paid_amount: Double? = nil

    var effectivePaidAmount: Double {
        paid_amount ?? amount_paid ?? 0
    }

    var isCancelled: Bool {
        let s = (status ?? "").lowercased()
        return s.contains("hủy") || s.contains("gộp")
    }
}

struct StoreSettings: Codable {
    var id: Int?
    var store_name: String?
    var store_subtitle: String?
    var address: String?
    var phone: String?
    var logo_url: String?
    var qr_url: String?
    var bank_info: String?
    var default_discount_mode: String?
    var label_printer_host: String?
    var label_printer_port: Int?
    var bank_bin: String?
    var bank_short_name: String?
    var bank_account: String?
    var bank_owner: String?
    var use_dynamic_vietqr: Int?
    var barcode_config_json: String?

    static let empty = StoreSettings(
        id: 1,
        store_name: "CỬA HÀNG NAM HÙNG",
        store_subtitle: "THIẾT BỊ ĐIỆN • ỐNG NƯỚC • DỤNG CỤ SỬA CHỮA",
        address: "",
        phone: "",
        logo_url: "/namhung-logo.png",
        qr_url: "/namhung-qr.jpg",
        bank_info: "",
        default_discount_mode: "vnd",
        label_printer_host: "192.168.1.5",
        label_printer_port: 9100,
        bank_bin: "",
        bank_short_name: "",
        bank_account: "",
        bank_owner: "",
        use_dynamic_vietqr: 0,
        barcode_config_json: nil
    )
}

// MARK: - Stock Cards, Returns & Barcode Config Models (Foundation for Steps 2-7)

struct StockCardsResponse: Codable {
    let stock_cards: [StockCardItem]?
}

struct StockCardItem: Codable, Identifiable, Hashable {
    let id: Int?
    let doc_code: String?
    let doc_type: String?
    let change_qty: Double?
    let ending_qty: Double?
    let ending_stock: Double?
    let cost_price: Double?
    let sale_price: Double?
    let partner_name: String?
    let note: String?
    let created_at: String?

    var endingValue: Double {
        ending_qty ?? ending_stock ?? 0
    }

    var stableId: String {
        "\(id ?? 0)_\(doc_code ?? "")_\(created_at ?? "")"
    }
}

struct ImageSearchItem: Codable, Identifiable, Hashable {
    let thumb: String
    let url: String
    let title: String?

    var id: String { "\(thumb)|\(url)" }
}

struct ImageSearchResponse: Codable {
    let query: String?
    let images: [String]?
    let items: [ImageSearchItem]?
    let rate_limited: Bool?
}

struct AutoImageResponse: Codable {
    let image_url: String?
    let cached: Bool?
    let skipped: Bool?
    let rate_limited: Bool?
}

struct ProductImageUpdateResponse: Codable {
    let ok: Bool?
    let image_url: String?
}

struct BatchVariantsResponse: Codable {
    let created: Int?
    let master_count: Int?
    let unit_count: Int?
}

struct MergeGroupResponse: Codable {
    let ok: Bool?
    let updated_count: Int?
    let base_name: String?
}

struct ReturnsResponse: Codable {
    let returns: [ReturnInvoice]?
}

struct ReturnInvoiceItem: Codable, Hashable {
    let product_id: Int?
    let code: String?
    let product_code: String?
    let name: String?
    let product_name: String?
    let unit: String?
    let qty: Double?
    let unit_price: Double?
    let price: Double?
    let line_total: Double?
    let total: Double?
    var return_price: Double? = nil
    var sale_price: Double? = nil
    var note: String? = nil
}

struct ReturnInvoice: Codable, Identifiable, Hashable {
    let id: Int
    let invoice_id: Int?
    let code: String?
    let return_code: String?
    let doc_type: String?
    let customer_id: Int?
    let customer_name: String?
    let customer_phone: String?
    let customer_address: String?
    let total_return: Double?
    let total_buy_more: Double?
    let net_amount: Double?
    let paid_extra: Double?
    let payment_method: String?
    let old_debt: Double?
    let debt_deducted: Double?
    let new_debt: Double?
    let cash_refund: Double?
    let note: String?
    let created_at: String?
    let items: [ReturnInvoiceItem]?
    let buy_more_items: [ReturnInvoiceItem]?

    var displayCode: String {
        let rc = (return_code ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return rc.isEmpty ? (code ?? "TH#\(id)") : rc
    }
}

struct BarcodePrintConfig: Codable, Hashable {
    var showStore: Bool = true
    var showName: Bool = true
    var showPrice: Bool = true
    var codeType: String = "code" // "code" or "barcode"
    var priceBookId: Int = 1
    var showVnd: Bool = true
    var showUnit: Bool = false
    var lastSingleQty: Int = 1

    enum CodingKeys: String, CodingKey {
        case showStore, showName, showPrice, codeType, priceBookId, showVnd, showUnit, lastSingleQty
    }

    init(
        showStore: Bool = true,
        showName: Bool = true,
        showPrice: Bool = true,
        codeType: String = "code",
        priceBookId: Int = 1,
        showVnd: Bool = true,
        showUnit: Bool = false,
        lastSingleQty: Int = 1
    ) {
        self.showStore = showStore
        self.showName = showName
        self.showPrice = showPrice
        self.codeType = codeType
        self.priceBookId = priceBookId
        self.showVnd = showVnd
        self.showUnit = showUnit
        self.lastSingleQty = lastSingleQty
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showStore = try c.decodeIfPresent(Bool.self, forKey: .showStore) ?? true
        showName = try c.decodeIfPresent(Bool.self, forKey: .showName) ?? true
        showPrice = try c.decodeIfPresent(Bool.self, forKey: .showPrice) ?? true
        codeType = try c.decodeIfPresent(String.self, forKey: .codeType) ?? "code"
        priceBookId = try c.decodeIfPresent(Int.self, forKey: .priceBookId) ?? 1
        showVnd = try c.decodeIfPresent(Bool.self, forKey: .showVnd) ?? true
        showUnit = try c.decodeIfPresent(Bool.self, forKey: .showUnit) ?? false
        lastSingleQty = try c.decodeIfPresent(Int.self, forKey: .lastSingleQty) ?? 1
    }

    static func decode(from jsonString: String?) -> BarcodePrintConfig {
        guard let str = jsonString, let data = str.data(using: .utf8),
              let cfg = try? JSONDecoder().decode(BarcodePrintConfig.self, from: data) else {
            return BarcodePrintConfig()
        }
        return cfg
    }
}

// MARK: - AI Purchase Import Models

struct AIPendingSummary: Codable, Identifiable, Hashable {
    let id: Int
    let source: String?
    let chat_label: String?
    let supplier_id: Int?
    let supplier_name: String?
    let supplier_phone: String?
    let invoice_date: String?
    let note: String?
    let paper_subtotal: Double?
    let calc_subtotal: Double?
    let page_count: Int?
    let item_count: Int?
    let verified_count: Int?
    let images: [String]?
    let created_at: String?
}

struct AIPendingListResponse: Codable {
    let ok: Bool?
    let pending: [AIPendingSummary]?
}

struct AIParsedMatchCandidate: Codable, Identifiable, Hashable {
    let id: Int
    let code: String?
    let name: String?
    let base_unit: String?
    let cost_price: Double?
    let sale_price: Double?
    let stock_qty: Double?
}

struct AIExtraUnitItem: Codable, Hashable {
    let id: Int?
    let code: String?
    let name: String?
    let unit_name: String?
    let mode: String?
    let factor: Double?
    let conversion_value: Double?
    let old_cost_price: Double?
    let old_sale_price: Double?
    let sale_price: Double?
    let from_db: Bool?
}

struct AIExtraUnitPayload: Encodable {
    let id: Int?
    let code: String
    let name: String
    let unit_name: String
    let mode: String
    let factor: Double
    let conversion_value: Double
    let sale_price: Double
}

struct AIParsedItem: Codable, Hashable {
    let raw_name: String?
    let raw_code: String?
    let name: String?
    let sku_code: String?
    let unit: String?
    let qty: Double?
    let import_price: Double?
    let sale_price: Double?
    let suggested_sale_price: Double?
    let matched_product_id: Int?
    let matched_code: String?
    let matched_name: String?
    let matched_db_name: String?
    let old_cost_price: Double?
    let old_sale_price: Double?
    let confidence: Double?
    let memory_matched: Bool?
    let create_new: Bool?
    let create_same_attr: Bool?
    let attr_name: String?
    let attr_value: String?
    let new_attr_name: String?
    let new_attr_value: String?
    let ref_product_id: Int?
    let ref_base_name: String?
    let keep_product_name: Bool?
    let verified: Bool?
    let note: String?
    let extra_units: [AIExtraUnitItem]?
    let top_matches: [AIParsedMatchCandidate]?
}

struct AIParsedInvoice: Codable {
    let ok: Bool?
    let pending_id: Int?
    let saved_images: [String]?
    let supplier_id: Int?
    let supplier_name: String?
    let supplier_phone: String?
    let invoice_date: String?
    let note: String?
    let paper_subtotal: Double?
    let paper_old_debt: Double?
    let paper_paid: Double?
    let paper_final_debt: Double?
    let items: [AIParsedItem]?
}

struct AIPendingDetailInner: Codable {
    let id: Int
    let source: String?
    let chat_label: String?
    let images: [String]?
    let parsed: AIParsedInvoice?
}

struct AIPendingDetailResponse: Codable {
    let ok: Bool?
    let pending: AIPendingDetailInner?
}

struct AIConfirmItemPayload: Encodable {
    let product_id: Int?
    let create_new: Bool
    let create_same_attr: Bool
    let attr_name: String
    let attr_value: String
    let ref_product_id: Int?
    let name: String
    let raw_name: String
    let code: String
    let unit: String
    let qty: Double
    let import_price: Double
    let sale_price: Double
    let keep_product_name: Bool
    let note: String
    let extra_units: [AIExtraUnitPayload]?
}

struct AIConfirmImportPayload: Encodable {
    let pending_id: Int?
    let supplier_id: Int?
    let supplier_name: String
    let supplier_phone: String
    let note: String
    let payment_method: String
    let amount_paid: Double
    let items: [AIConfirmItemPayload]
}

struct AIConfirmImportResponse: Codable {
    let ok: Bool?
    let code: String?
    let po_code: String?
    let created_count: Int?
    let total_payable: Double?
}

struct TSPLPrintResponse: Codable {
    let ok: Bool?
    let printed_rows: Int?
    let printer: String?
}

// MARK: - POS Ghi Tay (Aliases + AI OCR) & Returns Models (Step 5)

struct GhiTayAliasRule: Codable, Identifiable, Hashable {
    var id: String
    var aliases: String
    var target: String
    var sku: String
}

struct GhiTayAliasesResponse: Codable {
    let ok: Bool?
    let aliases: [GhiTayAliasRule]?
}

struct GhiTayOCRItem: Codable, Hashable {
    let raw_text: String?
    let qty: Double?
    let unit: String?
}

struct GhiTayOCRResponse: Codable {
    let ok: Bool?
    let items: [GhiTayOCRItem]?
    let model: String?
}

struct ReturnSearchItem: Codable, Identifiable, Hashable {
    let id: Int?
    let invoice_id: Int?
    let product_id: Int?
    let product_code: String?
    let product_name: String?
    let unit: String?
    let qty: Double?
    let unit_price: Double?
    let discount: Double?
    let discount2: Double?
    let line_total: Double?
    let returned_qty: Double?
    let remaining_qty: Double?

    var stableId: String {
        "\(id ?? 0)_\(invoice_id ?? 0)_\(product_id ?? 0)_\(product_code ?? "")"
    }
}

struct ReturnSearchInvoice: Codable, Identifiable, Hashable {
    let id: Int
    let code: String
    let created_at: String?
    let customer_id: Int?
    let customer_name: String?
    let total_payable: Double?
    let items: [ReturnSearchItem]?
}

struct ReturnSearchResponse: Codable {
    let mode: String?
    let invoices: [ReturnSearchInvoice]?
}

struct ReturnCreateItemPayload: Encodable {
    let invoice_id: Int?
    let product_id: Int
    let product_code: String
    let product_name: String
    let unit: String
    let qty: Double
    let return_price: Double
    let unit_price: Double
}

struct ReturnBuyMoreItemPayload: Encodable {
    let product_id: Int
    let product_code: String
    let product_name: String
    let unit: String
    let qty: Double
    let unit_price: Double
}

struct ReturnCreatePayload: Encodable {
    let idempotency_key: String
    let customer_id: Int?
    let customer_name: String
    let invoice_id: Int?
    let deduct_debt: Bool
    let paid_extra: Double
    let payment_method: String
    let note: String
    let items: [ReturnCreateItemPayload]
    let buy_more_items: [ReturnBuyMoreItemPayload]
}

struct ReturnCreateResponse: Codable {
    let ok: Bool?
    let return_code: String?
    let doc_type: String?
    let created_at: String?
    let total_return: Double?
    let total_buy_more: Double?
    let net_amount: Double?
    let paid_extra: Double?
    let old_debt: Double?
    let debt_deducted: Double?
    let new_debt: Double?
    let cash_refund: Double?
}

struct CategoryItem: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let parent_id: Int?
    let product_count: Int?
}

struct NamedItem: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct PriceBookItem: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let is_default: Int?
    let is_active: Int?
}

struct SupplierItem: Codable, Identifiable, Hashable {
    let id: Int
    let code: String?
    let name: String
    let phone: String?
    let debt: Double?
}

struct NotificationItem: Codable, Identifiable, Hashable {
    let id: Int
    let event_type: String?
    let title: String?
    let message: String?
    let ref_code: String?
    let amount: Double?
    let created_at: String?
}

// MARK: - Local POS Cart Models

struct PosCartItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    let productId: Int
    var code: String
    var name: String
    var unit: String
    var imageUrl: String?
    var stockQty: Double
    var costPrice: Double
    var basePrice: Double
    var qty: Double
    var discountMode: String // "vnd" or "pct"
    var discountValue: Double
    var note: String
    // Web 2-tier discount preservation (33% + 7%, etc.)
    var discount2: Double = 0
    var disc2Mode: String = "pct"
    var disc2Value: Double = 0
    var ck1Pct: Double? = nil
    var ck2Pct: Double? = nil
    var ckVnd: Double? = nil
    var ckInit: Bool? = nil

    var discountPerUnit: Double {
        if discountMode == "pct" {
            let pct = min(100, max(0, discountValue))
            return (basePrice * pct / 100.0).rounded()
        }
        return min(basePrice, max(0, discountValue))
    }

    var effectiveUnitPrice: Double {
        max(0, basePrice - discountPerUnit - discount2)
    }

    var lineTotal: Double {
        (effectiveUnitPrice * qty).rounded()
    }
}

struct PosTab: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var customerId: Int?
    var priceBookId: Int
    var items: [PosCartItem]
    var orderDiscount: Double
    var surcharge: Double
    var paymentMethod: String
    var note: String
    var editingInvoiceId: Int? = nil
    var editingInvoiceCode: String? = nil
    // Web POS Draft Sync metadata (preserves exact Web structure!)
    var serverTabId: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var sellerName: String = "Trình Nam Hùng"
    var saleChannel: String = "Bán trực tiếp"
    var surchargeLabel: String = "Phí giao hàng/ Phụ phí"
    var shipAddress: String = ""

    var subtotal: Double {
        items.reduce(0) { $0 + $1.lineTotal }
    }

    var totalQty: Double {
        items.reduce(0) { $0 + $1.qty }
    }

    var totalPayable: Double {
        max(0, (subtotal - orderDiscount + surcharge).rounded())
    }

    static func empty(index: Int) -> PosTab {
        PosTab(
            title: "Hóa đơn \(index)",
            customerId: nil,
            priceBookId: 1,
            items: [],
            orderDiscount: 0,
            surcharge: 0,
            paymentMethod: "Tiền mặt",
            note: "",
            editingInvoiceId: nil,
            editingInvoiceCode: nil
        )
    }
}

// MARK: - Mutation Payloads

struct ExtraUnitPayload: Encodable {
    let id: Int?
    let unit_name: String
    let conversion_value: Double
    let code: String
    let barcode: String
    let sale_price: Double
    let customCode: Bool
}

struct ProductUpsertPayload: Encodable {
    let code: String
    let barcode: String
    let name: String
    let base_unit: String
    let category_id: Int?
    let brand_id: Int?
    let location_id: Int?
    let sale_price: Double
    let cost_price: Double
    let stock_qty: Double
    let min_stock: Double
    let description: String
    let attributes: [ProductAttribute]?
    let extra_units: [ExtraUnitPayload]?
}

struct BatchVariantsBasePayload: Encodable {
    let code: String
    let barcode: String
    let base_unit: String
    let category_id: Int?
    let brand_id: Int?
    let location_id: Int?
    let min_stock: Double
    let description: String
    let image_url: String
    let extra_units: [ExtraUnitPayload]
}

struct BatchVariantItemPayload: Encodable {
    let name: String
    let code: String
    let barcode: String
    let cost_price: Double
    let sale_price: Double
    let stock_qty: Double
    let image_url: String
    let attributes: [ProductAttribute]
}

struct BatchVariantsPayload: Encodable {
    let base: BatchVariantsBasePayload
    let variants: [BatchVariantItemPayload]
}

struct MergeGroupItemPayload: Encodable {
    let id: Int
    let code: String
    let attr_value: String
    let cost_price: Double
    let sale_price: Double
    let stock_qty: Double
}

struct MergeGroupPayload: Encodable {
    let base_name: String
    let attr_name: String
    let items: [MergeGroupItemPayload]
}

struct PriceBookUpdatePayload: Encodable {
    let product_id: Int
    let price_book_id: Int
    let field: String
    let value: Double
}

struct CustomerUpsertPayload: Encodable {
    let code: String?
    let name: String
    let phone: String
    let address: String
    let group_name: String
    let note: String
    let debt: Double?
}

struct InvoiceCreateItemPayload: Codable {
    let product_id: Int
    let code: String
    let name: String
    let unit: String
    let qty: Double
    let unit_price: Double
    let discount: Double
    var discount2: Double = 0
    let disc_mode: String
    let disc_value: Double
    let note: String
}

struct InvoiceCreatePayload: Codable {
    let idempotency_key: String
    let customer_id: Int?
    let price_book_id: Int
    let seller_name: String
    let discount: Double
    let surcharge: Double
    let amount_paid: Double
    let payment_method: String
    let sale_mode: String
    let note: String
    let items: [InvoiceCreateItemPayload]
}

struct PendingOfflineInvoice: Codable, Identifiable {
    let id: String // payload.idempotency_key
    let localCode: String
    let createdAt: String
    let customerName: String
    let customerCode: String?
    let customerPhone: String?
    let customerAddress: String?
    let oldDebtSnapshot: Double
    let subtotal: Double
    let totalPayable: Double
    let debtAdded: Double
    let payload: InvoiceCreatePayload
    var lastError: String?

    func toPreviewInvoice() -> Invoice {
        let changeAmt = max(0, payload.amount_paid - totalPayable)
        return Invoice(
            id: -abs(id.hashValue % 1_000_000) - 1,
            code: localCode,
            customer_id: payload.customer_id,
            customer_code: customerCode,
            customer_name: customerName,
            customer_phone: customerPhone,
            customer_address: customerAddress,
            price_book_id: payload.price_book_id,
            price_book_name: nil,
            seller_name: payload.seller_name,
            status: "Chờ đồng bộ",
            subtotal: subtotal,
            discount: payload.discount,
            surcharge: payload.surcharge,
            total_payable: totalPayable,
            amount_paid: payload.amount_paid,
            debt_added: debtAdded,
            old_debt: oldDebtSnapshot,
            new_debt: oldDebtSnapshot + debtAdded,
            change_amount: changeAmt,
            payment_method: payload.payment_method,
            note: payload.note,
            created_at: createdAt,
            return_code: nil,
            items: payload.items.enumerated().map { idx, it in
                let effUnit = max(0, it.unit_price - it.discount - it.discount2)
                return InvoiceItem(
                    id: idx + 1,
                    invoice_id: 0,
                    product_id: it.product_id,
                    product_code: it.code,
                    product_name: it.name,
                    unit: it.unit,
                    qty: it.qty,
                    unit_price: it.unit_price,
                    discount: it.discount,
                    discount2: it.discount2,
                    line_total: (effUnit * it.qty).rounded(),
                    note: it.note
                )
            }
        )
    }
}

struct StoreSettingsUpdatePayload: Encodable {
    let store_name: String
    let store_subtitle: String
    let phone: String
    let address: String
    let label_printer_host: String
    let label_printer_port: Int
    let bank_bin: String
    let bank_short_name: String
    let bank_account: String
    let bank_owner: String
    let bank_info: String
    let default_discount_mode: String
}

struct IOSAppLatestResponse: Codable {
    let ok: Bool?
    let available: Bool?
    let version: String?
    let build: Int?
    let notes: String?
    let size: Int?
    let sha256: String?
    let published_at: String?
    let ipa_url: String?
    let source_url: String?
}

// MARK: - Step 7 Models (Reports, CashBook, Suppliers, Bulk PriceBook)

struct ReportTopProduct: Codable, Identifiable {
    let code: String?
    let name: String?
    let unit: String?
    let qty: Double?
    let revenue: Double?
    let profit: Double?

    var id: String { "\(code ?? "")_\(name ?? "")" }
}

struct ReportTopCustomer: Codable, Identifiable {
    let rank: Int?
    let name: String?
    let code: String?
    let phone: String?
    let count: Int?
    let revenue: Double?

    var id: String { "\(rank ?? 0)_\(name ?? "")" }
}

struct ReportRecentInvoice: Codable, Identifiable {
    let id: Int
    let code: String?
    let created_at: String?
    let customer_name: String?
    let total_payable: Double?
    let net_paid: Double?
    let debt_added: Double?
}

struct ReportsResponse: Codable {
    let period: String?
    let invoice_count: Int?
    let gross_revenue: Double?
    let total_returns: Double?
    let net_revenue: Double?
    let total_paid: Double?
    let total_debt_added: Double?
    let total_cogs: Double?
    let gross_profit: Double?
    let recent_invoices: [ReportRecentInvoice]?
    let top_customers: [ReportTopCustomer]?
    let all_customers: [ReportTopCustomer]?
    let top_products: [ReportTopProduct]?
}

struct ReportCustomerProductRow: Codable, Identifiable {
    let product_code: String?
    let product_name: String?
    let unit: String?
    let total_qty: Double?
    let total_revenue: Double?
    let invoice_count: Int?

    var id: String { "\(product_code ?? "")_\(product_name ?? "")_\(unit ?? "")" }
}

struct ReportCustomerProductsResponse: Codable {
    let ok: Bool?
    let customer_name: String?
    let period: String?
    let invoice_count: Int?
    let total_invoice_revenue: Double?
    let total_qty: Double?
    let product_count: Int?
    let products: [ReportCustomerProductRow]?
}

struct CashBookSummary: Codable {
    let cash_balance: Double?
    let bank_balance: Double?
    let total_fund_balance: Double?
    let period_in: Double?
    let period_out: Double?
    let period_net: Double?
    let cash_in: Double?
    let cash_out: Double?
    let bank_in: Double?
    let bank_out: Double?
    let net_revenue: Double?
    let gross_profit: Double?
    let operating_income: Double?
    let operating_expense: Double?
    let net_profit: Double?
}

struct CashBookEntry: Codable, Identifiable {
    let id: String
    let code: String?
    let tx_type: String?
    let source: String?
    let is_manual: Bool?
    let category: String?
    let fund_type: String?
    let amount: Double?
    let partner_name: String?
    let ref_code: String?
    let note: String?
    let created_at: String?
}

struct CashBookResponse: Codable {
    let period: String?
    let fund: String?
    let summary: CashBookSummary?
    let entries: [CashBookEntry]?
    let total_entries: Int?
}

struct SupplierDetailItem: Codable, Identifiable, Hashable {
    let id: Int
    let code: String?
    let name: String
    let phone: String?
    let address: String?
    let email: String?
    let tax_code: String?
    let debt: Double?
    let total_purchased: Double?
    let note: String?
}

struct SuppliersListResponse: Codable {
    let suppliers: [SupplierDetailItem]?
    let total_debt: Double?
}

struct SupplierLedgerEntry: Codable, Identifiable {
    let id: Int?
    let kind: String?
    let code: String?
    let created_at: String?
    let total_payable: Double?
    let amount_paid: Double?
    let amount: Double?
    let payment_method: String?
    let debt_change: Double?
    let note: String?

    var stableId: String { "\(kind ?? "")_\(id ?? 0)_\(code ?? "")_\(created_at ?? "")" }
}

struct SupplierHistoryResponse: Codable {
    let supplier: SupplierDetailItem?
    let ledger: [SupplierLedgerEntry]?
}

// MARK: - Saved POS Draft Orders (Đơn nháp)

struct SavedPosDraft: Codable, Identifiable {
    let id: String
    var title: String
    var savedAt: String
    var customerId: Int?
    var customerName: String
    var priceBookId: Int
    var items: [PosCartItem]
    var orderDiscount: Double
    var surcharge: Double
    var paymentMethod: String
    var note: String

    var subtotal: Double { items.reduce(0) { $0 + $1.lineTotal } }
    var totalPayable: Double { max(0, subtotal - orderDiscount + surcharge).rounded() }
    var totalQty: Double { items.reduce(0) { $0 + $1.qty } }
}

struct SavedPosDraftsResponse: Codable {
    let ok: Bool?
    let drafts: [SavedPosDraft]?
}

// MARK: - Stock Takes (Kiểm kho & Cân bằng)

struct StockTakeItemRecord: Codable, Identifiable, Hashable {
    let id: Int?
    let stock_take_id: Int?
    let product_id: Int?
    let product_code: String?
    let product_name: String?
    let unit: String?
    let system_qty: Double?
    let actual_qty: Double?
    let diff_qty: Double?
    let cost_price: Double?
    let diff_value: Double?

    var stableId: String { "\(id ?? 0)_\(product_id ?? 0)_\(product_code ?? "")" }
}

struct StockTakeRecord: Codable, Identifiable, Hashable {
    let id: Int
    let code: String
    let status: String?
    let created_by: String?
    let created_at: String?
    let total_actual_qty: Double?
    let total_diff_up: Double?
    let total_diff_down: Double?
    let total_diff_value: Double?
    let note: String?
    let items: [StockTakeItemRecord]?
}

struct StockTakesListResponse: Codable {
    let stockTakes: [StockTakeRecord]?
}

struct StockTakeCreateItemPayload: Encodable {
    let product_id: Int
    let actual_qty: Double
    let cost_price: Double?
    let sale_price: Double?
    let location_id: Int?
}

struct StockTakeCreatePayload: Encodable {
    let idempotency_key: String
    let status: String
    let created_by: String
    let note: String
    let items: [StockTakeCreateItemPayload]
}

struct StockTakeCreateResponse: Codable {
    let id: Int?
    let code: String?
    let error: String?
}

// MARK: - Purchase Orders (Lịch sử nhập hàng NCC & Nhập hàng AI)

struct PurchaseOrderItemRecord: Codable, Identifiable, Hashable {
    let id: Int?
    let purchase_order_id: Int?
    let product_id: Int?
    let product_code: String?
    let product_name: String?
    let unit: String?
    let qty: Double?
    let import_price: Double?
    let discount: Double?
    let line_total: Double?
    let note: String?

    var stableId: String { "\(id ?? 0)_\(product_id ?? 0)_\(product_code ?? "")_\(product_name ?? "")" }
}

struct PurchaseOrderRecord: Codable, Identifiable, Hashable {
    let id: Int
    let code: String
    let supplier_id: Int?
    let supplier_code: String?
    let supplier_name: String?
    let supplier_phone: String?
    let branch_name: String?
    let created_by: String?
    let status: String?
    let subtotal: Double?
    let discount: Double?
    let total_payable: Double?
    let amount_paid: Double?
    let debt_added: Double?
    let old_debt: Double?
    let new_debt: Double?
    let payment_method: String?
    let note: String?
    let cancelled_at: String?
    let created_at: String?
    let items: [PurchaseOrderItemRecord]?

    var isCancelled: Bool {
        (status ?? "").lowercased().contains("hủy")
    }

    var displaySupplierName: String {
        let s = (supplier_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Chưa rõ nhà cung cấp" : s
    }

    var totalQty: Double {
        (items ?? []).reduce(0) { $0 + ($1.qty ?? 0) }
    }

    var isAIImport: Bool {
        let n = (note ?? "").lowercased()
        let s = (supplier_name ?? "").lowercased()
        return n.contains("ai") || n.contains("zalo") || n.contains("toa") || s.contains("tải ảnh")
    }
}

struct PurchaseOrdersListResponse: Codable {
    let purchase_orders: [PurchaseOrderRecord]?
}

struct PurchaseOrderSingleResponse: Codable {
    let purchase_order: PurchaseOrderRecord?
}
