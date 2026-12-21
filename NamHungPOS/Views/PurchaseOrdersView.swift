import SwiftUI
import UIKit

// MARK: - Supplier Grouping Model

private struct SupplierPOGroup: Identifiable, Hashable {
    let id: String
    let supplierId: Int?
    let supplierName: String
    let supplierPhone: String
    let supplierCode: String
    let orders: [PurchaseOrderRecord]

    var activeOrders: [PurchaseOrderRecord] {
        orders.filter { !$0.isCancelled }
    }

    var totalPayable: Double {
        activeOrders.reduce(0) { $0 + ($1.total_payable ?? 0) }
    }

    var totalPaid: Double {
        activeOrders.reduce(0) { $0 + ($1.amount_paid ?? 0) }
    }

    var totalDebtAdded: Double {
        activeOrders.reduce(0) { $0 + max(0, $1.debt_added ?? 0) }
    }

    var totalItemsCount: Int {
        activeOrders.reduce(0) { $0 + ($1.items?.count ?? 0) }
    }

    var latestDateText: String {
        orders.first?.created_at ?? ""
    }
}

private struct POBarcodePrintRequest: Identifiable {
    let id = UUID()
    let products: [Product]
}

// MARK: - Main Purchase Orders View (Lịch sử nhập hàng NCC & Nhập hàng AI)

