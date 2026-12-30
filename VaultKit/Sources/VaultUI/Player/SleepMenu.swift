import SwiftUI
import VaultCore

/// The trigger of «Таймер сна»: the moon, and the time left while it runs.
struct SleepLabel: View {
    var remaining: TimeInterval?
    var tone: MenuTone

    /// 760 → «12:40».
    static func text(_ seconds: TimeInterval) -> String { L10n.clock(seconds.rounded(.up)) }

    var body: some View {
        VStack(spacing: Tokens.Spacing.s0_5) {
            Image(systemName: tone == .player ? "moon.zzz.fill" : (remaining == nil ? "moon" : "moon.fill"))
                .font(tone == .player ? Tokens.Typography.buttonSmall : Tokens.Typography.button)
            if let remaining { Text(Self.text(remaining)).font(Tokens.Typography.small).monospacedDigit() }
        }
        .foregroundStyle(remaining != nil ? Tokens.Colors.accent : (tone == .player ? Tokens.Colors.onMedia2 : Tokens.Colors.label))
        .frame(minWidth: Tokens.Control.minHit, minHeight: Tokens.Control.minHit)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(remaining.map { L10n.sleepLeftAria(Self.text($0)) } ?? L10n.sleepTimer)
    }
}

/// «Таймер сна», in Apple Podcasts' order: the end of the chapter, 1 h …
/// 5 min, then «Выключить», with a check on the chosen one.
struct SleepMenu: View {
    var player: AudioPlayer

    var body: some View {
        let on = player.sleep != nil
        Menu {
            // its own view: the label ticks every second, the items do not
            SleepMenuItems(player: player)
        } label: {
            SleepLabel(remaining: on ? (player.sleepRemaining ?? 0) : nil, tone: .player)
        }
        // the same order wherever the menu opens (upwards it was reversed)
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// The items of «Таймер сна», re-built only when the timer changes. An inline
/// picker: the system keeps the titles in one column with the check before
/// the chosen one.
struct SleepMenuItems: View {
    var player: AudioPlayer

    var body: some View {
        Picker(L10n.sleepTimer, selection: Binding(get: { player.sleep?.option ?? .off }, set: { player.setSleep($0) })) {
            ForEach(SleepOption.all, id: \.self) { option in
                Text(L10n.sleepLabel(option)).tag(option)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}
