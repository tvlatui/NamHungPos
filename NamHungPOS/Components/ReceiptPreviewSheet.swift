import SwiftUI
import WebKit
import UIKit

// MARK: - Dedicated Offscreen Snapshotter (Zero Scrollbars, Zero Clipping, Auto Multi-Page Split to Prevent OOM Crash!)

@MainActor
final class ReceiptOffscreenSnapshotter: NSObject, WKNavigationDelegate {
    private var offscreenWebView: WKWebView?
    private var containerView: UIView?
    private var navContinuation: CheckedContinuation<Void, Never>?

    func renderPNG(html: String, isK80: Bool) async -> UIImage? {
        let pages = await renderPNGPages(html: html, isK80: isK80)
        return pages.first
    }

    /// Renders HTML into 1 image if short, or splits cleanly along table rows into 2..N crisp images
    /// so long customer statements / debt ledgers NEVER allocate huge GPU textures or crash iOS!
    func renderPNGPages(html: String, isK80: Bool) async -> [UIImage] {
        let renderWidth: CGFloat = isK80 ? 346 : 600
        let maxPageHeight: CGFloat = isK80 ? 1100 : 1240
        let singlePageMax: CGFloat = isK80 ? 1300 : 1450
        let maxPages = 15

        let cfg = WKWebViewConfiguration()
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: renderWidth, height: 200), configuration: cfg)
        wv.isOpaque = true
        wv.backgroundColor = .white
        wv.scrollView.backgroundColor = .white
        wv.scrollView.showsVerticalScrollIndicator = false
        wv.scrollView.showsHorizontalScrollIndicator = false
        wv.scrollView.bounces = false
        wv.scrollView.isScrollEnabled = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.navigationDelegate = self
        self.offscreenWebView = wv

        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
           let win = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            let host = UIView(frame: CGRect(x: -renderWidth - 40, y: 0, width: renderWidth, height: 200))
            host.clipsToBounds = true
            host.isUserInteractionEnabled = false
            host.addSubview(wv)
            win.addSubview(host)
            self.containerView = host
        }

        defer {
            wv.navigationDelegate = nil
            wv.removeFromSuperview()
            containerView?.removeFromSuperview()
            containerView = nil
            offscreenWebView = nil
        }

        // Load HTML and wait for navigation finish
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.navContinuation = cont
            wv.loadHTMLString(html, baseURL: URL(string: APIClient.shared.baseURL))
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                if let pending = self?.navContinuation {
                    self?.navContinuation = nil
                    pending.resume()
                }
            }
        }

        // Wait briefly for remote Logo / QR images to finish loading
        for _ in 0..<12 {
            let allLoaded = (try? await wv.evaluateJavaScript("""
                (function() {
                  var imgs = document.querySelectorAll('img');
                  for (var i = 0; i < imgs.length; i++) {
                    if (!imgs[i].complete) return false;
                  }
                  return true;
                })();
            """)) as? Bool
            if allLoaded == true { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        // Measure exact tight content height & compute row-aligned slice ranges
        let jsMeasure = """
        (function() {
          var root = document.getElementById('nh-receipt-root') || document.body;
          var rootRect = root.getBoundingClientRect();
          var totalH = Math.ceil(Math.max(rootRect.height, root.scrollHeight));
          var maxH = \(Int(maxPageHeight));
          var singleMax = \(Int(singlePageMax));
          if (totalH <= singleMax) {
            return [[0, Math.max(140, totalH)]];
          }
          var rows = Array.prototype.slice.call(root.querySelectorAll('tr'));
          var cuts = [];
          for (var i = 0; i < rows.length; i++) {
            var b = Math.ceil(rows[i].getBoundingClientRect().bottom - rootRect.top);
            if (b > 0 && b < totalH) cuts.push(b);
          }
          cuts.sort(function(a, b) { return a - b; });
          var pages = [];
          var y = 0;
          while (y < totalH && pages.length < \(maxPages)) {
            var target = y + maxH;
            if (target >= totalH) {
              pages.push([y, totalH]);
              break;
            }
            var best = -1;
            for (var j = cuts.length - 1; j >= 0; j--) {
              if (cuts[j] <= target && cuts[j] >= y + 260) {
                best = cuts[j];
                break;
              }
            }
            var nextY = best > y ? best : target;
            pages.push([y, nextY]);
            y = nextY;
          }
          return pages;
        })();
        """

        var ranges: [(CGFloat, CGFloat)] = []
        if let rawPages = (try? await wv.evaluateJavaScript(jsMeasure)) as? [[NSNumber]] {
            for pair in rawPages where pair.count == 2 {
                let s = CGFloat(pair[0].doubleValue)
                let e = CGFloat(pair[1].doubleValue)
                if e > s { ranges.append((s, e)) }
            }
        }
        if ranges.isEmpty {
            ranges = [(0, 600)]
        }

        let isMulti = ranges.count > 1
        let snapScale: Double = isMulti ? 1.75 : 2.0
        var images: [UIImage] = []
        images.reserveCapacity(ranges.count)

        for (yStart, yEnd) in ranges {
            let sliceH = max(140, ceil(yEnd - yStart))
            containerView?.frame = CGRect(x: -renderWidth - 40, y: 0, width: renderWidth, height: sliceH)
            wv.frame = CGRect(x: 0, y: 0, width: renderWidth, height: sliceH)
            _ = try? await wv.evaluateJavaScript("""
            (function() {
              document.documentElement.style.overflow = 'hidden';
              document.body.style.overflow = 'hidden';
              var r = document.getElementById('nh-receipt-root') || document.body;
              r.style.transform = 'translateY(-\(Int(yStart))px)';
            })();
            """)
            wv.scrollView.contentOffset = .zero
            wv.scrollView.zoomScale = 1.0
            wv.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: isMulti ? 90_000_000 : 140_000_000)

            let snapCfg = WKSnapshotConfiguration()
            snapCfg.rect = CGRect(x: 0, y: 0, width: renderWidth, height: sliceH)
            snapCfg.snapshotWidth = NSNumber(value: Double(renderWidth) * snapScale)
            snapCfg.afterScreenUpdates = true

            let img: UIImage? = await withCheckedContinuation { cont in
                wv.takeSnapshot(with: snapCfg) { image, _ in
                    cont.resume(returning: image)
                }
            }
            if let img { images.append(img) }
        }
        return images
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            if let cont = self.navContinuation {
                self.navContinuation = nil
                cont.resume()
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            if let cont = self.navContinuation {
                self.navContinuation = nil
                cont.resume()
            }
        }
    }
}

