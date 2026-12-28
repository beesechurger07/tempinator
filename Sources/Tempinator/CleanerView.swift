import SwiftUI

struct CleanerView: View {
    @Binding var categories: [CleanCategory]
    let isScanning: Bool
    let isCleaning: Bool
    let lastResult: CleanResult?
    let onRescan: () -> Void
    let onCleanSelected: () -> Void
    let onRevealInFinder: (URL) -> Void

    @State private var expanded: Set<String> = []

    private var totalSelectedBytes: UInt64 { categories.reduce(0) { $0 + $1.selectedBytes } }
    private var totalFoundBytes: UInt64 { categories.reduce(0) { $0 + $1.totalBytes } }
    private var safeCategories: [CleanCategory] { categories.filter(\.isSafeDefault) }
    private var optionalCategories: [CleanCategory] { categories.filter { !$0.isSafeDefault } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if let res = lastResult { resultBanner(res) }
                    if isScanning && categories.isEmpty {
                        HStack(spacing: 10) {
                            Spacer()
                            ProgressView().controlSize(.small).tint(CRT.phosphor)
                            Text(L.t("SCANNING FILESYSTEM TARGETS...", "DURCHSUCHE CACHES & RESTE..."))
                                .font(CRT.mono(12))
                                .foregroundStyle(CRT.phosphorDim)
                            Spacer()
                        }
                        .padding(.vertical, 80)
                    } else {
                        sectionBlock(L.t(">_ SAFE_TARGETS (DEFAULT ON)", ">_ SICHERE_ZIELE (STANDARD AN)"), cats: safeCategories)
                        sectionBlock(L.t(">_ OPTIONAL_TARGETS (MANUAL OPT-IN)", ">_ OPTIONALE_ZIELE (MANUELL PRÜFEN)"), cats: optionalCategories)
                    }
                }
                .padding(20)
            }
            actionFooter
        }
        .background(CRT.bg)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(">_ PURGE::CLEANER")
                    .font(CRT.mono(18, weight: .bold))
                    .foregroundStyle(CRT.phosphor)
                Text(L.t("DETECTED \(ByteFmt.string(totalFoundBytes)) · ALL FILES MOVE SAFELY TO ~/.Trash (EXCEPT brew/uv)",
                         "GEFUNDEN \(ByteFmt.string(totalFoundBytes)) · ALLES WANDERT SICHER IN DEN PAPIERKORB (AUSSER brew/uv)"))
                    .font(CRT.mono(10.5))
                    .foregroundStyle(CRT.textDim)
            }
            Spacer()
            Button(action: onRescan) {
                Text(isScanning ? "[ SCANNING ]" : L.t("[ RESCAN ]", "[ NEU SCANNEN ]"))
            }
            .buttonStyle(HackerButtonStyle(tint: CRT.phosphor))
            .disabled(isScanning || isCleaning)
        }
    }

    private func resultBanner(_ res: CleanResult) -> some View {
        CRTPanel(accent: CRT.phosphor.opacity(0.65)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L.t("[OK] PURGED \(ByteFmt.string(res.freedBytes))", "[OK] BEREINIGT: \(ByteFmt.string(res.freedBytes))"))
                        .font(CRT.mono(12.5, weight: .bold))
                        .foregroundStyle(CRT.phosphor)
                    Spacer()
                    Text("TRASH:\(res.movedToTrashCount)  CLI:\(res.cliCleanedCount)")
                        .font(CRT.mono(11))
                        .foregroundStyle(CRT.textDim)
                }
                ForEach(res.skippedNotes, id: \.self) { note in
                    Text("! \(note)")
                        .font(CRT.mono(11))
                        .foregroundStyle(CRT.amber)
                }
            }
            .padding(12)
        }
    }

    private func sectionBlock(_ title: String, cats: [CleanCategory]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(CRT.mono(11.5, weight: .bold))
                .foregroundStyle(CRT.phosphorDim)
            VStack(spacing: 6) {
                ForEach(cats) { cat in
                    categoryCard(cat)
                }
            }
        }
    }

    private func categoryCard(_ cat: CleanCategory) -> some View {
        let isOpen = expanded.contains(cat.id)
        let isEmpty = cat.items.isEmpty
        let tagColor: Color = isEmpty ? CRT.phosphorMuted : (cat.isSafeDefault ? CRT.phosphor : CRT.amber)

        return CRTPanel(accent: cat.anySelected ? tagColor.opacity(0.55) : CRT.border) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(
                        get: { cat.anySelected },
                        set: { setCategorySelection(cat.id, selected: $0) }
                    ))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(isEmpty)

                    Text("[\(cat.code)]")
                        .font(CRT.mono(10.5, weight: .bold))
                        .foregroundStyle(tagColor)
                        .frame(width: 112, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(cat.title)
                                .font(CRT.mono(12.5, weight: .semibold))
                                .foregroundStyle(isEmpty ? CRT.textDim : CRT.text)
                            if !isEmpty {
                                Text("(\(cat.items.count))")
                                    .font(CRT.mono(10.5))
                                    .foregroundStyle(CRT.textDim)
                            }
                        }
                        Text(cat.warning ?? cat.description)
                            .font(CRT.mono(10.5))
                            .foregroundStyle(cat.warning != nil && !isEmpty ? CRT.amber : CRT.textDim)
                            .lineLimit(1)
                    }

                    Spacer()

                    Text(isEmpty ? "[CLEAN]" : ByteFmt.string(cat.totalBytes))
                        .font(CRT.mono(12.5, weight: .bold))
                        .foregroundStyle(isEmpty ? CRT.phosphorMuted : tagColor)

                    if !isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                if isOpen { expanded.remove(cat.id) } else { expanded.insert(cat.id) }
                            }
                        } label: {
                            Text(isOpen ? "[-]" : "[+]")
                                .font(CRT.mono(11.5, weight: .bold))
                                .foregroundStyle(CRT.cyan)
                                .frame(width: 28)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                if isOpen && !isEmpty {
                    Rectangle().fill(CRT.border).frame(height: 1)
                    VStack(spacing: 0) {
                        ForEach(cat.items) { item in
                            HStack(spacing: 9) {
                                Toggle("", isOn: Binding(
                                    get: { item.selected },
                                    set: { setItemSelection(catID: cat.id, itemID: item.id, selected: $0) }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(CRT.mono(11.5, weight: .medium))
                                        .foregroundStyle(CRT.text)
                                        .lineLimit(1)
                                    Text(item.subtitle)
                                        .font(CRT.mono(10))
                                        .foregroundStyle(CRT.textDim)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if case .trashURL(let url) = item.action {
                                    Button(action: { onRevealInFinder(url) }) {
                                        Text("[FINDER]")
                                            .font(CRT.mono(10, weight: .bold))
                                            .foregroundStyle(CRT.cyan)
                                    }
                                    .buttonStyle(.plain)
                                }

                                Text(ByteFmt.string(item.bytes))
                                    .font(CRT.mono(11.5, weight: .semibold))
                                    .foregroundStyle(CRT.text)
                                    .frame(width: 76, alignment: .trailing)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 6)
                        }
                    }
                    .background(Color.black.opacity(0.32))
                }
            }
        }
    }

    private var actionFooter: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L.t("ARMED FOR PURGE: \(ByteFmt.string(totalSelectedBytes))",
                         "ZUM REINIGEN MARKIERT: \(ByteFmt.string(totalSelectedBytes))"))
                    .font(CRT.mono(12.5, weight: .bold))
                    .foregroundStyle(totalSelectedBytes > 0 ? CRT.phosphor : CRT.textDim)
                Text(L.t("REVERSIBLE VIA TRASH · NO SYSTEM-CACHE DESTRUCTION · NO FAKE RAM PURGE",
                         "REVERSIBEL ÜBER PAPIERKORB · KEINE BLINDE CACHE-ZERSTÖRUNG · KEIN FAKE-RAM-PURGE"))
                    .font(CRT.mono(9.5))
                    .foregroundStyle(CRT.textDim)
            }
            Spacer()
            Button(action: onCleanSelected) {
                Text(isCleaning
                     ? L.t("[ PURGING... ]", "[ REINIGE... ]")
                     : L.t("[ EXECUTE PURGE ]", "[ AUSGEWÄHLTE REINIGEN ]"))
            }
            .buttonStyle(HackerButtonStyle(tint: CRT.phosphor, filled: totalSelectedBytes > 0))
            .disabled(totalSelectedBytes == 0 || isCleaning || isScanning)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(CRT.panel)
        .overlay(alignment: .top) { Rectangle().fill(CRT.border).frame(height: 1) }
    }

    private func setCategorySelection(_ id: String, selected: Bool) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        for j in categories[idx].items.indices {
            categories[idx].items[j].selected = selected
        }
    }

    private func setItemSelection(catID: String, itemID: UUID, selected: Bool) {
        guard let ci = categories.firstIndex(where: { $0.id == catID }),
              let ii = categories[ci].items.firstIndex(where: { $0.id == itemID }) else { return }
        categories[ci].items[ii].selected = selected
    }
}
