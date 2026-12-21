import SwiftUI
import PhotosUI
import UIKit

// MARK: - Reusable Crisp Product Thumbnail (Left side of rows & headers)

struct NHProductThumb: View {
    let imageURL: String?
    var size: CGFloat = 54
    var cornerRadius: CGFloat = 10
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        let t = theme.themeId
        Group {
            if let url = APIClient.shared.resolvedImageURL(imageURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                    case .failure:
                        placeholder(t)
                    case .empty:
                        ZStack {
                            t.surface2
                            ProgressView().scaleEffect(0.7)
                        }
                    @unknown default:
                        placeholder(t)
                    }
                }
            } else {
                placeholder(t)
            }
        }
        .frame(width: size, height: size)
        .background(t.surface2)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(t.line, lineWidth: 1)
        )
    }

    private func placeholder(_ t: NHThemeId) -> some View {
        ZStack {
            t.surface2
            Image(systemName: "shippingbox")
                .font(.system(size: max(16, size * 0.36), weight: .medium))
                .foregroundColor(t.muted.opacity(0.65))
        }
    }
}

// MARK: - Image Resize Helper for Local Photo Upload

enum NHImageEncoder {
    static func jpegDataURL(from rawData: Data, maxDimension: CGFloat = 900, quality: CGFloat = 0.80) -> String? {
        guard let image = UIImage(data: rawData) else { return nil }
        let resized = resizeIfNeeded(image, maxDimension: maxDimension)
        guard let jpeg = resized.jpegData(compressionQuality: quality) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }

    private static func resizeIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension, maxSide > 0 else { return image }
        let ratio = maxDimension / maxSide
        let newSize = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

// MARK: - Google Image Search & Auto-Fill Sheet

struct ProductImagePickerSheet: View {
    let productId: Int?
    let productName: String
    let productSKU: String
    /// Called when user picks an image: (remoteUrl, localDataUrl)
    let onPicked: (String?, String?) -> Void

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var queryText: String
    @State private var searchMode: Int = 0 // 0: Name, 1: SKU
    @State private var items: [ImageSearchItem] = []
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var photoPickerItem: PhotosPickerItem?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    init(productId: Int?, productName: String, productSKU: String, onPicked: @escaping (String?, String?) -> Void) {
        self.productId = productId
        self.productName = productName
        self.productSKU = productSKU
        self.onPicked = onPicked
        let initial = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        _queryText = State(initialValue: initial.isEmpty ? productSKU : initial)
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 10) {
                // Search Bar + Quick Name/SKU Toggle
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(t.muted)
                            TextField("Nhập tên hàng hoặc mã SKU...", text: $queryText)
                                .textInputAutocapitalization(.never)
                                .submitLabel(.search)
                                .onSubmit {
                                    Task { await runSearch() }
                                }
                            if !queryText.isEmpty {
                                Button {
                                    queryText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(t.muted)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 40)
                        .background(t.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))

                        Button {
                            Task { await runSearch() }
                        } label: {
                            Text("Tìm")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, compact: true))
                        .disabled(isLoading || queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    // Quick Fill Chips & Local Photo Picker
                    HStack(spacing: 8) {
                        if !productName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                searchMode = 0
                                queryText = productName
                                Task { await runSearch() }
                            } label: {
                                Label("Theo tên", systemImage: "textformat")
                            }
                            .buttonStyle(NHActionButtonStyle(role: searchMode == 0 ? .secondary : .outline, theme: t, compact: true))
                        }