// MARK: - Live WKWebView Holder for On-Screen Preview & AirPrint

final class ReceiptWebViewController: ObservableObject {
    weak var webView: WKWebView?

    func printAirPrint(jobName: String, fallbackHTML: String? = nil) {
        DispatchQueue.main.async {
            let controller = UIPrintInteractionController.shared
            let info = UIPrintInfo(dictionary: nil)
            info.outputType = .general
            info.jobName = jobName
            controller.printInfo = info
            if let html = fallbackHTML, !html.isEmpty {
                let fmt = UIMarkupTextPrintFormatter(markupText: html)
                fmt.perPageContentInsets = UIEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
                controller.printFormatter = fmt
            } else if let wv = self.webView {
                controller.printFormatter = wv.viewPrintFormatter()
            } else {
                return
            }
            controller.present(animated: true)
        }
    }

    @MainActor
    func captureCrispPNG(html: String, isK80: Bool) async -> UIImage? {
        let snap = ReceiptOffscreenSnapshotter()
        return await snap.renderPNG(html: html, isK80: isK80)
    }

    @MainActor
    func captureCrispPNGPages(html: String, isK80: Bool) async -> [UIImage] {
        let snap = ReceiptOffscreenSnapshotter()
        return await snap.renderPNGPages(html: html, isK80: isK80)
    }
}

struct ReceiptHTMLWebView: UIViewRepresentable {
    let html: String
    let controller: ReceiptWebViewController

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .white
        wv.scrollView.backgroundColor = .white
        wv.scrollView.showsHorizontalScrollIndicator = false
        controller.webView = wv
        context.coordinator.lastHTML = html
        wv.loadHTMLString(html, baseURL: URL(string: APIClient.shared.baseURL))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        controller.webView = uiView
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            uiView.loadHTMLString(html, baseURL: URL(string: APIClient.shared.baseURL))
        }
    }

    final class Coordinator {
        var lastHTML: String = ""
    }
}

// MARK: - Native UIActivityViewController Wrapper for Sharing Crisp Receipt PNG