struct PurchaseOrdersView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    // 0 = Đơn nhập gần đây (Mặc định), 1 = Theo nhà cung cấp
    @State private var activeTab: Int = 0
    @State private var orders: [PurchaseOrderRecord] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil

    // Tab 0 filters
    @State private var recentSearch: String = ""
    @State private var statusFilter: Int = 0 // 0=Tất cả, 1=Hoàn thành, 2=Còn nợ NCC, 3=Đã hủy

    // Tab 1 filters
    @State private var supplierSearch: String = ""
    @State private var supplierSort: Int = 0 // 0=Tổng nhập cao, 1=Gần đây nhất, 2=Nhiều đơn nhất

    // Sheets
    @State private var selectedOrder: PurchaseOrderRecord? = nil
    @State private var selectedSupplierGroup: SupplierPOGroup? = nil
    @State private var showAIImportSheet: Bool = false

    private var filteredRecentOrders: [PurchaseOrderRecord] {
        let q = NHFormat.normalizeVN(recentSearch.trimmingCharacters(in: .whitespacesAndNewlines))
        return orders.filter { po in
            switch statusFilter {
            case 1:
                if po.isCancelled { return false }
            case 2:
                if po.isCancelled || (po.debt_added ?? 0) <= 0 { return false }
            case 3:
                if !po.isCancelled { return false }
            default:
                break
            }
            if q.isEmpty { return true }
            let itemText = (po.items ?? []).prefix(30).map { "\($0.product_code ?? "") \($0.product_name ?? "")" }.joined(separator: " ")
            let hay = NHFormat.normalizeVN("\(po.code) \(po.displaySupplierName) \(po.supplier_code ?? "") \(po.supplier_phone ?? "") \(po.note ?? "") \(po.created_at ?? "") \(itemText)")
            return NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q)
        }
    }

    private var supplierGroups: [SupplierPOGroup] {
        var buckets: [String: [PurchaseOrderRecord]] = [:]
        var orderOfKeys: [String] = []

        for po in orders {
            let key: String
            if let sid = po.supplier_id, sid > 0 {
                key = "id_\(sid)"
            } else {
                let norm = NHFormat.normalizeVN(po.displaySupplierName)
                key = "name_\(norm)"
            }
            if buckets[key] == nil {
                orderOfKeys.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(po)
        }

        let q = NHFormat.normalizeVN(supplierSearch.trimmingCharacters(in: .whitespacesAndNewlines))
        var groups: [SupplierPOGroup] = []
        groups.reserveCapacity(orderOfKeys.count)

        for key in orderOfKeys {
            guard let list = buckets[key], let first = list.first else { continue }
            let phone = list.compactMap { $0.supplier_phone }.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
            let code = list.compactMap { $0.supplier_code }.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
            let group = SupplierPOGroup(
                id: key,
                supplierId: first.supplier_id,
                supplierName: first.displaySupplierName,
                supplierPhone: phone,
                supplierCode: code,
                orders: list
            )
            if !q.isEmpty {
                let hay = NHFormat.normalizeVN("\(group.supplierName) \(group.supplierPhone) \(group.supplierCode)")
                if !NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q) {
                    continue
                }
            }
            groups.append(group)
        }

        switch supplierSort {
        case 1:
            groups.sort { ($0.latestDateText) > ($1.latestDateText) }
        case 2:
            groups.sort {
                if $0.orders.count != $1.orders.count { return $0.orders.count > $1.orders.count }
                return $0.totalPayable > $1.totalPayable
            }
        default:
            groups.sort {
                if $0.totalPayable != $1.totalPayable { return $0.totalPayable > $1.totalPayable }
                return $0.latestDateText > $1.latestDateText
            }
        }

        return groups
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Chế độ xem", selection: $activeTab) {
                    Text("Đơn nhập gần đây").tag(0)
                    Text("Theo nhà cung cấp").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if isLoading && orders.isEmpty {
                    Spacer()
                    ProgressView("Đang tải lịch sử nhập hàng...")
                        .tint(t.accent)
                    Spacer()
                } else if let err = errorMessage, orders.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(t.danger)
                        Text(err)
                            .font(.subheadline)
                            .foregroundColor(t.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("Thử tải lại") {
                            Task { await loadOrders() }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                    }
                    Spacer()
                } else if activeTab == 0 {
                    recentOrdersTab(t)
                } else {
                    bySupplierTab(t)
                }
            }
            .background(t.bg)
            .navigationTitle("Lịch sử nhập hàng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        Haptics.light()
                        showAIImportSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .bold))
                            Text("Nhập AI")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(t.accent)
                        .clipShape(Capsule())
                    }

                    Button {
                        Task { await loadOrders() }
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundColor(t.accent)
                        }
                    }
                }
            }
            .sheet(item: $selectedOrder) { po in
                PurchaseOrderDetailSheet(order: po) {
                    Task { await loadOrders() }
                }
            }
            .sheet(item: $selectedSupplierGroup) { grp in
                SupplierPurchaseOrdersSheet(group: grp) {
                    Task { await loadOrders() }
                }
            }
            .sheet(isPresented: $showAIImportSheet, onDismiss: {
                Task { await loadOrders() }
            }) {
                AIPurchaseImportSheet()
            }
            .task {
                await loadOrders()
            }
        }
        .tint(t.accent)
    }

    // MARK: - Tab 0: Đơn nhập gần đây (Mặc định)

    private func recentOrdersTab(_ t: NHThemeId) -> some View {
        let list = filteredRecentOrders
        let activeList = list.filter { !$0.isCancelled }
        let sumPayable = activeList.reduce(0.0) { $0 + ($1.total_payable ?? 0) }
        let sumPaid = activeList.reduce(0.0) { $0 + ($1.amount_paid ?? 0) }
        let sumDebt = activeList.reduce(0.0) { $0 + max(0, $1.debt_added ?? 0) }

        return VStack(spacing: 0) {
            // Search & Filter Bar
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundColor(t.muted)
                    TextField("Tìm mã PN, nhà cung cấp, số HĐ, tên hàng...", text: $recentSearch)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !recentSearch.isEmpty {
                        Button { recentSearch = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(t.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterPill(0, "Tất cả (\(orders.count))", selection: $statusFilter, t: t)
                        filterPill(1, "Hoàn thành", selection: $statusFilter, t: t)
                        filterPill(2, "Còn nợ NCC", selection: $statusFilter, t: t)
                        filterPill(3, "Đã hủy", selection: $statusFilter, t: t)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(t.surface)

            Divider().overlay(t.line)

            ScrollView {
                LazyVStack(spacing: 10) {
                    // KPI Summary Row
                    HStack(spacing: 10) {
                        kpiCard(
                            title: "Tổng nhập (\(activeList.count) đơn)",
                            value: store.isStaffMode ? "Ẩn (Ca NV)" : NHFormat.moneyVND(sumPayable),
                            subtitle: store.isStaffMode ? "\(activeList.reduce(0) { $0 + ($1.items?.count ?? 0) }) dòng hàng" : "Đã trả: \(NHFormat.moneyVND(sumPaid))",
                            accentColor: t.accent,
                            t: t
                        )
                        kpiCard(
                            title: "Ghi nợ NCC",
                            value: store.isStaffMode ? "Ẩn (Ca NV)" : NHFormat.moneyVND(sumDebt),
                            subtitle: "\(activeList.filter { ($0.debt_added ?? 0) > 0 }.count) đơn còn nợ",
                            accentColor: sumDebt > 0 ? t.danger : t.success,
                            t: t
                        )
                    }

                    if list.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "shippingbox")
                                .font(.system(size: 36))
                                .foregroundColor(t.muted.opacity(0.6))
                            Text(orders.isEmpty ? "Chưa có phiếu nhập hàng nào" : "Không tìm thấy phiếu nhập phù hợp")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.muted)
                            if orders.isEmpty {
                                Button {
                                    showAIImportSheet = true
                                } label: {
                                    Label("Mở Nhập hàng AI", systemImage: "sparkles")
                                }
                                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else {
                        ForEach(list) { po in
                            PurchaseOrderRowCard(order: po, isStaffMode: store.isStaffMode, t: t) {
                                Haptics.light()
                                selectedOrder = po
                            }
                        }
                    }
                }
                .padding(12)
            }
            .refreshable {
                await loadOrders()
            }
        }
    }

    // MARK: - Tab 1: Theo nhà cung cấp

    private func bySupplierTab(_ t: NHThemeId) -> some View {
        let groups = supplierGroups
        let sumAll = groups.reduce(0.0) { $0 + $1.totalPayable }
        let sumDebt = groups.reduce(0.0) { $0 + $1.totalDebtAdded }

        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundColor(t.muted)
                    TextField("Tìm nhà cung cấp, SĐT...", text: $supplierSearch)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !supplierSearch.isEmpty {
                        Button { supplierSearch = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(t.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterPill(0, "Tổng nhập cao", selection: $supplierSort, t: t)
                        filterPill(1, "Nhập gần đây nhất", selection: $supplierSort, t: t)
                        filterPill(2, "Nhiều đơn nhất", selection: $supplierSort, t: t)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(t.surface)

            Divider().overlay(t.line)

            ScrollView {
                LazyVStack(spacing: 10) {
                    // Compact summary strip
                    HStack {
                        Text("\(groups.count) nhà cung cấp · \(orders.filter { !$0.isCancelled }.count) đơn nhập")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.muted)
                        Spacer()
                        if !store.isStaffMode {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(NHFormat.moneyVND(sumAll))
                                    .font(.caption.weight(.heavy))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                                if sumDebt > 0 {
                                    Text("Nợ: \(NHFormat.moneyVND(sumDebt))")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(t.danger)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 4)

                    if groups.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "building.2")
                                .font(.system(size: 36))
                                .foregroundColor(t.muted.opacity(0.6))
                            Text("Không có nhà cung cấp nào")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(t.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else {
                        ForEach(groups) { grp in
                            supplierGroupCard(grp, t: t)
                        }
                    }
                }
                .padding(12)
            }
            .refreshable {
                await loadOrders()
            }
        }
    }

    private func supplierGroupCard(_ grp: SupplierPOGroup, t: NHThemeId) -> some View {
        let isDirectPhoto = grp.supplierName.lowercased().contains("tải ảnh")
        return Button {
            Haptics.light()
            selectedSupplierGroup = grp
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isDirectPhoto ? "sparkles.rectangle.stack.fill" : "building.2.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isDirectPhoto ? t.warning : t.accent)
                        .frame(width: 38, height: 38)
                        .background((isDirectPhoto ? t.warning : t.accent).opacity(0.13))
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(grp.supplierName)
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)

                        HStack(spacing: 8) {
                            Text("\(grp.orders.count) đơn nhập")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(t.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(t.accentSoft)
                                .clipShape(Capsule())

                            if !grp.supplierPhone.isEmpty {
                                Text(grp.supplierPhone)
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }

                            Text("\(grp.totalItemsCount) dòng hàng")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.muted)
                        .padding(.top, 4)
                }

                Divider().overlay(t.line)

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nhập gần nhất")
                            .font(.caption2)
                            .foregroundColor(t.muted)
                        Text(grp.latestDateText.isEmpty ? "—" : grp.latestDateText)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.ink)
                            .monospacedDigit()
                    }

                    Spacer()

                    if !store.isStaffMode {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(NHFormat.moneyVND(grp.totalPayable))
                                .font(.subheadline.weight(.heavy))
                                .foregroundColor(t.accent)
                                .monospacedDigit()

                            if grp.totalDebtAdded > 0 {
                                Text("Ghi nợ: \(NHFormat.moneyVND(grp.totalDebtAdded))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.danger)
                                    .monospacedDigit()
                            } else {
                                Text("Đã thanh toán đủ")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(t.success)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(t.surface)
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func filterPill(_ tag: Int, _ title: String, selection: Binding<Int>, t: NHThemeId) -> some View {
        let active = selection.wrappedValue == tag
        return Button {
            selection.wrappedValue = tag
            Haptics.light()
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundColor(active ? .white : t.ink)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(active ? t.accent : t.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func kpiCard(title: String, value: String, subtitle: String, accentColor: Color, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundColor(t.muted)
                .lineLimit(1)
            Text(value)
                .font(.headline.weight(.heavy))
                .foregroundColor(accentColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.caption2)
                .foregroundColor(t.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.line, lineWidth: 1))
    }

    private func loadOrders() async {
        isLoading = true
        errorMessage = nil
        do {
            orders = try await store.fetchPurchaseOrders()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Reusable Purchase Order Row Card

private struct PurchaseOrderRowCard: View {
    let order: PurchaseOrderRecord
    let isStaffMode: Bool
    let t: NHThemeId
    let onTap: () -> Void

    var body: some View {
        let items = order.items ?? []
        let debt = max(0, order.debt_added ?? 0)
        let paid = max(0, order.amount_paid ?? 0)

        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                // Header: Code + Status + AI badge + Date
                HStack(spacing: 6) {
                    Text(order.code)
                        .font(.subheadline.weight(.heavy))
                        .foregroundColor(order.isCancelled ? t.muted : t.accent)

                    Text(order.status ?? "Hoàn thành")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(order.isCancelled ? t.danger : t.success)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((order.isCancelled ? t.danger : t.success).opacity(0.13))
                        .clipShape(Capsule())

                    if order.isAIImport {
                        HStack(spacing: 2) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                            Text("AI")
                                .font(.system(size: 10, weight: .heavy))
                        }
                        .foregroundColor(t.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(t.warning.opacity(0.14))
                        .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    Text(order.created_at ?? "")
                        .font(.caption2)
                        .foregroundColor(t.muted)
                        .monospacedDigit()
                }

                // Supplier Row
                HStack(spacing: 6) {
                    Image(systemName: "building.2")
                        .font(.caption)
                        .foregroundColor(t.muted)
                    Text(order.displaySupplierName)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(t.ink)
                        .lineLimit(1)
                    if let phone = order.supplier_phone, !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("· \(phone)")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .lineLimit(1)
                    }
                }

                // Items preview
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("\(items.count) mặt hàng · Tổng SL: \(NHFormat.qty(order.totalQty))")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(t.muted)
                            Spacer()
                        }
                        ForEach(Array(items.prefix(2)), id: \.stableId) { it in
                            HStack(spacing: 6) {
                                Text("• \(it.product_name ?? it.product_code ?? "Hàng hóa")")
                                    .font(.caption)
                                    .foregroundColor(t.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("x\(NHFormat.qty(it.qty ?? 0)) \(it.unit ?? "")")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(t.muted)
                                    .monospacedDigit()
                            }
                        }
                        if items.count > 2 {
                            Text("+ \(items.count - 2) mặt hàng khác...")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(t.accent)
                        }
                    }
                    .padding(8)
                    .background(t.surface2.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if let note = order.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "note.text")
                            .font(.caption2)
                            .foregroundColor(t.muted)
                        Text(note)
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .lineLimit(2)
                    }
                }

                Divider().overlay(t.line)

                // Footer totals
                HStack(alignment: .center) {
                    if isStaffMode {
                        Text("Chi tiết giá nhập: Chỉ Chủ cửa hàng")
                            .font(.caption2)
                            .foregroundColor(t.muted)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(t.muted)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Tổng nhập")
                                .font(.caption2)
                                .foregroundColor(t.muted)
                            Text(NHFormat.moneyVND(order.total_payable ?? 0))
                                .font(.subheadline.weight(.heavy))
                                .foregroundColor(order.isCancelled ? t.muted : t.accent)
                                .strikethrough(order.isCancelled)
                                .monospacedDigit()
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            if paid > 0 {
                                Text("Đã trả: \(NHFormat.moneyVND(paid))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(t.success)
                                    .monospacedDigit()
                            }
                            if debt > 0 && !order.isCancelled {
                                Text("Nợ +\(NHFormat.moneyVND(debt))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.danger)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(t.danger.opacity(0.12))
                                    .clipShape(Capsule())
                                    .monospacedDigit()
                            } else if !order.isCancelled {
                                Text("Đã thanh toán đủ")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(t.success)
                            }
                        }

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(t.muted)
                            .padding(.leading, 4)
                    }
                }
            }
            .padding(12)
            .background(t.surface)
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(order.isCancelled ? t.danger.opacity(0.3) : t.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Supplier Drill-down Sheet (Tất cả đơn nhập của 1 NCC)

private struct SupplierPurchaseOrdersSheet: View {
    let group: SupplierPOGroup
    let onChanged: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedOrder: PurchaseOrderRecord? = nil
    @State private var searchText: String = ""

    private var filteredOrders: [PurchaseOrderRecord] {
        let q = NHFormat.normalizeVN(searchText.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return group.orders }
        return group.orders.filter { po in
            let itemText = (po.items ?? []).prefix(30).map { "\($0.product_code ?? "") \($0.product_name ?? "")" }.joined(separator: " ")
            let hay = NHFormat.normalizeVN("\(po.code) \(po.note ?? "") \(po.created_at ?? "") \(itemText)")
            return NHFormat.matchesMultiTokens(haystackNormalized: hay, query: q)
        }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                // Supplier Summary Header
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.supplierName)
                                .font(.headline.weight(.bold))
                                .foregroundColor(t.ink)
                            if !group.supplierPhone.isEmpty {
                                Text("SĐT: \(group.supplierPhone)")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                            }
                        }
                        Spacer()
                        Text("\(group.orders.count) đơn")
                            .font(.caption.weight(.heavy))
                            .foregroundColor(t.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(t.accentSoft)
                            .clipShape(Capsule())
                    }

                    if !store.isStaffMode {
                        HStack(spacing: 8) {
                            statPill("Tổng nhập", NHFormat.moneyVND(group.totalPayable), color: t.accent, t: t)
                            statPill("Đã trả", NHFormat.moneyVND(group.totalPaid), color: t.success, t: t)
                            statPill("Ghi nợ", NHFormat.moneyVND(group.totalDebtAdded), color: group.totalDebtAdded > 0 ? t.danger : t.muted, t: t)
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundColor(t.muted)
                        TextField("Tìm mã PN, số HĐ, tên mặt hàng...", text: $searchText)
                            .font(.subheadline)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(t.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .padding(12)
                .background(t.surface)

                Divider().overlay(t.line)

                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredOrders) { po in
                            PurchaseOrderRowCard(order: po, isStaffMode: store.isStaffMode, t: t) {
                                Haptics.light()
                                selectedOrder = po
                            }
                        }
                    }
                    .padding(12)
                }
            }
            .background(t.bg)
            .navigationTitle("Đơn nhập theo NCC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
            }
            .sheet(item: $selectedOrder) { po in
                PurchaseOrderDetailSheet(order: po) {
                    onChanged()
                }
            }
        }
        .tint(t.accent)
    }

    private func statPill(_ label: String, _ value: String, color: Color, t: NHThemeId) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundColor(t.muted)
            Text(value)
                .font(.caption.weight(.heavy))
                .foregroundColor(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(t.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

// MARK: - Purchase Order Detail Sheet (Chi tiết phiếu nhập + In phiếu + In tem + Hủy phiếu)

private struct PurchaseOrderDetailSheet: View {
    let initialOrder: PurchaseOrderRecord
    let onChanged: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var order: PurchaseOrderRecord
    @State private var isLoadingDetail: Bool = false
    @State private var isCancelling: Bool = false
    @State private var showCancelConfirm: Bool = false
    @State private var showPrintSheet: Bool = false
    @State private var barcodePrintRequest: POBarcodePrintRequest? = nil
    @State private var errorMessage: String? = nil

    init(order: PurchaseOrderRecord, onChanged: @escaping () -> Void) {
        self.initialOrder = order
        self.onChanged = onChanged
        _order = State(initialValue: order)
    }

    private func resolvedProductsForBarcodePrint() -> [Product] {
        var result: [Product] = []
        var seen = Set<Int>()
        for it in (order.items ?? []) {
            if let pid = it.product_id, let p = store.products.first(where: { $0.id == pid }), !seen.contains(p.id) {
                seen.insert(p.id)
                result.append(p)
            } else if let code = it.product_code, !code.isEmpty,
                      let p = store.products.first(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }),
                      !seen.contains(p.id) {
                seen.insert(p.id)
                result.append(p)
            }
        }
        return result
    }

    var body: some View {
        let t = theme.themeId
        let items = order.items ?? []

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Header Info Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(order.code)
                                .font(.title3.weight(.heavy))
                                .foregroundColor(order.isCancelled ? t.muted : t.accent)

                            Text(order.status ?? "Hoàn thành")
                                .font(.caption.weight(.bold))
                                .foregroundColor(order.isCancelled ? t.danger : t.success)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background((order.isCancelled ? t.danger : t.success).opacity(0.13))
                                .clipShape(Capsule())

                            if order.isAIImport {
                                HStack(spacing: 3) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("Nhập AI")
                                        .font(.caption2.weight(.heavy))
                                }
                                .foregroundColor(t.warning)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(t.warning.opacity(0.14))
                                .clipShape(Capsule())
                            }
                            Spacer()
                        }

                        detailLine("Nhà cung cấp", order.displaySupplierName, bold: true, t: t)
                        if let phone = order.supplier_phone, !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            detailLine("Điện thoại NCC", phone, t: t)
                        }
                        detailLine("Thời gian nhập", order.created_at ?? "—", t: t)
                        if let creator = order.created_by, !creator.isEmpty {
                            detailLine("Người lập", creator, t: t)
                        }
                        if let pm = order.payment_method, !pm.isEmpty {
                            detailLine("Thanh toán", pm, t: t)
                        }
                        if let cancelledAt = order.cancelled_at, !cancelledAt.isEmpty {
                            detailLine("Thời gian hủy", cancelledAt, color: t.danger, t: t)
                        }
                        if let note = order.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Ghi chú:")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                Text(note)
                                    .font(.subheadline)
                                    .foregroundColor(t.ink)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))

                    // Action Buttons Bar
                    HStack(spacing: 8) {
                        Button {
                            Haptics.light()
                            showPrintSheet = true
                        } label: {
                            Label("In phiếu", systemImage: "printer")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: false))

                        Button {
                            Haptics.light()
                            let prods = resolvedProductsForBarcodePrint()
                            if prods.isEmpty {
                                store.showToast("Không khớp được sản phẩm trong kho để in tem", isError: true)
                            } else {
                                barcodePrintRequest = POBarcodePrintRequest(products: prods)
                            }
                        } label: {
                            Label("In tem mã", systemImage: "barcode")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: false))
                    }

                    if !store.isStaffMode && !order.isCancelled {
                        Button {
                            showCancelConfirm = true
                        } label: {
                            HStack {
                                if isCancelling {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "xmark.octagon.fill")
                                }
                                Text(isCancelling ? "Đang hủy phiếu..." : "Hủy phiếu nhập (Hoàn tồn kho & nợ NCC)")
                                    .font(.subheadline.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(isCancelling)
                        .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: false))
                    }

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.danger)
                            .padding(.horizontal, 4)
                    }

                    // Financial Summary Card (Owner only)
                    if !store.isStaffMode {
                        VStack(spacing: 6) {
                            detailLine("Tổng tiền hàng", NHFormat.moneyVND(order.subtotal ?? 0), t: t)
                            if (order.discount ?? 0) > 0 {
                                detailLine("Chiết khấu phiếu", "-\(NHFormat.moneyVND(order.discount ?? 0))", color: t.warning, t: t)
                            }
                            Divider().overlay(t.line)
                            detailLine("Cần trả NCC", NHFormat.moneyVND(order.total_payable ?? 0), bold: true, color: t.accent, t: t)
                            detailLine("Đã thanh toán", NHFormat.moneyVND(order.amount_paid ?? 0), bold: true, color: t.success, t: t)
                            detailLine(
                                "Tính vào nợ NCC",
                                NHFormat.moneyVND(order.debt_added ?? 0),
                                bold: true,
                                color: (order.debt_added ?? 0) > 0 ? t.danger : t.muted,
                                t: t
                            )
                            if (order.old_debt ?? 0) != 0 || (order.new_debt ?? 0) != 0 {
                                Divider().overlay(t.line)
                                detailLine(
                                    "Dư nợ NCC (Trước → Sau)",
                                    "\(NHFormat.money(order.old_debt ?? 0)) → \(NHFormat.moneyVND(order.new_debt ?? 0))",
                                    color: t.ink,
                                    t: t
                                )
                            }
                        }
                        .padding(12)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
                    }

                    // Items List
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("DANH SÁCH HÀNG NHẬP (\(items.count))")
                                .font(.caption.weight(.heavy))
                                .foregroundColor(t.muted)
                            Spacer()
                            Text("Tổng SL: \(NHFormat.qty(order.totalQty))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.accent)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 2)

                        if isLoadingDetail && items.isEmpty {
                            ProgressView("Đang tải danh sách hàng...")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 20)
                        } else if items.isEmpty {
                            Text("Phiếu nhập không có dòng hàng nào.")
                                .font(.subheadline)
                                .foregroundColor(t.muted)
                                .padding(.vertical, 12)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.stableId) { idx, it in
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(alignment: .top, spacing: 6) {
                                            Text("#\(idx + 1)")
                                                .font(.caption2.weight(.heavy))
                                                .foregroundColor(t.accent)
                                                .frame(minWidth: 24, alignment: .leading)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(it.product_name ?? "Hàng hóa")
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundColor(t.ink)
                                                HStack(spacing: 6) {
                                                    if let code = it.product_code, !code.isEmpty {
                                                        Text(code)
                                                            .font(.caption2.weight(.bold))
                                                            .foregroundColor(t.muted)
                                                    }
                                                    Text("SL: \(NHFormat.qty(it.qty ?? 0)) \(it.unit ?? "")")
                                                        .font(.caption.weight(.bold))
                                                        .foregroundColor(t.ink)
                                                        .monospacedDigit()
                                                }
                                            }
                                            Spacer(minLength: 4)
                                            if !store.isStaffMode {
                                                VStack(alignment: .trailing, spacing: 2) {
                                                    Text(NHFormat.moneyVND(it.line_total ?? 0))
                                                        .font(.subheadline.weight(.heavy))
                                                        .foregroundColor(t.accent)
                                                        .monospacedDigit()
                                                    Text("ĐG: \(NHFormat.money(it.import_price ?? 0))")
                                                        .font(.caption2)
                                                        .foregroundColor(t.muted)
                                                        .monospacedDigit()
                                                    if (it.discount ?? 0) > 0 {
                                                        Text("CK: -\(NHFormat.money(it.discount ?? 0))")
                                                            .font(.caption2)
                                                            .foregroundColor(t.warning)
                                                            .monospacedDigit()
                                                    }
                                                }
                                            }
                                        }
                                        if let itemNote = it.note, !itemNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            Text("Ghi chú: \(itemNote)")
                                                .font(.caption2)
                                                .foregroundColor(t.muted)
                                                .padding(.leading, 30)
                                        }
                                    }
                                    .padding(11)

                                    if idx < items.count - 1 {
                                        Divider().overlay(t.line).padding(.leading, 11)
                                    }
                                }
                            }
                            .background(t.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                            .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
                        }
                    }
                }
                .padding(12)
            }
            .background(t.bg)
            .navigationTitle("Phiếu \(order.code)")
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
            .alert("Hủy phiếu nhập \(order.code)?", isPresented: $showCancelConfirm) {
                Button("Không", role: .cancel) {}
                Button("Đồng ý hủy", role: .destructive) {
                    Task { await performCancel() }
                }
            } message: {
                Text("Hệ thống sẽ trừ lại tồn kho các mặt hàng trong phiếu \(order.code) và giảm công nợ Nhà cung cấp tương ứng.")
            }
            .sheet(isPresented: $showPrintSheet) {
                ReceiptPreviewSheet(
                    title: "Phiếu nhập kho \(order.code)",
                    jobName: "PhieuNhap_\(order.code)",
                    invoice: nil,
                    returnInvoice: nil,
                    customHTML: buildPrintableHTML()
                )
            }
            .sheet(item: $barcodePrintRequest) { req in
                BarcodeLabelPrintSheet(initialProducts: req.products, initialQty: 1, startOnPreview: false)
            }
            .task {
                if (order.items ?? []).isEmpty {
                    isLoadingDetail = true
                    if let fresh = try? await store.fetchPurchaseOrderDetail(id: order.id) {
                        order = fresh
                    }
                    isLoadingDetail = false
                }
            }
        }
        .tint(t.accent)
    }

    private func detailLine(_ label: String, _ value: String, bold: Bool = false, color: Color? = nil, t: NHThemeId) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundColor(t.muted)
            Spacer(minLength: 8)
            Text(value)
                .font(bold ? .subheadline.weight(.bold) : .subheadline)
                .foregroundColor(color ?? t.ink)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
    }

    private func performCancel() async {
        isCancelling = true
        errorMessage = nil
        do {
            try await store.cancelPurchaseOrder(id: order.id, code: order.code)
            if let fresh = try? await store.fetchPurchaseOrderDetail(id: order.id) {
                order = fresh
            }
            onChanged()
            Haptics.success()
        } catch {
            errorMessage = error.localizedDescription
            Haptics.error()
        }
        isCancelling = false
    }

    private func escHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func buildPrintableHTML() -> String {
        let storeName = escHTML((store.settings.store_name ?? "").isEmpty ? "CỬA HÀNG NAM HÙNG" : (store.settings.store_name ?? ""))
        let storeAddr = escHTML(store.settings.address ?? "")
        let storePhone = escHTML(store.settings.phone ?? "")
        let items = order.items ?? []
        let hidePrices = store.isStaffMode

        let rowsHTML = items.enumerated().map { idx, it in
            let netPrice = max(0, (it.import_price ?? 0) - (it.discount ?? 0))
            let priceCols = hidePrices ? "" : """
                <td style="text-align:right;white-space:nowrap;">\(NHFormat.money(netPrice))</td>
                <td style="text-align:right;font-weight:700;white-space:nowrap;">\(NHFormat.money(it.line_total ?? 0))</td>
            """
            return """
            <tr>
                <td style="text-align:center;">\(idx + 1)</td>
                <td><b>\(escHTML(it.product_code ?? ""))</b></td>
                <td>\(escHTML(it.product_name ?? ""))</td>
                <td style="text-align:center;">\(escHTML(it.unit ?? ""))</td>
                <td style="text-align:right;font-weight:700;">\(NHFormat.qty(it.qty ?? 0))</td>
                \(priceCols)
            </tr>
            """
        }.joined()

        let priceHeaders = hidePrices ? "" : "<th style=\"text-align:right;\">Đơn giá</th><th style=\"text-align:right;\">Thành tiền</th>"
        let totalsHTML: String
        if hidePrices {
            totalsHTML = """
            <div style="margin-top:10px;text-align:right;font-size:13px;">
                <b>Tổng số lượng nhập: \(NHFormat.qty(order.totalQty))</b>
            </div>
            """
        } else {
            let discRow = (order.discount ?? 0) > 0
                ? "<div class=\"tot-row\"><span>Chiết khấu:</span><b>-\(NHFormat.moneyVND(order.discount ?? 0))</b></div>"
                : ""
            totalsHTML = """
            <div class="totals">
                <div class="tot-row"><span>Tổng tiền hàng:</span><b>\(NHFormat.moneyVND(order.subtotal ?? 0))</b></div>
                \(discRow)
                <div class="tot-row" style="font-size:15px;color:#0f5132;"><b>Cần trả NCC:</b><b>\(NHFormat.moneyVND(order.total_payable ?? 0))</b></div>
                <div class="tot-row"><span>Đã thanh toán (\(escHTML(order.payment_method ?? ""))):</span><b>\(NHFormat.moneyVND(order.amount_paid ?? 0))</b></div>
                <div class="tot-row" style="color:#dc2626;"><b>Tính vào nợ NCC:</b><b>\(NHFormat.moneyVND(order.debt_added ?? 0))</b></div>
                <div class="tot-row"><span>Dư nợ NCC sau phiếu:</span><b>\(NHFormat.moneyVND(order.new_debt ?? 0))</b></div>
            </div>
            """
        }

        let phonePart = (order.supplier_phone ?? "").isEmpty ? "" : " — ĐT: \(escHTML(order.supplier_phone ?? ""))"
        let notePart = (order.note ?? "").isEmpty ? "" : "<div>Ghi chú: <i>\(escHTML(order.note ?? ""))</i></div>"

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <style>
            body { font-family: -apple-system, Helvetica, Arial, sans-serif; color: #111; margin: 0; padding: 14px; font-size: 13px; background: #fff; }
            .hdr { display: flex; justify-content: space-between; align-items: flex-start; border-bottom: 2px solid #0f5132; padding-bottom: 8px; margin-bottom: 10px; gap: 10px; }
            .store { font-size: 16px; font-weight: 900; color: #0f5132; }
            .title { font-size: 18px; font-weight: 900; color: #0f5132; text-align: right; }
            .meta { font-size: 12px; color: #333; line-height: 1.5; margin-bottom: 10px; }
            table { width: 100%; border-collapse: collapse; font-size: 12px; margin-bottom: 12px; }
            th, td { border: 1px solid #cbd5e1; padding: 5px 6px; vertical-align: top; }
            th { background: #f1f5f9; font-weight: 700; text-align: left; }
            .totals { width: 290px; max-width: 100%; margin-left: auto; line-height: 1.7; font-size: 13px; }
            .tot-row { display: flex; justify-content: space-between; gap: 10px; }
        </style>
        </head>
        <body>
            <div class="hdr">
                <div>
                    <div class="store">\(storeName)</div>
                    <div style="font-size:11.5px;">\(storeAddr)</div>
                    <div style="font-size:11.5px;">ĐT: \(storePhone)</div>
                </div>
                <div>
                    <div class="title">PHIẾU NHẬP KHO</div>
                    <div style="font-size:12px;text-align:right;">Mã phiếu: <b>\(escHTML(order.code))</b></div>
                    <div style="font-size:11.5px;text-align:right;">Ngày: \(escHTML(order.created_at ?? ""))</div>
                </div>
            </div>
            <div class="meta">
                <div>Nhà cung cấp: <b>\(escHTML(order.displaySupplierName))</b>\(phonePart)</div>
                <div>Trạng thái: <b>\(escHTML(order.status ?? "Hoàn thành"))</b> · Người lập: <b>\(escHTML(order.created_by ?? ""))</b></div>
                \(notePart)
            </div>
            <table>
                <thead>
                    <tr>
                        <th style="text-align:center;width:28px;">STT</th>
                        <th>Mã hàng</th>
                        <th>Tên hàng hóa</th>
                        <th style="text-align:center;">ĐVT</th>
                        <th style="text-align:right;">SL</th>
                        \(priceHeaders)
                    </tr>
                </thead>
                <tbody>
                    \(rowsHTML)
                </tbody>
            </table>
            \(totalsHTML)
        </body>
        </html>
        """
    }
}
