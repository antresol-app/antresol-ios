import Foundation

/// The words inside the widgets, in the app's own interface language (the
/// gallery's and the settings' follow the system: Localizable.strings).
struct WidgetText {
    let english: Bool

    /// Dates and times as the app writes them (`L10n.locale`): the interface language's words with the
    /// device's region, calendar and 12/24-hour clock; the language's own region when the device has none.
    var locale: Locale {
        let language = english ? "en" : "ru", device = Locale.current
        if device.language.languageCode?.identifier == language { return device }
        var c = Locale.Components(locale: device)
        c.languageComponents.languageCode = Locale.LanguageCode(language)
        c.languageComponents.script = nil
        if c.languageComponents.region == nil { c.languageComponents.region = english ? "US" : "RU" }
        return Locale(components: c)
    }

    /// `language`: the app's ("ru" / "en"); without one the first of the device's languages that is Russian or
    /// English (as the app picks), English when neither is there.
    init(_ language: String?) {
        if let language, ["ru", "en"].contains(language) {
            english = language == "en"
            return
        }
        let first = Locale.preferredLanguages.lazy
            .compactMap { $0.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) }
            .first { $0 == "ru" || $0 == "en" }
        english = first != "ru"
    }

    private func t(_ ru: String, _ en: String) -> String { english ? en : ru }
    var continuing: String { t("Продолжить", "Continue") }
    var upcoming: String { t("Скоро выйдет", "Coming Soon") }
    var recent: String { t("Новинки", "New") }
    var tv: String { t("ТВ сейчас", "On TV Now") }
    var signedOut: String { t("Откройте Antresol и войдите", "Open Antresol and sign in") }
    var unreachable: String { t("Нет связи с сервером", "Server is out of reach") }
    var nothing: String { t("Пока пусто", "Nothing here yet") }

    func until(_ end: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        return t("до ", "until ") + end.formatted(style)
    }

    func episodes(_ season: Int, _ n: ClosedRange<Int>) -> String {
        let many = n.count > 1
        let list = many ? "\(n.lowerBound)–\(n.upperBound)" : "\(n.lowerBound)"
        return t("Сезон \(season) · \(many ? "серии" : "серия") \(list)", "S\(season) · \(many ? "episodes" : "episode") \(list)")
    }

    func day(_ d: Date, from now: Date) -> String {
        let c = Calendar.current
        let days = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: d)).day ?? 0
        if days == 0 { return t("Сегодня", "Today") }
        if days == 1 { return t("Завтра", "Tomorrow") }
        return d.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated).day().month(.abbreviated))
    }
}
