#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit

/// The camera looking for QR codes («Войти на телевизоре»): a square live preview that
/// reports every QR text it reads. Without a camera (the simulator) it shows nothing and
/// the code field below is the way in; with access denied it says so and links Settings.
struct QRScanner: View {
    var onCode: (String) -> Void
    var openSettings: () -> Void
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    private var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }

    var body: some View {
        Group {
            if !hasCamera {
                EmptyView()
            } else {
                switch access {
                case .authorized:
                    VStack(spacing: Tokens.Spacing.s3) {
                        CameraPreview(onCode: onCode)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.sheet, style: .continuous))
                            .accessibilityLabel(L10n.pairScanHint)
                        Text(L10n.pairScanHint)
                            .font(Tokens.Typography.meta)
                            .foregroundStyle(Tokens.Colors.label2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .notDetermined:
                    LoadingView(inline: true)
                        .task {
                            _ = await AVCaptureDevice.requestAccess(for: .video)
                            access = AVCaptureDevice.authorizationStatus(for: .video)
                        }
                default:
                    VStack(spacing: Tokens.Spacing.s3) {
                        Label(L10n.pairCameraOff, systemImage: "camera")
                            .font(Tokens.Typography.meta)
                            .foregroundStyle(Tokens.Colors.label2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        ActionButton(L10n.pairOpenSettings, size: .compact, action: openSettings)
                    }
                }
            }
        }
    }
}

/// AVCaptureSession with a metadata output for QR codes, in a UIView.
private struct CameraPreview: UIViewRepresentable {
    var onCode: (String) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.start(onCode: { code in context.coordinator.deliver(code) })
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) {
        view.stop()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator {
        var onCode: (String) -> Void
        /// The camera reports a code many times a second: each text once.
        private var last: String?

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func deliver(_ code: String) {
            guard code != last else { return }
            last = code
            onCode(code)
        }
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    private var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private let session = AVCaptureSession()
    private var delegate: MetadataDelegate?

    func start(onCode: @escaping @MainActor (String) -> Void) {
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
        else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        let delegate = MetadataDelegate(onCode: onCode)
        self.delegate = delegate
        output.setMetadataObjectsDelegate(delegate, queue: .main)
        output.metadataObjectTypes = [.qr]
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
        let session = session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    func stop() {
        let session = session
        DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
    }
}

private final class MetadataDelegate: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    let onCode: @MainActor (String) -> Void

    init(onCode: @escaping @MainActor (String) -> Void) { self.onCode = onCode }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        let texts = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        guard let text = texts.first else { return }
        // the delegate queue is the main queue
        MainActor.assumeIsolated { onCode(text) }
    }
}
#endif
