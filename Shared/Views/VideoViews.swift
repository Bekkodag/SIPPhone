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
        VideoHost(revision: revision, view: preview ? phone.previewView : phone.remoteVideoViews[callId])
        .background(Color.black)
    }
}

/// Settings → Video → "Kamerani tekshirish": see yourself before a call.
struct CameraTestView: View {
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        ZStack(alignment: .bottom) {
            VideoHost(revision: 0, view: phone.previewView)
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

#if os(iOS)
import UIKit

private struct VideoHost: UIViewRepresentable {
    let revision: Int
    let view: AnyObject?

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard let view = view as? UIView else {
            container.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        if view.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            view.removeFromSuperview()
            container.addSubview(view)
        }
        view.isHidden = false
        view.contentMode = .scaleAspectFit
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }
}
#else
import AppKit

private struct VideoHost: NSViewRepresentable {
    let revision: Int
    let view: AnyObject?

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        return v
    }

    func updateNSView(_ container: NSView, context: Context) {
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
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
    }
}
#endif