                        if !productSKU.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                searchMode = 1
                                queryText = productSKU
                                Task { await runSearch() }
                            } label: {
                                Label("Theo SKU", systemImage: "barcode")
                            }
                            .buttonStyle(NHActionButtonStyle(role: searchMode == 1 ? .secondary : .outline, theme: t, compact: true))
                        }

                        Spacer()

                        PhotosPicker(selection: $photoPickerItem, matching: .images) {
                            Label("Thư viện", systemImage: "photo.on.rectangle")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 34)
                                .background(t.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                    }

                    if !items.isEmpty {
                        Button {
                            if let first = items.first {
                                Task { await selectRemote(first) }
                            }
                        } label: {
                            Label("Tự điền ảnh đầu tiên phù hợp nhất", systemImage: "wand.and.stars")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true, fullWidth: true))
                        .disabled(isSaving)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                if let errorText {
                    Text(errorText)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.danger)
                        .padding(.horizontal, 14)
                }

                // Results Grid
                if isLoading {
                    Spacer()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Đang tìm ảnh trên Google / Bing / Tiki...")
                            .font(.caption)
                            .foregroundColor(t.muted)
                    }
                    Spacer()
                } else if items.isEmpty {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 38))
                            .foregroundColor(t.muted)
                        Text("Chưa có kết quả ảnh")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(t.ink)
                        Text("Thử rút gọn từ khóa hoặc chuyển sang tìm theo tên / SKU.")
                            .font(.caption)
                            .foregroundColor(t.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(items) { item in
                                Button {
                                    Task { await selectRemote(item) }
                                } label: {
                                    VStack(spacing: 4) {
                                        AsyncImage(url: URL(string: item.thumb)) { phase in
                                            switch phase {
                                            case .success(let img):
                                                img.resizable().scaledToFill()
                                            case .failure:
                                                ZStack {
                                                    t.surface2
                                                    Image(systemName: "photo")
                                                        .foregroundColor(t.muted)
                                                }
                                            case .empty:
                                                ZStack {
                                                    t.surface2
                                                    ProgressView().scaleEffect(0.7)
                                                }
                                            @unknown default:
                                                t.surface2
                                            }
                                        }
                                        .frame(height: 104)
                                        .frame(maxWidth: .infinity)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(t.line, lineWidth: 1)
                                        )

                                        if let title = item.title, !title.isEmpty {
                                            Text(title)
                                                .font(.caption2)
                                                .foregroundColor(t.muted)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(isSaving)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 20)
                    }
                }
            }
            .background(t.bg)
            .navigationTitle("Tìm ảnh sản phẩm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .overlay {
                if isSaving {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("Đang lưu ảnh...")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                        }
                        .padding(20)
                        .background(Color.black.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .task {
                if !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await runSearch()
                }
            }
            .onChange(of: photoPickerItem) { newItem in
                guard let newItem else { return }
                Task { await handlePickedPhoto(newItem) }
            }
        }
    }

    private func runSearch() async {
        let q = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            let res = try await store.searchProductImages(query: q)
            if res.rate_limited == true {
                errorText = "Đang tạm giới hạn tìm ảnh, vui lòng thử lại sau vài giây."
            }
            if let list = res.items, !list.isEmpty {
                items = list
            } else if let urls = res.images, !urls.isEmpty {
                items = urls.map { ImageSearchItem(thumb: $0, url: $0, title: nil) }
            } else {
                items = []
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func selectRemote(_ item: ImageSearchItem) async {
        let chosenUrl = item.url.isEmpty ? item.thumb : item.url
        if let pid = productId {
            isSaving = true
            defer { isSaving = false }
            do {
                let savedUrl = try await store.setProductImage(productId: pid, imageUrl: chosenUrl, imageDataUrl: nil)
                onPicked(savedUrl, nil)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        } else {
            onPicked(chosenUrl, nil)
            dismiss()
        }
    }

    private func handlePickedPhoto(_ pickerItem: PhotosPickerItem) async {
        isSaving = true
        defer {
            isSaving = false
            photoPickerItem = nil
        }
        guard let rawData = try? await pickerItem.loadTransferable(type: Data.self),
              let dataUrl = NHImageEncoder.jpegDataURL(from: rawData) else {
            errorText = "Không đọc được ảnh đã chọn."
            return
        }
        if let pid = productId {
            do {
                let savedUrl = try await store.setProductImage(productId: pid, imageUrl: nil, imageDataUrl: dataUrl)
                onPicked(savedUrl, nil)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        } else {
            onPicked(nil, dataUrl)
            dismiss()
        }
    }
}
