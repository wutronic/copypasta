import AppKit
import SwiftUI

/// Renders the popover with sample data (see `Store.demo`) to a PNG for the README.
enum Screenshot {
    static func render(to url: URL) -> Never {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .darkAqua)
        Voice.shared.model = .ready

        let root = ContentView()
            .environmentObject(Store.shared)
            .environmentObject(Voice.shared)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
        host.appearance = app.appearance
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))   // let SwiftUI settle

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
        do { try png.write(to: url) } catch { print(error.localizedDescription); exit(1) }
        print("Wrote \(url.path) (\(Int(size.width))x\(Int(size.height)) pt)")
        exit(0)
    }
}
