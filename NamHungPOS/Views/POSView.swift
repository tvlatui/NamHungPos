import SwiftUI
import UIKit

struct POSView: View {
    let onOpenInvoices: () -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager

    @State private var searchQuery = ""
    @FocusState private var isSearchFocused: Bool
    @State private var showBarcodeScanner = false
    @State private var showGhiTay = false
    @State private var showVoiceSale = false
    @State private var showReturnSheet = false
    @State private var showCustomerPicker = false
    @State private var showCheckout = false
    @State private var showSavedDrafts = false
    @State private var showOfflineQueue = false
    @State private var isSavingDraft = false
    @State private var editingPriceItem: PosCartItem?
    @State private var completedInvoice: Invoice?

    private var activeTab: PosTab { store.activePosTab }
    private var selectedCustomer: Customer? { store.customer(for: activeTab.customerId) }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var inlineSearchResults: [Product] {
        let tokens = NHFormat.searchTokens(from: trimmedSearchQuery)
        guard !tokens.isEmpty else { return [] }
        var res: [Product] = []
        res.reserveCapacity(80)
        for p in store.products {
            if let hay = store.productSearchIndex[p.id],
               NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens) {
                res.append(p)
                if res.count >= 80 { break }
            }
        }
        return res
    }

    var body: some View {
        let t = theme.themeId
        VStack(spacing: 0) {
            // 1. Top Invoice Tabs Bar (Compact Receipt Icon + Suspended Tabs + Add)
            topTabsBar(t)

            // 2. Search + Barcode Bar (Inline Search)
            searchBar(t)

            // 3 & 4. Main Content Area + Inline Search Results Dropdown directly underneath search bar
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    // 3. Flat Customer | PriceBook | Sync Strip
                    metaStrip(t)

                    // Offline Queue / Disconnected Status Banner
                    if !store.pendingOfflineInvoices.isEmpty {
                        Button {
                            Haptics.light()
                            showOfflineQueue = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: store.isSyncingOfflineQueue ? "arrow.triangle.2.circlepath" : "icloud.and.arrow.up.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Text(store.isSyncingOfflineQueue
                                     ? "Đang đồng bộ \(store.pendingOfflineInvoices.count) đơn offline..."
                                     : "\(store.pendingOfflineInvoices.count) hóa đơn offline chờ đồng bộ")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Spacer()
                                Text("Xem / Đồng bộ")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.22))
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(t.warning)
                        }
                        .buttonStyle(.plain)
                    } else if !store.isConnected {
                        HStack(spacing: 8) {
                            Image(systemName: "wifi.slash")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.warning)
                            Text("Ngoại tuyến · Vẫn bán & in HĐ bình thường (tự đồng bộ khi có mạng)")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(t.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer()
                            Button("Kết nối lại") {
                                Haptics.light()
                                Task { await store.reconnectAndSyncAll(silent: false) }
                            }
                            .font(.caption2.weight(.heavy))
                            .foregroundColor(t.accent)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(t.warning.opacity(0.14))
                    }

                    // Active Edit-Invoice Banner (when editing an existing invoice from Invoices tab)
                    if let editCode = activeTab.editingInvoiceCode, activeTab.editingInvoiceId != nil {
                        HStack(spacing: 8) {
                            Image(systemName: "pencil.circle.fill")
                                .foregroundColor(.white)
                            Text("Đang chỉnh sửa HĐ \(editCode)")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                            Spacer()
                            Button("Hủy sửa") {
                                var tab = store.activePosTab
                                tab.editingInvoiceId = nil
                                tab.editingInvoiceCode = nil
                                tab.title = "Hóa đơn \(store.activePosTabIndex + 1)"
                                store.activePosTab = tab
                            }
                            .font(.caption.weight(.heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.22))
                            .clipShape(Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(t.accent)
                    }

                    Divider().overlay(t.line)

                    // 4. Cart List (chronological order: newly added items always at bottom + auto-scroll!)
                    if activeTab.items.isEmpty {
                        emptyCartState(t)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(activeTab.items) { item in
                                        POSCartCard(
                                            item: item,
                                            isOwner: !store.isStaffMode,
                                            onEditPrice: { editingPriceItem = item },
                                            onDecrement: {
                                                store.updateCartItem(item.id) { $0.qty = max(0, $0.qty - 1) }
                                                Haptics.light()
                                            },
                                            onIncrement: {
                                                store.updateCartItem(item.id) { $0.qty += 1 }
                                                Haptics.light()
                                            },
                                            onSetQty: { newQty in
                                                store.updateCartItem(item.id) { $0.qty = max(0, newQty) }
                                            },
                                            onRemove: { store.removeCartItem(item.id) }
                                        )
                                        .id(item.id)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                            }
                            .background(t.bg)
                            .scrollDismissesKeyboard(.interactively)
                            .onChange(of: activeTab.items.last?.id) { lastId in
                                guard let lastId else { return }
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(lastId, anchor: .bottom)
                                }
                            }
                        }
                    }
                }

                if !trimmedSearchQuery.isEmpty {
                    inlineSearchDropdown(t)
                }
            }

            // 5. Sticky Bottom Checkout Dock
            bottomDock(t)
        }
        .background(t.bg.ignoresSafeArea())
        .sheet(isPresented: $showBarcodeScanner) {
            BarcodeScannerSheet(title: "Quét mã thêm giỏ hàng") { code in
                if let prod = store.findProductByBarcode(code) {
                    store.addProductToCart(prod, qty: 1)
                    store.showToast("Đã thêm: \(prod.displayName)")
                } else {
                    store.showToast("Không tìm thấy mã: \(code)", isError: true)
                }
            }
        }
        .sheet(isPresented: $showGhiTay) {
            POSGhiTaySheet()
        }
        .sheet(isPresented: $showVoiceSale) {
            VoiceSaleSheet()
        }
        .sheet(isPresented: $showReturnSheet) {
            POSReturnSheet()
        }
        .sheet(isPresented: $showCustomerPicker) {
            POSCustomerPickerSheet(selectedId: activeTab.customerId) { chosenId in
                store.setPosCustomer(chosenId)
            }
        }
        .sheet(item: $editingPriceItem) { item in
            POSPriceEditSheet(item: item, isOwner: !store.isStaffMode) { newBasePrice, mode, value, customName, note in
                store.updateCartItem(item.id) {
                    $0.basePrice = newBasePrice
                    $0.discountMode = mode
                    $0.discountValue = value
                    if newBasePrice != item.basePrice || value > 0 {
                        $0.discount2 = 0
                    }
                    if !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        $0.name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    $0.note = note
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showCheckout) {
            POSCheckoutSheet(tab: activeTab, customer: selectedCustomer)
        }
        .sheet(isPresented: $showSavedDrafts) {
            POSSavedDraftsSheet()
        }
        .sheet(isPresented: $showOfflineQueue) {
            OfflineInvoicesQueueSheet()
        }
    }

    // MARK: - Subviews

    private func topTabsBar(_ t: NHThemeId) -> some View {
        HStack(spacing: 6) {
            Button {
                Haptics.light()
                showSavedDrafts = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.badge.clock")
                        .font(.system(size: 13, weight: .bold))
                    Text("Đơn nháp")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    if !store.savedDrafts.isEmpty {
                        Text("\(store.savedDrafts.count)")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(t.secondaryFill)
                            .clipShape(Capsule())
                    }
                }
                .foregroundColor(t.ink)
                .padding(.horizontal, 9)
                .frame(height: 32)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.line, lineWidth: 1))
            }
            .accessibilityLabel("Danh sách đơn nháp")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.posTabs) { tab in
                        let isAct = tab.id == activeTab.id
                        let tabCust = store.customer(for: tab.customerId)
                        let label = tabCust?.name ?? tab.title
                        HStack(spacing: 5) {
                            Text(label)
                                .font(.caption.weight(isAct ? .bold : .medium))
                                .lineLimit(1)
                                .foregroundColor(isAct ? .white : t.muted)
                            if store.posTabs.count > 1 {
                                Button {
                                    store.removePosTab(tab.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(isAct ? .white : t.muted)
                                        .frame(width: 17, height: 17)
                                        .background(isAct ? Color.white.opacity(0.22) : t.line)
                                        .clipShape(Circle())
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(isAct ? t.accent : t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .onTapGesture {
                            store.activePosTabId = tab.id
                            Haptics.light()
                        }
                    }

                    Button {
                        store.addPosTab()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 30, height: 30)
                            .background(t.accent)
                            .clipShape(Circle())
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(t.surface)
    }

    private func searchBar(_ t: NHThemeId) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(isSearchFocused || !searchQuery.isEmpty ? t.accent : t.muted)
                TextField("Tìm tên, mã hàng, mã vạch...", text: $searchQuery)
                    .focused($isSearchFocused)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        let q = trimmedSearchQuery
                        guard !q.isEmpty else { return }
                        if let exact = store.findProductByBarcode(q) {
                            store.addProductToCart(exact, qty: 1)
                            searchQuery = ""
                            store.showToast("Đã thêm: \(exact.displayName)")
                        } else if inlineSearchResults.count == 1, let only = inlineSearchResults.first {
                            store.addProductToCart(only, qty: 1)
                            searchQuery = ""
                        }
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        Haptics.light()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(t.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 40)
            .background(t.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(isSearchFocused ? t.accent.opacity(0.6) : Color.clear, lineWidth: 1.2)
            )

            Button {
                isSearchFocused = false
                showVoiceSale = true
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(t.accent)
                    .frame(width: 40, height: 40)
                    .background(t.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .accessibilityLabel("Bán hàng bằng giọng nói")

            Button {
                isSearchFocused = false
                showGhiTay = true
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(t.accent)
                    .frame(width: 40, height: 40)
                    .background(t.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .accessibilityLabel("Nhập tay & AI toa bán")

            Button {
                isSearchFocused = false
                showBarcodeScanner = true
            } label: {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(t.ink)
                    .frame(width: 40, height: 40)
                    .background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .accessibilityLabel("Quét mã vạch")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .background(t.surface)
    }

    private func inlineSearchDropdown(_ t: NHThemeId) -> some View {
        let results = inlineSearchResults
        return VStack(spacing: 0) {
            // Compact result count + Xong bar
            HStack(spacing: 8) {
                Text(results.isEmpty ? "Không tìm thấy hàng hóa" : "Tìm thấy \(results.count)\(results.count >= 80 ? "+" : "") sản phẩm · Chạm để thêm")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(t.muted)
                    .lineLimit(1)
                Spacer()
                Button {
                    searchQuery = ""
                    isSearchFocused = false
                    Haptics.light()
                } label: {
                    Text(activeTab.totalQty > 0 ? "Xong (\(NHFormat.qty(activeTab.totalQty)))" : "Đóng")
                        .font(.caption.weight(.heavy))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(t.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(t.surface2)

            Divider().overlay(t.line)

            if results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundColor(t.muted.opacity(0.6))
                    Text("Không có mặt hàng khớp với \"\(trimmedSearchQuery)\"")
                        .font(.subheadline)
                        .foregroundColor(t.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
                .background(t.surface)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { p in
                            let inCartQty = activeTab.items.first(where: { $0.productId == p.id })?.qty ?? 0
                            let price = p.price(for: activeTab.priceBookId)
                            Button {
                                store.addProductToCart(p, qty: 1)
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(t.ink)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                        HStack(spacing: 6) {
                                            Text(p.code)
                                                .font(.caption)
                                                .foregroundColor(t.muted)
                                            Text("Tồn: \(NHFormat.qty(p.stock_qty)) \(p.unitDisplay)")
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(p.stock_qty <= 0 ? t.danger : t.muted)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(p.stock_qty <= 0 ? t.dangerSoft : t.surface2)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                        }
                                    }
                                    Spacer(minLength: 6)
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(NHFormat.money(price))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(t.accent)
                                            .monospacedDigit()
                                        if inCartQty > 0 {
                                            Text("Trong giỏ: \(NHFormat.qty(inCartQty))")
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(t.accent)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider().overlay(t.line).padding(.leading, 14)
                        }
                    }
                }
                .background(t.surface)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.surface)
    }

    private func metaStrip(_ t: NHThemeId) -> some View {
        HStack(spacing: 8) {
            Button {
                showCustomerPicker = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "person.fill")
                        .font(.caption)
                        .foregroundColor(selectedCustomer != nil ? t.accent : t.muted)
                    Text(selectedCustomer?.name ?? "Khách lẻ")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.ink)
                        .lineLimit(1)
                    if let c = selectedCustomer, c.debt > 0 {
                        Text("Nợ \(NHFormat.money(c.debt))")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(t.danger)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(t.dangerSoft)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 32)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Spacer()

            Button {
                showReturnSheet = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.caption2.weight(.bold))
                    Text("Trả hàng")
                        .font(.caption.weight(.bold))
                }
                .foregroundColor(t.danger)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(t.dangerSoft)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            Menu {
                ForEach(store.priceBooks.isEmpty ? [PriceBookItem(id: 1, name: "Bảng giá chung", is_default: 1, is_active: 1)] : store.priceBooks) { pb in
                    Button {
                        store.setPosPriceBook(pb.id)
                    } label: {
                        HStack {
                            Text(pb.name)
                            if pb.id == activeTab.priceBookId {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "tag")
                        .font(.caption2)
                    Text(store.priceBooks.first(where: { $0.id == activeTab.priceBookId })?.name ?? "Bảng giá chung")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9))
                }
                .foregroundColor(t.ink)
                .padding(.horizontal, 9)
                .frame(height: 32)
                .background(t.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .background(t.surface)
    }

    private func emptyCartState(_ t: NHThemeId) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "cart")
                .font(.system(size: 46))
                .foregroundColor(t.muted.opacity(0.5))
            Text("Chưa có hàng hóa trong đơn")
                .font(.headline)
                .foregroundColor(t.ink)
            Text("Chạm ô tìm kiếm hoặc quét mã vạch để thêm nhanh sản phẩm")
                .font(.subheadline)
                .foregroundColor(t.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            // 3a: Chọn hàng + Quét mã + Nhập tay (AI ảnh toa)
            HStack(spacing: 8) {
                Button {
                    isSearchFocused = true
                } label: {
                    Label("Tìm hàng", systemImage: "magnifyingglass")
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))

                Button {
                    showBarcodeScanner = true
                } label: {
                    Label("Quét mã", systemImage: "barcode.viewfinder")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))

                Button {
                    showGhiTay = true
                } label: {
                    Label("Nhập tay", systemImage: "sparkles")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
            }
            .padding(.horizontal, 12)

            // 3c: Trả hàng / Đổi trả right in the center of POS screen!
            Button {
                showReturnSheet = true
            } label: {
                Label("Trả hàng / Đổi trả", systemImage: "arrow.uturn.backward.circle.fill")
            }
            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t))
            .padding(.top, 2)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func bottomDock(_ t: NHThemeId) -> some View {
        HStack(spacing: 8) {
            Button {
                Task {
                    isSavingDraft = true
                    _ = await store.saveActiveTabAsDraft()
                    isSavingDraft = false
                }
            } label: {
                HStack(spacing: 5) {
                    if isSavingDraft {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(.subheadline.weight(.bold))
                    }
                    Text("Lưu nháp")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(activeTab.items.isEmpty ? t.muted.opacity(0.45) : t.secondaryFill)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
            .disabled(activeTab.items.isEmpty || isSavingDraft)

            Button {
                showCheckout = true
            } label: {
                HStack(spacing: 6) {
                    Text("Hoàn thành")
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                    if activeTab.totalQty > 0 {
                        Text(NHFormat.qty(activeTab.totalQty))
                            .font(.caption.weight(.heavy))
                            .foregroundColor(t.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white)
                            .clipShape(Capsule())
                    }
                    Spacer(minLength: 4)
                    Text(NHFormat.moneyVND(activeTab.totalPayable))
                        .font(.subheadline.weight(.heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(activeTab.items.isEmpty ? t.muted.opacity(0.45) : t.accent)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
            .disabled(activeTab.items.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(t.surface)
        .overlay(Rectangle().frame(height: 1).foregroundColor(t.line), alignment: .top)
    }
}

// MARK: - Cart Item Card (3-line clean KiotViet-inspired layout)

private struct POSCartCard: View {
    let item: PosCartItem
    let isOwner: Bool
    let onEditPrice: () -> Void
    let onDecrement: () -> Void
    let onIncrement: () -> Void
    let onSetQty: (Double) -> Void
    let onRemove: () -> Void

    @EnvironmentObject private var theme: ThemeManager
    @State private var showQtyAlert = false
    @State private var qtyDraft = ""

    var body: some View {
        let t = theme.themeId
        HStack(alignment: .top, spacing: 10) {
            // Product thumb
            AsyncImage(url: APIClient.shared.resolvedImageURL(item.imageUrl)) { phase in
                if case .success(let img) = phase {
                    img.resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundColor(t.accent.opacity(0.5))
                }
            }
            .frame(width: 48, height: 48)
            .background(t.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))

            VStack(alignment: .leading, spacing: 5) {
                // Row 1: Name + Remove
                HStack(alignment: .top, spacing: 6) {
                    Text("\(item.name) ")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(t.ink)
                    + Text("(\(item.unit))")
                        .font(.caption)
                        .foregroundColor(t.muted)
                    Spacer(minLength: 4)
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.muted)
                            .padding(4)
                    }
                }

                // Row 2: SKU + Stock pill + Note
                HStack(spacing: 6) {
                    Text(item.code)
                        .font(.caption.weight(.medium))
                        .foregroundColor(t.muted)
                    let low = item.stockQty <= 0
                    Text("\(NHFormat.qty(item.stockQty)) \(item.unit)")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(low ? t.danger : t.muted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(low ? t.dangerSoft : t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    if !item.note.isEmpty {
                        Text(item.note)
                            .font(.caption2)
                            .foregroundColor(t.accent)
                            .lineLimit(1)
                    }
                }

                // Row 3: Price (tap to adjust) + Qty pill stepper
                HStack(alignment: .center) {
                    Button(action: onEditPrice) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(NHFormat.money(item.effectiveUnitPrice))
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundColor(t.accent)
                                    .monospacedDigit()
                                if item.discountPerUnit > 0 {
                                    Text(NHFormat.money(item.basePrice))
                                        .font(.caption2)
                                        .strikethrough()
                                        .foregroundColor(t.muted)
                                }
                                Image(systemName: "pencil")
                                    .font(.caption2)
                                    .foregroundColor(t.muted)
                            }
                            if item.qty != 1 {
                                Text("= \(NHFormat.moneyVND(item.lineTotal))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.muted)
                                    .monospacedDigit()
                            }
                        }
                    }

                    Spacer()

                    // Rounded Qty Stepper
                    HStack(spacing: 0) {
                        Button(action: onDecrement) {
                            Image(systemName: "minus")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.ink)
                                .frame(width: 32, height: 30)
                        }
                        Button {
                            qtyDraft = NHFormat.qty(item.qty)
                            showQtyAlert = true
                        } label: {
                            Text(NHFormat.qty(item.qty))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                                .monospacedDigit()
                                .frame(minWidth: 34, minHeight: 30)
                        }
                        Button(action: onIncrement) {
                            Image(systemName: "plus")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.ink)
                                .frame(width: 32, height: 30)
                        }
                    }
                    .background(t.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(item.stockQty < item.qty ? t.danger : t.line, lineWidth: 1.2))
                }
            }
        }
        .padding(11)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
        .alert("Nhập số lượng", isPresented: $showQtyAlert) {
            TextField("Số lượng", text: $qtyDraft)
                .keyboardType(.decimalPad)
            Button("Hủy", role: .cancel) {}
            Button("Cập nhật") {
                let parsed = Double(qtyDraft.replacingOccurrences(of: ",", with: ".")) ?? item.qty
                onSetQty(parsed)
            }
        }
    }
}

// MARK: - Price & Discount Edit Sheet

private struct POSPriceEditSheet: View {
    private enum EditField { case discount, price }

    let item: PosCartItem
    let isOwner: Bool
    let onSave: (Double, String, Double, String, String) -> Void

    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @FocusState private var focusedField: EditField?
    @State private var mode: String
    @State private var discText: String
    @State private var editedPriceText: String
    @State private var showCost = false
    @State private var customName: String
    @State private var note: String

    init(item: PosCartItem, isOwner: Bool, onSave: @escaping (Double, String, Double, String, String) -> Void) {
        self.item = item
        self.isOwner = isOwner
        self.onSave = onSave
        _mode = State(initialValue: item.discountMode)
        if item.discountValue > 0 {
            _discText = State(initialValue: item.discountMode == "vnd" ? NHFormat.money(item.discountValue) : NHFormat.qty(item.discountValue))
        } else {
            _discText = State(initialValue: "")
        }
        _editedPriceText = State(initialValue: NHFormat.money(item.effectiveUnitPrice))
        _customName = State(initialValue: item.name)
        _note = State(initialValue: item.note)
    }

    private var computedDiscountValue: Double {
        max(0, Double(discText.replacingOccurrences(of: ",", with: "")) ?? 0)
    }

    private var parsedEditedPrice: Double {
        max(0, NHFormat.parseMoney(editedPriceText))
    }

    private var isPriceIncreased: Bool {
        parsedEditedPrice > item.basePrice
    }

    private var previewUnitPrice: Double {
        if mode == "pct" {
            let pct = min(100, max(0, computedDiscountValue))
            return max(0, (item.basePrice * (1 - pct / 100.0)).rounded())
        }
        return max(0, item.basePrice - computedDiscountValue)
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            Form {
                Section {
                    HStack {
                        if isOwner {
                            Button {
                                showCost.toggle()
                            } label: {
                                Image(systemName: showCost ? "eye.fill" : "eye")
                                    .foregroundColor(t.muted)
                            }
                            .buttonStyle(.plain)
                        }
                        Text("Giá bán gốc")
                        Spacer()
                        Text(NHFormat.moneyVND(item.basePrice))
                            .fontWeight(.bold)
                            .monospacedDigit()
                    }
                    if isOwner && showCost {
                        HStack {
                            Text("Giá vốn").foregroundColor(t.muted)
                            Spacer()
                            Text(NHFormat.moneyVND(item.costPrice))
                                .foregroundColor(t.muted)
                                .monospacedDigit()
                        }
                    }

                    HStack {
                        Text("Giảm giá")
                        Spacer()
                        TextField("0", text: $discText)
                            .focused($focusedField, equals: .discount)
                            .keyboardType(mode == "pct" ? .decimalPad : .numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)
                            .onChange(of: discText) { val in
                                if mode == "vnd" {
                                    let fmt = NHFormat.formatMoneyInput(val)
                                    if fmt != val { discText = fmt }
                                }
                                if focusedField != .price {
                                    editedPriceText = NHFormat.money(previewUnitPrice)
                                }
                            }
                        Picker("", selection: $mode) {
                            Text("VNĐ").tag("vnd")
                            Text("%").tag("pct")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 100)
                        .onChange(of: mode) { newMode in
                            if newMode == "vnd" {
                                discText = NHFormat.formatMoneyInput(discText)
                            }
                            if focusedField != .price {
                                editedPriceText = NHFormat.money(previewUnitPrice)
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text("Giá điều chỉnh")
                        Spacer()
                        TextField("0", text: $editedPriceText)
                            .focused($focusedField, equals: .price)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .fontWeight(.heavy)
                            .foregroundColor(isPriceIncreased ? t.success : t.accent)
                            .onChange(of: editedPriceText) { val in
                                let fmt = NHFormat.formatMoneyInput(val)
                                if fmt != val { editedPriceText = fmt }
                                guard focusedField == .price else { return }
                                let num = NHFormat.parseMoney(fmt)
                                if num >= item.basePrice {
                                    mode = "vnd"
                                    discText = ""
                                } else {
                                    mode = "vnd"
                                    discText = NHFormat.money(item.basePrice - num)
                                }
                            }
                        if !editedPriceText.isEmpty {
                            Button {
                                focusedField = .price
                                editedPriceText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(t.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if isPriceIncreased {
                        HStack {
                            Text("Tăng so với giá gốc")
                                .font(.caption)
                                .foregroundColor(t.muted)
                            Spacer()
                            Text("+\(NHFormat.moneyVND(parsedEditedPrice - item.basePrice))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.success)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text(item.name)
                }

                Section("Tùy chỉnh trên đơn") {
                    TextField("Tên in trên hóa đơn", text: $customName)
                    TextField("Ghi chú dòng hàng", text: $note)
                }
            }
            .navigationTitle("Điều chỉnh giá bán")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") {
                        let targetPrice = parsedEditedPrice
                        if targetPrice > item.basePrice {
                            onSave(targetPrice, "vnd", 0, customName, note)
                        } else if focusedField == .price {
                            let diff = max(0, item.basePrice - targetPrice)
                            onSave(item.basePrice, "vnd", diff, customName, note)
                        } else {
                            onSave(item.basePrice, mode, computedDiscountValue, customName, note)
                        }
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }
}

// MARK: - Customer Picker for POS

private struct POSCustomerPickerSheet: View {
    let selectedId: Int?
    let onSelect: (Int?) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var showAddCustomer = false

    private var filtered: [Customer] {
        let tokens = NHFormat.searchTokens(from: query)
        if tokens.isEmpty { return store.customers }
        return store.customers.filter { c in
            guard let hay = store.customerSearchIndex[c.id] else { return false }
            return NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens)
        }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            List {
                Button {
                    onSelect(nil)
                    dismiss()
                } label: {
                    HStack {
                        Text("Khách lẻ")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        Spacer()
                        if selectedId == nil {
                            Image(systemName: "checkmark").foregroundColor(t.accent)
                        }
                    }
                }

                ForEach(filtered) { c in
                    Button {
                        onSelect(c.id)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(t.ink)
                                Text([c.code, c.phone].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                            }
                            Spacer()
                            if c.debt > 0 {
                                Text("Nợ \(NHFormat.moneyVND(c.debt))")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.danger)
                            }
                            if selectedId == c.id {
                                Image(systemName: "checkmark").foregroundColor(t.accent)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Tìm tên, mã, SĐT khách hàng...")
            .navigationTitle("Chọn khách hàng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("+ Mới") { showAddCustomer = true }
                        .fontWeight(.bold)
                }
            }
            .sheet(isPresented: $showAddCustomer) {
                CustomerFormSheet(editing: nil) { created in
                    if let created {
                        onSelect(created.id)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Checkout Sheet

private struct POSCheckoutSheet: View {
    let tab: PosTab
    let customer: Customer?

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCustomerId: Int?
    @State private var showCustomerPicker = false
    @State private var paymentMethod = "Tiền mặt"
    @State private var orderDiscountText = ""
    @State private var surchargeText = ""
    @State private var paidText = ""
    @State private var userEditedPaid = false
    @State private var note = ""
    @State private var showQR = false
    @State private var showDraftPreview = false
    @State private var isSharingDraft = false
    @State private var sharedDraftImage: UIImage? = nil
    @State private var showShareDraftSheet = false
    @State private var isSubmitting = false
    @State private var checkoutErrorMsg: String? = nil
    @State private var completedSaleInvoice: Invoice? = nil

    init(tab: PosTab, customer: Customer?) {
        self.tab = tab
        self.customer = customer
        _selectedCustomerId = State(initialValue: customer?.id ?? tab.customerId)
    }

    private var effectiveCustomer: Customer? {
        store.customer(for: selectedCustomerId)
    }

    private var hasNamedCustomer: Bool {
        guard let c = effectiveCustomer else { return false }
        let clean = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !clean.isEmpty && clean.lowercased() != "khách lẻ"
    }

    private var orderDiscount: Double { NHFormat.parseMoney(orderDiscountText) }
    private var surcharge: Double { NHFormat.parseMoney(surchargeText) }
    private var payable: Double { max(0, (tab.subtotal - orderDiscount + surcharge).rounded()) }
    private var amountPaid: Double {
        let raw = paidText.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return payable }
        return max(0, NHFormat.parseMoney(raw))
    }
    private var debtAdded: Double { max(0, payable - amountPaid) }
    private var changeAmount: Double { max(0, amountPaid - payable) }

    /// Constructs a live Draft Invoice for "In thử" & "Chia sẻ hóa đơn" WITHOUT completing the sale!
    private var draftInvoice: Invoice {
        let oldDebt = effectiveCustomer?.debt ?? 0
        let newDebt = oldDebt + debtAdded
        return Invoice(
            id: 0,
            code: tab.editingInvoiceCode ?? "TẠM TÍNH",
            customer_id: effectiveCustomer?.id,
            customer_code: effectiveCustomer?.code,
            customer_name: effectiveCustomer?.name ?? "Khách lẻ",
            customer_phone: effectiveCustomer?.phone,
            customer_address: effectiveCustomer?.address,
            price_book_id: tab.priceBookId,
            price_book_name: nil,
            seller_name: store.isStaffMode ? "Nhân viên" : "Chủ CH",
            status: "Tạm tính",
            subtotal: tab.subtotal,
            discount: orderDiscount,
            surcharge: surcharge,
            total_payable: payable,
            amount_paid: amountPaid,
            debt_added: debtAdded,
            old_debt: oldDebt,
            new_debt: newDebt,
            change_amount: changeAmount,
            payment_method: paymentMethod,
            note: note,
            created_at: nil,
            return_code: nil,
            items: tab.items.enumerated().map { idx, it in
                InvoiceItem(
                    id: idx + 1,
                    invoice_id: 0,
                    product_id: it.productId,
                    product_code: it.code,
                    product_name: it.name,
                    unit: it.unit,
                    qty: it.qty,
                    unit_price: it.basePrice,
                    discount: it.discountPerUnit,
                    discount2: 0,
                    line_total: it.lineTotal,
                    note: it.note
                )
            }
        )
    }

    var body: some View {
        let t = theme.themeId
        if let doneInv = completedSaleInvoice {
            // Instant in-place transition directly to Print & Share PNG (ZERO sheet-dismiss race!)
            ReceiptPreviewSheet(
                title: "Hóa đơn \(doneInv.code)",
                jobName: "HoaDon_\(doneInv.code)",
                invoice: doneInv,
                returnInvoice: nil,
                onClose: { dismiss() }
            )
        } else {
        NavigationStack {
            Form {
                Section("Thông tin đơn hàng") {
                    Button {
                        showCustomerPicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Text("Khách hàng")
                                .foregroundColor(t.ink)
                            Spacer()
                            if let c = effectiveCustomer {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(c.name)
                                        .fontWeight(.semibold)
                                        .foregroundColor(t.accent)
                                        .lineLimit(1)
                                    if c.debt > 0 {
                                        Text("Nợ cũ: \(NHFormat.moneyVND(c.debt))")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(t.danger)
                                    }
                                }
                            } else {
                                Text("Khách lẻ · Chọn KH")
                                    .fontWeight(.semibold)
                                    .foregroundColor(t.muted)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    HStack {
                        Text("Tổng tiền hàng (\(NHFormat.qty(tab.totalQty)))")
                        Spacer()
                        Text(NHFormat.moneyVND(tab.subtotal)).monospacedDigit()
                    }
                    HStack {
                        Text("Giảm giá hóa đơn")
                        Spacer()
                        TextField("0", text: $orderDiscountText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .moneyInputFormat($orderDiscountText)
                    }
                    HStack {
                        Text("Phụ thu / Giao hàng")
                        Spacer()
                        TextField("0", text: $surchargeText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .moneyInputFormat($surchargeText)
                    }
                    HStack {
                        Text("Khách cần trả").fontWeight(.bold)
                        Spacer()
                        Text(NHFormat.moneyVND(payable))
                            .font(.title3.weight(.heavy))
                            .foregroundColor(t.accent)
                            .monospacedDigit()
                    }
                }

                Section("Thanh toán") {
                    Picker("Hình thức", selection: $paymentMethod) {
                        Text("Tiền mặt").tag("Tiền mặt")
                        Text("Chuyển khoản").tag("Chuyển khoản")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: paymentMethod) { m in
                        if m == "Chuyển khoản" { showQR = true }
                    }

                    HStack {
                        Text("Khách thanh toán")
                        Spacer()
                        TextField(NHFormat.money(payable), text: $paidText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .fontWeight(.bold)
                            .moneyInputFormat($paidText)
                            .onChange(of: paidText) { _ in
                                userEditedPaid = true
                            }
                    }

                    // Primary Completion Actions: Thanh toán đủ OR Ghi nợ -> Hoàn tất ngay & mở In/Chia sẻ ảnh!
                    VStack(spacing: 8) {
                        let isPartialDebt = userEditedPaid && amountPaid > 0 && amountPaid < payable
                        HStack(spacing: 8) {
                            Button {
                                let finalPaid = (userEditedPaid && amountPaid > payable) ? amountPaid : payable
                                Task { await submitSale(finalPaidAmount: finalPaid) }
                            } label: {
                                if isSubmitting {
                                    ProgressView().tint(.white)
                                } else {
                                    Label("Thanh toán đủ", systemImage: "checkmark.circle.fill")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.78)
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                            .disabled(isSubmitting)

                            Button {
                                guard hasNamedCustomer else {
                                    checkoutErrorMsg = "Trường hợp ghi nợ bắt buộc phải chọn khách hàng có tên cụ thể (không cho hoàn thành với Khách lẻ)!"
                                    return
                                }
                                let finalPaid = isPartialDebt ? amountPaid : 0
                                Task { await submitSale(finalPaidAmount: finalPaid) }
                            } label: {
                                if isSubmitting {
                                    ProgressView().tint(.white)
                                } else {
                                    Text(isPartialDebt ? "Trả \(NHFormat.money(amountPaid)) · Nợ" : "Ghi nợ")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.78)
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, fullWidth: true))
                            .opacity(hasNamedCustomer ? 1.0 : 0.42)
                            .disabled(isSubmitting || !hasNamedCustomer)
                        }

                        if !hasNamedCustomer {
                            Button {
                                showCustomerPicker = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                    Text("Muốn Ghi nợ cần chọn khách hàng có tên (Chạm để chọn)")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    Spacer()
                                }
                                .foregroundColor(t.danger)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(t.dangerSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 8) {
                            Button {
                                showDraftPreview = true
                            } label: {
                                Label("In thử", systemImage: "printer.fill")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))

                            Button {
                                Task { await shareDraftReceiptPNG() }
                            } label: {
                                if isSharingDraft {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Label("Chia sẻ HĐ", systemImage: "square.and.arrow.up")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.78)
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                            .disabled(isSharingDraft)

                            Button {
                                showQR.toggle()
                                Haptics.light()
                            } label: {
                                Label(showQR ? "Ẩn QR" : "Hiện QR", systemImage: "qrcode")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                        }
                    }
                    .padding(.vertical, 2)

                    if debtAdded > 0 {
                        HStack {
                            Text("Ghi nợ thêm")
                            Spacer()
                            Text("+\(NHFormat.moneyVND(debtAdded))")
                                .fontWeight(.bold)
                                .foregroundColor(t.danger)
                        }
                    } else if changeAmount > 0 {
                        HStack {
                            Text("Tiền thừa trả khách")
                            Spacer()
                            Text(NHFormat.moneyVND(changeAmount))
                                .fontWeight(.bold)
                                .foregroundColor(t.success)
                        }
                    }

                    TextField("Ghi chú hóa đơn...", text: $note)
                }

                if showQR {
                    let totalDebtIfAny = (effectiveCustomer?.debt ?? 0) + debtAdded
                    let qrAmt = totalDebtIfAny > 0 ? totalDebtIfAny : payable
                    Section("Mã chuyển khoản VietQR") {
                        VietQRCardView(settings: store.settings, amount: qrAmt, addInfo: nil)
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .navigationTitle("Thanh toán")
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
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.accent)
                }
            }
            .onAppear {
                paidText = NHFormat.money(payable)
                userEditedPaid = false
                note = tab.note
            }
            .alert("Không thể hoàn tất đơn", isPresented: Binding(
                get: { checkoutErrorMsg != nil },
                set: { if !$0 { checkoutErrorMsg = nil } }
            )) {
                Button("Đã hiểu", role: .cancel) { checkoutErrorMsg = nil }
            } message: {
                Text(checkoutErrorMsg ?? "")
            }
            .sheet(isPresented: $showCustomerPicker) {
                POSCustomerPickerSheet(selectedId: selectedCustomerId) { chosenId in
                    selectedCustomerId = chosenId
                    store.setPosCustomer(chosenId)
                }
            }
            .sheet(isPresented: $showDraftPreview) {
                ReceiptPreviewSheet(
                    title: "Xem trước & Chia sẻ hóa đơn",
                    jobName: "TamTinh_\(tab.editingInvoiceCode ?? "POS")",
                    invoice: draftInvoice,
                    returnInvoice: nil,
                    isDraft: true
                )
            }
            .sheet(isPresented: $showShareDraftSheet) {
                if let img = sharedDraftImage {
                    ShareImageSheet(image: img)
                }
            }
        }
        }
    }

    @MainActor
    private func shareDraftReceiptPNG() async {
        isSharingDraft = true
        defer { isSharingDraft = false }
        let tplCode = store.selectedPrintTemplate
        let html = ReceiptHTMLBuilder.buildInvoiceHTML(
            invoice: draftInvoice,
            settings: store.settings,
            templateCode: tplCode,
            isDraft: true
        )
        let snap = ReceiptOffscreenSnapshotter()
        if let img = await snap.renderPNG(html: html, isK80: tplCode == "B") {
            sharedDraftImage = img
            showShareDraftSheet = true
            Haptics.success()
        } else {
            store.showToast("Không thể tạo ảnh hóa đơn tạm tính", isError: true)
        }
    }

    private func submitSale(finalPaidAmount: Double) async {
        if finalPaidAmount < payable && !hasNamedCustomer {
            checkoutErrorMsg = "Trường hợp ghi nợ bắt buộc phải chọn khách hàng có tên cụ thể (không cho hoàn thành với Khách lẻ)!"
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            if store.activePosTab.customerId != selectedCustomerId {
                store.setPosCustomer(selectedCustomerId)
            }
            if let inv = try await store.completeActiveSale(
                amountPaid: finalPaidAmount,
                paymentMethod: paymentMethod,
                orderDiscount: orderDiscount,
                surcharge: surcharge,
                note: note
            ) {
                Haptics.success()
                completedSaleInvoice = inv
            } else {
                dismiss()
            }
        } catch {
            checkoutErrorMsg = error.localizedDescription
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Saved Draft Orders Sheet (Đơn nháp)

private struct POSSavedDraftsSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var previewDraft: SavedPosDraft? = nil
    @State private var pendingDeleteDraft: SavedPosDraft? = nil
    @State private var isSelectingForMerge = false
    @State private var selectedIds: Set<String> = []
    @State private var isMerging = false

    private var filtered: [SavedPosDraft] {
        let tokens = NHFormat.searchTokens(from: searchText)
        if tokens.isEmpty { return store.savedDrafts }
        return store.savedDrafts.filter { d in
            let hay = NHFormat.normalizeVN("\(d.customerName) \(d.title) \(d.note) \(d.items.map { $0.name }.joined(separator: " "))")
            return NHFormat.matchesPreparedTokens(haystackNormalized: hay, tokens: tokens)
        }
    }

    private var oldestSelectedDraft: SavedPosDraft? {
        store.oldestSavedDraft(among: selectedIds)
    }

    private func makeDraftInvoice(_ d: SavedPosDraft) -> Invoice {
        let cust = store.customer(for: d.customerId)
        let oldDebt = cust?.debt ?? 0
        return Invoice(
            id: 0,
            code: "BÁO GIÁ",
            customer_id: d.customerId,
            customer_code: cust?.code,
            customer_name: d.customerName,
            customer_phone: cust?.phone,
            customer_address: cust?.address,
            price_book_id: d.priceBookId,
            price_book_name: nil,
            seller_name: store.isStaffMode ? "Nhân viên" : "Chủ CH",
            status: "Báo giá",
            subtotal: d.subtotal,
            discount: d.orderDiscount,
            surcharge: d.surcharge,
            total_payable: d.totalPayable,
            amount_paid: 0,
            debt_added: d.totalPayable,
            old_debt: oldDebt,
            new_debt: oldDebt + d.totalPayable,
            change_amount: 0,
            payment_method: d.paymentMethod,
            note: d.note,
            created_at: d.savedAt,
            return_code: nil,
            items: d.items.enumerated().map { idx, it in
                InvoiceItem(
                    id: idx + 1,
                    invoice_id: 0,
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

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                if !store.savedDrafts.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(t.muted)
                        TextField("Tìm tên khách, tên hàng trong đơn nháp...", text: $searchText)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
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
                }

                if filtered.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "doc.badge.clock")
                            .font(.system(size: 42))
                            .foregroundColor(t.muted.opacity(0.6))
                        Text(store.savedDrafts.isEmpty ? "Chưa có đơn nháp nào" : "Không tìm thấy đơn nháp phù hợp")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        Text("Nhấn \"Lưu nháp\" ở thanh dưới màn hình Bán hàng để cất đơn lại bán sau.")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(filtered) { draft in
                            let isSelected = selectedIds.contains(draft.id)
                            let pbName = store.priceBookName(for: draft.priceBookId)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    if isSelectingForMerge {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundColor(isSelected ? t.accent : t.muted)
                                            .padding(.top, 2)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(draft.customerName)
                                            .font(.headline.weight(.bold))
                                            .foregroundColor(t.ink)
                                        Text("\(draft.savedAt) · \(draft.items.count) dòng (\(NHFormat.qty(draft.totalQty)) SP)")
                                            .font(.caption)
                                            .foregroundColor(t.muted)
                                        Text(pbName)
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(t.accent)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(t.accentSoft)
                                            .clipShape(Capsule())
                                    }
                                    Spacer()
                                    Text(NHFormat.moneyVND(draft.totalPayable))
                                        .font(.headline.weight(.heavy))
                                        .foregroundColor(t.accent)
                                        .monospacedDigit()
                                }

                                let previewNames = draft.items.prefix(3).map { "\($0.name) ×\(NHFormat.qty($0.qty))" }.joined(separator: ", ")
                                let suffix = draft.items.count > 3 ? " (+\(draft.items.count - 3) món)" : ""
                                Text(previewNames + suffix)
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                    .lineLimit(2)

                                if !draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text("Ghi chú: \(draft.note)")
                                        .font(.caption2.italic())
                                        .foregroundColor(t.muted)
                                        .lineLimit(1)
                                }

                                if !isSelectingForMerge {
                                    VStack(spacing: 8) {
                                        Button {
                                            store.restoreSavedDraftToPos(draft)
                                            Haptics.success()
                                            dismiss()
                                        } label: {
                                            Label("Xử lý", systemImage: "cart.fill")
                                                .font(.subheadline.weight(.bold))
                                        }
                                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: false, fullWidth: true))

                                        HStack(spacing: 8) {
                                            Button {
                                                previewDraft = draft
                                            } label: {
                                                Label("In Báo Giá", systemImage: "printer.fill")
                                                    .font(.subheadline.weight(.bold))
                                                    .lineLimit(1)
                                            }
                                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: false, fullWidth: true))

                                            Button {
                                                pendingDeleteDraft = draft
                                            } label: {
                                                Label("Hủy bỏ", systemImage: "xmark.circle.fill")
                                                    .font(.subheadline.weight(.bold))
                                                    .lineLimit(1)
                                            }
                                            .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: false, fullWidth: true))
                                        }
                                    }
                                    .padding(.top, 2)
                                }
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard isSelectingForMerge else { return }
                                if selectedIds.contains(draft.id) {
                                    selectedIds.remove(draft.id)
                                } else {
                                    selectedIds.insert(draft.id)
                                }
                                Haptics.light()
                            }
                            .listRowBackground(isSelectingForMerge && isSelected ? t.accentSoft.opacity(0.6) : t.surface)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if !isSelectingForMerge {
                                    Button {
                                        pendingDeleteDraft = draft
                                    } label: {
                                        Label("Xóa", systemImage: "trash")
                                    }
                                    .tint(t.danger)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                    .refreshable {
                        await store.fetchSavedDraftsFromServer()
                    }

                    // Sticky Bottom Merge Bar when selecting drafts to merge
                    if isSelectingForMerge {
                        VStack(spacing: 8) {
                            Divider().overlay(t.line)
                            VStack(spacing: 8) {
                                HStack {
                                    Text("Đã chọn \(selectedIds.count) đơn nháp")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(t.ink)
                                    Spacer()
                                    if selectedIds.count >= 2, let oldest = oldestSelectedDraft {
                                        Text("Bảng giá: \(store.priceBookName(for: oldest.priceBookId))")
                                            .font(.caption.weight(.heavy))
                                            .foregroundColor(t.accent)
                                    } else {
                                        Text("Chọn từ 2 đơn trở lên")
                                            .font(.caption)
                                            .foregroundColor(t.muted)
                                    }
                                }

                                Button {
                                    Task {
                                        isMerging = true
                                        _ = await store.mergeSavedDrafts(ids: selectedIds)
                                        isMerging = false
                                        selectedIds.removeAll()
                                        isSelectingForMerge = false
                                        Haptics.success()
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        if isMerging {
                                            ProgressView().tint(.white)
                                        } else {
                                            Image(systemName: "arrow.triangle.merge")
                                                .font(.subheadline.weight(.bold))
                                        }
                                        Text(isMerging ? "Đang gộp đơn..." : "Gộp \(selectedIds.count) đơn nháp")
                                            .font(.subheadline.weight(.heavy))
                                    }
                                }
                                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: false, fullWidth: true))
                                .disabled(selectedIds.count < 2 || isMerging)
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                            .padding(.top, 2)
                        }
                        .background(t.surface)
                    }
                }
            }
            .background(t.bg)
            .navigationTitle(isSelectingForMerge ? "Chọn đơn để gộp" : "Đơn nháp (\(store.savedDrafts.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if isSelectingForMerge {
                        Button("Hủy chọn") {
                            selectedIds.removeAll()
                            isSelectingForMerge = false
                        }
                        .foregroundColor(t.danger)
                    } else {
                        Button("Đóng") { dismiss() }
                            .foregroundColor(t.accent)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if store.savedDrafts.count >= 2 {
                        if isSelectingForMerge {
                            Button(selectedIds.count == filtered.count && !filtered.isEmpty ? "Bỏ chọn" : "Chọn hết") {
                                if selectedIds.count == filtered.count && !filtered.isEmpty {
                                    selectedIds.removeAll()
                                } else {
                                    selectedIds = Set(filtered.map { $0.id })
                                }
                                Haptics.light()
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.accent)
                        } else {
                            Button {
                                isSelectingForMerge = true
                                selectedIds.removeAll()
                                Haptics.light()
                            } label: {
                                Label("Chọn gộp", systemImage: "arrow.triangle.merge")
                                    .font(.subheadline.weight(.bold))
                            }
                            .foregroundColor(t.accent)
                        }
                    }
                }
            }
            .task {
                await store.fetchSavedDraftsFromServer()
            }
            .sheet(item: $previewDraft) { d in
                ReceiptPreviewSheet(
                    title: "Báo giá · \(d.customerName)",
                    jobName: "BaoGia_\(d.id)",
                    invoice: makeDraftInvoice(d),
                    returnInvoice: nil,
                    isDraft: true
                )
            }
            .alert(
                "Hủy bỏ đơn nháp?",
                isPresented: Binding(
                    get: { pendingDeleteDraft != nil },
                    set: { if !$0 { pendingDeleteDraft = nil } }
                ),
                presenting: pendingDeleteDraft
            ) { target in
                Button("Không", role: .cancel) {
                    pendingDeleteDraft = nil
                }
                Button("Hủy bỏ", role: .destructive) {
                    store.deleteSavedDraft(id: target.id)
                    pendingDeleteDraft = nil
                }
            } message: { target in
                Text("Bạn có muốn hủy bỏ đơn nháp của \"\(target.customerName)\" (\(NHFormat.moneyVND(target.totalPayable))) không?")
            }
        }
        .tint(t.accent)
    }
}

// MARK: - Offline Sales Queue Sheet (Hóa đơn bán ngoại tuyến chờ đồng bộ)

struct OfflineInvoicesQueueSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var previewInvoice: Invoice? = nil
    @State private var pendingDelete: PendingOfflineInvoice? = nil

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                // Top Action Header
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(store.pendingOfflineInvoices.count) hóa đơn chờ đẩy lên máy chủ")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                        Text("Tự động đồng bộ khi về Wi-Fi tiệm hoặc bật Tailscale")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    }
                    Spacer()
                    Button {
                        Haptics.light()
                        Task { await store.reconnectAndSyncAll(silent: false) }
                    } label: {
                        HStack(spacing: 5) {
                            if store.isSyncingOfflineQueue {
                                ProgressView().tint(.white).scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.bold))
                            }
                            Text(store.isSyncingOfflineQueue ? "Đang gửi..." : "Đồng bộ ngay")
                                .font(.caption.weight(.heavy))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(t.accent)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isSyncingOfflineQueue || store.pendingOfflineInvoices.isEmpty)
                }
                .padding(12)
                .background(t.surface)

                Divider().overlay(t.line)

                if store.pendingOfflineInvoices.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.icloud.fill")
                            .font(.system(size: 44))
                            .foregroundColor(t.success)
                        Text("Tất cả hóa đơn đã được đồng bộ!")
                            .font(.headline.weight(.bold))
                            .foregroundColor(t.ink)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(store.pendingOfflineInvoices) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(item.localCode)
                                                .font(.subheadline.weight(.heavy))
                                                .foregroundColor(t.warning)
                                            Text("Chờ đồng bộ")
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(t.warning)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(t.warning.opacity(0.14))
                                                .clipShape(Capsule())
                                        }
                                        Text(item.customerName)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(t.ink)
                                        Text("\(NHFormat.formatDateTimeVN(item.createdAt)) · \(item.payload.items.count) dòng · \(item.payload.payment_method)")
                                            .font(.caption)
                                            .foregroundColor(t.muted)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(NHFormat.moneyVND(item.totalPayable))
                                            .font(.headline.weight(.heavy))
                                            .foregroundColor(t.accent)
                                            .monospacedDigit()
                                        if item.debtAdded > 0 {
                                            Text("Nợ +\(NHFormat.moneyVND(item.debtAdded))")
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(t.danger)
                                                .monospacedDigit()
                                        }
                                    }
                                }

                                let preview = item.payload.items.prefix(3).map { "\($0.name) ×\(NHFormat.qty($0.qty))" }.joined(separator: ", ")
                                let suffix = item.payload.items.count > 3 ? " (+\(item.payload.items.count - 3) món)" : ""
                                Text(preview + suffix)
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                                    .lineLimit(2)

                                if let err = item.lastError, !err.isEmpty {
                                    Text("Lần thử gần nhất: \(err)")
                                        .font(.caption2)
                                        .foregroundColor(t.danger)
                                        .lineLimit(2)
                                }

                                HStack(spacing: 8) {
                                    Button {
                                        Haptics.light()
                                        previewInvoice = item.toPreviewInvoice()
                                    } label: {
                                        Label("In / Chia sẻ HĐ", systemImage: "printer.fill")
                                            .font(.caption.weight(.bold))
                                    }
                                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))

                                    Button {
                                        pendingDelete = item
                                    } label: {
                                        Label("Xóa", systemImage: "trash")
                                            .font(.caption.weight(.bold))
                                    }
                                    .buttonStyle(NHActionButtonStyle(role: .danger, theme: t, compact: true))
                                }
                            }
                            .padding(.vertical, 6)
                            .listRowBackground(t.surface)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(t.bg)
                }
            }
            .background(t.bg)
            .navigationTitle("Đơn bán Offline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
            }
            .sheet(item: $previewInvoice) { inv in
                ReceiptPreviewSheet(
                    title: "Hóa đơn \(inv.code)",
                    jobName: "HoaDon_\(inv.code)",
                    invoice: inv,
                    returnInvoice: nil
                )
            }
            .alert(
                "Xóa hóa đơn chờ đồng bộ?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { target in
                Button("Hủy", role: .cancel) { pendingDelete = nil }
                Button("Xóa vĩnh viễn", role: .destructive) {
                    store.removePendingOfflineInvoice(id: target.id)
                    pendingDelete = nil
                }
            } message: { target in
                Text("Hóa đơn \(target.localCode) của \"\(target.customerName)\" (\(NHFormat.moneyVND(target.totalPayable))) chưa được đẩy lên máy chủ. Nếu xóa sẽ không thể khôi phục!")
            }
        }
        .tint(t.accent)
    }
}
