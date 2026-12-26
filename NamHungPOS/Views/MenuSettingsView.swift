import SwiftUI
import UIKit

struct MenuSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager

    @State private var segment = 0 // 0 = Menu bán hàng, 1 = Cài đặt hệ thống
    @State private var settingsTab = 0 // 0: Cửa hàng, 1: Giao diện & In, 2: Máy chủ & Cập nhật, 3: Quyền & Sao lưu

    // Native Sheet Routes
    @State private var activeWeb: WebRouteDestination?
    @State private var showNativeAIImport = false
    @State private var showNativeBarcodePrint = false
    @State private var showNativeManualLabels = false
    @State private var showPrintTemplates = false
    @State private var showNativePriceBook = false
    @State private var showNativeReports = false
    @State private var showNativeCashBook = false
    @State private var showNativeSuppliers = false
    @State private var showNativeReturnSheet = false
    @State private var showNativeStockTakes = false
    @State private var showNativePurchaseOrders = false
    @State private var showNativeZaloCare = false

    @State private var showPinPrompt = false
    @State private var pinInput = ""

    // Settings drafts
    @State private var serverURLDraft = ""
    @State private var testResultMsg = ""
    @State private var isTesting = false
    @State private var storeName = ""
    @State private var storePhone = ""
    @State private var storeAddress = ""
    @State private var printerHost = ""
    @State private var printerPort = "9100"
    @State private var bankAccount = ""
    @State private var bankOwner = ""
    @State private var isCheckingCanon = false
    @State private var isTestingCanon = false
    @State private var rpAutoOnPaid = true
    @State private var rpPaper = "A5"

    // OTA / SideStore Update & Backup State
    @State private var isDownloadingIPA = false
    @State private var isDownloadingBackup = false
    @State private var sharedFileURL: URL? = nil
    @State private var showShareFileSheet = false

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Chế độ", selection: $segment) {
                    Text("Menu bán hàng").tag(0)
                    Text(store.hasAppUpdate ? "Cài đặt • Bản mới" : "Cài đặt hệ thống").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(t.surface)

                Divider().overlay(t.line)

                if segment == 0 {
                    salesMenuContent(t)
                } else {
                    systemSettingsContent(t)
                }
            }
            .background(t.bg)
            .tint(t.accent)
            .navigationTitle(segment == 0 ? "Menu bán hàng" : "Cài đặt hệ thống")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await store.syncAll(force: true) }
                    } label: {
                        if store.isSyncing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundColor(t.accent)
                        }
                    }
                }
            }
            .sheet(item: $activeWeb) { dest in
                WebSheetView(destination: dest)
            }
            .sheet(isPresented: $showNativeAIImport) {
                AIPurchaseImportSheet()
            }
            .sheet(isPresented: $showNativeBarcodePrint) {
                BarcodeLabelPrintSheet(initialProducts: [], initialQty: 1, startOnPreview: false)
            }
            .sheet(isPresented: $showNativeManualLabels) {
                ManualLabelsView()
            }
            .sheet(isPresented: $showPrintTemplates) {
                PrintTemplateManagerSheet()
            }
            .sheet(isPresented: $showNativePriceBook) {
                PriceBookView()
            }
            .sheet(isPresented: $showNativeReports) {
                ReportsView()
            }
            .sheet(isPresented: $showNativeCashBook) {
                CashBookView()
            }
            .sheet(isPresented: $showNativeSuppliers) {
                SuppliersView()
            }
            .sheet(isPresented: $showNativeReturnSheet) {
                POSReturnSheet()
            }
            .sheet(isPresented: $showNativeStockTakes) {
                StockTakeView()
            }
            .sheet(isPresented: $showNativePurchaseOrders) {
                PurchaseOrdersView()
            }
            .sheet(isPresented: $showNativeZaloCare) {
                ZaloCareView()
            }
            .sheet(isPresented: $showShareFileSheet) {
                if let fileUrl = sharedFileURL {
                    ShareFileSheet(fileURL: fileUrl)
                }
            }
            .task {
                await store.checkAppUpdate(silent: true)
            }
            .alert("Nhập mã PIN Chủ cửa hàng", isPresented: $showPinPrompt) {
                SecureField("Mã PIN", text: $pinInput)
                    .keyboardType(.numberPad)
                Button("Hủy", role: .cancel) { pinInput = "" }
                Button("Xác nhận") {
                    let entered = pinInput
                    pinInput = ""
                    Task { _ = await store.unlockOwnerMode(pin: entered) }
                }
            }
            .onAppear { loadDraftsFromStore() }
        }
    }

    // MARK: - 1. Sales Operations Menu (100% Native First!)

    private func salesMenuContent(_ t: NHThemeId) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Status Card
                HStack(spacing: 10) {
                    Circle()
                        .fill(store.isConnected ? t.success : t.danger)
                        .frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.settings.store_name ?? "CỬA HÀNG NAM HÙNG")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                        Text("\(store.isStaffMode ? "Ca Nhân viên" : "Quyền Chủ CH") · \(store.lastSyncText)")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    }
                    Spacer()
                    Button(store.isStaffMode ? "Mở Chủ CH" : "Đổi Nhân viên") {
                        if store.isStaffMode {
                            showPinPrompt = true
                        } else {
                            store.switchToStaffMode()
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                }
                .padding(12)
                .background(t.surface)
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))

                // CSKH Zalo Control Panel Entry
                Button {
                    Haptics.light()
                    showNativeZaloCare = true
                } label: {
                    let zStatus = store.zaloBrowserStatus
                    let zOnline = zStatus == "logged_in"
                    let zWarn = zStatus == "qr_required" || zStatus == "error"
                    let zDotColor: Color = zOnline ? t.success : (zWarn ? t.danger : t.muted)
                    let zLabel: String = zOnline ? "Online" : (zStatus == "qr_required" ? "Cần QR" : (zStatus == "error" ? "Lỗi" : ""))

                    HStack(spacing: 12) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(t.info)
                            .frame(width: 38, height: 38)
                            .background(t.info.opacity(0.13))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Text("CSKH Zalo")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                        Spacer()
                        if store.zaloPendingCount > 0 {
                            Text("\(store.zaloPendingCount)")
                                .font(.caption2.weight(.heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(t.danger)
                                .clipShape(Capsule())
                        }
                        if !zLabel.isEmpty {
                            HStack(spacing: 4) {
                                Circle().fill(zDotColor).frame(width: 7, height: 7)
                                Text(zLabel)
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(zDotColor)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(zDotColor.opacity(0.12))
                            .clipShape(Capsule())
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.muted)
                    }
                    .padding(11)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
                }
                .buttonStyle(.plain)

                menuSection("Bán hàng & AI", t: t, items: [
                    ("Nhập hàng AI", "sparkles.rectangle.stack.fill", t.accent, "__native_ai_import__"),
                    ("In tem mã vạch", "barcode.viewfinder", t.accent, "__native_barcode__"),
                    ("In nhãn thủ công", "text.badge.plus", t.ink, "__native_manual_labels__"),
                    ("Trả hàng / Đổi trả", "arrow.uturn.backward.circle.fill", t.danger, "__native_return__")
                ])

                menuSection("Kho hàng & Giá bán", t: t, items: [
                    ("Thiết lập bảng giá", "tag.fill", t.accent, "__native_price_book__"),
                    ("NCC & Công nợ", "building.2.fill", t.ink, "__native_suppliers__"),
                    ("Kiểm kho & Cân bằng", "checklist", t.accent, "__native_stock_takes__"),
                    ("Nhập hàng NCC", "shippingbox.and.arrow.backward.fill", t.accent, "__native_purchase_orders__")
                ])

                menuSection("Báo cáo & Sổ quỹ", t: t, items: [
                    ("Tổng quan doanh thu", "chart.bar.fill", t.accent, "__native_reports__"),
                    ("Sổ quỹ Thu - Chi", "creditcard.fill", t.success, "__native_cashbook__"),
                    ("Quản lý mẫu in", "printer.filled.and.paper", t.ink, "__native_print_templates__"),
                    ("Cài đặt hệ thống", "gearshape.fill", t.muted, "__switch_settings__")
                ])
            }
            .padding(14)
        }
    }

    private func menuSection(_ title: String, t: NHThemeId, items: [(String, String, Color, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption2.weight(.heavy))
                .foregroundColor(t.muted)
                .padding(.leading, 4)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                ForEach(items, id: \.0) { label, icon, color, route in
                    let tileBadge = (route == "__native_ai_import__") ? store.aiPendingCount : 0
                    Button {
                        Haptics.light()
                        handleMenuRoute(route, label: label)
                    } label: {
                        HStack(spacing: 10) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(color)
                                    .frame(width: 34, height: 34)
                                    .background(color.opacity(0.13))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                if tileBadge > 0 {
                                    Text("\(min(99, tileBadge))")
                                        .font(.system(size: 9.5, weight: .heavy))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 4)
                                        .frame(minWidth: 16, minHeight: 16)
                                        .background(t.danger)
                                        .clipShape(Capsule())
                                        .offset(x: 5, y: -5)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(t.ink)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                if tileBadge > 0 {
                                    Text("\(tileBadge) toa chờ duyệt")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(t.danger)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .frame(minHeight: 56)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tileBadge > 0 ? t.danger.opacity(0.5) : t.line, lineWidth: tileBadge > 0 ? 1.3 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func handleMenuRoute(_ route: String, label: String) {
        switch route {
        case "__native_ai_import__": showNativeAIImport = true
        case "__native_barcode__": showNativeBarcodePrint = true
        case "__native_manual_labels__": showNativeManualLabels = true
        case "__native_print_templates__": showPrintTemplates = true
        case "__native_price_book__": showNativePriceBook = true
        case "__native_reports__": showNativeReports = true
        case "__native_cashbook__": showNativeCashBook = true
        case "__native_suppliers__": showNativeSuppliers = true
        case "__native_return__": showNativeReturnSheet = true
        case "__native_stock_takes__": showNativeStockTakes = true
        case "__native_purchase_orders__": showNativePurchaseOrders = true
        case "__switch_settings__": segment = 1
        default:
            activeWeb = WebRouteDestination(title: label, path: route)
        }
    }

    // MARK: - 2. 4-Tab System Settings

    private func systemSettingsContent(_ t: NHThemeId) -> some View {
        VStack(spacing: 0) {
            // 4 Sub-Tab Pill Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    settingsTabPill(0, "Cửa hàng", icon: "storefront", t: t)
                    settingsTabPill(1, "Giao diện & In", icon: "paintbrush", t: t)
                    settingsTabPill(2, store.hasAppUpdate ? "Máy chủ • Mới" : "Máy chủ & App", icon: "arrow.down.app", t: t)
                    settingsTabPill(3, "Quyền & Sao lưu", icon: "shield.checkerboard", t: t)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(t.surface)

            Divider().overlay(t.line)

            Form {
                if settingsTab == 0 {
                    settingsStoreTab(t)
                } else if settingsTab == 1 {
                    settingsThemePrintTab(t)
                } else if settingsTab == 2 {
                    settingsServerUpdateTab(t)
                } else {
                    settingsRoleBackupTab(t)
                }
            }
            .scrollContentBackground(.hidden)
            .background(t.bg)
        }
    }

    private func settingsTabPill(_ idx: Int, _ title: String, icon: String, t: NHThemeId) -> some View {
        let active = settingsTab == idx
        return Button {
            settingsTab = idx
            Haptics.light()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption.weight(.bold))
            }
            .foregroundColor(active ? .white : t.ink)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(active ? t.accent : t.surface2)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // Tab 0: Store Info & VietQR
    @ViewBuilder
    private func settingsStoreTab(_ t: NHThemeId) -> some View {
        Section("Thông tin Cửa hàng") {
            TextField("Tên cửa hàng", text: $storeName)
            TextField("Số điện thoại", text: $storePhone)
                .keyboardType(.phonePad)
            TextField("Địa chỉ cửa hàng", text: $storeAddress)
        }

        Section("Tài khoản Ngân hàng (VietQR)") {
            HStack {
                Text("Số tài khoản")
                Spacer()
                TextField("Số tài khoản", text: $bankAccount)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
            }
            TextField("Tên chủ tài khoản", text: $bankOwner)
        }

        Section {
            Button {
                Task { await saveSettingsToServer() }
            } label: {
                Label("Lưu thông tin cửa hàng lên máy chủ", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            .listRowBackground(Color.clear)
        }
    }

    // Tab 1: Theme, Print Templates & LAN Label Printer
    @ViewBuilder
    private func settingsThemePrintTab(_ t: NHThemeId) -> some View {
        Section("Giao diện trên máy này") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(NHThemeId.allCases) { item in
                    let isAct = theme.themeId == item
                    Button {
                        theme.themeId = item
                        Haptics.light()
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(item.primarySwatch).frame(width: 11, height: 11)
                                .overlay(Circle().stroke(Color.black.opacity(0.15), lineWidth: 0.5))
                            Circle().fill(item.accentSwatch).frame(width: 11, height: 11)
                            Text(item.title)
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.ink)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .padding(.horizontal, 6)
                        .background(isAct ? t.accentSoft : t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(isAct ? t.accent : t.line, lineWidth: isAct ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }

        Section("Máy in Canon LBP2900") {
            HStack {
                Text("Trạng thái")
                Spacer()
                if isCheckingCanon {
                    ProgressView().scaleEffect(0.8)
                } else if store.remotePrintHealth?.online == true {
                    Text("Sẵn sàng")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.success)
                } else {
                    Text("Ngoại tuyến")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.danger)
                }
            }
            Toggle("Tự động in khi thanh toán", isOn: $rpAutoOnPaid)
                .onChange(of: rpAutoOnPaid) { newVal in
                    guard store.remotePrintHealth?.auto_on_paid != newVal else { return }
                    Task { await store.updateRemotePrintConfig(autoOnPaid: newVal) }
                }
            Picker("Khổ giấy", selection: $rpPaper) {
                Text("A5").tag("A5")
                Text("A4").tag("A4")
            }
            .onChange(of: rpPaper) { newVal in
                guard store.remotePrintHealth?.paper != newVal else { return }
                Task { await store.updateRemotePrintConfig(paper: newVal) }
            }
            HStack(spacing: 8) {
                Button {
                    Task {
                        isCheckingCanon = true
                        defer { isCheckingCanon = false }
                        if let h = await store.fetchRemotePrintHealth() {
                            rpAutoOnPaid = h.auto_on_paid ?? rpAutoOnPaid
                            rpPaper = h.paper ?? rpPaper
                        }
                    }
                } label: {
                    Text("Kiểm tra")
                }
                .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                .disabled(isCheckingCanon)

                Button {
                    Task {
                        isTestingCanon = true
                        defer { isTestingCanon = false }
                        await store.testRemotePrinter(paper: rpPaper)
                    }
                } label: {
                    if isTestingCanon {
                        ProgressView().tint(.white)
                    } else {
                        Text("In thử")
                    }
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                .disabled(isTestingCanon)
            }
        }

        Section("Mẫu in hóa đơn (A / B / C / D)") {
            HStack {
                Text("Mẫu mặc định hiện tại")
                Spacer()
                Text(ReceiptHTMLBuilder.templateTitle(store.selectedPrintTemplate))
                    .font(.caption.weight(.bold))
                    .foregroundColor(t.accent)
            }
            Button {
                showPrintTemplates = true
            } label: {
                Label("Mở Quản lý mẫu in hóa đơn", systemImage: "printer.filled.and.paper")
            }
            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
        }

        Section("Máy in tem mã vạch LAN (TCP 9100)") {
            HStack {
                Text("Địa chỉ IP máy in")
                Spacer()
                TextField("192.168.1.5", text: $printerHost)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
            }
            HStack {
                Text("Cổng Port")
                Spacer()
                TextField("9100", text: $printerPort)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .frame(width: 80)
            }
            Button {
                Task { await saveSettingsToServer() }
            } label: {
                Label("Lưu cấu hình máy in tem", systemImage: "checkmark")
            }
            .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
        }
    }

    // Tab 2: Server Connection & SideStore OTA Auto-Update
    @ViewBuilder
    private func settingsServerUpdateTab(_ t: NHThemeId) -> some View {
        Section("Cập nhật ứng dụng (SideStore)") {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Phiên bản đang cài")
                        .font(.caption)
                        .foregroundColor(t.muted)
                    Text("v\(store.currentAppVersion) (Build \(store.currentAppBuild))")
                        .font(.subheadline.weight(.heavy))
                        .foregroundColor(t.ink)
                }
                Spacer()
                if store.hasAppUpdate, let rel = store.latestIosRelease {
                    Text("Mới: v\(rel.version ?? "") (B\(rel.build ?? 0))")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(t.accent)
                        .clipShape(Capsule())
                } else if let rel = store.latestIosRelease, rel.available == true {
                    Text("Mới nhất")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.success)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(t.successSoft)
                        .clipShape(Capsule())
                } else {
                    Text("Chưa có gói")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.muted)
                }
            }

            if let rel = store.latestIosRelease, rel.available == true {
                if let notes = rel.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundColor(t.muted)
                }
                if let sz = rel.size, sz > 0 {
                    let mb = String(format: "%.2f MB", Double(sz) / (1024.0 * 1024.0))
                    Text("Gói mới nhất: v\(rel.version ?? "") · Build \(rel.build ?? 0) · \(mb)")
                        .font(.caption2)
                        .foregroundColor(t.muted)
                }
            }

            VStack(spacing: 8) {
                Button {
                    openInSideStoreInstall()
                } label: {
                    Label(
                        store.hasAppUpdate ? "Cập nhật ngay qua SideStore" : "Cài lại bản mới nhất qua SideStore",
                        systemImage: "arrow.down.app.fill"
                    )
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                .disabled(store.latestIosRelease?.available != true)

                HStack(spacing: 8) {
                    Button {
                        Task { await store.checkAppUpdate(silent: false) }
                    } label: {
                        if store.isCheckingAppUpdate {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Label("Kiểm tra", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                    .disabled(store.isCheckingAppUpdate)

                    Button {
                        Task { await downloadAndShareIPA() }
                    } label: {
                        if isDownloadingIPA {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Label("Tải .ipa...", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
                    .disabled(isDownloadingIPA || store.latestIosRelease?.available != true)
                }

                Button {
                    addSideStoreSource()
                } label: {
                    Label("Thêm nguồn CH Nam Hùng vào SideStore (1 lần)", systemImage: "plus.app.fill")
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
            }
            .padding(.vertical, 2)
        }

        Section("Kết nối máy chủ Nam Hùng") {
            TextField("https://pos.namhung.site", text: $serverURLDraft)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ServerPreset.allCases) { preset in
                        Button(preset.label) {
                            serverURLDraft = preset.rawValue
                            store.updateServerURL(preset.rawValue)
                            Task { await store.syncAll(force: true) }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    Task { await runConnectionTest() }
                } label: {
                    if isTesting { ProgressView().tint(.white) } else { Text("Kiểm tra & Lưu") }
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                Spacer()
                Button("Đồng bộ ngay") {
                    Task { await store.syncAll(force: true) }
                }
                .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
            }

            if !testResultMsg.isEmpty {
                Text(testResultMsg)
                    .font(.caption)
                    .foregroundColor(t.muted)
            }
        }
    }

    // Tab 3: Role / PIN & Backup / Web Fallback
    @ViewBuilder
    private func settingsRoleBackupTab(_ t: NHThemeId) -> some View {
        Section("Phân quyền sử dụng") {
            HStack {
                Text("Chế độ hiện tại")
                Spacer()
                Text(store.isStaffMode ? "Ca Nhân viên" : "Chủ cửa hàng")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(store.isStaffMode ? t.muted : t.accent)
            }
            Button {
                if store.isStaffMode {
                    showPinPrompt = true
                } else {
                    store.switchToStaffMode()
                }
            } label: {
                Label(store.isStaffMode ? "Mở khóa quyền Chủ CH bằng PIN" : "Chuyển sang ca Nhân viên", systemImage: store.isStaffMode ? "lock.open.fill" : "person.badge.shield.checkmark")
            }
            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
        }

        Section("Sao lưu dữ liệu & Công cụ nâng cao") {
            if !store.isStaffMode {
                Button {
                    Task { await downloadSQLiteBackup() }
                } label: {
                    if isDownloadingBackup {
                        HStack(spacing: 6) {
                            ProgressView().tint(.white)
                            Text("Đang tạo file sao lưu SQLite...")
                        }
                    } else {
                        Label("Tải bản sao lưu CSDL (.sqlite)", systemImage: "externaldrive.badge.checkmark")
                    }
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true, fullWidth: true))
                .disabled(isDownloadingBackup)
            }

            Button {
                activeWeb = WebRouteDestination(title: "Cài đặt Sao lưu Drive & Web", path: "#/Settings")
            } label: {
                Label("Cài đặt Backup Google Drive (Web)", systemImage: "icloud.and.arrow.up")
            }
            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))

            Button {
                activeWeb = WebRouteDestination(title: "Nam Hùng POS Web", path: "#/POS")
            } label: {
                Label("Mở bản Web Mobile đầy đủ", systemImage: "safari")
            }
            .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true, fullWidth: true))
        }
    }

    // MARK: - Helpers & Actions

    private func loadDraftsFromStore() {
        serverURLDraft = store.serverURL
        storeName = store.settings.store_name ?? ""
        storePhone = store.settings.phone ?? ""
        storeAddress = store.settings.address ?? ""
        printerHost = store.settings.label_printer_host ?? "192.168.1.5"
        printerPort = String(store.settings.label_printer_port ?? 9100)
        bankAccount = store.settings.bank_account ?? ""
        bankOwner = store.settings.bank_owner ?? ""
        if let h = store.remotePrintHealth {
            rpAutoOnPaid = h.auto_on_paid ?? true
            rpPaper = h.paper ?? "A5"
        }
        Task {
            isCheckingCanon = true
            defer { isCheckingCanon = false }
            if let h = await store.fetchRemotePrintHealth() {
                rpAutoOnPaid = h.auto_on_paid ?? rpAutoOnPaid
                rpPaper = h.paper ?? rpPaper
            }
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        defer { isTesting = false }
        store.updateServerURL(serverURLDraft)
        let (ok, msg) = await store.testConnection(url: store.serverURL)
        testResultMsg = msg
        if ok {
            store.showToast(msg)
            await store.syncAll(force: true)
            loadDraftsFromStore()
        } else {
            store.showToast(msg, isError: true)
        }
    }

    private func saveSettingsToServer() async {
        let payload = StoreSettingsUpdatePayload(
            store_name: storeName.trimmingCharacters(in: .whitespacesAndNewlines),
            store_subtitle: store.settings.store_subtitle ?? "",
            phone: storePhone.trimmingCharacters(in: .whitespacesAndNewlines),
            address: storeAddress.trimmingCharacters(in: .whitespacesAndNewlines),
            label_printer_host: printerHost.trimmingCharacters(in: .whitespacesAndNewlines),
            label_printer_port: Int(printerPort) ?? 9100,
            bank_bin: store.settings.bank_bin ?? "",
            bank_short_name: store.settings.bank_short_name ?? "",
            bank_account: bankAccount.trimmingCharacters(in: .whitespacesAndNewlines),
            bank_owner: bankOwner.trimmingCharacters(in: .whitespacesAndNewlines),
            bank_info: store.settings.bank_info ?? "",
            default_discount_mode: store.settings.default_discount_mode ?? "vnd"
        )
        do {
            try await store.saveSettings(payload)
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - OTA Update / SideStore & Backup Actions

    private var resolvedIpaURLString: String {
        if let u = store.latestIosRelease?.ipa_url, !u.isEmpty {
            return u
        }
        return "\(store.serverURL)/api/ios-app/NamHungPOS.ipa"
    }

    private var resolvedSourceURLString: String {
        if let u = store.latestIosRelease?.source_url, !u.isEmpty {
            return u
        }
        return "\(store.serverURL)/api/ios-app/source.json"
    }

    private func urlEncodeQueryValue(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    private func openInSideStoreInstall() {
        let encoded = urlEncodeQueryValue(resolvedIpaURLString)
        guard let schemeURL = URL(string: "sidestore://install?url=\(encoded)") else {
            store.showToast("URL gói cập nhật không hợp lệ", isError: true)
            return
        }
        UIApplication.shared.open(schemeURL) { ok in
            if !ok {
                Task { @MainActor in
                    store.showToast("Không mở trực tiếp được SideStore — đang tải file .ipa để chọn mở...")
                    await downloadAndShareIPA()
                }
            }
        }
    }

    private func addSideStoreSource() {
        let encoded = urlEncodeQueryValue(resolvedSourceURLString)
        guard let schemeURL = URL(string: "sidestore://source?url=\(encoded)") else {
            store.showToast("URL nguồn SideStore không hợp lệ", isError: true)
            return
        }
        UIApplication.shared.open(schemeURL) { ok in
            if !ok {
                UIPasteboard.general.string = resolvedSourceURLString
                Task { @MainActor in
                    store.showToast("Đã sao chép link nguồn SideStore — dán vào mục Sources trong SideStore!")
                }
            }
        }
    }

    @MainActor
    private func downloadAndShareIPA() async {
        guard let url = URL(string: resolvedIpaURLString) else {
            store.showToast("Đường dẫn tải .ipa không hợp lệ", isError: true)
            return
        }
        isDownloadingIPA = true
        defer { isDownloadingIPA = false }
        do {
            let (tmpUrl, resp) = try await APIClient.shared.downloadFile(from: url)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                store.showToast("Máy chủ báo lỗi HTTP \(http.statusCode) khi tải .ipa", isError: true)
                return
            }
            let ver = store.latestIosRelease?.version ?? store.currentAppVersion
            let destUrl = FileManager.default.temporaryDirectory.appendingPathComponent("NamHungPOS-v\(ver).ipa")
            try? FileManager.default.removeItem(at: destUrl)
            try FileManager.default.moveItem(at: tmpUrl, to: destUrl)
            sharedFileURL = destUrl
            showShareFileSheet = true
            Haptics.success()
        } catch {
            store.showToast("Lỗi tải file .ipa: \(error.localizedDescription)", isError: true)
        }
    }

    @MainActor
    private func downloadSQLiteBackup() async {
        isDownloadingBackup = true
        defer { isDownloadingBackup = false }
        do {
            let data = try await APIClient.shared.requestRaw("/api/system/backup-sqlite", method: "GET")
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd_HHmm"
            let destUrl = FileManager.default.temporaryDirectory.appendingPathComponent("NamHung_Backup_\(df.string(from: Date())).sqlite")
            try data.write(to: destUrl, options: .atomic)
            sharedFileURL = destUrl
            showShareFileSheet = true
            Haptics.success()
        } catch {
            store.showToast("Lỗi tải sao lưu: \(error.localizedDescription)", isError: true)
        }
    }
}

private struct ShareFileSheet: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
