import SwiftUI
import AVFoundation
import UIKit

struct ConnectionScannerView: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            LocalCameraScanner(onCode: onCode)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("扫描私人连接二维码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回粘贴／手动输入") { dismiss() } } }
        }
    }
}

private struct LocalCameraScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController { ScannerController(onCode: onCode) }
    func updateUIViewController(_ uiViewController: ScannerController, context: Context) { }
    static func dismantleUIViewController(_ controller: ScannerController, coordinator: ()) { controller.stop() }
}

private final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onCode: (String) -> Void
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "private-sms.local-qr-camera")
    private let preview = AVCaptureVideoPreviewLayer()
    private let message = UILabel()
    private var configured = false
    private var finished = false
    private var visible = false
    private var configuring = false

    init(onCode: @escaping (String) -> Void) { self.onCode = onCode; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.session = session; preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        message.textColor = .white; message.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        message.numberOfLines = 0; message.textAlignment = .center
        message.text = "只扫描私人连接二维码。图像仅在本机处理。"
        message.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(message)
        NSLayoutConstraint.activate([
            message.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            message.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            message.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(resume), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pause), name: UIApplication.willResignActiveNotification, object: nil)
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview.frame = view.bounds }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); visible = true; resume() }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); stop() }
    deinit { NotificationCenter.default.removeObserver(self) }

    func stop() { visible = false; pause() }
    @objc private func pause() { queue.async { [session] in if session.isRunning { session.stopRunning() } } }
    @objc private func resume() {
        guard visible, !finished, !configuring else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndStart()
        case .notDetermined:
            configuring = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async { self?.configuring = false; self?.resume() }
            }
        default:
            message.text = "未获得相机权限。点左上角返回后可粘贴连接码，或在设置中手动填写。也可在系统设置中允许相机。"
        }
    }
    private func configureAndStart() {
        guard UIApplication.shared.applicationState == .active else { return }
        if !configured {
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
                message.text = "相机不可用。请返回粘贴连接码或手动填写。"; return
            }
            session.beginConfiguration(); session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { session.commitConfiguration(); message.text = "无法扫描，请返回粘贴连接码。"; return }
            session.addOutput(output); output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            session.commitConfiguration(); configured = true
        }
        queue.async { [session] in if !session.isRunning { session.startRunning() } }
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard visible, !finished, UIApplication.shared.applicationState == .active,
              let value = objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        guard value.utf8.count <= SetupPayload.maximumTextBytes, (try? SetupPayload.parseConnection(value)) != nil else {
            message.text = "这不是有效的私人连接二维码。请扫描管理员或旧接收端提供的连接二维码，或返回粘贴。"; return
        }
        finished = true; pause(); onCode(value)
    }
}
