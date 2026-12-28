import AppKit
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case dashboard
    case cleaner
    var id: String { rawValue }
    var code: String {
        switch self {
        case .dashboard: return "01::MONITOR"
        case .cleaner: return "02::PURGE"
        }
    }
    var label: String {
        switch self {
        case .dashboard: return L.t("System", "System")
        case .cleaner: return L.t("Cleaner", "Reiniger")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // 0 MB idle footprint: closing the window terminates the process completely.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var tab: AppTab = .dashboard
    @Published var snapshot: SystemSnapshot?
    @Published var categories: [CleanCategory] = []
    @Published var isLoadingSystem = false
    @Published var isScanning = false
    @Published var isCleaning = false
    @Published var lastCleanResult: CleanResult?
    @Published var consoleLog: [String] = []

    var cleanableSafeBytes: UInt64 {
        categories.filter(\.isSafeDefault).reduce(0) { $0 + $1.totalBytes }
    }

    private func appendLog(_ msg: String) {
        let ts = Date().formatted(date: .omitted, time: .standard)
        consoleLog.append("[\(ts)] > \(msg)")
        if consoleLog.count > 6 { consoleLog.removeFirst(consoleLog.count - 6) }
    }

    func refreshSystem() {
        guard !isLoadingSystem else { return }
        isLoadingSystem = true
        appendLog("SYS_PROBE: reading mach_vm, IOKit, APFS, LaunchAgents...")
        Task.detached(priority: .userInitiated) {
            let snap = SystemCollector.capture()
            await MainActor.run {
                self.snapshot = snap
                self.isLoadingSystem = false
                self.appendLog("SYS_OK: RAM \(snap.memory.freePercent)% FREE | SWAP \(ByteFmt.string(snap.memory.swapUsedBytes)) | SSD \(ByteFmt.string(snap.disk.availableNowBytes)) FREE")
            }
        }
    }

    func scanCleaner() {
        guard !isScanning else { return }
        isScanning = true
        appendLog("SCAN_INIT: auditing caches, logs, updaters, orphans...")
        Task.detached(priority: .utility) {
            let cats = CleanerEngine.scan()
            await MainActor.run {
                self.categories = cats
                self.isScanning = false
                let safe = cats.filter(\.isSafeDefault).reduce(0) { $0 + $1.totalBytes }
                let opt = cats.filter { !$0.isSafeDefault }.reduce(0) { $0 + $1.totalBytes }
                self.appendLog("SCAN_DONE: \(ByteFmt.string(safe)) SAFE | \(ByteFmt.string(opt)) OPTIONAL")
            }
        }
    }

    func runClean() {
        guard !isCleaning else { return }
        let current = categories
        isCleaning = true
        appendLog("PURGE_ENGAGED: moving selected targets to Trash / running CLI cleaners...")
        Task.detached(priority: .userInitiated) {
            let res = CleanerEngine.clean(categories: current)
            let updatedCats = CleanerEngine.scan()
            let updatedSnap = SystemCollector.capture()
            await MainActor.run {
                self.lastCleanResult = res
                self.categories = updatedCats
                self.snapshot = updatedSnap
                self.isCleaning = false
                self.appendLog("PURGE_DONE: freed \(ByteFmt.string(res.freedBytes)) (trash=\(res.movedToTrashCount), cli=\(res.cliCleanedCount))")
            }
        }
    }

    func quitApp(_ group: AppProcessGroup) {
        appendLog("SIGTERM -> \(group.name) (\(group.pids.count) proc)")
        SystemCollector.terminateApp(group)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.refreshSystem()
        }
    }

    func openTrash() {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        NSWorkspace.shared.open(trash)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebar
                    Rectangle().fill(CRT.border).frame(width: 1)
                    Group {
                        switch model.tab {
                        case .dashboard:
                            DashboardView(
                                snapshot: model.snapshot,
                                isLoading: model.isLoadingSystem,
                                onRefresh: { model.refreshSystem() },
                                onQuitApp: { model.quitApp($0) },
                                onOpenTrash: { model.openTrash() }
                            )
                        case .cleaner:
                            CleanerView(
                                categories: $model.categories,
                                isScanning: model.isScanning,
                                isCleaning: model.isCleaning,
                                lastResult: model.lastCleanResult,
                                onRescan: { model.scanCleaner() },
                                onCleanSelected: { model.runClean() },
                                onRevealInFinder: { model.revealInFinder($0) }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                terminalTicker
            }
            ScanlineOverlay()
        }
        .preferredColorScheme(.dark)
        .task {
            model.refreshSystem()
            model.scanCleaner()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(CRT.red).frame(width: 7, height: 7)
                    Text("TEMPINATOR")
                        .font(CRT.mono(15, weight: .black))
                        .foregroundStyle(CRT.phosphor)
                }
                Text("v1.0 // PID:\(ProcessInfo.processInfo.processIdentifier)")
                    .font(CRT.mono(10))
                    .foregroundStyle(CRT.textDim)
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Rectangle().fill(CRT.border).frame(height: 1).padding(.horizontal, 8)

            ForEach(AppTab.allCases) { item in
                let active = model.tab == item
                Button {
                    model.tab = item
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(active ? "> \(item.code)" : "  \(item.code)")
                                .font(CRT.mono(12, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? CRT.phosphor : CRT.textDim)
                            Spacer()
                            if item == .cleaner {
                                if model.isScanning {
                                    Text("...")
                                        .font(CRT.mono(10))
                                        .foregroundStyle(CRT.amber)
                                } else if model.cleanableSafeBytes > 10 * 1_048_576 {
                                    Text(ByteFmt.string(model.cleanableSafeBytes))
                                        .font(CRT.mono(10, weight: .bold))
                                        .foregroundStyle(CRT.amber)
                                }
                            }
                        }
                        Text("  \(item.label)")
                            .font(CRT.mono(10))
                            .foregroundStyle(active ? CRT.text : CRT.textDim.opacity(0.75))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(active ? CRT.panelRaised : Color.clear)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(active ? CRT.borderBright : Color.clear, lineWidth: 1)
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                Text("[0MB_IDLE_POLICY]")
                    .font(CRT.mono(10, weight: .bold))
                    .foregroundStyle(CRT.phosphorDim)
                Text(L.t("No daemon. Closing window kills process completely.",
                         "Kein Hintergrunddienst. Schließen beendet den Prozess komplett."))
                    .font(CRT.mono(9.5))
                    .foregroundStyle(CRT.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.black.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(CRT.border, lineWidth: 1))
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 6)
        .frame(width: 204)
        .background(CRT.panel)
    }

    private var terminalTicker: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.consoleLog.suffix(3), id: \.self) { line in
                Text(line)
                    .font(CRT.mono(10))
                    .foregroundStyle(CRT.phosphorDim)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.85))
        .overlay(alignment: .top) { Rectangle().fill(CRT.border).frame(height: 1) }
    }
}

