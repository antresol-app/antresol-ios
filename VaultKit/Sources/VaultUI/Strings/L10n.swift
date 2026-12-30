import Foundation
import VaultCore

/// Every Russian UI string of the app. The strings shared with the web were
/// copied from web/src before the server became public and are frozen since:
/// nothing more is copied from the web (its code is AGPL, the app is not; see
/// LICENSING.md), and the web may reword without the app following. New
/// strings are written for the app.
public nonisolated enum L10n {
    // MARK: shared with the web

    /// web/src/pages/ProfilePicker.tsx
    public static var whoIsWatching: String { tr("Кто смотрит?") }
    public static var password: String { tr("Пароль") }
    public static var enterPassword: String { tr("Введите пароль") }
    public static var signIn: String { tr("Войти") }
    public static var signInFailed: String { tr("Не удалось войти") }
    public static var back: String { tr("Назад") }
    public static var retry: String { tr("Повторить") }
    public static var profilesLoadFailed: String { tr("Не удалось загрузить профили") }
    public static var loadingProfiles: String { tr("Загрузка профилей") }
    /// VoiceOver suffix of a protected profile («Админ, с паролем»).
    public static var withPassword: String { tr(", с паролем") }
    /// web/src/app/routes.tsx (aria)
    public static var loading: String { tr("Загрузка") }
    /// web/src/components/ProfileMenu.tsx
    public static var switchProfile: String { tr("Сменить профиль") }
    /// web/src/api/client.ts (the start of GENERIC)
    public static var genericError: String { tr("Что-то пошло не так") }
    /// web/src/api/client.ts (OFFLINE)
    public static var offline: String { tr("Нет связи с сервером. Проверьте подключение и попробуйте ещё раз.") }
    /// web/src/state/session.ts (REMOTE_PASSWORDLESS); the server sends the same text.
    public static var remotePasswordless: String { tr("Для входа не из дома у профиля должен быть пароль. Попросите администратора задать его в разделе «Настройки → Сервер → Профили».") }

    // MARK: browse

    /// web/src/app/sections.ts
    public static var tabSearch: String { tr("Поиск") }
    public static var tabHome: String { tr("Главная") }
    public static var tabMovies: String { tr("Фильмы") }
    public static var tabSeries: String { tr("Сериалы") }
    public static var tabMusic: String { tr("Музыка") }
    public static var tabBooks: String { tr("Книги") }
    /// The films-and-series tab: the web's catalog name (Search.tsx «Где искать»).
    public static var tabVideo: String { tr("Кино") }
    /// web/src/components/Hero.tsx
    public static var heroEyebrow: String { tr("Новое в медиатеке") }
    public static var watch: String { tr("Смотреть") }
    public static var resume: String { tr("Продолжить") }
    public static var details: String { tr("Подробнее") }
    public static var kindMovie: String { tr("Фильм") }
    public static var kindSeries: String { tr("Сериал") }
    public static var kindSeason: String { tr("Сезон") }
    public static var kindEpisode: String { tr("Серия") }
    /// web/src/pages/Home.tsx
    public static var homeEmpty: String { tr("Медиатека пока пуста") }
    public static var homeEmptyOthers: String { tr("Фильмы и сериалы появятся здесь, когда их добавят на сервер.") }
    /// The web's hint for an admin, without its search part.
    public static var homeEmptyAdmin: String { tr("Положите фильмы и сериалы в папки медиатеки на сервере — они появятся здесь.") }
    public static var homeLoadFailed: String { tr("Не удалось загрузить Главную") }
    /// web/src/pages/Browse.tsx, Movies.tsx, Series.tsx
    public static var loadFailed: String { tr("Не удалось загрузить") }
    public static var loadMoreFailed: String { tr("Не удалось загрузить остальное") }
    public static var sortRecent: String { tr("Недавно добавленные") }
    /// The phone's short label (web Browse.tsx `short`).
    public static var sortRecentShort: String { tr("Новые") }
    public static var sortTitle: String { tr("По названию") }
    public static var sortYear: String { tr("По году") }
    public static var sortLabel: String { tr("Сортировка") }
    public static var moviesEmpty: String { tr("Фильмов пока нет") }
    public static var seriesEmpty: String { tr("Сериалов пока нет") }
    public static var gridEmptyHint: String { tr("Здесь появится то, что добавят на сервер.") }
    /// web/src/components/ActionBar.tsx
    static var resumeFromPrefix: String { tr("Продолжить с ") }
    static var remainingPrefix: String { tr("Осталось ") }
    public static var watchFromStart: String { tr("Смотреть с начала") }
    public static var wantToWatch: String { tr("Хочу посмотреть") }
    public static var markWatched: String { tr("Отметить как просмотренное") }
    public static var markUnwatched: String { tr("Отметить как непросмотренное") }
    public static var more: String { tr("Ещё") }
    public static var watchedAria: String { tr("Просмотрено") }
    public static var actionFailed: String { tr("Не получилось. Попробуйте ещё раз.") }
    public static var markFailed: String { tr("Не получилось отметить. Попробуйте ещё раз.") }
    /// web/src/pages/books/BookDetail.tsx (the overview toggle)
    public static var collapse: String { tr("Свернуть") }
    /// web/src/pages/ItemDetail.tsx
    public static var cast: String { tr("В ролях") }
    /// web/src/i18n/ru/browse.ts (item.similar, item.collection)
    public static var similar: String { tr("Похожие") }
    public static var collectionWord: String { tr("Коллекция") }
    public static var notFound: String { tr("Не найдено") }
    public static var itemNotFound: String { tr("Такого фильма или сериала нет в медиатеке.") }
    public static var toHome: String { tr("На Главную") }
    /// web/src/components/EpisodeList.tsx
    public static var specials: String { tr("Спецвыпуски") }
    public static var special: String { tr("Спецвыпуск") }
    public static var nextUp: String { tr("Далее") }
    public static var episodesAria: String { tr("Серии") }
    /// web/src/components/Card.tsx
    /// web/src/pages/Search.tsx
    public static var searchPrompt: String { tr("Фильмы, музыка и книги") }
    public static var searchNothing: String { tr("Ничего не найдено в медиатеке") }
    public static var searchNothingHint: String { tr("Проверьте написание или попробуйте название на другом языке.") }
    public static var searchScopeAll: String { tr("Всё") }
    public static var searchPromptMusic: String { tr("Артисты, альбомы и песни") }
    public static var searchPromptBooks: String { tr("Книги и аудиокниги") }
    public static var searchRecent: String { tr("Недавние запросы") }
    public static var searchRecentClear: String { tr("Очистить") }
    public static var searchBrowse: String { tr("Обзор") }
    public static var searchTop: String { tr("Лучшее совпадение") }
    public static var searchFailed: String { tr("Не удалось найти") }
    public static var sectionLibrary: String { tr("Фильмы и сериалы") }
    public static var sectionArtists: String { tr("Артисты") }
    public static var sectionAlbums: String { tr("Альбомы") }
    public static var sectionSongs: String { tr("Песни") }
    public static var sectionAudiobooks: String { tr("Аудиокниги") }
    public static var sectionComics: String { tr("Манга и комиксы") }
    /// web/src/components/ProfileMenu.tsx
    public static var roleAdmin: String { tr("Администратор") }
    public static var roleKid: String { tr("Детский профиль") }
    public static var roleProfile: String { tr("Профиль") }
    /// The saved state of an item («На этом устройстве»).
    public static var onThisDevice: String { tr("На этом устройстве") }
    /// The page of what this profile saved, and the profile menu's row for it: short enough for a large title at the largest text size.
    public static var downloadsTitle: String { tr("Загрузки") }
    static var profileAriaPrefix: String { tr("Профиль: ") }
    /// web/src/pages/music/TrackList.tsx, reader/ReaderChrome.tsx, pages/OfflineHome.tsx
    public static var play: String { tr("Воспроизвести") }
    public static var close: String { tr("Закрыть") }
    public static var save: String { tr("Сохранить") }
    public static var cancel: String { tr("Отменить") }
    /// web/src/pages/OfflineHome.tsx (the banner while the server is unreachable)
    public static var offlineBanner: String { tr("Нет связи с сервером — доступно сохранённое на этом устройстве") }

    // MARK: video player

    /// web/src/player/VideoPlayer.tsx
    public static var closePlayer: String { tr("Закрыть плеер") }
    public static var back10: String { tr("Назад на 10 секунд") }
    public static var forward10: String { tr("Вперёд на 10 секунд") }
    public static var pause: String { tr("Пауза") }
    /// web/src/i18n/ru/player.ts (player.volume): the volume slider.
    public static var volume: String { tr("Громкость") }
    public static var pictureInPicture: String { tr("Картинка в картинке") }
    public static var fullScreen: String { tr("Во весь экран") }
    public static var exitFullScreen: String { tr("Выйти из полноэкранного режима") }
    public static var playFailed: String { tr("Не удалось воспроизвести") }
    /// web/src/i18n/ru/player.ts (player.screen.*): a kid's «Экранное время».
    public static var screenTimeOverTitle: String { tr("Пора отдохнуть") }
    public static var screenTimeOverFallback: String { tr("Время на сегодня закончилось. Завтра можно снова!") }
    public static var upNext: String { tr("Следующая серия") }
    static var upNextPrefix: String { tr("Следующая серия · ") }
    public static var hide: String { tr("Скрыть") }
    static var partPrefix: String { tr("Часть ") }
    static var partOf: String { tr(" из ") }
    static var playerAriaPrefix: String { tr("Плеер: ") }
    /// web/src/i18n/ru/player.ts (player.skip.*)
    public static var skipRecap: String { tr("Пропустить пересказ") }
    public static var skipIntro: String { tr("Пропустить вступление") }
    public static var skipCredits: String { tr("Пропустить титры") }
    public static var watchCredits: String { tr("Смотреть титры") }
    public static var recapSkipped: String { tr("Пересказ пропущен") }
    public static var introSkipped: String { tr("Вступление пропущено") }
    public static var skipUndo: String { tr("Вернуть") }
    public static var autoSkip: String { tr("Пропускать сам") }
    public static var autoSkipRecap: String { tr("Пересказ") }
    public static var autoSkipIntro: String { tr("Вступление") }
    public static var autoSkipCredits: String { tr("Титры") }
    /// App-only: the VoiceOver hint of «Следующая серия» while it counts down.
    public static var nextStartsByItself: String { tr("Серия включится сама через несколько секунд") }
    /// web/src/player/Scrubber.tsx
    public static var position: String { tr("Позиция") }
    /// web/src/player/TrackMenu.tsx
    public static var tracks: String { tr("Аудио и субтитры") }
    public static var audioHeading: String { tr("Аудио") }
    public static var subtitlesHeading: String { tr("Субтитры") }
    /// The words a server badge starts with, in either of its languages
    /// (web ui/Badge.tsx): `BadgeLabel` draws an icon in their place.
    static let badgeAudioWords = ["Звук", "Аудио", "Audio"]
    static let badgeSubtitleWords = ["Субтитры", "Subtitles"]
    public static var subtitlesOff: String { tr("Выключены") }
    /// web/src/player/timeline.ts (track labels)
    public static var forcedOnly: String { tr("Только надписи") }
    /// An image subtitle track: it is burnt into the picture (the video is re-encoded).
    public static var burnedIn: String { tr("Вшиваются в видео") }
    static var trackPrefix: String { tr("Дорожка ") }
    static var subtitlesPrefix: String { tr("Субтитры ") }
    /// A cleaned voice-over (the server's voclean): its secondary line, and how VoiceOver reads it.
    public static var cleaned: String { tr("Очищено") }
    /// «Очищенный перевод»: the switch under the voice-overs.
    public static var cleanedToggle: String { tr("Очищенный перевод") }
    /// «Усиление диалогов»: the switch beside it, and its second line while the server prepares it.
    public static var dialogueToggle: String { tr("Усиление диалогов") }
    public static var dialoguePreparing: String { tr("Готовится") }
    static var cleanedAriaSuffix: String { tr(", очищено от оригинальной речи") }
    /// web/src/components/PlaybackPrefsSheet.tsx
    /// «Просмотр» (web «Мои настройки → Просмотр»): the sound and the channel order.
    /// web prefs.favoritesFirst
    public static var favoritesFirst: String { tr("Избранные каналы первыми") }
    public static var preferCleaned: String { tr("Выбирать очищенную озвучку") }
    public static var playbackPrefsLoadFailed: String { tr("Не удалось загрузить настройки") }
    public static var playbackPrefsSaveFailed: String { tr("Не удалось сохранить настройки") }
    public static var mono: String { tr("Моно") }
    public static var stereo: String { tr("Стерео") }
    static var channelsSuffix: String { tr(" кан.") }
    /// web/src/player/QualityMenu.tsx
    public static var quality: String { tr("Качество") }
    public static var qualityAuto: String { tr("Авто") }
    public static var qualityOriginal: String { tr("Оригинал") }
    public static var qualityPicking: String { tr("Подбирается само") }
    public static var qualityAsInFile: String { tr("Как в файле") }
    public static var qualityHomeAsInFile: String { tr("Дома — как в файле") }
    static var qualityAwayPrefix: String { tr("Вне дома — до ") }
    public static var qualityOriginalDetail: String { tr("Без перекодирования, если получится") }
    static var qualityAutoPrefix: String { tr("Авто · ") }
    // MARK: audio

    /// web/src/player/SleepMenu.tsx
    public static var sleepTimer: String { tr("Таймер сна") }
    public static var sleep5: String { tr("5 минут") }
    public static var sleep10: String { tr("10 минут") }
    public static var sleep15: String { tr("15 минут") }
    public static var sleep30: String { tr("30 минут") }
    public static var sleep45: String { tr("45 минут") }
    public static var sleep60: String { tr("1 час") }
    public static var sleepEndOfChapter: String { tr("До конца главы") }
    public static var sleepOff: String { tr("Выкл.") }
    /// web/src/player/NormalizeMenu.tsx
    public static var leveling: String { tr("Выравнивание громкости") }
    public static var levelingAuto: String { tr("Авто") }
    public static var levelingAlbum: String { tr("По альбому") }
    public static var levelingTrack: String { tr("По треку") }
    public static var levelingOff: String { tr("Выкл") }
    /// web/src/player/audio/engine.ts (SKIP_NOTICE, STOP_ERROR)
    public static var trackSkipped: String { tr("Не удалось воспроизвести трек — включаю следующий") }
    public static var musicStopped: String { tr("Не удалось воспроизвести музыку. Проверьте связь с сервером.") }
    public static var audiobookStopped: String { tr("Не удалось воспроизвести аудиокнигу. Проверьте связь с сервером.") }

    // MARK: music and audiobooks

    /// web/src/pages/music/MusicHome.tsx, Albums.tsx
    public static var allAlbums: String { tr("Все альбомы") }
    public static var playlists: String { tr("Плейлисты") }
    public static var musicEmpty: String { tr("Здесь появится ваша музыка") }
    public static var musicEmptyKid: String { tr("Попросите взрослого добавить музыку.") }
    public static var musicEmptyHint: String { tr("Положите альбомы в папку «Музыка» на сервере") }
    public static var musicLoadFailed: String { tr("Не удалось загрузить музыку") }
    public static var albumSortRecent: String { tr("Недавние") }
    public static var albumSortTitle: String { tr("Название") }
    public static var albumSortArtist: String { tr("Артист") }
    public static var albumSortYear: String { tr("Год") }
    /// web/src/pages/music/Album.tsx, Artist.tsx, Playlist.tsx
    public static var listen: String { tr("Слушать") }
    public static var shuffle: String { tr("Перемешать") }
    /// web/src/pages/music/MusicHome.tsx, GenreRow.tsx, shuffle.ts
    public static var shuffleAll: String { tr("Перемешать все") }
    public static var genres: String { tr("Жанры") }
    public static var shuffleFailed: String { tr("Не удалось перемешать песни. Проверьте связь с сервером.") }
    public static var albumOpenFailed: String { tr("Не удалось открыть альбом") }
    public static var albumNotFound: String { tr("Такого альбома нет в медиатеке.") }
    public static var artistOpenFailed: String { tr("Не удалось открыть артиста") }
    public static var artistNotFound: String { tr("Такого артиста нет в медиатеке.") }
    public static var popularSongs: String { tr("Популярные песни") }
    public static var appearsOn: String { tr("Встречается в") }
    public static var kindPlaylist: String { tr("Плейлист") }
    public static var playlistOpenFailed: String { tr("Не удалось открыть плейлист") }
    public static var playlistNotFound: String { tr("Такого плейлиста нет.") }
    public static var playlistEmpty: String { tr("В плейлисте пока нет песен") }
    /// web/src/pages/music/Artists.tsx, Songs.tsx, Playlists.tsx
    public static var artistsLoadFailed: String { tr("Не удалось загрузить артистов") }
    public static var artistsEmpty: String { tr("Артистов пока нет") }
    public static var artistsEmptyHint: String { tr("Они появятся, когда в папке «Музыка» будут альбомы") }
    public static var songsLoadFailed: String { tr("Не удалось загрузить песни") }
    public static var songsEmpty: String { tr("Песен пока нет") }
    public static var songsEmptyHint: String { tr("Положите альбомы в папку «Музыка» на сервере") }
    public static var playlistsLoadFailed: String { tr("Не удалось загрузить плейлисты") }
    public static var playlistsEmpty: String { tr("Плейлистов пока нет") }
    /// web/src/pages/music/SongMenu.tsx
    public static var playNext: String { tr("Воспроизвести следующим") }
    public static var addToQueue: String { tr("В конец очереди") }
    public static var addToPlaylistMenu: String { tr("Добавить в плейлист…") }
    /// The quick action atop «Сейчас играет»'s «…» (Apple Music).
    public static var toPlaylist: String { tr("В плейлист") }
    public static var goToArtist: String { tr("Перейти к артисту") }
    public static var goToAlbum: String { tr("Перейти к альбому") }
    /// web/src/pages/music/AddToPlaylistSheet.tsx
    public static var addToPlaylist: String { tr("Добавить в плейлист") }
    public static var newPlaylistMenu: String { tr("Новый плейлист…") }
    public static var newPlaylist: String { tr("Новый плейлист") }
    public static var playlistName: String { tr("Название") }
    public static var create: String { tr("Создать") }
    public static var addSongFailed: String { tr("Не удалось добавить песню") }
    public static var createPlaylistFailed: String { tr("Не удалось создать плейлист") }
    public static var enterPlaylistName: String { tr("Введите название плейлиста") }
    /// SongMenu.tsx: «Добавлено в «Дорога»».
    static var addedToPrefix: String { tr("Добавлено в «") }
    /// web/src/pages/music/TrackList.tsx (aria)
    static var nowPlayingPrefix: String { tr("Сейчас играет: ") }
    static var discPrefix: String { tr("Диск ") }
    static var playTrackPrefix: String { tr("Воспроизвести: ") }
    /// web/src/player/MiniPlayer.tsx, NowPlaying.tsx
    public static var nowPlaying: String { tr("Сейчас играет") }
    public static var playAction: String { tr("Играть") }
    public static var previousTrack: String { tr("Предыдущий трек") }
    public static var nextTrack: String { tr("Следующий трек") }
    public static var repeatOff: String { tr("Повтор: выкл") }
    public static var repeatAll: String { tr("Повтор: все") }
    public static var repeatOne: String { tr("Повтор: один трек") }
    public static var queue: String { tr("Очередь") }
    public static var previousChapter: String { tr("Предыдущая глава") }
    public static var nextChapter: String { tr("Следующая глава") }
    static var openPlayerSuffix: String { tr(". Открыть плеер") }
    static var secondsSuffix: String { tr(" с") }
    /// web/src/player/QueueList.tsx
    public static var remove: String { tr("Убрать") }
    public static var queueEmpty: String { tr("Очередь пуста") }
    static var turnOnSuffix: String { tr(". Включить") }
    /// web/src/player/SleepMenu.tsx, SpeedMenu.tsx (aria)
    static var sleepLeftPrefix: String { tr("Таймер сна: осталось ") }
    static var speedPrefix: String { tr("Скорость: ") }
    /// web/src/pages/books/AudiobookDetail.tsx
    public static var kindAudiobook: String { tr("Аудиокнига") }
    static var narratorPrefix: String { tr("Читает: ") }
    static var resumeLeftPrefix: String { tr("Продолжить · осталось ") }
    public static var startOver: String { tr("Начать сначала") }
    public static var wantToRead: String { tr("Хочу прочитать") }
    /// An audiobook's «Хочу прочитать» (the same list, the app's own words).
    public static var wantToListen: String { tr("Хочу послушать") }
    public static var descriptionHeading: String { tr("Описание") }
    public static var chapters: String { tr("Главы") }
    public static var chaptersAuto: String { tr("Созданы автоматически") }
    public static var transcript: String { tr("Расшифровка") }
    public static var transcriptFailed: String { tr("Не удалось загрузить расшифровку") }
    public static var moreSpeeds: String { tr("Смахните: другие скорости") }
    public static var continuePlaying: String { tr("Дальше играет") }
    public static var goToBook: String { tr("К странице книги") }
    public static var playFromStart: String { tr("Слушать с начала") }
    static var fromPrefix: String { tr("Из ") }
    static var chapterOfPrefix: String { tr("Глава ") }
    /// «Из «Deep Purple in Rock»»; in English without quotes (Apple Music).
    public static func fromAlbum(_ name: String) -> String { fromPrefix + (isEnglish ? name : quoted(name)) }
    /// «Глава 4 из 6».
    public static func chapterOf(_ n: Int, of count: Int) -> String { chapterOfPrefix + "\(n)" + partOf + "\(count)" }
    /// «осталось 15 мин».
    public static func timeLeft(_ text: String) -> String { isEnglish ? "\(text) left" : "осталось \(text)" }
    public static var audiobookOpenFailed: String { tr("Не удалось открыть аудиокнигу") }
    public static var bookNotFound: String { tr("Такой книги нет в медиатеке.") }
    public static var bookLoadFailed: String { tr("Не удалось загрузить книгу") }
    public static var listChangeFailed: String { tr("Не удалось изменить список") }
    static var chapterNowPrefix: String { tr("Сейчас: ") }
    static var chapterListenPrefix: String { tr("Слушать: ") }

    // MARK: book reader

    /// web/src/reader/ReaderChrome.tsx
    /// The «Аа» button and the theme swatches.
    public static var aa: String { tr("Аа") }
    public static var readFraction: String { tr("Прочитано") }
    public static var searchInBook: String { tr("Поиск по книге") }
    public static var wordOrPhrase: String { tr("Слово или фраза") }
    public static var find: String { tr("Найти") }
    public static var searching: String { tr("Ищем…") }
    static var nothingFoundPrefix: String { tr("Ничего не найдено по запросу «") }
    static var foundPrefix: String { tr("Найдено ") }
    public static var searchResults: String { tr("Результаты поиска") }
    public static var textSize: String { tr("Размер текста") }
    public static var smallerText: String { tr("Уменьшить текст") }
    public static var largerText: String { tr("Увеличить текст") }
    public static var themeHeading: String { tr("Тема") }
    public static var fontHeading: String { tr("Шрифт") }
    public static var marginsHeading: String { tr("Поля") }
    public static var columnsHeading: String { tr("Колонки") }
    public static var columnsAuto: String { tr("Авто") }
    public static var columnsOne: String { tr("Одна") }
    /// web/src/reader/prefs.ts
    public static var themeOriginal: String { tr("Оригинал") }
    public static var themePaper: String { tr("Бумага") }
    public static var themeNight: String { tr("Ночь") }
    public static var themeQuiet: String { tr("Тихая") }
    public static var themeBold: String { tr("Жирная") }
    public static var themeCalm: String { tr("Спокойная") }
    public static var themeFocus: String { tr("Фокус") }
    public static var fontSystem: String { tr("Системный") }
    public static var marginNarrow: String { tr("Узкие") }
    public static var marginNormal: String { tr("Обычные") }
    public static var marginWide: String { tr("Широкие") }
    /// web/src/reader/useReadingProgress.ts
    public static var positionNotSaved: String { tr("Позиция не сохранена — нет связи") }
    /// web/src/reader/EpubReader.tsx, Reader.tsx
    public static var openingBook: String { tr("Открываем книгу") }
    public static var bookOpenFailed: String { tr("Не удалось открыть книгу") }
    public static var bookBroken: String { tr("Файл повреждён или этот формат не поддерживается.") }
    public static var bookNotHere: String { tr("Эту книгу нельзя открыть в приложении") }

    // MARK: books screens, PDF and manga readers

    /// web/src/pages/books/BooksHome.tsx, BooksGrid.tsx
    public static var allBooks: String { tr("Все книги") }
    public static var booksEmpty: String { tr("Здесь появятся ваши книги") }
    public static var booksEmptyKid: String { tr("Попросите взрослого добавить книги.") }
    /// The app's own: the app cannot upload books, so the web's
    /// «Добавьте … со своего устройства» would not be true here.
    public static var booksEmptyHint: String { tr("Положите EPUB, FB2 или PDF в папку «Книги» на сервере или добавьте их через веб-версию.") }
    public static var booksLoadFailed: String { tr("Не удалось загрузить книги") }
    public static var bookSortAuthor: String { tr("Автор") }
    /// web/src/pages/books/BookDetail.tsx
    public static var read: String { tr("Читать") }
    static var resumePercentPrefix: String { tr("Продолжить · ") }
    public static var markRead: String { tr("Отметить как прочитанное") }
    public static var markUnread: String { tr("Отметить как непрочитанное") }
    public static var markBookFailed: String { tr("Не удалось отметить книгу") }
    static var seriesBookInfix: String { tr(" · книга ") }
    /// web/src/components/ActionBar.tsx formatSize
    public static var sizeUnits: [String] { [tr("Б"), tr("КБ"), tr("МБ"), tr("ГБ"), tr("ТБ")] }
    /// web/src/pages/books/ComicSeries.tsx
    static var continueVolumePrefix: String { tr("Продолжить · ") }
    public static var kindManga: String { tr("Манга") }
    public static var kindComic: String { tr("Комикс") }
    public static var volumes: String { tr("Тома") }
    public static var seriesOpenFailed: String { tr("Не удалось открыть серию") }
    public static var seriesNotFound: String { tr("Такой серии нет в медиатеке.") }
    public static var seriesLoadFailed: String { tr("Не удалось загрузить серию") }
    /// web/src/reader/ComicReader.tsx, comicText.ts
    public static var volumeOpenFailed: String { tr("Не удалось открыть том") }
    public static var volumeNoFile: String { tr("У тома нет файла.") }
    public static var volumeNoPages: String { tr("В томе нет страниц.") }
    public static var volumeGone: String { tr("Этот том недоступен") }
    public static var volumeGoneText: String { tr("Его убрали из медиатеки или скрыли для этого профиля.") }
    public static var openingVolume: String { tr("Открываем том") }
    public static var nextVolume: String { tr("Следующий том ›") }
    public static var comicView: String { tr("Вид") }
    public static var modeHeading: String { tr("Режим") }
    public static var modePaged: String { tr("Постранично") }
    public static var modeRibbon: String { tr("Лента") }
    public static var modeRibbonDetail: String { tr("Вертикальная прокрутка") }
    public static var directionHeading: String { tr("Направление") }
    public static var directionRtl: String { tr("Справа налево") }
    public static var directionLtr: String { tr("Слева направо") }
    public static var onScreenHeading: String { tr("На экране") }
    public static var onePage: String { tr("Одна страница") }
    public static var spread: String { tr("Разворот") }
    public static var spreadDetail: String { tr("Две страницы") }
    public static var pageSlider: String { tr("Страница") }
    static var pageFailedPrefix: String { tr("Не удалось открыть страницу ") }
    static var ribbonAriaSuffix: String { tr(", лента страниц") }
    static var pageAriaInfix: String { tr(", страница ") }
    /// web/src/reader/PdfReader.tsx
    public static var documentOpenFailed: String { tr("Не удалось открыть документ") }
    public static var pdfBroken: String { tr("Файл повреждён или защищён паролем.") }
    public static var openingDocument: String { tr("Открываем документ") }
    public static var zoomOut: String { tr("Уменьшить") }
    public static var zoomIn: String { tr("Увеличить") }
    public static var fitWidth: String { tr("По ширине") }
    static var pageOfInfix: String { tr(" из ") }

    /// timeline.ts LANGS: language code or English name → the name in the
    /// interface language. Computed on use: a stored table would keep the words
    /// of the language the app started in after a switch.
    public static var languageNames: [String: String] {
        [
            "ru": tr("Русский"), "rus": tr("Русский"),
            "en": tr("Английский"), "eng": tr("Английский"),
            "uk": tr("Украинский"), "ukr": tr("Украинский"),
            "de": tr("Немецкий"), "ger": tr("Немецкий"), "deu": tr("Немецкий"),
            "fr": tr("Французский"), "fre": tr("Французский"), "fra": tr("Французский"),
            "es": tr("Испанский"), "spa": tr("Испанский"),
            "it": tr("Итальянский"), "ita": tr("Итальянский"),
            "ja": tr("Японский"), "jpn": tr("Японский"),
            "zh": tr("Китайский"), "chi": tr("Китайский"), "zho": tr("Китайский"),
            "ko": tr("Корейский"), "kor": tr("Корейский"),
            "pl": tr("Польский"), "pol": tr("Польский"),
            "pt": tr("Португальский"), "por": tr("Португальский"),
            "tr": tr("Турецкий"), "tur": tr("Турецкий"),
            "be": tr("Белорусский"), "bel": tr("Белорусский"),
            "kk": tr("Казахский"), "kaz": tr("Казахский"),
            "he": tr("Иврит"), "heb": tr("Иврит"),
            "ar": tr("Арабский"), "ara": tr("Арабский"),
            "sv": tr("Шведский"), "swe": tr("Шведский"),
            "fi": tr("Финский"), "fin": tr("Финский"),
            "nl": tr("Нидерландский"), "dut": tr("Нидерландский"), "nld": tr("Нидерландский"),
            "cs": tr("Чешский"), "cze": tr("Чешский"), "ces": tr("Чешский"),
            "hi": tr("Хинди"), "hin": tr("Хинди"),
            "russian": tr("Русский"), "english": tr("Английский"), "ukrainian": tr("Украинский"), "german": tr("Немецкий"), "french": tr("Французский"),
            "spanish": tr("Испанский"), "italian": tr("Итальянский"), "japanese": tr("Японский"), "chinese": tr("Китайский"), "korean": tr("Корейский"),
            "русский": tr("Русский"), "английский": tr("Английский"), "украинский": tr("Украинский"),
        ]
    }

    // MARK: offline

    /// web/src/offline/OfflineMenu.tsx, OfflineShelf.tsx, store.ts
    static var savingPrefix: String { tr("Сохраняется… ") }
    public static var cancelSaving: String { tr("Отменить сохранение") }
    public static var removeFromDevice: String { tr("Удалить с устройства") }
    static var removeFromDevicePrefix: String { tr("Удалить с устройства: ") }
    public static var listenOffline: String { tr("Слушать без связи с сервером") }
    public static var readOffline: String { tr("Читать без связи с сервером") }
    public static var noSpaceOnDevice: String { tr("На устройстве не хватает места") }
    public static var saveFailed: String { tr("Не удалось сохранить на устройство") }
    /// web/src/pages/OfflineHome.tsx
    public static var nothingSaved: String { tr("Пока ничего не сохранено") }
    public static var openSavedFailed: String { tr("Не удалось открыть сохранённое. Удалите его с устройства и сохраните снова, когда сервер будет доступен.") }
    /// web/src/app/routes.tsx (the offline screen's title)
    public static var offlineTitle: String { tr("Нет связи с сервером") }
    /// Under «Нет связи с сервером» when nothing is saved (owner 14.12: one line).
    public static var offlineHint: String { tr("Проверьте, что сервер включён и вы в той же сети.") }
    /// web/src/components/DiskMeter.tsx
    public static var freeSpace: String { tr("Свободно") }
    /// web/src/pages/manage/Profiles.tsx and others
    public static var delete: String { tr("Удалить") }

    // MARK: formatted (built from the web's words)

    /// «Продолжить с 36:00» (ActionBar.tsx).
    public static func resumeFrom(_ clock: String) -> String { resumeFromPrefix + clock }
    /// «Осталось 1 ч 24 мин».
    public static func remaining(_ text: String) -> String { isEnglish ? text + " left" : remainingPrefix + text }
    /// «Смотреть С1, Э3» / «Продолжить С1, Э3».
    public static func playEpisode(resume: Bool, code: String) -> String { (resume ? L10n.resume : watch) + " " + code }
    /// «С1, Э4» (the TV app's «S1, E4»), or «Спецвыпуск 2» for season 0 (EpisodeList.tsx episodeCode).
    public static func episodeCode(season: Int, episode: Int) -> String {
        season == 0 ? "\(special) \(episode)" : (isEnglish ? "S\(season), E\(episode)" : "С\(season), Э\(episode)")
    }
    /// «Коллекция «Матрица»» / «The Matrix Collection» (web item.collection).
    public static func collection(_ name: String) -> String {
        isEnglish ? "\(name) \(collectionWord)" : "\(collectionWord) «\(name)»"
    }
    /// «Сезон 2», «Спецвыпуски».
    public static func seasonLabel(_ number: Int) -> String { number == 0 ? specials : "\(kindSeason) \(number)" }
    /// «Серия 3».
    public static func episodeNumber(_ n: Int) -> String { "\(kindEpisode) \(n)" }
    /// The episode tile's VoiceOver label: «Смотреть: серия 2, Пилот, просмотрено».
    public static func episodeAria(_ n: Int, title: String?, watched: Bool) -> String {
        (isEnglish ? "Play episode \(n)" : "Смотреть: серия \(n)") + (title.map { ", \($0)" } ?? "") + (watched ? tr(", просмотрено") : "")
    }
    /// A chapter list's length (Apple Podcasts): "2m", "2h 6m"; «2 мин», «2 ч 6 мин». At least a minute.
    public static func shortDuration(_ seconds: Double) -> String {
        let m = max(1, Int((seconds / 60).rounded()))
        let h = m / 60, r = m % 60
        if !isEnglish { return humanMinutes(Double(m)) }
        if h == 0 { return "\(r)m" }
        return r == 0 ? "\(h)h" : "\(h)h \(r)m"
    }
    /// «2 ч 46 мин», «45 мин», «2 ч» (timeline.ts humanMinutes); "" for 0.
    public static func humanMinutes(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        guard m > 0 else { return "" }
        let h = m / 60, r = m % 60
        if h == 0 { return isEnglish ? "\(r) min" : "\(r) мин" }
        if isEnglish { return r == 0 ? "\(h) hr" : "\(h) hr \(r) min" }
        return r == 0 ? "\(h) ч" : "\(h) ч \(r) мин"
    }
    public static func episodesCount(_ n: Int) -> String { count(n, ru: "серия", "серии", "серий", en: "episode", "episodes") }
    public static func seasonsCount(_ n: Int) -> String { count(n, ru: "сезон", "сезона", "сезонов", en: "season", "seasons") }
    /// The avatar button's VoiceOver label.
    public static func profileAria(_ name: String) -> String { profileAriaPrefix + name }
    /// «Часть 1 из 2» (VideoPlayer.tsx).
    /// «Часть 3»: a chapter the book gives no title.
    public static func partNumber(_ n: Int) -> String { partPrefix + "\(n)" }
    public static func partLabel(_ n: Int, of count: Int) -> String { partPrefix + "\(n)" + partOf + "\(count)" }
    /// «Следующая серия · С1, Э2».
    public static func upNextEyebrow(_ code: String) -> String { upNextPrefix + code }
    /// «Плеер: Fixture Two» (the player's VoiceOver region).
    public static func playerAria(_ title: String) -> String { playerAriaPrefix + title }
    /// «Дорожка 2», «Субтитры 2» (unnamed tracks, 1-based).
    public static func trackN(_ n: Int) -> String { trackPrefix + "\(n)" }
    public static func subtitlesN(_ n: Int) -> String { subtitlesPrefix + "\(n)" }
    /// «6 кан.»
    public static func channels(_ n: Int) -> String { "\(n)" + channelsSuffix }
    /// «LostFilm, очищено от оригинальной речи».
    public static func cleanedAria(_ name: String) -> String { name + cleanedAriaSuffix }
    /// «Вне дома — до 720p».
    public static func qualityAway(_ label: String) -> String { qualityAwayPrefix + label }
    /// «Авто · 720p».
    public static func qualityAutoApplied(_ label: String) -> String { qualityAutoPrefix + label }

    /// «12 песен» (Album.tsx count).
    public static func songsCount(_ n: Int) -> String { count(n, ru: "песня", "песни", "песен", en: "song", "songs") }
    /// «Диск 2» (TrackList.tsx).
    public static func disc(_ n: Int) -> String { discPrefix + "\(n)" }
    /// «2 альбома» (Artist.tsx).
    public static func albumsCount(_ n: Int) -> String { count(n, ru: "альбом", "альбома", "альбомов", en: "album", "albums") }
    /// «Продолжить · осталось 5 ч 12 мин».
    public static func resumeLeft(_ text: String) -> String { isEnglish ? "Resume · \(text) left" : resumeLeftPrefix + text }
    /// «Читает: Иван Литвинов».
    public static func narrator(_ name: String) -> String { narratorPrefix + name }
    /// «−15 с» / «+30 с» (the book skips, MiniPlayer.tsx aria).
    public static func skipBack(_ seconds: Int) -> String { "\u{2212}\(seconds)" + secondsSuffix }
    public static func skipForward(_ seconds: Int) -> String { "+\(seconds)" + secondsSuffix }
    /// «Сейчас играет: One» / «Воспроизвести: One» (a track row).
    public static func trackAria(_ title: String, current: Bool) -> String { (current ? nowPlayingPrefix : playTrackPrefix) + title }
    /// «One — Fixture Artist. Открыть плеер» (the mini player).
    public static func openPlayerAria(_ title: String, _ subtitle: String) -> String { title + " — " + subtitle + openPlayerSuffix }
    /// «One — Fixture Artist. Включить» (a queued song).
    public static func queuePlayAria(_ title: String, _ artist: String) -> String { title + " — " + artist + turnOnSuffix }
    /// «Таймер сна: осталось 12:40».
    public static func sleepLeftAria(_ clock: String) -> String { isEnglish ? "Sleep timer: \(clock) left" : sleepLeftPrefix + clock }
    /// «Скорость: 1,25×».
    public static func speedAria(_ rate: Double) -> String { speedPrefix + rateLabel(rate) }
    /// «Авто» / «По альбому» / «По треку» / «Выкл».
    public static func levelingLabel(_ mode: VolumeLeveling) -> String {
        switch mode {
        case .auto: levelingAuto
        case .album: levelingAlbum
        case .track: levelingTrack
        case .off: levelingOff
        }
    }
    /// «Выравнивание громкости: Авто».
    /// «Сейчас: Глава 2» / «Слушать: Глава 2» (a chapter row).
    public static func chapterAria(_ title: String, current: Bool) -> String { (current ? chapterNowPrefix : chapterListenPrefix) + title }
    /// «Повтор: выкл» / «Повтор: все» / «Повтор: один трек» (NowPlaying.tsx REPEAT_LABEL).
    public static func repeatLabel(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: repeatOff
        case .all: repeatAll
        case .one: repeatOne
        }
    }

    /// «Ничего не найдено по запросу «кот».» (ReaderChrome.tsx).
    public static func nothingFound(_ query: String) -> String { nothingFoundPrefix + query + closeQuote + "." }
    /// «Найдено 3 совпадения» (ReaderChrome.tsx foundLabel).
    public static func found(_ n: Int) -> String {
        foundPrefix + count(n, ru: "совпадение", "совпадения", "совпадений", en: "match", "matches")
    }
    /// «Оригинал», «Тихая», «Бумага», «Жирная», «Спокойная», «Фокус».
    public static func themeLabel(_ theme: ReaderPrefs.Theme) -> String {
        switch theme {
        case .original: themeOriginal
        case .quiet: themeQuiet
        case .paper: themePaper
        case .bold: themeBold
        case .calm: themeCalm
        case .focus: themeFocus
        case .night: themeNight
        }
    }
    /// «Узкий», «Обычный», «Широкий».
    public static func lineSpacingLabel(_ spacing: ReaderPrefs.LineSpacing) -> String {
        switch spacing {
        case .tight: lineTight
        case .normal: lineNormal
        case .loose: lineLoose
        }
    }
    /// «Системный», «Georgia», «Iowan Old Style».
    public static func fontLabel(_ font: ReaderPrefs.Font) -> String {
        switch font {
        case .system: fontSystem
        case .georgia: "Georgia"
        case .iowan: "Iowan Old Style"
        }
    }
    /// «Узкие», «Обычные», «Широкие».
    public static func marginLabel(_ margin: ReaderPrefs.Margin) -> String {
        switch margin {
        case .narrow: marginNarrow
        case .normal: marginNormal
        case .wide: marginWide
        }
    }
    /// «Авто», «Одна».
    public static func columnsLabel(_ columns: ReaderPrefs.Columns) -> String { columns == .auto ? columnsAuto : columnsOne }

    /// «1,25×» (SpeedMenu.tsx rateLabel: ru-RU, up to two decimals).
    public static func rateLabel(_ rate: Double) -> String {
        (Formatters.number(maxFraction: 2).string(from: NSNumber(value: rate)) ?? "\(rate)") + "×"
    }

    /// «15 мин», «1 ч», «До конца главы», «Выключить».
    public static func sleepLabel(_ option: SleepOption) -> String {
        switch option {
        case .minutes(5): sleep5
        case .minutes(10): sleep10
        case .minutes(15): sleep15
        case .minutes(30): sleep30
        case .minutes(45): sleep45
        case .minutes(60): sleep60
        case .minutes(let m): isEnglish ? "\(m) min" : "\(m) мин"
        case .endOfChapter: sleepEndOfChapter
        case .off: sleepOff
        }
    }

    /// «Продолжить · 34 %» (BookDetail.tsx; the app spaces the sign, see `percent`).
    public static func resumePercent(_ percent: Int) -> String { resumePercentPrefix + Self.percent(percent) }
    /// «34 %», «34%»: Russian typography puts a no-break space before the sign, English none.
    public static func percent(_ n: Int) -> String { isEnglish ? "\(n)%" : "\(n)\u{00A0}%" }
    /// «Классика · книга 2».
    public static func seriesBook(_ name: String, _ index: String) -> String { name + seriesBookInfix + index }
    /// «Продолжить: Том 3» (ComicSeries.tsx).
    public static func continueVolume(_ name: String) -> String { continueVolumePrefix + name }
    public static func volumesCount(_ n: Int) -> String { count(n, ru: "том", "тома", "томов", en: "volume", "volumes") }
    public static func pagesCount(_ n: Int) -> String { count(n, ru: "страница", "страницы", "страниц", en: "page", "pages") }
    /// «Страница 2 из 3» (PdfReader.tsx).
    public static func pageOf(_ page: Int, _ total: Int) -> String { pageSlider + " \(page)" + pageOfInfix + "\(total)" }
    /// «Страница 12» (a comic page's image).
    public static func pageAria(_ n: Int) -> String { pageSlider + " \(n)" }
    public static func pageFailed(_ n: Int) -> String { pageFailedPrefix + "\(n)" }
    /// «Манга · Том 1, страница 12 / 180».
    public static func comicStageAria(_ title: String, _ label: String) -> String { title + pageAriaInfix + label }
    public static func comicRibbonAria(_ title: String) -> String { title + ribbonAriaSuffix }

    /// «1,1 КБ», «1.1 KB». Decimal units, as the web, the TV app and the
    /// iPhone's own storage settings count: one file has one size everywhere.
    public static func fileSize(_ bytes: Int64) -> String {
        var v = Double(bytes)
        var u = 0
        while v >= 1000 && u < sizeUnits.count - 1 {
            v /= 1000
            u += 1
        }
        // the decimal mark of the interface language and the device's region
        let n = v >= 100 || u == 0 ? String(Int(v.rounded()))
            : Formatters.number(minFraction: 1, maxFraction: 1).string(from: NSNumber(value: v)) ?? String(format: "%.1f", v)
        return n + " " + sizeUnits[u]
    }

    // MARK: app only

    public static var serverAddress: String { tr("Адрес сервера") }
    public static var connect: String { tr("Подключиться") }
    public static var connectFailed: String { tr("Не удалось подключиться к серверу") }
    public static var otherServer: String { tr("Это другой сервер") }
    public static var addressAwayTitle: String { tr("Адрес вне дома") }
    /// What the «Адрес вне дома» row says while no second address is saved.
    public static var addressAwayNone: String { tr("Не задан") }
    /// Back to the address screen (the home server moved, or the wrong one was chosen).
    public static var changeServerAddress: String { tr("Изменить адрес сервера") }
    /// The layer area while the video plays on an AirPlay receiver.
    static var playingOnPrefix: String { tr("Воспроизводится на ") }
    static var setupInBrowserPrefix: String { tr("Сначала создайте администратора в браузере: ") }

    /// The server has no administrator yet: setup happens in the browser.
    public static func setupInBrowser(_ address: String) -> String { setupInBrowserPrefix + address }
    /// «Воспроизводится на Apple TV».
    public static func playingOn(_ route: String) -> String { playingOnPrefix + route }

    /// A book in a format the app does not open (DJVU).
    public static var formatNotSupported: String { tr("Формат не поддерживается в приложении") }

    /// «На это устройство» (app only: the server makes device copies of videos).
    /// Short, as the TV app's own download states: «Подготовка копии · 45 %».
    static var preparingPrefix: String { tr("Подготовка копии") }
    public static var downloadInterrupted: String { tr("Сохранение прервано") }
    /// The device-copy queue's answers (internal/api/device_copy_handlers.go).
    public static var serverNoSpace: String { tr("На сервере не хватает места для копии") }
    public static var tooManyCopies: String { tr("Слишком много копий в очереди. Дождитесь готовых.") }
    static var otherProfilesPrefix: String { tr("Другие профили: ") }
    /// With a non-breaking hyphen: «Wi-» / «Fi» on two lines at a large text size read as two words.
    public static var wifiOnly: String { tr("Сохранять только по Wi\u{2011}Fi") }

    /// Whole-season downloads and «Следующие серии автоматически» (app only).
    static var downloadSeasonPrefix: String { tr("Скачать сезон ") }
    public static var downloadSpecials: String { tr("Скачать спецвыпуски") }
    public static var seasonOnDevice: String { tr("Сезон на устройстве") }
    public static var cancelSeasonDownload: String { tr("Отменить загрузку сезона") }
    public static var removeSeasonFromDevice: String { tr("Удалить сезон с устройства") }
    static var savedOfPrefix: String { tr("Сохранено ") }
    public static var queuedForDownload: String { tr("В очереди") }
    public static var smartDownloads: String { tr("Следующие серии автоматически") }
    public static var cancelAllDownloads: String { tr("Отменить все загрузки") }
    public static var keepOnDevice: String { tr("Оставить") }
    public static var dontKeepOnDevice: String { tr("Не оставлять") }
    /// VoiceOver: the pin of a kept episode.
    public static var keptOnDevice: String { tr("Оставлено на устройстве") }
    static var seasonTooBigPrefix: String { tr("Сезон не поместится: нужно около ") }
    static var seasonTooBigFree: String { tr(", свободно ") }
    public static var seasonLoadFailed: String { tr("Не удалось подготовить сезон") }
    static let seasonSeparator = ", "

    /// «Загрузки»: «Изменить», the selection and its delete (app only).
    public static var edit: String { tr("Изменить") }
    public static var selectAll: String { tr("Выбрать все") }
    public static var deselectAll: String { tr("Снять выбор") }
    static var deleteDownload: String { tr("Удалить загрузку") }
    static var deleteCountPrefix: String { tr("Удалить ") }

    /// «Удалить загрузку», «Удалить 3 загрузки»: what a delete is about to do.
    public static func deleteDownloads(_ n: Int) -> String {
        n == 1 ? deleteDownload : deleteCountPrefix + count(n, ru: "загрузку", "загрузки", "загрузок", en: "Download", "Downloads")
    }

    /// The episode guide of a series page (app only): every aired episode,
    /// in the library or not, and the ones still to air.
    public static var inLibrary: String { tr("В медиатеке") }
    public static var notInLibrary: String { tr("Нет в медиатеке") }
    /// An aired episode the profile has not watched (the guide's `new`).
    public static var newEpisode: String { tr("Новое") }
    static var airsPrefix: String { tr("Выйдет ") }

    /// The series page's «Вид» of an anime TMDB lists as one long season: its episodes by the
    /// anime's own seasons or by TMDB's (the same word as the comic reader's «Вид»).
    public static var episodeView: String { comicView }
    public static var viewReleased: String { tr("Как в релизах") }
    public static var viewTMDB: String { tr("Как в TMDB") }
    private static var onTMDBSuffix: String { tr(" в TMDB") }
    /// «Сезон 2 в TMDB»: what lies outside an anime's own seasons, under TMDB's season 2.
    public static func seasonOnTMDB(_ n: Int) -> String { seasonLabel(n) + onTMDBSuffix }

    /// «Выйдет 20 ноября» / "Airs November 20".
    public static func airs(_ date: Date) -> String {
        airsPrefix + Formatters.date(template: "dMMMM").string(from: date)
    }

    /// VoiceOver of an episode that does not play: «Серия 5, Пилот, Нет в медиатеке».
    public static func episodeAbsentAria(_ n: Int, title: String?, mark: String) -> String {
        episodeNumber(n) + (title.map { ", \($0)" } ?? "") + ", " + mark
    }

    /// «Скачать сезон 2» / «Скачать спецвыпуски».
    public static func downloadSeason(_ number: Int) -> String { number == 0 ? downloadSpecials : downloadSeasonPrefix + "\(number)" }
    /// «Сохранено 3 из 10».
    public static func savedOf(_ done: Int, _ total: Int) -> String { savedOfPrefix + "\(done)" + partOf + "\(total)" }
    /// «Сезон не поместится: нужно около 12 ГБ, свободно 8 ГБ».
    public static func seasonTooBig(need: Int64, free: Int64) -> String {
        isEnglish
            ? "The season won’t fit: it needs about \(fileSize(need)), \(fileSize(free)) free"
            : seasonTooBigPrefix + fileSize(need) + seasonTooBigFree + fileSize(free)
    }
    /// VoiceOver: «Отменить загрузку сезона: Сериал, Сезон 2».
    public static func cancelSeasonAria(series: String, season: Int) -> String {
        cancelSeasonDownload + ": " + series + seasonSeparator + seasonLabel(season)
    }
    /// A season group's heading for VoiceOver: «Сериал, Сезон 2, Сохранено 3 из 10».
    public static func seasonGroupAria(series: String, season: Int, done: Int, total: Int) -> String {
        series + seasonSeparator + seasonLabel(season) + seasonSeparator + savedOf(done, total)
    }

    /// «Сохраняется… 42 %».
    public static func saving(_ percent: Int) -> String { savingPrefix + Self.percent(percent) }
    /// «Подготовка копии · 42 %»; «Подготовка копии» while the server has said no progress yet.
    public static func preparingCopy(_ percent: Int) -> String { percent > 0 ? preparingPrefix + " · " + Self.percent(percent) : preparingPrefix }
    /// «Другие профили: 700 МБ».
    public static func otherProfiles(_ size: String) -> String { otherProfilesPrefix + size }
    /// The song menu's star and «Избранное» (the web says «Нравится»; the app
    /// names the list the songs go to).
    public static var addToFavorites: String { tr("В избранное") }
    public static var removeFromFavorites: String { tr("Убрать из избранного") }
    public static var favorites: String { tr("Избранное") }
    public static var favoritesEmpty: String { tr("Здесь появятся избранные песни") }
    public static var favoritesFailed: String { tr("Не удалось изменить «Избранное». Проверьте связь с сервером.") }
    /// The video player's speaker: it opens and closes the system volume
    /// slider beside it.
    public static var showVolume: String { tr("Показать громкость") }
    public static var hideVolume: String { tr("Скрыть громкость") }
    /// Saving for use without the server, everywhere in the app: the action
    /// is «Сохранить на устройство», the saved state and the list «На этом
    /// устройстве», the size «Сохранено» (the web says «Сохранить офлайн»,
    /// «На это устройство»: browser words).
    public static var saveToDevice: String { tr("Сохранить на устройство") }
    public static var savedOnDevice: String { onThisDevice }
    public static var savedSize: String { tr("Сохранено") }
    /// The web's words without the typed › (the button draws a symbol).
    public static var nextVolumeTitle: String { String(nextVolume.dropLast(2)) }

    /// The reader's shell (Apple Books style): «✕», the menu and its items.
    public static var readerMenu: String { tr("Меню") }
    public static var showMenu: String { tr("Показать меню") }
    public static var contents: String { tr("Содержание") }
    public static var searchInBookMenu: String { tr("Поиск в книге") }
    public static var searchInDocument: String { tr("Поиск в документе") }
    public static var themesAndSettings: String { tr("Темы и настройки") }
    public static var addBookmark: String { tr("Добавить закладку") }
    public static var removeBookmark: String { tr("Убрать закладку") }
    public static var bookmarks: String { tr("Закладки") }
    public static var bookmarkOnPage: String { tr("Страница в закладках") }
    public static var noBookmarks: String { tr("Закладок пока нет") }
    public static var noBookmarksHint: String { tr("Добавьте закладку в меню чтения — она появится здесь.") }
    public static var noContents: String { tr("В книге нет содержания") }
    /// Highlights and notes (web reader/Annotations.tsx, player/AudiobookBookmarks.tsx).
    public static var highlightsTab: String { tr("Выделения") }
    public static var noteTitle: String { tr("Заметка") }
    public static var yourNote: String { tr("Ваша заметка") }
    public static var editNote: String { tr("Изменить заметку") }
    public static var removeHighlight: String { tr("Убрать выделение") }
    public static var noHighlights: String { tr("Выделений пока нет. Выделите текст в книге.") }
    public static var highlightPrefix: String { tr("Выделить: ") }
    public static var colorYellow: String { tr("жёлтый") }
    public static var colorGreen: String { tr("зелёный") }
    public static var colorBlue: String { tr("синий") }
    public static var colorPink: String { tr("розовый") }
    public static var highlightColor: String { tr("Цвет") }
    public static var bookmarkAtPrefix: String { tr("Закладка на ") }
    public static var bookmarkNote: String { tr("Заметка (необязательно)") }
    public static var selectedText: String { tr("Выделенный текст") }
    public static var annotationNotSaved: String { tr("Не удалось сохранить заметку") }
    public static func colorName(_ c: Annotation.Color) -> String {
        switch c {
        case .yellow: colorYellow
        case .green: colorGreen
        case .blue: colorBlue
        case .pink: colorPink
        }
    }
    public static func highlightAs(_ c: Annotation.Color) -> String { highlightPrefix + colorName(c) }
    public static func bookmarkAt(_ clock: String) -> String { isEnglish ? "Bookmark at " + clock : bookmarkAtPrefix + clock }
    public static var readingPosition: String { tr("Позиция в книге") }
    public static var customize: String { tr("Настроить") }
    public static var lineSpacingHeading: String { tr("Межстрочный интервал") }
    public static var lineTight: String { tr("Узкий") }
    public static var lineNormal: String { tr("Обычный") }
    public static var lineLoose: String { tr("Широкий") }
    public static var boldText: String { tr("Жирный текст") }
    public static var justifyText: String { tr("Выравнивание по ширине") }

    /// «12 из 340» (the reader's page indicator).
    public static func pageCount(_ page: Int, _ total: Int) -> String { "\(page)" + pageOfInfix + "\(total)" }
    public static var lastPageInChapter: String { tr("Последняя страница главы") }
    /// «Осталось 5 страниц в главе» / "5 pages left in chapter" (Books' line
    /// under the page); «Последняя страница главы» on its last page.
    public static func chapterPagesLeft(_ n: Int) -> String {
        if n <= 0 { return lastPageInChapter }
        if isEnglish { return "\(n) " + (n == 1 ? "page" : "pages") + " left in chapter" }
        let verb = RuPlural.form(n, "Осталась", "Осталось", "Осталось")
        return verb + " " + count(n, ru: "страница", "страницы", "страниц", en: "page", "pages") + " в главе"
    }

    /// «Осталось 5 минут — скоро пора отдохнуть» (web player.screen.warn):
    /// the toast five minutes before a kid's screen time ends.
    public static func screenTimeWarning(_ n: Int) -> String {
        if isEnglish { return "\(n) " + (n == 1 ? "minute" : "minutes") + " left. Time to finish up soon" }
        return RuPlural.form(n, "Осталась", "Осталось", "Осталось") + " " + count(n, ru: "минута", "минуты", "минут", en: "minute", "minutes")
            + " — скоро пора отдохнуть"
    }

    /// «Добавлено в «Дорога»» (SongMenu.tsx toast).
    public static func addedTo(_ playlist: String) -> String { addedToPrefix + playlist + closeQuote }
    /// «Удалить с устройства: Fixture Album» (OfflineShelf.tsx aria).
    public static func removeFromDeviceAria(_ title: String) -> String { removeFromDevicePrefix + title }
    /// VoiceOver of a save's ⓧ in the downloads popover: «Отменить сохранение: Серия 2».
    public static func cancelSavingAria(_ title: String) -> String { cancelSaving + ": " + title }

    // App Store readiness

    /// The address screen: what the app is and what it needs (a server of one's own).
    public static var serverIntro: String { tr("\(Brand.name) — плеер для вашей домашней медиатеки. Введите адрес своего сервера \(Brand.name): в домашней сети или в интернете.") }
    public static var howToSetUpServer: String { tr("Как установить сервер") }
    /// Above «Как установить сервер» on the address screen.
    public static var noServerYet: String { tr("Ещё нет своего сервера?") }
    /// The address field's placeholder: an example, not a default.
    public static var addressPlaceholder: String { tr("192.168.1.10:8420") }
    public static var privacyPolicy: String { tr("Политика конфиденциальности") }
    public static var about: String { tr("О приложении") }
    /// The profile menu's «Настройки»: «Просмотр», «Язык интерфейса», «Адрес вне дома», «О приложении» in one sheet.
    public static var settings: String { tr("Настройки") }
    public static var aboutVault: String { tr("О приложении \(Brand.name)") }
    public static var vaultHelp: String { tr("Справка \(Brand.name)") }
    public static var aboutTagline: String { tr("Плеер для вашей домашней медиатеки: фильмы, сериалы, музыка, книги, комиксы и аудиокниги с вашего собственного сервера \(Brand.name).") }
    public static var aboutPrivacy: String { tr("Приложение ничего не собирает и не отслеживает. Оно обращается только к серверу, адрес которого вы ввели, и загружает обложки с сайтов, указанных ниже. Трейлер фильма может идти во встроенном плеере YouTube: тогда YouTube (Google) видит IP-адрес устройства и действует его собственная политика конфиденциальности. Вход хранится в связке ключей устройства.") }
    static var versionPrefix: String { tr("Версия ") }
    public static var attributionsHeading: String { tr("Данные и обложки") }
    public static var tmdbAttribution: String { tr("Описания, постеры и кадры фильмов и сериалов — The Movie Database (TMDB).") }
    public static var musicAttribution: String { tr("Сведения о музыке — MusicBrainz, обложки альбомов — Cover Art Archive.") }
    public static var booksAttribution: String { tr("Обложки книг — Open Library (Internet Archive).") }
    public static var licensesHeading: String { tr("Открытые библиотеки") }
    /// The away address is plain http on a host outside the home network.
    public static var insecureAddress: String { tr("Без https пароль передаётся незашифрованным.") }
    /// The hint for a book the app cannot open (the web's sends you to the book's page).
    public static var bookNotHereHint: String { tr("Формат файла этой книги не поддерживается.") }

    /// «Версия 1.0.0 (12)».
    public static func version(_ v: String) -> String { versionPrefix + v }

    /// web/src/player/LyricsView.tsx
    public static var lyrics: String { tr("Текст песни") }
    public static var noLyrics: String { tr("Текста нет") }
    public static var lyricsFailed: String { tr("Не удалось загрузить текст") }
    /// «Раньше» / «Позже» under synced lyrics (LyricsView.tsx OffsetControl)
    public static var lyricsEarlier: String { tr("Раньше") }
    public static var lyricsLater: String { tr("Позже") }
    public static var lyricsOffsetGroup: String { tr("Синхронизация текста") }
    public static var lyricsOffsetReset: String { tr("Сбросить сдвиг текста") }
    static var lyricsOffsetPrefix: String { tr("Текст: ") }
    static var lyricsEarlierPrefix: String { tr("Текст раньше на ") }
    static var lyricsLaterPrefix: String { tr("Текст позже на ") }

    /// web/src/player/TrackMenu.tsx: «Субтитры раньше / позже» under the
    /// subtitles («Раньше» / «Позже» are the lyrics' words).
    public static var subtitleOffset: String { tr("Субтитры раньше / позже") }
    static var subtitleOffsetPrefix: String { tr("Сдвиг: ") }
    public static var subtitleOffsetNone: String { tr("Без сдвига") }
    public static var subtitleOffsetReset: String { tr("Сбросить сдвиг") }
    static var subtitlesEarlierPrefix: String { tr("Субтитры раньше на ") }
    static var subtitlesLaterPrefix: String { tr("Субтитры позже на ") }

    /// «Аудио · Русский»: the audio menu's section of one language.
    public static func audioLanguageHeading(_ language: String) -> String { audioHeading + " · " + language }

    /// «Субтитры раньше / позже · Сдвиг: +0,50 с» (the menu section's heading).
    public static func subtitleOffsetHeading(_ ms: Int) -> String { subtitleOffset + " · " + subtitleOffsetValue(ms) }
    /// «Сдвиг: +0,50 с» / «Без сдвига» (also announced after a press).
    public static func subtitleOffsetValue(_ ms: Int) -> String {
        ms == 0 ? subtitleOffsetNone : subtitleOffsetPrefix + offsetSeconds(ms) + secondsSuffix
    }
    /// «Субтитры раньше на 0,25 с» / "Subtitles 0.25 s earlier" (VoiceOver).
    public static func subtitlesEarlierAria(_ ms: Int) -> String {
        let n = offsetSeconds(abs(ms)).replacingOccurrences(of: "+", with: "")
        return isEnglish ? "Subtitles \(n) s earlier" : subtitlesEarlierPrefix + n + secondsSuffix
    }
    /// «Субтитры позже на 0,25 с» / "Subtitles 0.25 s later" (VoiceOver).
    public static func subtitlesLaterAria(_ ms: Int) -> String {
        let n = offsetSeconds(abs(ms)).replacingOccurrences(of: "+", with: "")
        return isEnglish ? "Subtitles \(n) s later" : subtitlesLaterPrefix + n + secondsSuffix
    }

    /// «+0,50» / "-1.25" (lrc.ts offsetSeconds): seconds, two decimals, a
    /// sign unless zero.
    public static func offsetSeconds(_ ms: Int) -> String {
        let text = Formatters.number(minFraction: 2, maxFraction: 2, signed: true)
            .string(from: NSNumber(value: Double(ms) / 1000)) ?? "\(Double(ms) / 1000)"
        return ms == 0 ? String(text.dropFirst()) : text
    }
    /// «Текст: +0,50 с».
    public static func lyricsOffsetValue(_ ms: Int) -> String { lyricsOffsetPrefix + offsetSeconds(ms) + secondsSuffix }
    /// «Текст раньше на 0,25 с» / "Lyrics 0.25 s earlier" (VoiceOver).
    public static func lyricsEarlierAria(_ ms: Int) -> String {
        let n = offsetSeconds(abs(ms)).replacingOccurrences(of: "+", with: "")
        return isEnglish ? "Lyrics \(n) s earlier" : lyricsEarlierPrefix + n + secondsSuffix
    }
    /// «Текст позже на 0,25 с» / "Lyrics 0.25 s later" (VoiceOver).
    public static func lyricsLaterAria(_ ms: Int) -> String {
        let n = offsetSeconds(abs(ms)).replacingOccurrences(of: "+", with: "")
        return isEnglish ? "Lyrics \(n) s later" : lyricsLaterPrefix + n + secondsSuffix
    }

    // MARK: queue and playlist editing (the app's own)

    public static var history: String { tr("История") }
    public static var clearQueue: String { tr("Очистить") }
    public static var editPlaylist: String { tr("Изменить") }
    public static var renamePlaylist: String { tr("Переименовать") }
    public static var deletePlaylist: String { tr("Удалить плейлист") }
    public static var deletePlaylistAsk: String { tr("Песни останутся в медиатеке.") }
    public static var removeFromPlaylist: String { tr("Убрать из плейлиста") }
    public static var editPlaylistFailed: String { tr("Не удалось изменить плейлист") }
    public static var deletePlaylistFailed: String { tr("Не удалось удалить плейлист") }
    public static var done: String { tr("Готово") }
    public static var moveUp: String { tr("Выше") }
    public static var moveDown: String { tr("Ниже") }

    // MARK: «ТВ», live channels (the app's own)

    public static var tabTV: String { tr("ТВ") }
    /// «Язык интерфейса»: follow the profile, or a language in its own name.
    public static var uiLanguageProfile: String { tr("Автоматически") }
    public static let languageRussianNative = "\u{0420}\u{0443}\u{0441}\u{0441}\u{043A}\u{0438}\u{0439}"
    public static let languageEnglishNative = "English"
    /// The filter of every channel.
    public static var tvAllSections: String { tr("Все каналы") }
    public static var tvFilters: String { tr("Фильтры каналов") }
    /// The category of channels in none (an older server's playlist without groups).
    public static var tvNoCategory: String { tr("Без категории") }
    public static var tvLive: String { tr("Прямой эфир") }
    public static var tvStarting: String { tr("Канал запускается…") }
    public static var tvFailed: String { tr("Канал не показывается") }
    public static var tvNextChannel: String { tr("Следующий канал") }
    public static var tvPreviousChannel: String { tr("Предыдущий канал") }
    public static var tvEmpty: String { tr("Каналов пока нет") }
    public static var tvEmptyHint: String { tr("Каналы появятся сами, когда в медиатеке наберётся хотя бы шесть фильмов одного жанра или сериал от восьми серий.") }
    public static var tvEmptyKid: String { tr("Попросите взрослого добавить каналы.") }
    public static var tvLoadFailed: String { tr("Не удалось загрузить каналы") }
    /// A channel with nothing on air.
    public static var tvNothing: String { tr("Сейчас ничего") }
    static var tvNextWord: String { tr("Далее ") }
    static var tvUntilWord: String { tr("до ") }
    /// «Каналы | Телегид».
    public static var tvChannels: String { tr("Каналы") }
    public static var tvGuideGrid: String { tr("Телегид") }
    /// The row's note and VoiceOver: the profile's last channel.
    public static var tvLastChannel: String { tr("Последний") }
    public static var tvFavorite: String { tr("В избранном") }
    public static var tvAddFavorite: String { tr("Добавить в избранное") }
    public static var tvRemoveFavorite: String { tr("Удалить из избранного") }
    public static var tvFavoriteFailed: String { tr("Не удалось изменить избранное") }
    public static var tvNoFavorites: String { tr("Нет избранных каналов") }
    public static var tvNoFavoritesHint: String { tr("Смахните канал влево или нажмите на него и удерживайте, чтобы добавить его в избранное.") }
    public static var tvNow: String { tr("Сейчас") }
    public static var tvOnAir: String { tr("В эфире") }
    public static var tvAudioAndSubtitles: String { tracks }
    public static var tvTracksUnknown: String { tr("Дорожки этой передачи пока неизвестны") }
    public static var tvChannelList: String { tr("Список каналов") }
    public static var tvWatchChannel: String { tr("Смотреть канал") }
    /// An external channel none of whose sources plays.
    public static var tvExtFailed: String { tr("Канал сейчас не открывается") }
    public static var tvExtFailedHint: String { tr("Переключите канал или попробуйте позже.") }
    /// Every source of an external channel is marked unplayable on this device.
    public static var tvExtUnsupported: String { tr("Этот канал не играет на этом устройстве") }
    /// An external stream with one voice and no subtitles.
    public static var tvTracksNone: String { tr("У канала одна дорожка") }
    /// Behind the live edge (a pause): back to it.
    public static var tvGoLive: String { tr("В эфир") }
    public static var tvGoLiveHint: String { tr("Вернуться к прямому эфиру") }

    /// «10 · Комедии».
    public static func channelLabel(number: Int, name: String) -> String { "\(number) · \(name)" }
    /// «Далее 23:15 · Смешные люди».
    public static func tvNextAt(_ time: String, _ title: String) -> String { tvNextWord + time + " · " + title }
    /// «до 21:40».
    public static func tvUntil(_ time: String) -> String { tvUntilWord + time }


    // MARK: servers on the network, signing a TV in (the app's own)

    public static var serversOnNetwork: String { tr("В этой сети") }
    public static var lookingForServers: String { tr("Ищем серверы…") }
    public static var noServersFound: String { tr("Серверы в этой сети не найдены. Сервер в Docker находится, только если у него сеть хоста: введите его адрес.") }
    public static var localNetworkOff: String { tr("Приложение не может искать серверы: доступ к локальной сети выключен (Настройки → Конфиденциальность и безопасность → Локальная сеть). Адрес можно ввести.") }
    public static var orEnterAddress: String { tr("Или введите адрес") }
    public static var pairTV: String { tr("Войти на телевизоре") }
    public static var pairScanHint: String { tr("Наведите камеру на QR-код на экране телевизора.") }
    public static var pairTypeCode: String { tr("Или введите код с экрана телевизора") }
    public static var pairCheckCode: String { tr("Проверить код") }
    public static var pairCameraOff: String { tr("Нет доступа к камере. Разрешите его в Настройках или введите код.") }
    public static var pairOpenSettings: String { tr("Открыть Настройки") }
    public static var pairNotACode: String { tr("Это не код входа на телевизоре") }
    public static var pairBadCode: String { tr("Код — шесть букв и цифр с экрана телевизора") }
    public static var pairOtherServer: String { tr("Этот телевизор подключён к другому серверу") }
    public static var pairAsk: String { tr("Войти на этом устройстве?") }
    public static var pairSignsInto: String { tr("Войдёт в профиль") }
    public static var pairThisProfile: String { tr("Ваш профиль") }
    public static var pairSignInAs: String { tr("Войти на ТВ как") }
    /// «Лично»: the person's own profile among the choices.
    public static var pairChoiceSelf: String { tr("Лично") }
    static var pairTargetAsksPrefix: String { tr("Телевизор просит вход в ") }
    /// «Телевизор просит вход в «Семья»»: the TV asked to switch to this profile.
    public static func pairTargetAsks(_ name: String) -> String { pairTargetAsksPrefix + quoted(name) }
    public static var pairFamilyHint: String { tr("Профиль «Семья» — общий прогресс для всех у этого телевизора.") }
    public static var pairHintAskAdmin: String { tr("Попросите администратора") }
    public static var pairHintCreateOnWeb: String { tr("Создать можно в веб-версии: Управление → Профили") }
    public static var pairRemoteWarning: String { tr("Это устройство не в вашей домашней сети. Подтверждайте, только если настраиваете его сами.") }
    public static var pairApprove: String { tr("Разрешить вход") }
    public static var pairDeny: String { tr("Отклонить") }
    public static var pairDone: String { tr("Готово — телевизор входит") }
    public static var pairDeclined: String { tr("Вход на телевизоре отклонён") }
    public static var pairAnother: String { tr("Другой телевизор") }
    public static var pairFailed: String { tr("Не удалось подтвердить вход") }
    public static var tvSetupTitle: String { tr("Настроить телевизор") }
    public static var tvSetupHint: String { tr("Телевизор подключится к вашему серверу и войдёт в выбранный профиль.") }
    public static var tvSetupTV: String { tr("Телевизор") }
    public static var tvSetupServer: String { tr("Сервер") }
    /// The card's button («Настроить» alone is taken: `customize`, "Customize").
    public static var tvSetupAction: String { tr("Подключить") }
    public static var tvSetupExpired: String { tr("Код на телевизоре устарел. Откройте настройку на телевизоре заново и отсканируйте новый код.") }
    public static var tvSetupUnreachable: String { tr("Телевизор не может связаться с сервером. Телевизор и сервер должны быть в одной сети.") }
    public static var tvSetupWrongServer: String { tr("По этому адресу телевизор нашёл другой сервер") }
    public static var tvSetupNotRecognised: String { tr("Телевизор не смог подключиться к этому серверу с телефона. Введите адрес на телевизоре пультом.") }
    public static var tvSetupTooMany: String { tr("Слишком много попыток. Подождите минуту.") }
    public static var tvSetupNoTV: String { tr("Телевизор не отвечает. Телефон и телевизор должны быть в одной сети.") }
    public static var tvSetupFailed: String { tr("Не удалось настроить телевизор") }

    /// «Трейлер» on the item page; «Трейлеры» heads the chooser of several.
    public static var trailer: String { tr("Трейлер") }
    public static var trailers: String { tr("Трейлеры") }
    /// The trailer player's errors.
    public static var trailerBusy: String { tr("Сервер занят подготовкой других трейлеров. Повторите чуть позже.") }
    public static var trailerUnavailable: String { tr("Этот трейлер больше недоступен.") }
    public static var trailerPlayFailed: String { tr("Не удалось воспроизвести трейлер. Проверьте связь с сервером и попробуйте ещё раз.") }

    /// The addons' ways: the picker button's name, «choose by hand», an empty step.
    /// Every other word of a way (buttons, steps, rows, results) comes from the server.
    public static var waysMenu: String { tr("Как смотреть") }
    /// The step-by-step choice of a way (voice-over, source, quality): the menu's row.
    public static var wayAudioQuality: String { tr("Озвучка и качество…") }
    public static var wayNothing: String { tr("Ничего не нашлось") }
    /// The player's «…» row that opens the way's own choice of voice-over and source.
    public static var waySourceChoice: String { tr("Озвучка и источник…") }

    // MARK: a title's offers

    public static var offerOriginal: String { tr("Оригинал") }
    public static var offerDubbed: String { tr("Дубляж") }
    public static var offerMultiVoice: String { tr("Многоголосый") }
    public static var offerSingleVoice: String { tr("Одноголосый") }
    /// A row the server has to fetch first.
    public static var offerPrepare: String { tr("нужно подготовить") }
    /// A press that waits on for a stream to come.
    public static var offerSearching: String { tr("Ищем лучший вариант…") }
    /// Beside a start that has to gather first: a stream instead.
    public static var offerPlayOnline: String { tr("Включить онлайн") }
    /// The series' habitual voice is in none of the offers.
    public static func offerNoHabit(_ voice: String) -> String { isEnglish ? "No “\(voice)” yet" : "«\(voice)» пока нет" }

    /// A search card whose title the library has. Every other word of a card comes from the server.
    public static var openCard: String { tr("Открыть") }

    // MARK: the owner's round of 2026-11-24

    /// «Кино»'s ⇅ menu: which titles the one grid shows («Показать: Все / Фильмы / Сериалы»).
    public static var videoShow: String { tr("Показать") }
    public static var videoShowAll: String { tr("Все") }
    /// The hero's small capsule over the title (the episode guide's «Новое»).
    public static var heroNew: String { newEpisode }
    /// «Настройки» → «Календарь»: what comes out of the titles the profile follows (the web's calendar, its week).
    public static var calendar: String { tr("Календарь") }
    public static var calendarPreviousWeek: String { tr("Предыдущая неделя") }
    public static var calendarNextWeek: String { tr("Следующая неделя") }
    public static var calendarToday: String { tr("Сегодня") }
    public static var calendarAvailable: String { tr("Доступно") }
    public static var calendarFailed: String { tr("Не удалось загрузить календарь") }
    public static var calendarEmpty: String { tr("На этой неделе ничего не выходит") }
    public static var calendarEmptyHint: String { tr("Новые серии того, что вы смотрите или хотите посмотреть, появятся здесь.") }

    // MARK: a kid asks a parent (the server's «Попросить»)

    /// The search section of what the library lacks, and the profile menu's list.
    public static var requestSection: String { tr("Попросить") }
    public static var myRequests: String { tr("Мои запросы") }
    /// The button on a search result, and the one on a title's page.
    public static var requestAsk: String { tr("Попросить") }
    public static var requestAskParent: String { tr("Попросить у родителя") }
    /// Where a request stands.
    public static var requestPending: String { tr("Ждёт ответа") }
    public static var requestApproved: String { tr("Одобрено — скоро появится") }
    public static var requestDeclined: String { tr("Родитель отказал") }
    public static var requestInLibrary: String { tr("Уже в медиатеке") }
    public static var requestAskFailed: String { tr("Не получилось попросить. Попробуйте ещё раз.") }
    public static var requestSearchFailed: String { tr("Поиск сейчас недоступен") }
    public static var requestsEmpty: String { tr("Запросов пока нет") }
    /// What a result is, under its title (a movie and a show are `kindMovie` and `kindSeries`).
    public static var kindAlbum: String { tr("Альбом") }
    public static var kindBook: String { tr("Книга") }
    public static var requestsEmptyHint: String { tr("Найдите фильм или сериал в поиске и нажмите «Попросить».") }
    /// A request of a title above the profile's age limit now: no name.
    public static var requestHidden: String { tr("Недоступно для этого профиля") }
    /// «Попросить: Дюна» (VoiceOver on a result's button).
    public static func requestAskFor(_ title: String) -> String { requestAsk + ": " + title }
    /// A parent's reason for saying no, in the language's quotes.
    public static func requestReason(_ reason: String) -> String { isEnglish ? "“\(reason)”" : "«\(reason)»" }

    // MARK: «Семья»: where the other profiles are in a title (the app's own)

    public static var familyTitle: String { tr("Семья") }
    /// The row's button: this profile takes the other's place as its own, then plays or reads from it.
    public static var familyContinue: String { tr("Продолжить с их места") }
    public static var familyAllWatched: String { tr("Всё просмотрено") }
    /// A finished film or episode of the family («Просмотрено»).
    public static var familyWatched: String { watchedAria }
    public static var familyJustNow: String { tr("только что") }
    public static var familyYesterday: String { tr("вчера") }
    /// «Смотреть С1, Э3»: an episode nobody has started yet, the one after the last they finished.
    public static func familyWatch(_ code: String) -> String { isEnglish ? "Play \(code)" : "Смотреть \(code)" }
    /// «Читать: Том 4».
    public static func familyReadVolume(_ volume: String) -> String { isEnglish ? "Read \(volume)" : "Читать: \(volume)" }
    /// «Далее: С1, Э3» / "Up next: S1, E3".
    public static func familyNext(_ code: String) -> String { isEnglish ? "Up next: \(code)" : "Далее: \(code)" }
    /// «ещё 2» / "2 more", after the first profile on the line.
    public static func familyMore(_ n: Int) -> String { isEnglish ? "\(n) more" : "ещё \(n)" }
    /// «34 мин из 1 ч 50 мин».
    public static func familyTimeOf(_ time: String, _ total: String) -> String { isEnglish ? "\(time) of \(total)" : "\(time) из \(total)" }
    /// «стр. 120 из 300».
    public static func familyPage(_ n: Int, of total: Int?) -> String {
        let of = total.map { isEnglish ? " of \($0)" : " из \($0)" } ?? ""
        return (isEnglish ? "p. \(n)" : "стр. \(n)") + of
    }
    /// «Глава 7».
    public static func familyChapter(_ n: Int) -> String { isEnglish ? "Chapter \(n)" : "Глава \(n)" }
    /// «Том 3» (a half volume keeps its fraction).
    public static func familyVolume(_ n: Double) -> String {
        (isEnglish ? "Vol. " : "Том ") + (Formatters.number(maxFraction: 2).string(from: NSNumber(value: n)) ?? String(n))
    }
    /// A finished book or audiobook of the family.
    public static var familyRead: String { isEnglish ? "Finished" : "Прочитано" }
    public static var familyHeard: String { isEnglish ? "Finished" : "Прослушано" }
    /// «Вернуться к 12:40»: back to where this profile was before it looked at someone's place.
    public static func familyBackTo(_ place: String) -> String { isEnglish ? "Back to \(place)" : "Вернуться к \(place)" }
    /// «Alex, Продолжить с их места» (VoiceOver on a row's button).
    public static func familyJumpAria(_ action: String, _ name: String) -> String { action + ", " + name }
    /// How long ago a place was left: «только что», «5 мин назад», «2 ч назад», «вчера», else the day.
    public static func familyAgo(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return familyJustNow }
        if s < 3600 { let n = Int(s / 60); return isEnglish ? "\(n) min ago" : "\(n) мин назад" }
        if s < 86_400 { let n = Int(s / 3600); return isEnglish ? "\(n) hr ago" : "\(n) ч назад" }
        if s < 2 * 86_400 { return familyYesterday }
        let sameYear = Calendar.current.component(.year, from: date) == Calendar.current.component(.year, from: now)
        let style = Date.FormatStyle(locale: locale).day().month(.wide)
        return sameYear ? date.formatted(style) : date.formatted(style.year())
    }
    /// «Продолжить на TV»: the player's button, its picker of TVs, and what a send says.
    public static var continueOnTV: String { tr("Продолжить на TV") }
    public static var sendToTitle: String { tr("Куда отправить") }
    static var sentToPrefix: String { tr("Отправлено на ") }
    /// «Отправлено на Гостиная».
    public static func sentTo(_ device: String) -> String { sentToPrefix + device }
    /// «Вернуться к своей отметке»: a Family member's own mark, from before the Family's watching moved its place.
    static var backToMyMarkPrefix: String { tr("Вернуться к своей отметке ") }
    static var ownMarkPlayed: String { tr("просмотрено") }
    /// A time of playback: 4365 → "1:12:45", 65 → "1:05" (hours only when there are some).
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = s / 3600, m = (s % 3600) / 60, ss = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, ss) : String(format: "%d:%02d", m, ss)
    }
    /// The own mark's place: «С1, Э2 0:43», «0:43» for a movie, «С1, Э2 просмотрено».
    public static func ownPlace(_ place: OwnPlace) -> String {
        let code = place.episode.map { episodeCode(season: place.season ?? 0, episode: $0) }
        let when = place.played ? ownMarkPlayed : clock(Double(place.positionMs) / 1000)
        return [code, when].compactMap { $0 }.joined(separator: " ")
    }
    /// «Вернуться к своей отметке С1, Э2 0:43».
    public static func backToMyMark(_ place: OwnPlace) -> String { backToMyMarkPrefix + ownPlace(place) }
    /// The Family's place, named: «Продолжить с 12:00 · Семья», «Продолжить С1, Э5 · Семья».
    public static func viaFamily(_ label: String, family: String) -> String { label + " · " + family }
    /// Home's «Продолжить»: the card's title has no own mark to go back to.
    static var noOwnMarkHere: String { tr("Своей отметки здесь нет") }

    /// A series page's episode card: its «…» and the rows in it (the TV app's).
    public static var episodeActions: String { tr("Действия с серией") }
    public static var goToEpisode: String { tr("Перейти к серии") }
    public static var goToShow: String { tr("Перейти к сериалу") }
    public static var markEpisodeWatched: String { tr("Отметить просмотренной") }
    public static var markEpisodeUnwatched: String { tr("Отметить непросмотренной") }
    /// The page of a title off the library: where a profile stopped, and that a tap continues from there.
    static var stoppedAtSuffix: String { tr(" — продолжить отсюда") }
    /// «Anna: 0:43 — продолжить отсюда», a series' «Boris: С1, Э2 · 1:02:03 — продолжить отсюда».
    public static func familyStoppedAt(_ name: String, _ place: String) -> String { name + ": " + place + stoppedAtSuffix }

    // MARK: «Экономия трафика» (a device's switch: video at 480p on a slow link)

    /// «Настройки»: the switch's section, the switch, its hint.
    public static var videoHeading: String { tr("Видео") }
    public static var dataSaver: String { tr("Экономия трафика") }
    /// The player's «Качество» menu (the 480p row) while the saver is on.
    public static var dataSaverUpTo: String { tr("Экономия трафика: до 480p") }
    /// The quality sheet's 480p row while the saver is on: what it is and that it is the default (not a ✓: every row saves).
    public static var dataSaverDefault: String { tr("По умолчанию") }

    /// The voice-overs of a downloaded video (app only): Settings → «Загрузки» → «Озвучки», the ↓ list's
    /// «Озвучки» row and its checklist, the sheet of «Спрашивать каждый раз».
    public static var audioTracks: String { tr("Озвучки") }
    public static var audioModeUsual: String { tr("Обычная + оригинал") }
    public static var audioModeAll: String { tr("Все озвучки") }
    public static var audioModeAsk: String { tr("Спрашивать каждый раз") }
    public static var audioAsSettings: String { tr("Как в настройках") }
    public static var audioForSeries: String { tr("Для этого сериала") }
    public static var audioBackToSettings: String { tr("Вернуть как в настройках") }
    /// A track's detail: the profile's usual voice-over, the original language.
    public static var audioUsual: String { tr("обычная") }
    public static var audioOriginal: String { tr("оригинал") }
    public static var audioAskFooter: String { tr("Без связи будут только выбранные дорожки.") }
    public static var download: String { tr("Скачать") }
    /// «2 из 6».
    public static func countOf(_ n: Int, _ total: Int) -> String { "\(n)" + partOf + "\(total)" }
    /// «Озвучки · 2 из 6».
    public static func audioTracksCount(_ n: Int, _ total: Int) -> String { audioTracks + " · " + countOf(n, total) }
    /// «Скачать · 4,5 ГБ».
    public static func downloadSize(_ bytes: Int64) -> String { bytes > 0 ? download + " · " + fileSize(bytes) : download }

    // MARK: cache (Настройки)

    /// The row: what the app keeps to open screens at once (answers, covers), downloads not included.
    public static var cacheRow: String { tr("Кэш") }
    public static var clearCache: String { tr("Очистить кэш") }
    public static var clearCacheQuestion: String { tr("Очистить кэш?") }
    public static var clearCacheMessage: String { tr("Загрузки останутся на устройстве.") }

    // MARK: CarPlay (the car's screen)

    public static var carLibrary: String { tr("Медиатека") }
    public static var carRecentlyPlayed: String { tr("Слушали недавно") }
    public static var carDownloaded: String { tr("Загруженное") }
    public static var carAllBooks: String { tr("Все аудиокниги") }
    /// The car has no sign-in and never sends anyone to the phone.
    public static var carSignedOut: String { tr("Вы не вошли в профиль") }
    /// The car alert's one button.
    public static var carOK: String { tr("ОК") }

    // MARK: not Russian

    /// TMDB's required notice, verbatim (TMDB API terms).
    public static let tmdbNotice = "This product uses the TMDB API but is not endorsed or certified by TMDB."
    /// The reader bundle's open-source parts (VaultReaderWeb/Resources/reader;
    /// web/src/vendor/foliate/NOTICE).
    public static let readerLicenses = OpenSourceLicenses.all.map(\.caption)
}
