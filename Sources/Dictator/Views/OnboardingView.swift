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
            .surface(Radius.xl)
            .shadow(color: .black.opacity(0.35), radius: 25, y: 20)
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
                .font(.system(size: TextSize.hero, weight: .bold))
                .tracking(-0.8)
            Text(tr("Говоріть природно — текст з’явиться за мить.", "Speak naturally — the text appears in a moment."))
                .font(.system(size: TextSize.body))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 8)
            HStack(alignment: .top, spacing: 12) {
                feature("waveform", Theme.secondary, tr("Живий текст", "Live text"), tr("Слова з’являються, поки ви говорите.", "Words appear as you speak."))
                feature("person.2.fill", Theme.meeting, tr("Мітинги", "Meetings"), tr("Запис дзвінка, підсумок і задачі.", "Call recording, summary and tasks."))
                feature("lock", Theme.secondary, tr("Приватно", "Private"), tr("Розпізнавання прямо на цьому Mac.", "Recognition right on this Mac."))
            }
            .padding(.top, 24)
        }
    }

    private var access: some View {
        VStack(spacing: 0) {
            Image(systemName: "mic")
                .font(.system(size: 28, weight: .regular))
                .frame(width: 72, height: 72)
                .background(Circle().fill(Theme.surface3))
                .overlay(Circle().strokeBorder(Theme.line2, lineWidth: 1))
            Text(tr("Дозвольте Слову вас почути", "Let Слово hear you"))
                .font(.system(size: TextSize.title, weight: .bold))
                .padding(.top, 16)
            Text(tr("Ми слухаємо лише тоді, коли ви натискаєте кнопку або \(state.shortcut(.dictation).label). Мову розпізнає модель Parakeet прямо на комп’ютері — нічого не надсилається.", "We only listen while you press the button or \(state.shortcut(.dictation).label). The Parakeet model recognizes speech right on your Mac — nothing is sent anywhere."))
                .font(.system(size: TextSize.body))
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
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                SettingsRow(
                    symbol: "hand.raised", title: AppState.pastePermissionTitle,
                    subtitle: AppState.pastePermissionSubtitle
                ) {
                    if state.accessibilityGranted {
                        doneMark
                    } else {
                        Button(tr("Дозволити", "Allow")) { state.requestAccessibility() }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
            .surface(Radius.large)
            .padding(.top, 20)

            ModelCardView()
                .padding(.top, 10)

            Text(tr("Змінити доступ можна будь-коли в системних параметрах.", "You can change access anytime in System Settings."))
                .font(.system(size: TextSize.meta))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 12)
        }
    }

    private var modeStep: some View {
        VStack(spacing: 0) {
            Text(tr("Як вам зручніше записувати?", "How do you like to record?"))
                .font(.system(size: TextSize.title, weight: .bold))
            Text(tr("Змінити режим можна будь-коли в налаштуваннях.", "You can change the mode anytime in Settings."))
                .font(.system(size: TextSize.control))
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
                .font(.system(size: TextSize.reading, weight: .semibold))
            Text(state.mode.caption(key: state.shortcut(.dictation).label))
                .font(.system(size: TextSize.control))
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
            .font(.system(size: TextSize.control))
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
                    .buttonStyle(SecondaryButtonStyle())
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
            .foregroundStyle(Theme.ok)
    }

    private func feature(_ symbol: String, _ tint: Color, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.system(size: TextSize.control, weight: .semibold))
            }
            Text(text).font(.system(size: TextSize.meta)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .surface(Radius.large)
    }
}
