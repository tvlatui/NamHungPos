import SwiftUI

enum MainTab: Int, Hashable {
    case products = 0
    case invoices = 1
    case pos = 2
    case customers = 3
    case menu = 4
}

struct MainTabView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @State private var selectedTab: MainTab = .pos
    @State private var visitedTabs: Set<MainTab> = [.pos]

    var body: some View {
        let t = theme.themeId
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                // Keep visited tabs mounted lazily so switching tabs is instant 0ms & preserves scroll/search state!
                ZStack {
                    if visitedTabs.contains(.pos) {
                        POSView(onOpenInvoices: { selectedTab = .invoices })
                            .opacity(selectedTab == .pos ? 1 : 0)
                            .allowsHitTesting(selectedTab == .pos)
                            .zIndex(selectedTab == .pos ? 1 : 0)
                    }
                    if visitedTabs.contains(.products) {
                        ProductsView()
                            .opacity(selectedTab == .products ? 1 : 0)
                            .allowsHitTesting(selectedTab == .products)
                            .zIndex(selectedTab == .products ? 1 : 0)
                    }
                    if visitedTabs.contains(.invoices) {
                        InvoicesView()
                            .opacity(selectedTab == .invoices ? 1 : 0)
                            .allowsHitTesting(selectedTab == .invoices)
                            .zIndex(selectedTab == .invoices ? 1 : 0)
                    }
                    if visitedTabs.contains(.customers) {
                        CustomersView()
                            .opacity(selectedTab == .customers ? 1 : 0)
                            .allowsHitTesting(selectedTab == .customers)
                            .zIndex(selectedTab == .customers ? 1 : 0)
                    }
                    if visitedTabs.contains(.menu) {
                        MenuSettingsView()
                            .opacity(selectedTab == .menu ? 1 : 0)
                            .allowsHitTesting(selectedTab == .menu)
                            .zIndex(selectedTab == .menu ? 1 : 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: selectedTab) { newTab in
                    if !visitedTabs.contains(newTab) {
                        visitedTabs.insert(newTab)
                    }
                }

                // Custom 5-Tab Bottom Bar: Hàng Hóa | Hóa Đơn | BÁN HÀNG (Center Hero) | Khách Hàng | MENU
                bottomNavBar(t)
            }
            .background(t.bg.ignoresSafeArea())

            if let toast = store.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundColor(.white)
                    Text(toast.text)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(toast.isError ? t.danger : t.success)
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                .padding(.top, 8)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: store.toast)
                .zIndex(999)
            }
        }
        .onChange(of: store.requestedTabRaw) { target in
            guard let target else { return }
            switch target {
            case "products": selectedTab = .products
            case "invoices": selectedTab = .invoices
            case "pos": selectedTab = .pos
            case "customers": selectedTab = .customers
            case "menu": selectedTab = .menu
            default: break
            }
            store.requestedTabRaw = nil
        }
    }

    private func bottomNavBar(_ t: NHThemeId) -> some View {
        HStack(spacing: 0) {
            navButton(
                title: "HÀNG HÓA",
                icon: "shippingbox",
                activeIcon: "shippingbox.fill",
                tab: .products,
                badge: 0,
                t: t
            )

            navButton(
                title: "HÓA ĐƠN",
                icon: "doc.text",
                activeIcon: "doc.text.fill",
                tab: .invoices,
                badge: 0,
                t: t
            )

            // CENTER HERO BÁN HÀNG BUTTON (Always centered & prominent!)
            Button {
                Haptics.medium()
                selectedTab = .pos
            } label: {
                VStack(spacing: 2) {
                    ZStack(alignment: .topTrailing) {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [t.accent, t.accent.opacity(0.86)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 52, height: 52)
                            .overlay(Circle().stroke(t.surface, lineWidth: 3.5))
                            .shadow(color: t.accent.opacity(selectedTab == .pos ? 0.45 : 0.26), radius: 8, y: 3)
                            .overlay(
                                Image(systemName: "cart.fill")
                                    .font(.system(size: 21, weight: .bold))
                                    .foregroundColor(.white)
                            )

                        if store.activePosTab.totalQty > 0 {
                            Text(NHFormat.qty(store.activePosTab.totalQty))
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(t.accent)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Color.white)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(t.accent, lineWidth: 1.5))
                                .offset(x: 4, y: -2)
                        }
                    }
                    .offset(y: -14)

                    Text("BÁN HÀNG")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(t.accent)
                        .offset(y: -11)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
            }
            .buttonStyle(.plain)

            navButton(
                title: "KHÁCH HÀNG",
                icon: "person.2",
                activeIcon: "person.2.fill",
                tab: .customers,
                badge: 0,
                t: t
            )

            navButton(
                title: "MENU",
                icon: "line.3.horizontal",
                activeIcon: "line.3.horizontal",
                tab: .menu,
                badge: store.aiPendingCount + store.zaloPendingCount + (store.zaloBrowserStatus == "qr_required" ? 1 : 0),
                t: t
            )
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 2)
        .background(
            t.surface
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: Color.black.opacity(0.06), radius: 6, y: -2)
        )
        .overlay(Rectangle().frame(height: 1).foregroundColor(t.line), alignment: .top)
    }

    private func navButton(
        title: String,
        icon: String,
        activeIcon: String,
        tab: MainTab,
        badge: Int,
        t: NHThemeId
    ) -> some View {
        let isActive = selectedTab == tab
        return Button {
            Haptics.light()
            selectedTab = tab
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: isActive ? activeIcon : icon)
                        .font(.system(size: 19, weight: isActive ? .semibold : .regular))
                        .foregroundColor(isActive ? t.accent : t.muted)
                        .frame(height: 22)

                    if badge > 0 {
                        Text("\(min(99, badge))")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(t.danger)
                            .clipShape(Capsule())
                            .offset(x: 8, y: -4)
                    }
                }
                Text(title)
                    .font(.system(size: 9.5, weight: isActive ? .bold : .semibold))
                    .foregroundColor(isActive ? t.accent : t.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(isActive ? t.accentSoft : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .padding(.horizontal, 2)
        }
        .buttonStyle(.plain)
    }
}
