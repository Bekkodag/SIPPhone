// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// Hosts the native video views PJSIP renders into (Metal MTKView: UIView on iOS,
// NSView on macOS). PJSIP owns the views; we only re-parent them into SwiftUI.

import SwiftUI

/// Remote video of a call, or the local camera preview.
struct CallVideoView: View {
    @EnvironmentObject var phone: PhoneManager
    let callId: Int
    let preview: Bool
    let revision: Int

    var body: some View {
        VideoHost(revision: revision, view: preview ? phone.previewView : phone.remoteVideoViews[callId],
                  videoSize: preview ? phone.previewSize : (phone.remoteVideoSizes[callId] ?? .zero),
                  fill: preview)
        .background(Color.black)
    }
}

/// Settings → Video → "Kamerani tekshirish": see yourself before a call.
struct CameraTestView: View {
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        ZStack(alignment: .bottom) {
            VideoHost(revision: 0, view: phone.previewView, videoSize: phone.previewSize, fill: false)
                .background(Color.black)
                .ignoresSafeArea(edges: .bottom)
            if phone.previewView == nil {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Kamera yoqilmoqda…").foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 30) {
                RoundButton(systemImage: "arrow.triangle.2.circlepath.camera.fill", title: "Almashtirish",
                            tint: .white.opacity(0.2), foreground: .white) { phone.switchCameraForTest() }
            }
            .padding(.bottom, 30)
        }
        .background(Color.black)
        .navigationTitle("Kamerani tekshirish")
        .inlineTitle()
        .onAppear { phone.startCameraTest() }
        .onDisappear { phone.stopCameraTest() }
    }
}

/// Aspect-fit / aspect-fill rectangle of `video` inside `box`, centred.
func aspectFrame(_ box: CGSize, _ video: CGSize, fill: Bool) -> CGRect {
    guard video.width > 0, video.height > 0, box.width > 0, box.height > 0 else { return CGRect(origin: .zero, size: box) }
    let scale = fill ? max(box.width / video.width, box.height / video.height)
                     : min(box.width / video.width, box.height / video.height)
    let w = video.width * scale, h = video.height * scale
    return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
}

#if os(iOS)
import UIKit

/// Container that re-lays out the video view whenever its own size changes.
final class LayoutView: UIView {
    var layoutCallback: (() -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); layoutCallback?() }
}

private struct VideoHost: UIViewRepresentable {
    let revision: Int
    let view: AnyObject?
    var videoSize: CGSize = .zero
    /// true = fill and crop (picture-in-picture), false = fit with black bars.
    var fill = false

    final class Coordinator {
        var layout: (() -> Void)?
        var boundsObservation: NSKeyValueObservation?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LayoutView {
        let v = LayoutView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        v.isUserInteractionEnabled = false   // taps go to SwiftUI (show / hide controls)
        return v
    }

    func updateUIView(_ container: LayoutView, context: Context) {
        guard let view = view as? UIView else {
            container.subviews.forEach { $0.removeFromSuperview() }
            context.coordinator.boundsObservation = nil
            return
        }
        if view.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            view.removeFromSuperview()
            view.transform = .identity
            container.addSubview(view)
        }
        view.isHidden = false
        view.isUserInteractionEnabled = false
        view.autoresizingMask = []
        // PJSIP's Metal renderer keeps setting the view's bounds to the video frame
        // size (in points) and stretches the picture to those bounds. So we leave the
        // bounds alone and scale the view with a transform to fit / fill the container.
        if videoSize.width > 0, videoSize.height > 0, view.bounds.size != videoSize {
            view.bounds = CGRect(origin: .zero, size: videoSize)
        }
        let fill = self.fill
        let layout = { [weak view, weak container] in
            guard let view, let container else { return }
            let vb = view.bounds.size, cb = container.bounds.size
            guard vb.width > 0, vb.height > 0, cb.width > 0, cb.height > 0 else { return }
            let scale = fill ? max(cb.width / vb.width, cb.height / vb.height) : min(cb.width / vb.width, cb.height / vb.height)
            view.center = CGPoint(x: cb.width / 2, y: cb.height / 2)
            view.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        context.coordinator.layout = layout
        context.coordinator.boundsObservation = view.layer.observe(\.bounds, options: [.new]) { _, _ in
            DispatchQueue.main.async { layout() }
        }
        container.layoutCallback = layout
        layout()
    }
}
#else
import AppKit

final class LayoutView: NSView {
    var layoutCallback: (() -> Void)?
    override func layout() { super.layout(); layoutCallback?() }
}

private struct VideoHost: NSViewRepresentable {
    let revision: Int
    let view: AnyObject?
    /// Frame size of the video; the view is laid out to keep this aspect ratio
    /// (PJSIP's Metal view stretches its content to its own bounds).
    var videoSize: CGSize = .zero
    /// true = fill and crop (picture-in-picture), false = fit with black bars.
    var fill = false

    final class Coordinator { var layout: (() -> Void)? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> LayoutView {
        let v = LayoutView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ container: LayoutView, context: Context) {
        // On macOS PJSIP may hand back the NSWindow it created for the renderer.
        let native: NSView?
        if let w = view as? NSWindow { native = w.contentView?.subviews.first ?? w.contentView } else { native = view as? NSView }
        guard let view = native else {
            container.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        if view.superview !== container {
            if let w = view.window, w !== container.window { w.orderOut(nil) }
            container.subviews.forEach { $0.removeFromSuperview() }
            view.removeFromSuperview()
            container.addSubview(view)
        }
        view.isHidden = false
        view.autoresizingMask = []
        context.coordinator.layout = { [weak view, weak container] in
            guard let view, let container else { return }
            view.frame = aspectFrame(container.bounds.size, videoSize, fill: fill)
        }
        container.layoutCallback = context.coordinator.layout
        context.coordinator.layout?()
    }
}
#endif
