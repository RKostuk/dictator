import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject var state: AppState
    @State private var step = 0

    var body: some View {
        VStack {
            Spacer(minLength: 24)
            VStack(spacing: 0) {
                Group {
                    switch step {
                    case 0: welcome
                    case 1: access
                    default: modeStep
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))

                HStack {
                    PageDotsView(current: step, total: 3)
                    Spacer()
                    footerButtons
                }
                .padding(.top, 26)
            }
            .padding(.horizontal, 40)
            .padding(.top, 30)
            .padding(.bottom, 26)
            .frame(width: 580)
            .glass(28, fill: 0.08)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: step)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 0) {
            MetersReader { RecordButtonView(phase: .idle, levels: $0.levels, size: 120) }
                .allowsHitTesting(false)
                .frame(height: 220)
            Text("Слово")
                .font(.system(size: 40, weight: .bold))
                .tracking(-0.8)
            Text(tr("Говоріть природно — текст з’явиться за мить.", "Speak naturally — the text appears in a moment."))
                .font(.system(size: 16))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 8)
            HStack(alignment: .top, spacing: 12) {
                feature(tr("Одна кнопка", "One button"), tr("Натисніть або утримуйте — і говоріть.", "Tap or hold, then speak."))
                feature(tr("Живий текст", "Live text"), tr("Слова з’являються, поки ви говорите.", "Words appear as you speak."))
                feature(tr("Приватно", "Private"), tr("Розпізнавання прямо на комп’ютері.", "Recognition right on your Mac."))
            }
            .padding(.top, 24)
        }
    }

    private var access: some View {
        VStack(spacing: 0) {
            Image(systemName: "mic")
                .font(.system(size: 28, weight: .regular))
                .frame(width: 72, height: 72)
                .background(Circle().fill(Color.white.opacity(0.13)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
            Text(tr("Дозвольте Слову вас почути", "Let Слово hear you"))
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 16)
            Text(tr("Ми слухаємо лише тоді, коли ви натискаєте кнопку або \(state.shortcut(.dictation).label). Мову розпізнає модель Parakeet прямо на комп’ютері — нічого не надсилається.", "We only listen while you press the button or \(state.shortcut(.dictation).label). The Parakeet model recognizes speech right on your Mac — nothing is sent anywhere."))
                .font(.system(size: 15))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(.top, 8)

            VStack(spacing: 0) {
                SettingsRow(symbol: "mic", title: tr("Мікрофон", "Microphone"), divider: true) {
                    if state.microphoneGranted {
                        doneMark
                    } else {
                        Button(tr("Дозволити", "Allow")) { state.requestMicrophone() }
                            .buttonStyle(GlassButtonStyle(compact: true))
                    }
                }
                SettingsRow(symbol: "keyboard", title: tr("Гарячі клавіші в інших програмах", "Shortcuts in other apps")) {
                    if state.accessibilityGranted {
                        doneMark
                    } else {
                        Button(tr("Дозволити", "Allow")) { state.requestAccessibility() }
                            .buttonStyle(GlassButtonStyle(compact: true))
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .padding(.top, 20)

            ModelCardView()
                .padding(.top, 10)

            Text(tr("Змінити доступ можна будь-коли в системних параметрах.", "You can change access anytime in System Settings."))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 12)
        }
    }

    private var modeStep: some View {
        VStack(spacing: 0) {
            Text(tr("Як вам зручніше записувати?", "How do you like to record?"))
                .font(.system(size: 26, weight: .bold))
            Text(tr("Змінити режим можна будь-коли в налаштуваннях.", "You can change the mode anytime in Settings."))
                .font(.system(size: 14))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 6)
            RecordButtonView(
                phase: state.mode == .tap ? .recording : .holding,
                levels: Array(repeating: 0.6, count: 36),
                size: 110
            )
            .allowsHitTesting(false)
            .frame(height: 220)
            Text(state.mode == .tap ? tr("Натиснути й говорити", "Tap and speak") : tr("Утримувати й говорити", "Hold and speak"))
                .font(.system(size: 17, weight: .semibold))
            Text(state.mode.caption(key: state.shortcut(.dictation).label))
                .font(.system(size: 14))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420, minHeight: 40)
                .padding(.top, 4)
            ModeSwitchView(mode: $state.mode)
                .frame(width: 320)
                .padding(.top, 14)
            HStack(spacing: 8) {
                Text(tr("Гаряча клавіша", "The shortcut"))
                ShortcutView(shortcut: state.shortcut(.dictation))
                Text(tr("працює в тому самому режимі", "works the same way"))
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondary)
            .padding(.top, 14)
        }
    }

    // MARK: Pieces

    @ViewBuilder private var footerButtons: some View {
        switch step {
        case 0:
            Button(tr("Почати", "Get started")) { step = 1 }
                .buttonStyle(PearlButtonStyle())
                .keyboardShortcut(.defaultAction)
        case 1:
            HStack(spacing: 8) {
                Button(tr("Не зараз", "Not now")) { step = 2 }
                    .buttonStyle(GlassButtonStyle())
                Button(tr("Далі", "Next")) {
                    if !state.microphoneGranted { state.requestMicrophone() }
                    if state.modelStatus == .notDownloaded { state.prepareModel() }
                    step = 2
                }
                .buttonStyle(PearlButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        default:
            Button(tr("Готово", "Done")) { state.onboarded = true }
                .buttonStyle(PearlButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }

    private var doneMark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Theme.coralText)
    }

    private func feature(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}
