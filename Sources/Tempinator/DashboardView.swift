import SwiftUI

struct DashboardView: View {
    let snapshot: SystemSnapshot?
    let isLoading: Bool
    let onRefresh: () -> Void
    let onQuitApp: (AppProcessGroup) -> Void
    let onOpenTrash: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let snap = snapshot {
                    kpiGrid(snap)
                    if !snap.userAgents.isEmpty {
                        agentsStrip(snap.userAgents)
                    }
                    processTable(snap)
                } else {
                    HStack(spacing: 10) {
                        Spacer()
                        ProgressView().controlSize(.small).tint(CRT.phosphor)
                        Text(L.t("PROBING KERNEL TELEMETRY...", "LESE SYSTEMDATEN..."))
                            .font(CRT.mono(12))
                            .foregroundStyle(CRT.phosphorDim)
                        Spacer()
                    }
                    .padding(.vertical, 80)
                }
            }
            .padding(20)
        }
        .background(CRT.bg)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(">_ SYS::MONITOR")
                        .font(CRT.mono(18, weight: .bold))
                        .foregroundStyle(CRT.phosphor)
                    if let snap = snapshot {
                        Text("// \(snap.hostChip)")
                            .font(CRT.mono(11.5))
                            .foregroundStyle(CRT.textDim)
                    }
                }
                if let snap = snapshot {
                    Text("UPTIME \(ByteFmt.uptime(snap.uptimeSeconds))  |  LOAD \(String(format: "%.2f / %.2f", snap.load1m, snap.load5m)) (\(snap.cpuCores) CORES)")
                        .font(CRT.mono(11))
                        .foregroundStyle(CRT.textDim)
                }
            }
            Spacer()
            Button(action: onRefresh) {
                Text(isLoading ? "[ ... ]" : L.t("[ REFRESH ]", "[ AKTUALISIEREN ]"))
            }
            .buttonStyle(HackerButtonStyle(tint: CRT.phosphor))
            .disabled(isLoading)
            .keyboardShortcut("r", modifiers: .command)
        }
    }

    private func kpiGrid(_ s: SystemSnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: cols, spacing: 12) {
            ramPanel(s.memory)
            diskPanel(s.disk)
            batteryPanel(s.battery)
        }
    }

    private func ramPanel(_ m: MemoryStats) -> some View {
        let col: Color = m.freePercent >= 50 ? CRT.phosphor : (m.freePercent >= 30 ? CRT.amber : CRT.red)
        return CRTPanel(accent: col.opacity(0.35)) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("[MEM::RAM]")
                        .font(CRT.mono(11, weight: .bold))
                        .foregroundStyle(CRT.textDim)
                    Spacer()
                    Text("\(m.freePercent)% \(L.t("FREE", "FREI"))")
                        .font(CRT.mono(11, weight: .bold))
                        .foregroundStyle(col)
                }

                Text("\(ByteFmt.string(m.usedBytes)) / \(ByteFmt.string(m.totalBytes))")
                    .font(CRT.mono(16, weight: .bold))
                    .foregroundStyle(CRT.text)

                ASCIIBar(fraction: m.usedFraction, color: col, segments: 18)

                VStack(alignment: .leading, spacing: 3) {
                    kvRow(L.t("COMPRESSED", "KOMPRIMIERT"), ByteFmt.string(m.compressedBytes))
                    kvRow("WIRED", ByteFmt.string(m.wiredBytes))
                    kvRow("SWAP", m.swapUsedBytes == 0 ? "0 MB" : ByteFmt.string(m.swapUsedBytes),
                          valColor: m.swapUsedBytes > 1_073_741_824 ? CRT.amber : CRT.phosphor)
                }
            }
            .padding(14)
        }
    }

    private func diskPanel(_ d: DiskStats) -> some View {
        let col: Color = d.availableNowBytes > 60_000_000_000 ? CRT.phosphor : (d.availableNowBytes > 25_000_000_000 ? CRT.amber : CRT.red)
        return CRTPanel(accent: col.opacity(0.35)) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("[DSK::APFS]")
                        .font(CRT.mono(11, weight: .bold))
                        .foregroundStyle(CRT.textDim)
                    Spacer()
                    Button(action: onOpenTrash) {
                        Text(L.t("[TRASH]", "[PAPIERKORB]"))
                            .font(CRT.mono(10.5, weight: .bold))
                            .foregroundStyle(CRT.cyan)
                    }
                    .buttonStyle(.plain)
                }

                Text("\(ByteFmt.string(d.availableNowBytes)) \(L.t("FREE", "FREI"))")
                    .font(CRT.mono(16, weight: .bold))
                    .foregroundStyle(CRT.text)

                ASCIIBar(fraction: d.usedFraction, color: col, segments: 18)

                VStack(alignment: .leading, spacing: 3) {
                    kvRow(L.t("TOTAL", "GESAMT"), ByteFmt.string(d.totalBytes))
                    kvRow(L.t("PURGEABLE", "LÖSCHBAR"), ByteFmt.string(d.purgeableBytes), valColor: CRT.cyan)
                    kvRow("SNAPSHOTS", "\(d.localSnapshots.count)")
                }
            }
            .padding(14)
        }
    }

    private func batteryPanel(_ b: BatteryStats) -> some View {
        let col: Color = b.healthPercent >= 90 ? CRT.phosphor : (b.healthPercent >= 82 ? CRT.amber : CRT.red)
        let pwrLabel = b.externalPower ? (b.isCharging ? "AC::CHG" : "AC::LINE") : "BAT::DRAIN"
        return CRTPanel(accent: col.opacity(0.35)) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("[PWR::CELL]")
                        .font(CRT.mono(11, weight: .bold))
                        .foregroundStyle(CRT.textDim)
                    Spacer()
                    Text(pwrLabel)
                        .font(CRT.mono(11, weight: .bold))
                        .foregroundStyle(b.externalPower ? CRT.phosphor : CRT.amber)
                }

                Text(b.present ? "\(b.percent)%" : "AC ONLY")
                    .font(CRT.mono(16, weight: .bold))
                    .foregroundStyle(CRT.text)

                ASCIIBar(fraction: Double(b.percent) / 100.0, color: CRT.phosphor, segments: 18)

                VStack(alignment: .leading, spacing: 3) {
                    kvRow(L.t("HEALTH", "GESUNDHEIT"), "\(b.healthPercent)%", valColor: col)
                    kvRow(L.t("CYCLES", "ZYKLEN"), "\(b.cycleCount)")
                    kvRow("mAh", "\(b.nominalCapacity)/\(b.designCapacity)")
                }
            }
            .padding(14)
        }
    }

    private func agentsStrip(_ agents: [UserAgentStatus]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(">_ USER_LAUNCH_AGENTS (~/Library/LaunchAgents)")
                .font(CRT.mono(11, weight: .bold))
                .foregroundStyle(CRT.textDim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(agents) { ag in
                        HStack(spacing: 6) {
                            Text(ag.isRunning ? "[LIVE]" : "[IDLE]")
                                .font(CRT.mono(10, weight: .bold))
                                .foregroundStyle(ag.isRunning ? CRT.phosphor : CRT.textDim)
                            Text(ag.label)
                                .font(CRT.mono(11))
                                .foregroundStyle(CRT.text)
                            if let pid = ag.pid {
                                Text("pid:\(pid)")
                                    .font(CRT.mono(10))
                                    .foregroundStyle(CRT.textDim)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(CRT.panel)
                                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(ag.isRunning ? CRT.borderBright : CRT.border, lineWidth: 1))
                        )
                    }
                }
            }
        }
    }

    private func processTable(_ s: SystemSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L.t(">_ TOP_MEMORY_CONSUMERS (GROUPED)", ">_ TOP_RAM_VERBRAUCHER (GRUPPIERT)"))
                    .font(CRT.mono(11.5, weight: .bold))
                    .foregroundStyle(CRT.phosphorDim)
                Spacer()
                Text("TS \(s.capturedAt.formatted(date: .omitted, time: .standard))")
                    .font(CRT.mono(10.5))
                    .foregroundStyle(CRT.textDim)
            }

            CRTPanel {
                VStack(spacing: 0) {
                    ForEach(Array(s.topApps.enumerated()), id: \.element.id) { idx, app in
                        HStack(spacing: 10) {
                            Text(String(format: "%02d", idx + 1))
                                .font(CRT.mono(10.5))
                                .foregroundStyle(CRT.phosphorMuted)
                                .frame(width: 20, alignment: .leading)

                            Text(app.name)
                                .font(CRT.mono(12.5, weight: .semibold))
                                .foregroundStyle(CRT.text)
                                .lineLimit(1)

                            Text("[\(app.processCount)p]")
                                .font(CRT.mono(10.5))
                                .foregroundStyle(CRT.textDim)

                            Spacer()

                            if app.cpuPercent >= 1.0 {
                                Text(String(format: "%4.0f%% CPU", app.cpuPercent))
                                    .font(CRT.mono(11))
                                    .foregroundStyle(app.cpuPercent > 25 ? CRT.amber : CRT.textDim)
                            }

                            Text(ByteFmt.string(app.rssBytes))
                                .font(CRT.mono(12.5, weight: .bold))
                                .foregroundStyle(app.rssBytes > 1_073_741_824 ? CRT.amber : CRT.phosphor)
                                .frame(width: 82, alignment: .trailing)

                            if app.canQuit {
                                Button(action: { onQuitApp(app) }) {
                                    Text("[KILL]")
                                }
                                .buttonStyle(HackerButtonStyle(tint: CRT.red))
                                .frame(width: 68, alignment: .trailing)
                            } else {
                                Text("[LOCK]")
                                    .font(CRT.mono(10))
                                    .foregroundStyle(CRT.phosphorMuted)
                                    .frame(width: 68, alignment: .trailing)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)

                        if idx < s.topApps.count - 1 {
                            Rectangle().fill(CRT.border.opacity(0.6)).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private func kvRow(_ key: String, _ value: String, valColor: Color = CRT.text) -> some View {
        HStack {
            Text(key)
                .font(CRT.mono(10.5))
                .foregroundStyle(CRT.textDim)
            Spacer()
            Text(value)
                .font(CRT.mono(10.5, weight: .semibold))
                .foregroundStyle(valColor)
        }
    }
}
