#if os(iOS) || os(macOS)
    import AUNStudio
    @preconcurrency import AVFoundation
    import SwiftUI

    extension LiveCapture {
        /// This device's camera and microphone. Nothing is asked for or switched on until a page opens it.
        @MainActor public static func camera() -> LiveCapture {
            let camera = LiveCamera()
            return LiveCapture(source: camera, controls: camera, preview: AnyView(LiveCameraPreview(camera: camera)))
        }
    }

    /// The camera's picture, filling its frame and level however the device is held.
    struct LiveCameraPreview {
        let camera: LiveCamera
    }

    #if os(iOS)
        extension LiveCameraPreview: UIViewRepresentable {
            func makeUIView(context: Context) -> LiveCameraPreviewView { LiveCameraPreviewView(camera: camera) }
            func updateUIView(_ view: LiveCameraPreviewView, context: Context) {}
        }

        final class LiveCameraPreviewView: UIView {
            override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

            private var angle: NSKeyValueObservation?
            private var rotation: AVCaptureDevice.RotationCoordinator?
            private var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }

            init(camera: LiveCamera) {
                super.init(frame: .zero)
                preview?.session = camera.session
                preview?.videoGravity = .resizeAspectFill
                // The camera is chosen after this view appears, and changes with Flip.
                camera.follow { [weak self] id in
                    DispatchQueue.main.async { self?.follow(id.flatMap(AVCaptureDevice.init(uniqueID:))) }
                }
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            private func follow(_ device: AVCaptureDevice?) {
                guard rotation?.device?.uniqueID != device?.uniqueID else { return }
                angle = nil
                rotation = device.map { AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: preview) }
                angle = rotation?.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial]) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.level() }
                }
            }

            private func level() {
                guard let rotation, let connection = preview?.connection else { return }
                let degrees = rotation.videoRotationAngleForHorizonLevelPreview
                if connection.isVideoRotationAngleSupported(degrees) { connection.videoRotationAngle = degrees }
            }
        }
    #else
        extension LiveCameraPreview: NSViewRepresentable {
            func makeNSView(context: Context) -> NSView {
                let view = NSView()
                let layer = AVCaptureVideoPreviewLayer(session: camera.session)
                layer.videoGravity = .resizeAspectFill
                view.layer = layer
                view.wantsLayer = true
                return view
            }
            func updateNSView(_ view: NSView, context: Context) {}
        }
    #endif
#endif