@main
struct TempinatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        if CommandLine.arguments.contains("--cli") {
            let snap = SystemCollector.capture()
            let cats = CleanerEngine.scan()
            let safeTotal = cats.filter(\.isSafeDefault).reduce(0) { $0 + $1.totalBytes }
            let optTotal = cats.filter { !$0.isSafeDefault }.reduce(0) { $0 + $1.totalBytes }
            print("TEMPINATOR // \(snap.hostChip)")
            print("RAM : \(ByteFmt.string(snap.memory.usedBytes)) / \(ByteFmt.string(snap.memory.totalBytes)) (\(snap.memory.freePercent)% free) | Swap: \(ByteFmt.string(snap.memory.swapUsedBytes))")
            print("SSD : \(ByteFmt.string(snap.disk.availableNowBytes)) free (+\(ByteFmt.string(snap.disk.purgeableBytes)) purgeable, \(snap.disk.localSnapshots.count) snapshots)")
            print("PWR : \(snap.battery.percent)% | Health \(snap.battery.healthPercent)% | \(snap.battery.cycleCount) cycles")
            print("SCAN: \(ByteFmt.string(safeTotal)) safe | \(ByteFmt.string(optTotal)) optional")
            for c in cats where c.totalBytes > 0 {
                print("  [\(c.code)] \(c.title): \(ByteFmt.string(c.totalBytes)) (\(c.items.count))")
            }
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup("Tempinator") {
            ContentView()
                .frame(minWidth: 860, minHeight: 600)
        }
        .defaultSize(width: 1020, height: 700)
        .windowStyle(.hiddenTitleBar)
    }
}
