import SwiftUI

struct MenuBarView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var optimizer: OptimizerService
    @ObservedObject var webAdmin: WebAdminServer
    @Environment(\.openWindow) private var openWindow
    @AppStorage("singleEmulatorGuard") private var singleEmulatorGuard = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FlutterPulse")
                    .font(.headline)
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(monitor.memory.pressure.color).frame(width: 8, height: 8)
                    Text(monitor.memory.pressure.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(monitor.memory.pressure.color)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("RAM Used").foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f / %.0f GB", monitor.memory.usedGB, monitor.memory.totalGB))
                        .font(.system(.callout, design: .monospaced))
                }
                HStack {
                    Text("Swap Used").foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f GB", monitor.memory.swapUsedGB))
                        .font(.system(.callout, design: .monospaced))
                }
                HStack {
                    Text("CPU · Thermal").foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.1f%% · %@", monitor.cpu.totalPercent, monitor.thermal.label))
                        .font(.system(.caption, design: .monospaced))
                }
                HStack {
                    Text("iOS · Android · Gradle").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(monitor.flutterStatus.bootedSimulators) · \(monitor.flutterStatus.bootedAndroidEmulators) · \(monitor.flutterStatus.gradleDaemonCount)")
                        .font(.system(.callout, design: .monospaced))
                }
            }
            .font(.callout)

            Divider()

            Button {
                optimizer.smartOptimizeRAM(monitor: monitor)
            } label: {
                Label("Smart Optimize RAM", systemImage: "bolt.shield.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            .disabled(optimizer.isBusy)

            Button {
                optimizer.shutdownSimulators(monitor: monitor)
            } label: {
                Label("Shutdown iOS Simulators", systemImage: "iphone.slash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(optimizer.isBusy)

            Button {
                optimizer.stopAndroidAndGradle(monitor: monitor)
            } label: {
                Label("Stop Android & Gradle", systemImage: "stop.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(optimizer.isBusy)

            Button {
                optimizer.restartDartAnalyzer(monitor: monitor)
            } label: {
                Label("Restart Dart Analyzer", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(optimizer.isBusy)

            if let firstDevice = monitor.flutterStatus.availableDevices.first(where: { !$0.isBooted }) {
                Button {
                    optimizer.launchDevice(firstDevice, singleEmulatorGuard: singleEmulatorGuard, monitor: monitor)
                } label: {
                    Label("Boot \(firstDevice.name)", systemImage: "play.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(optimizer.isBusy)
            }

            if let latest = optimizer.logs.first {
                Text(latest.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Divider()

            HStack {
                Button("Dashboard") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "dashboard")
                }
                Button("Web Admin") {
                    webAdmin.openInBrowser()
                }
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 290)
    }
}
