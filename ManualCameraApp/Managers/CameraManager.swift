import AVFoundation
import SwiftUI

final class CameraManager: NSObject, ObservableObject {
    struct LensOption: Identifiable {
        let id: String
        let name: String
        let aperture: Float
        let position: AVCaptureDevice.Position
    }

    enum CameraError: Error, LocalizedError {
        case configurationFailed
        case missingDevice
        case authorizationDenied

        var errorDescription: String? {
            switch self {
            case .configurationFailed:
                return "カメラの初期化に失敗しました。"
            case .missingDevice:
                return "利用可能なカメラデバイスが見つかりません。"
            case .authorizationDenied:
                return "カメラへのアクセスが許可されていません。設定アプリで権限を確認してください。"
            }
        }
    }

    let session = AVCaptureSession()

    @Published private(set) var availableLenses: [LensOption] = []
    @Published var selectedLensID: String?
    @Published private(set) var isoRange: ClosedRange<Double> = 50...800
    @Published private(set) var shutterRange: ClosedRange<Double> = 1.0 / 240 ... 1.0
    @Published private(set) var zoomRange: ClosedRange<CGFloat> = 1.0...5.0

    @Published private(set) var iso: Double = 100
    @Published private(set) var shutterSpeed: Double = 1.0 / 60
    @Published private(set) var zoomFactor: CGFloat = 1.0

    @Published var errorMessage: String?

    private var currentDevice: AVCaptureDevice?
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")
    private let previewOnly: Bool

    init(previewOnly: Bool = false) {
        self.previewOnly = previewOnly
        super.init()
    }

    var selectedLens: LensOption? {
        availableLenses.first { $0.id == selectedLensID }
    }

    var formattedShutterSpeed: String {
        if shutterSpeed >= 1 {
            return String(format: "%.1fs", shutterSpeed)
        } else {
            let denominator = Int(round(1.0 / shutterSpeed))
            return "1/\(denominator)"
        }
    }

    @MainActor
    func startSession() async {
        errorMessage = nil
        guard !previewOnly else { return }

        guard await requestAccessIfNeeded() else {
            errorMessage = CameraError.authorizationDenied.localizedDescription
            return
        }

        do {
            try await configureSession()
            sessionQueue.async { [weak self] in
                self?.session.startRunning()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    func switchLens(to identifier: String?) async {
        guard let identifier, let lens = availableLenses.first(where: { $0.id == identifier }) else { return }
        await reconfigureSession(for: lens)
    }

    @MainActor
    func updateISO(_ value: Double) async {
        iso = clamped(value, within: isoRange)
        await applyExposure()
    }

    @MainActor
    func updateShutterSpeed(_ value: Double) async {
        shutterSpeed = clamped(value, within: shutterRange)
        await applyExposure()
    }

    @MainActor
    func updateZoomFactor(_ value: CGFloat) async {
        zoomFactor = clamped(value, within: zoomRange)
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = self.zoomFactor
                device.unlockForConfiguration()
            } catch {
                Task { @MainActor in self.errorMessage = error.localizedDescription }
            }
        }
    }

    private func requestAccessIfNeeded() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func configureSession() async throws {
        if previewOnly {
            return
        }

        return try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CameraError.configurationFailed)
                    return
                }

                do {
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo

                    try self.configureInputs()

                    self.session.commitConfiguration()
                    continuation.resume(returning: ())
                } catch {
                    self.session.commitConfiguration()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func reconfigureSession(for lens: LensOption) async {
        guard !previewOnly else { return }

        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }

                do {
                    self.session.beginConfiguration()
                    try self.switchToDevice(with: lens)
                    self.session.commitConfiguration()
                    continuation.resume()
                } catch {
                    self.session.commitConfiguration()
                    Task { @MainActor in self.errorMessage = error.localizedDescription }
                    continuation.resume()
                }
            }
        }
    }

    private func configureInputs() throws {
        session.inputs.forEach { session.removeInput($0) }

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [
                .builtInTelephotoCamera,
                .builtInWideAngleCamera,
                .builtInUltraWideCamera
            ],
            mediaType: .video,
            position: .back
        )

        let devices = discovery.devices

        guard !devices.isEmpty else {
            throw CameraError.missingDevice
        }

        let lensOptions = devices.map { device in
            LensOption(
                id: device.uniqueID,
                name: device.localizedName,
                aperture: device.lensAperture,
                position: device.position
            )
        }
        .sorted { $0.aperture < $1.aperture }

        guard let initialDevice = devices.first(where: { $0.position == .back }) ?? devices.first,
              let initialLens = lensOptions.first(where: { $0.id == initialDevice.uniqueID }) else {
            throw CameraError.missingDevice
        }

        DispatchQueue.main.async {
            self.availableLenses = lensOptions
            self.selectedLensID = initialLens.id
        }

        try switchToDevice(with: initialLens)
    }

    private func switchToDevice(with lens: LensOption) throws {
        let device = AVCaptureDevice(uniqueID: lens.id)

        guard let device else {
            throw CameraError.missingDevice
        }

        let input = try AVCaptureDeviceInput(device: device)

        session.inputs.forEach { session.removeInput($0) }

        guard session.canAddInput(input) else {
            throw CameraError.configurationFailed
        }

        session.addInput(input)
        currentDevice = device

        Task { @MainActor in
            let minISO = Double(device.activeFormat.minISO)
            let maxISO = Double(device.activeFormat.maxISO)
            self.isoRange = minISO...maxISO
            self.shutterRange = device.activeFormat.minExposureDuration.seconds...device.activeFormat.maxExposureDuration.seconds
            let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 10.0)
            self.zoomRange = 1.0...maxZoom
            self.iso = min(maxISO, max(minISO, 100))
            self.shutterSpeed = max(self.shutterRange.lowerBound, min(1.0 / 60.0, self.shutterRange.upperBound))
            self.zoomFactor = 1.0
        }

        try device.lockForConfiguration()
        device.focusMode = .continuousAutoFocus
        device.exposureMode = .custom
        device.videoZoomFactor = 1.0
        device.unlockForConfiguration()

        Task { await self.applyExposure() }
    }

    private func applyExposure() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.currentDevice else {
                    continuation.resume()
                    return
                }

                do {
                    try device.lockForConfiguration()
                } catch {
                    Task { @MainActor in self?.errorMessage = error.localizedDescription }
                    continuation.resume()
                    return
                }

                let isoValue = self.clamped(self.iso, within: self.isoRange)
                let shutter = self.clamped(self.shutterSpeed, within: self.shutterRange)

                let duration = CMTimeMakeWithSeconds(shutter, preferredTimescale: 1_000_000_000)
                device.setExposureModeCustom(duration: duration, iso: Float(isoValue)) { _ in
                    device.unlockForConfiguration()
                    continuation.resume()
                }
            }
        }
    }

    private func clamped<T: Comparable>(_ value: T, within range: ClosedRange<T>) -> T {
        min(range.upperBound, max(range.lowerBound, value))
    }
}

extension CameraManager: @unchecked Sendable {}

private extension CMTime {
    var seconds: Double {
        guard flags.contains(.valid) else { return 0 }
        return Double(value) / Double(timescale)
    }
}
