import SwiftUI

struct DeviceTab: View {
    @EnvironmentObject private var controller: LocationController
    @Environment(\.scenePhase) private var scenePhase
    @State private var showPairing = false
    @State private var showImportResult = false
    @State private var showLog = false
    @State private var vpnUp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetHeader(title: L("Устройство")) { EmptyView() }

                GlassCard {
                    InfoRow(icon: vpnUp ? "checkmark.shield.fill" : "shield.slash",
                        tint: vpnUp ? .green : .orange,
                        title: "LocalDevVPN",
                        value: vpnUp ? L("Включён") : L("Выключен"))
                    Divider()
                    InfoRow(icon: controller.hasPairing ? "link" : "link.badge.plus",
                        tint: controller.hasPairing ? .green : .orange,
                        title: L("Сопряжение"),
                        value: controller.hasPairing ? L("Есть") : L("Нет"))
                    Divider()
                    InfoRow(icon: "location.circle", tint: color(for: controller.phase),
                        title: L("Геопозиция"), value: controller.status)
                }
                .padding(.horizontal, 16)

                Group {
                    if controller.hasPairing {
                        Button { showPairing = true } label: {
                            Text(L("Создать сопряжение заново")).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button { showPairing = true } label: {
                            Text(L("Создать сопряжение")).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
                .controlSize(.extraLarge)
                .padding(.horizontal, 16)

                if !vpnUp {
                    Text(L("Включи LocalDevVPN перед сопряжением и подменой геопозиции."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 24)
                }

                if !controller.log.isEmpty {
                    DisclosureGroup(isExpanded: $showLog) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(controller.log, id: \.self) { line in
                                Text(verbatim: line)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        Text(L("Журнал")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 24)
                }

                Text(verbatim: "ElseWhere \(Self.version)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            controller.checkDocumentsFolder()
            refreshVPN()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshVPN() }
        }
        .sheet(isPresented: $showPairing, onDismiss: refreshVPN) {
            PairingView().environmentObject(controller)
        }
        .alert(controller.importMessage ?? "", isPresented: $showImportResult) {
            Button("OK", role: .cancel) {}
        }
        .onChange(of: controller.importMessage) { _, message in
            showImportResult = message != nil
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private func refreshVPN() {
        vpnUp = VPNStatus.isLoopbackTunnelUp(deviceIP: controller.deviceIP)
    }

    private func color(for phase: LocationController.Phase) -> Color {
        switch phase {
        case .idle: .secondary
        case .working: .yellow
        case .active: .green
        case .failed: .red
        }
    }
}

