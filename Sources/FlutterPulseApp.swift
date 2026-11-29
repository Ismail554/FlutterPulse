import AppKit
import SwiftUI

@main
struct FlutterPulseApp: App {
    @StateObject private var monitor: SystemMonitor
    @StateObject private var optimizer = OptimizerService()
    @StateObject private var pmStore = ProjectManagementStore()

    init() {
        let mon = SystemMonitor()
        mon.start()
        _monitor = StateObject(wrappedValue: mon)
    }

    var body: some Scene {
        Window("FlutterPulse", id: "dashboard") {
            DashboardView(monitor: monitor, optimizer: optimizer, pmStore: pmStore)
        }
        .defaultSize(width: 980, height: 670)

        MenuBarExtra {
            MenuBarView(monitor: monitor, optimizer: optimizer)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: statusDotImage(color: monitor.memory.pressure.nsColor))
                Text(String(format: "%.0f%%", monitor.memory.usedFraction * 100))
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }

    private func statusDotImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            let dotRect = rect.insetBy(dx: 2, dy: 2)
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        img.isTemplate = false
        return img
    }
}
