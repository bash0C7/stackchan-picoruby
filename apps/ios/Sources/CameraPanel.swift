import AVFoundation
import PicoRubyVision
import SwiftUI
import UIKit

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = session
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
    }
}

struct CameraPanel: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let detections = Camera.shared.detections()
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if let session = Camera.shared.session {
                        CameraPreview(session: session)
                    } else {
                        Color.black
                        Text("camera starting…").foregroundStyle(.white)
                    }
                    GeometryReader { geo in
                        ForEach(Array(detections.faces.enumerated()), id: \.offset) { _, face in
                            let rect = place(face.box, detections, in: geo.size)
                            Rectangle()
                                .stroke(.green, lineWidth: 3)
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                            Text("open \(percent(face.mouthOpen)) smile \(percent(face.smile)) brow \(percent(face.brow)) turn \(percent(face.turn))")
                                .font(.caption2)
                                .foregroundStyle(.black)
                                .padding(2)
                                .background(.green)
                                .position(x: rect.midX, y: min(rect.maxY + 10, geo.size.height - 8))
                        }
                        ForEach(Array(detections.texts.enumerated()), id: \.offset) { _, text in
                            let rect = place(text.box, detections, in: geo.size)
                            Rectangle()
                                .stroke(.yellow, lineWidth: 2)
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                            Text(text.string)
                                .font(.caption2)
                                .foregroundStyle(.black)
                                .padding(2)
                                .background(.yellow)
                                .position(x: rect.midX, y: max(rect.minY - 8, 8))
                        }
                    }
                }
                .frame(height: 320)
                .clipShape(.rect(cornerRadius: 20))
                Text("faces \(detections.faces.count) · text \(detections.texts.map(\.string).joined(separator: " / "))")
                    .font(.system(.caption, design: .monospaced))
            }
        }
    }

    private func percent(_ value: Double) -> Int {
        Int((value * 100).rounded())
    }

    private func place(_ box: CGRect, _ detections: Detections, in view: CGSize) -> CGRect {
        let frame = detections.frameSize
        guard frame.width > 0, frame.height > 0 else { return .zero }
        let scale = max(view.width / frame.width, view.height / frame.height)
        let dx = (view.width - frame.width * scale) / 2
        let dy = (view.height - frame.height * scale) / 2
        let left = detections.front ? 1 - box.maxX : box.minX
        return CGRect(x: left * frame.width * scale + dx,
                      y: (1 - box.maxY) * frame.height * scale + dy,
                      width: box.width * frame.width * scale,
                      height: box.height * frame.height * scale)
    }
}
