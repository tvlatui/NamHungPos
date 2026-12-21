import SwiftUI
import UIKit

private struct VietQRSharePayload: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct VietQRCardView: View {
    let settings: StoreSettings
    let amount: Double?
    let addInfo: String?

    @EnvironmentObject private var theme: ThemeManager
    @State private var copiedQR = false
    @State private var copiedAccount = false
    @State private var sharePayload: VietQRSharePayload? = nil

    init(settings: StoreSettings, amount: Double?, addInfo: String? = nil) {
        self.settings = settings
        self.amount = amount
        self.addInfo = addInfo
    }

    private var cleanAmount: Double {
        max(0, (amount ?? 0).rounded())
    }

    /// QR always uses pre-filled editable amount (Tag 01 = "11") and NO transfer memo (memo = "")
    private var qrImage: UIImage? {
        VietQRGenerator.qrUIImage(
            settings: settings,
            amount: cleanAmount,
            memo: "",
            pixelSize: 320
        )
    }

    var body: some View {
        let t = theme.themeId
        VStack(spacing: 10) {
            if let img = qrImage {
                Image(uiImage: img)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 210, height: 210)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: 64))
                    .foregroundColor(t.muted)
            }

            VStack(spacing: 3) {
                Button {
                    UIPasteboard.general.string = settings.bank_account ?? ""
                    Haptics.light()
                    copiedAccount = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedAccount = false }
                } label: {
                    HStack(spacing: 5) {
                        Text("\([settings.bank_short_name ?? "", settings.bank_account ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(t.ink)
                        Image(systemName: copiedAccount ? "checkmark.circle.fill" : "doc.on.doc")
                            .font(.caption)
                            .foregroundColor(copiedAccount ? t.success : t.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let owner = settings.bank_owner, !owner.isEmpty {
                    Text(owner)
                        .font(.caption)
                        .foregroundColor(t.muted)
                        .multilineTextAlignment(.center)
                }
                if cleanAmount > 0 {
                    Text("Số tiền: \(NHFormat.moneyVND(cleanAmount))")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.accent)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
            }

            HStack(spacing: 10) {
                Button {
                    if let card = VietQRGenerator.qrCardUIImage(settings: settings, amount: cleanAmount) ?? qrImage {
                        UIPasteboard.general.image = card
                        Haptics.success()
                        copiedQR = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedQR = false }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copiedQR ? "checkmark.circle.fill" : "doc.on.doc.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(copiedQR ? "Đã chép QR" : "Sao chép QR")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(copiedQR ? t.success : t.secondaryFill)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    if let card = VietQRGenerator.qrCardUIImage(settings: settings, amount: cleanAmount) ?? qrImage {
                        Haptics.light()
                        sharePayload = VietQRSharePayload(image: card)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .bold))
                        Text("Gửi Zalo / Share")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(t.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(t.line, lineWidth: 1))
        .sheet(item: $sharePayload) { payload in
            ShareImagesSheet(images: [payload.image])
        }
    }
}
