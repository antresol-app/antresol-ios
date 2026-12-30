import Foundation

/// «Смотреть вместе»: the player's capsule, the invitation, the banner, the captions. Names and titles
/// come in as arguments and the functions that put them in a sentence branch on `isEnglish`, so each language has its own word order.
public nonisolated extension L10n {
    static var togetherTitle: String { tr("Смотреть вместе") }
    static var togetherCapsule: String { tr("Смотрим вместе") }
    static var togetherMicOn: String { tr("Включить микрофон") }
    static var togetherMicOff: String { tr("Выключить микрофон") }
    static var togetherMicDenied: String { tr("Микрофон не разрешён") }
    static var togetherMicFailed: String { tr("Не удалось включить микрофон") }
    /// A tap on the microphone while the voice room is not there.
    static var togetherMicWhenConnected: String { tr("Микрофон включится, когда появится связь") }
    static var togetherMicDeniedHint: String {
        tr("Микрофон не разрешён, вас не слышно. Разрешите его для приложения в Настройках и нажмите на микрофон снова. Просмотр идёт как обычно.")
    }
    static var togetherReactions: String { tr("Реакции") }
    /// The capsule's sound button, and the card it opens: the film/voices balance.
    static var togetherSound: String { tr("Звук") }
    static var togetherBalance: String { tr("Баланс") }
    static var togetherBalanceSlider: String { tr("Баланс фильма и голосов") }
    static func togetherReaction(_ emoji: String) -> String { isEnglish ? "Reaction \(emoji)" : "Реакция \(emoji)" }
    static var togetherLeave: String { tr("Выйти") }
    static var togetherOffline: String { tr("Нет связи") }
    static func togetherWaiting(_ names: String) -> String { isEnglish ? "Waiting for \(names)…" : "Ждём: \(names)…" }
    /// The same words for one person or several (a profile's name has a gender the line does not know).
    static var togetherStartWithout: String { tr("Начать без них") }
    static var togetherReady: String { tr("на месте") }
    static var togetherLoading: String { tr("загружает") }
    static var togetherExpected: String { tr("ожидается") }
    static func togetherSpeaking(_ name: String) -> String { isEnglish ? "\(name) is speaking" : "\(name) говорит" }
    // Captions say what was done by «name: the action», so no verb has to agree with the profile's gender.
    static func togetherCaptionPause(_ name: String) -> String { isEnglish ? "\(name) paused" : "\(name): пауза" }
    static func togetherCaptionPlay(_ name: String) -> String { isEnglish ? "\(name) resumed" : "\(name): продолжение" }
    static func togetherCaptionSeek(_ name: String) -> String { isEnglish ? "\(name) is seeking" : "\(name): перемотка" }
    static func togetherCaptionNext(_ name: String) -> String { isEnglish ? "\(name) started the next episode" : "\(name): следующая серия" }
    static var togetherLeft: String { tr("Вы вышли из совместного просмотра") }
    static var togetherEnded: String { tr("Совместный просмотр завершён") }
    static var togetherCannotNext: String { tr("Дальше смотреть вместе нельзя") }
    static var togetherJoinFailed: String { tr("Не удалось присоединиться") }
    static var togetherLoadFailed: String { tr("Не удалось загрузить список") }
    static var togetherInviteNone: String { tr("Позвать") }
    static func togetherInvite(_ count: Int) -> String { isEnglish ? "Invite (\(count))" : "Позвать (\(count))" }
    static var togetherNobody: String { tr("Звать некого: в Семье этого сервера больше никого нет") }
    static var togetherInviteFailed: String { tr("Не удалось позвать") }
    static func togetherAsk(_ name: String) -> String { isEnglish ? "Invite \(name)" : "Позвать: \(name)" }
    static func togetherCannot(_ name: String, _ reason: String) -> String {
        isEnglish ? "Can’t invite “\(name)”: \(reason)" : "Позвать «\(name)» нельзя: \(reason)"
    }
    static var togetherNoReason: String { tr("нет доступа к этому тайтлу") }
    static func togetherFrom(_ place: String) -> String { isEnglish ? "from \(place)" : "с \(place)" }
    static func togetherBanner(_ name: String, _ title: String) -> String {
        isEnglish ? "\(name) invites you to watch “\(title)”" : "\(name) зовёт смотреть «\(title)»"
    }
    /// «Позже»: the banner's button, the same word as the lyrics'.
    static var togetherLater: String { lyricsLater }

}
