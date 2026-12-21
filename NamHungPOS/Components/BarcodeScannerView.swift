import SwiftUI
import AVFoundation

struct BarcodeScannerSheet: View {
    let title: String
    let onScanned: (String) -> Void

    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var torchOn = false
    @State private var manualCode = ""
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if let errorMsg {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 42))
                            .foregroundColor(.white.opacity(0.6))
                        Text(errorMsg)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                } else {
                    CameraBarcodePreview(
                        torchOn: $torchOn,
                        onCode: { code in
                            Haptics.success()
                            onScanned(code)
                            dismiss()
                        },
                        onError: { msg in
                            errorMsg = msg
                        }
                    )
                    .ignoresSafeArea()

                    // Clean viewfinder frame
                    VStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.white.opacity(0.9), lineWidth: 2.5)
                            .frame(width: 270, height: 155)
                            .overlay(
                                Rectangle()
                                    .fill(Color.orange.opacity(0.85))
                                    .frame(height: 2)
                                    .padding(.horizontal, 14)
                            )
                        Text("Đưa mã vạch / QR vào khung")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.top, 14)
                        Spacer()

                        // Manual fallback input
                        HStack(spacing: 8) {
                            TextField("Hoặc nhập mã thủ công...", text: $manualCode)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                            Button("Chọn") {
                                let clean = manualCode.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !clean.isEmpty else { return }
                                onScanned(clean)
                                dismiss()
                            }
                            .buttonStyle(NHActionButtonStyle(role: .primary, theme: theme.themeId, compact: true))
                        }
                        .padding()
                        .background(.ultraThinMaterial)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                        .foregroundColor(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        torchOn.toggle()
                    } label: {
                        Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .foregroundColor(.white)
                    }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.75), for: .navigationBar)
        }
    }
}

private struct CameraBarcodePreview: UIViewControllerRepresentable {
    @Binding var torchOn: Bool
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> BarcodeCameraVC {
        let vc = BarcodeCameraVC()
        vc.onCode = onCode
        vc.onError = onError
        return vc
    }

    func updateUIViewController(_ uiViewController: BarcodeCameraVC, context: Context) {
        uiViewController.setTorch(torchOn)
    }
}

private final class BarcodeCameraVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didEmit = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupCamera()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setTorch(false)
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    private func setupCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            onError?("Chưa cấp quyền Camera. Vào Cài đặt iPhone → CH Nam Hùng → bật Camera.")
            return
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.configureSession() }
                    else { self?.onError?("Cần quyền Camera để quét mã vạch.") }
                }
            }
        case .authorized:
            configureSession()
        @unknown default:
            configureSession()
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video) else {
            onError?("Thiết bị không có Camera.")
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                onError?("Không thể khởi tạo Camera.")
                return
            }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                onError?("Không thể đọc mã vạch từ Camera.")
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.ean13, .ean8, .code128, .code39, .code93, .upce, .qr, .itf14]

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.addSublayer(layer)
            previewLayer = layer

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.startRunning()
            }
        } catch {
            onError?("Lỗi mở Camera: \(error.localizedDescription)")
        }
    }

    func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        try? device.lockForConfiguration()
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmit,
              let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = obj.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return }
        didEmit = true
        session.stopRunning()
        onCode?(value)
    }
}
