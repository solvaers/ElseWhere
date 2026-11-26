import SwiftUI

struct PairingView: View {
    @EnvironmentObject private var controller: LocationController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var host = PairingHost()
    @State private var vpnUp = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer(minLength: 0)
                content
                Spacer(minLength: 0)
                if host.phase == .idle || host.phase == .advertising {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(24)
            .navigationTitle(L("Сопряжение"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Отмена"), systemImage: "xmark") { host.cancel(); dismiss() }
                }
            }
            .onAppear {
                host.onPaired = { data in controller.importPairing(data: data) }
                refreshVPN()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshVPN() }
            }
            .onDisappear { if host.phase != .done { host.cancel() } }
        }
        .presentationDetents([.medium, .large])
    }

    private var hint: String {
        vpnUp
            ? L("Нет ElseWhere в списке? Проверь, что ElseWhere разрешена локальная сеть: Настройки → Конфиденциальность и безопасность → Локальная сеть.")
            : L("Сначала включи LocalDevVPN: без него iPhone не увидит ElseWhere.")
    }

    private func refreshVPN() {
        vpnUp = VPNStatus.isLoopbackTunnelUp(deviceIP: controller.deviceIP)
    }

    @ViewBuilder
    private var content: some View {
        switch host.phase {
        case .idle:
            headline(icon: "link", title: L("Сопряжение с этим iPhone"),
                     text: L("ElseWhere покажется в Настройках как компьютер. Выбери его и введи код."))
            Button { host.start() } label: {
                Text(L("Начать")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .disabled(!vpnUp)

        case .advertising:
            headline(icon: "dot.radiowaves.left.and.right", title: L("Жду iPhone"),
                     text: String(format: L("Открой Настройки и выбери «%@»."), PairingHost.hostName))
            settingsButton

        case .waitingForCode(let pin):
            VStack(spacing: 6) {
                Text(verbatim: pin)
                    .font(.system(size: 52, weight: .bold, design: .rounded).monospacedDigit())
                    .textSelection(.enabled)
                Text(L("Код скопирован. Вставь его в Настройках."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            settingsButton

        case .done:
            headline(icon: "checkmark.seal.fill", title: L("Готово"),
                     text: L("Сопряжение сохранено в ElseWhere."), tint: .green)
            Button { dismiss() } label: {
                Text(L("Закрыть")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)

        case .failed(let message):
            headline(icon: "exclamationmark.triangle.fill", title: L("Не получилось"), text: message, tint: .orange)
            Button { host.start() } label: {
                Text(L("Попробовать снова")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
        }
    }

    private func headline(icon: String, title: String, text: String, tint: Color = .accentColor) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 72, height: 72)
                .glassEffect(.regular.tint(tint.opacity(0.15)), in: .circle)
            Text(title).font(.title3.bold())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var settingsButton: some View {
        Button {
            SystemLinks.openDeveloperMode()
        } label: {
            Label(L("Открыть Настройки"), systemImage: "gear").frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.extraLarge)
    }
}