struct ShareImageSheet: UIViewControllerRepresentable {
    let image: UIImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ShareImagesSheet: UIViewControllerRepresentable {
    let images: [UIImage]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: images, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Universal Receipt Preview & Print Sheet (Invoices A/B/C/D, Returns & Customer Statements)

struct ReceiptPreviewSheet: View {
    let title: String
    let jobName: String
    let invoice: Invoice?
    let returnInvoice: ReturnInvoice?
    var customHTML: String? = nil
    var isDraft: Bool = false
    var zaloContext: ZaloReceiptContext? = nil
    var onClose: (() -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var webCtrl = ReceiptWebViewController()
    @State private var activeTemplate: String = "A"
    @State private var qrMemoText: String = ""
    @State private var isCapturingPNG = false
    @State private var isSendingZalo = false
    @State private var isRemotePrinting = false
    @State private var sharedBundle: ShareImagesBundle?

    private var resolvedZaloContext: ZaloReceiptContext? {
        if let explicit = zaloContext { return explicit }
        if let inv = invoice, !isDraft {
            return ZaloReceiptContext(
                source: "pos_invoice_btn",
                customerId: inv.customer_id,
                customerPhone: inv.customer_phone,
                customerName: inv.customer_name,
                fallbackText: "Hóa đơn \(inv.code) — \(inv.customer_name ?? "Khách lẻ") — Tổng \(NHFormat.moneyVND(inv.total_payable))",
                meta: [
                    "invoice_id": inv.id,
                    "invoice_code": inv.code,
                    "customer_name": inv.customer_name ?? "",
                    "total_payable": inv.total_payable,
                    "new_debt": inv.new_debt ?? 0
                ]
            )
        }
        if let ret = returnInvoice {
            return ZaloReceiptContext(
                source: "pos_return_btn",
                customerId: ret.customer_id,
                customerPhone: ret.customer_phone,
                customerName: ret.customer_name,
                fallbackText: "\(ret.doc_type ?? "Trả hàng") \(ret.displayCode) — \(ret.customer_name ?? "Khách lẻ") — Tổng trả \(NHFormat.moneyVND(ret.total_return ?? 0))",
                meta: [
                    "return_id": ret.id,
                    "return_code": ret.displayCode,
                    "doc_type": ret.doc_type ?? "Trả hàng",
                    "customer_name": ret.customer_name ?? "",
                    "total_return": ret.total_return ?? 0,
                    "total_buy_more": ret.total_buy_more ?? 0,
                    "new_debt": ret.new_debt ?? 0
                ]
            )
        }
        return nil
    }

    private var renderedHTML: String {
        if let custom = customHTML, !custom.isEmpty {
            return custom
        }
        if let ret = returnInvoice {
            return ReceiptHTMLBuilder.buildReturnReceiptHTML(ret: ret, settings: store.settings, qrMemo: qrMemoText)
        }
        if let inv = invoice {
            return ReceiptHTMLBuilder.buildInvoiceHTML(
                invoice: inv,
                settings: store.settings,
                templateCode: activeTemplate,
                isDraft: isDraft,
                qrMemo: qrMemoText
            )
        }
        return ""
    }

    private var isK80Layout: Bool {
        invoice != nil && customHTML == nil && activeTemplate == "B"
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                if invoice != nil && customHTML == nil {
                    Picker("Mẫu in", selection: $activeTemplate) {
                        Text("Mẫu A").tag("A")
                        Text("Mẫu B (K80)").tag("B")
                        Text("Mẫu C (CK)").tag("C")
                        Text("Mẫu D (Gọn)").tag("D")
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(t.surface)
                    .onChange(of: activeTemplate) { newTpl in
                        store.selectedPrintTemplate = newTpl
                    }

                    Divider().overlay(t.line)
                }

                if customHTML == nil {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode")
                            .font(.caption.weight(.bold))
                            .foregroundColor(t.accent)
                        TextField("Nội dung CK QR (để trống = khách tự sửa)", text: $qrMemoText)
                            .font(.caption)
                            .autocorrectionDisabled()
                        if !qrMemoText.isEmpty {
                            Button {
                                qrMemoText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(t.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(t.surface)

                    Divider().overlay(t.line)
                }

                ReceiptHTMLWebView(html: renderedHTML, controller: webCtrl)
                    .background(Color.white)

                VStack(spacing: 8) {
                    Divider().overlay(t.line)
                    HStack(spacing: 8) {
                        if let zCtx = resolvedZaloContext, store.zaloQuickSendEnabled {
                            Button {
                                Task { await sendViaZalo(zCtx) }
                            } label: {
                                if isSendingZalo {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Gửi Zalo")
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                            .disabled(isSendingZalo || isCapturingPNG)
                        }

                        Button {
                            Task { await shareAsPNG() }
                        } label: {
                            if isCapturingPNG {
                                ProgressView().tint(t.ink)
                            } else {
                                Text("Chia sẻ ảnh")
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, fullWidth: true))
                        .disabled(isCapturingPNG || isSendingZalo)

                        Button {
                            Task { await sendToCanonPrinter() }
                        } label: {
                            if isRemotePrinting {
                                ProgressView().tint(.white)
                            } else {
                                Text("In Canon")
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        .disabled(isRemotePrinting)

                        Button {
                            webCtrl.printAirPrint(jobName: jobName)
                        } label: {
                            Text("AirPrint")
                                .lineLimit(1)
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, fullWidth: true))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
                .background(t.surface)
            }
            .background(t.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") {
                        if let onClose { onClose() } else { dismiss() }
                    }
                    .foregroundColor(t.accent)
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
                activeTemplate = store.selectedPrintTemplate
            }
            .sheet(item: $sharedBundle) { bundle in
                ShareImagesSheet(images: bundle.images)
            }
        }
    }

    private func sendToCanonPrinter() async {
        isRemotePrinting = true
        defer { isRemotePrinting = false }
        if let inv = invoice, !isDraft, inv.id > 0 {
            _ = await store.remotePrintInvoice(id: inv.id, html: renderedHTML)
        } else {
            _ = await store.remotePrintHTML(html: renderedHTML, title: title)
        }
    }

    private func sendViaZalo(_ ctx: ZaloReceiptContext) async {
        isSendingZalo = true
        defer { isSendingZalo = false }
        let img = await webCtrl.captureCrispPNG(html: renderedHTML, isK80: isK80Layout)
        _ = await store.sendReceiptImageToZalo(context: ctx, image: img)
    }

    private func shareAsPNG() async {
        isCapturingPNG = true
        defer { isCapturingPNG = false }
        let pages = await webCtrl.captureCrispPNGPages(html: renderedHTML, isK80: isK80Layout)
        if !pages.isEmpty {
            if pages.count > 1 {
                store.showToast("Đã tách thành \(pages.count) ảnh sắc nét để gửi không bị nặng")
            }
            sharedBundle = ShareImagesBundle(images: pages)
        } else {
            store.showToast("Chưa xuất được ảnh phiếu, vui lòng thử lại!", isError: true)
        }
    }
}

struct ShareImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct ShareImagesBundle: Identifiable {
    let id = UUID()
    let images: [UIImage]
}

// MARK: - Print Template Manager Sheet (Quản lý Mẫu In A / B / C / D)

struct PrintTemplateManagerSheet: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var webCtrl = ReceiptWebViewController()
    @State private var selectedTpl: String = "A"

    var body: some View {
        let t = theme.themeId
        let sampleHTML = ReceiptHTMLBuilder.buildInvoiceHTML(
            invoice: ReceiptHTMLBuilder.sampleInvoice,
            settings: store.settings,
            templateCode: selectedTpl,
            isDraft: false
        )

        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Mẫu in", selection: $selectedTpl) {
                        Text("Mẫu A").tag("A")
                        Text("Mẫu B (K80)").tag("B")
                        Text("Mẫu C (CK)").tag("C")
                        Text("Mẫu D (Gọn)").tag("D")
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ReceiptHTMLBuilder.templateTitle(selectedTpl))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(t.ink)
                            Text(ReceiptHTMLBuilder.templateSubtitle(selectedTpl))
                                .font(.caption)
                                .foregroundColor(t.muted)
                        }
                        Spacer()
                        if store.selectedPrintTemplate == selectedTpl {
                            Text("Đang dùng")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(t.success)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(t.successSoft)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(12)
                .background(t.surface)

                Divider().overlay(t.line)

                ReceiptHTMLWebView(html: sampleHTML, controller: webCtrl)
                    .background(Color.white)

                VStack(spacing: 8) {
                    Divider().overlay(t.line)
                    HStack(spacing: 10) {
                        Button {
                            webCtrl.printAirPrint(jobName: "MauIn_\(selectedTpl)_NamHung")
                        } label: {
                            Label("In thử", systemImage: "printer")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t))

                        Button {
                            store.selectedPrintTemplate = selectedTpl
                            store.showToast("Đã chọn \(ReceiptHTMLBuilder.templateTitle(selectedTpl)) làm mặc định")
                            dismiss()
                        } label: {
                            Label("Đặt làm mẫu in mặc định", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
                .background(t.surface)
            }
            .background(t.bg)
            .navigationTitle("Quản lý mẫu in hóa đơn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(t.accent)
                }
            }
            .onAppear {
                selectedTpl = store.selectedPrintTemplate
            }
        }
    }
}
