import SwiftUI
import VaultCore

/// «Выравнивание громкости» of music (web NormalizeMenu.tsx): Авто / По
/// альбому / По треку / Выкл, remembered on the device (`VolumeLeveling`).
/// A submenu of the song's «Ещё».
struct LevelingMenu: View {
    var player: AudioPlayer

    var body: some View {
        let mode = player.leveling
        Menu {
            Section(L10n.leveling) {
                ForEach(VolumeLeveling.allCases, id: \.self) { m in
                    Button {
                        player.setLeveling(m)
                    } label: {
                        if m == mode {
                            Label(L10n.levelingLabel(m), systemImage: "checkmark")
                        } else {
                            Text(L10n.levelingLabel(m))
                        }
                    }
                }
            }
        } label: {
            Text(L10n.leveling)
            Text(L10n.levelingLabel(mode))
            Image(systemName: "slider.horizontal.3")
        }
        .menuOrder(.fixed)
    }
}
