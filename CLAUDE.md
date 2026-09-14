# Pinpast

Нативное приложение для macOS (SwiftUI + MapKit): личная история поездок по геометкам снимков Apple Photos. Автор делает его для себя: пересматривать поездки снимок за снимком и разбирать собственные перемещения. Описание для пользователя, правила расчёта и формат `manual.json` лежат в `README.md`, лендинг описан в `web/README.md`.

## Направление

- Только для себя. Не предлагать социальные функции, шеринг и геймификацию; конкурентов и рынок доводом не приводить.
- Данные не покидают Mac: ни сети, ни аналитики. Медиатека Photos только читается.
- Интерфейс только на английском (язык системы автора), без локализаций. Комментарии в коде и сообщения `Logger` на русском.

## Данные и приватность

- Личные данные лежат только в `~/Library/Application Support/Pinpast/`: `library.json` (извлечённые точки) и `manual.json` (поездки без снимков, правится руками). В репозиторий они не попадают; перед коммитом проверять индекс. `source/` в `.gitignore` оставлен для ручных копий базы.
- Скриншоты для лендинга и любых публикаций: только прошлые поездки вдали от дома и без личных фото (панель снимка выключена). Рецепт съёмки в `web/README.md`.
- Из терминала сессии медиатека Photos не читается: у терминала нет полного доступа к диску. Обновление данных проверяет автор в запущенном приложении, а для проверки интерфейса хватает уже сохранённого `library.json`.

## Устройство

Поток данных: `Storage` копирует `Photos.sqlite` снимком SQLite backup → `PhotosExtractor` и `ReverseGeocoding` собирают `LibrarySnapshot` (колонки, по времени) → `library.json` → `Dataset` (местный день, дом по годам, расстояние от дома и полоса) → `Movement` (фильтр «только мои», сбои геометки, стоянки, поездки) → `Summary` (сводка периода, агрегаты дней, веса тепловой карты, маршрут) → `LibraryStore` (@Observable: выбранный период и поездка) → виды.

| Папка | Что внутри |
|---|---|
| `App/` | `PinpastApp` (окно, окно Settings, меню, Sparkle), `LibraryStore` (состояние, `refresh()`, `select(range:)`, `open(_:)` и `closeTrip()`, режимы карты, подложки, вкладки), `Storage` (пути, копия базы, перенос данных из PhotoMap), `Playback` (хронология: порядок снимков, скорость, таймер 60 Гц), `PhotosBridge` (превью через PhotoKit, открытие в Фото через AppleScript `spotlight`), `DebugSnapshot` (только DEBUG) |
| `Data/` | `SQLiteDatabase`, `PhotosExtractor` (схема Photos macOS 15-26, отбор как в osxphotos), `ReverseGeocoding` (разбор `ZREVERSELOCATIONDATA`) |
| `Model/` | `LibrarySnapshot`, `SourceGroup`, `Author`, `Place` |
| `Analysis/` | `Dataset` и `Geo` (полосы расстояния, гаверсинус), `Movement` (пороги в начале файла, `ManualData`), `Summary`, `Format` (день как номер от 1970-01-01 в местном времени снимка, английские даты и числа) |
| `Map/` | `MapView` (MKMapView в `NSViewRepresentable`, `MapCoordinator`, `PointIndex`, `PointsOverlay`, `PointsRenderer`, `HeatRenderer`, снимок по щелчку в `NSPopover`), `PlaybackOverlay` (слой хронологии), `CountryShapes` (Natural Earth, `Resources/countries.geojson`) |
| `Views/` | `ContentView` (`NavigationSplitView`, тулбар, элементы поверх карты, `MapFocus`, `MapLegend`), `SidebarView`, `TimelineView`, `PlayerBar`, `ClockDial`, `PlaybackPhoto` (панель снимка и `PhotoPanelPlacement`), `PhotoCallout`, `SettingsView`, `Labels`, `Theme` (`MapPalette`) |

Настройки в UserDefaults: `mapMode`, `listTab`, `baseMap`, `playbackPhoto`, `playbackPhotoPlacement`, `playbackRate`, `mineOnly`. Любую можно подменить аргументом запуска (`-mapMode sequence`), на этом держатся отладочные снимки.

## Сборка и проверка

- Xcode 26, macOS 15+. Внешняя зависимость одна: Sparkle 2.9.6 через SPM, точная версия.
- `project.pbxproj` на синхронизированных группах (objectVersion 77): новые файлы в `Pinpast/` подхватываются сами, в pbxproj их не прописывать. `Info.plist` с ключами Sparkle лежит в корне репозитория, а не в `Pinpast/`, иначе он скопируется как ресурс. Общей схемы нет, xcodebuild создаёт её сам; предупреждение `Supported platforms for the buildables in the current scheme is empty` безвредно.
- Тестовой цели нет. Проверка изменений: сборка и отладочный снимок окна, который потом нужно посмотреть.

```bash
xcodebuild -project Pinpast.xcodeproj -scheme Pinpast -configuration Debug -derivedDataPath <папка> build
open -W -n <папка>/Build/Products/Debug/Pinpast.app --args -PinpastSnapshotPath /tmp/shot.png \
  -PinpastRange 2025-08-25,2025-08-25 -mapMode sequence -PinpastPlayback 0.8 -playbackPhoto NO -AppleLocale en_US -mineOnly YES
```

Аргументы `DebugSnapshot`: `-PinpastSnapshotPath`, `-PinpastAppearance dark` или `light`, `-PinpastYear`, `-PinpastTripDay`, `-PinpastRange a,b`, `-PinpastPlayback` (доля показанных снимков), `-PinpastSettings YES` (снять окно настроек), `-PinpastScope` (фокус на месте: `country:IT`, `city:Venice|IT`, `place:LABEL`, `circle:LAT,LON,KM`). Окно растягивается до 1440×900, ждёт 9 секунд (тайлы подложки), сохраняет PNG и закрывается.

- В zsh не собирать аргументы запуска в одну строку: `set -- $var` не делит её на слова, `open -W` получает склеенные аргументы, и экземпляр зависает. Список аргументов держать в массиве или запускать из Python.
- Перед тегом собрать Release: бывает, что Debug собирается, а Release падает на проверке типов.

## Грабли

- Слой хронологии подвидом `MKMapView` не виден, поэтому он лежит соседним видом в `MapContainerView`.
- Выноска MapKit с `NSHostingView` ломается (reentrant layout, кнопки не нажимаются): снимок по щелчку показывается в `NSPopover`.
- Тысячи эллипсов одним путём рисуются минутами: точки заливаются по одной через `fillEllipse`.
- Вписывание карты при нулевом размере вида теряется: `SizedMapView.onSized` вписывает после первого ненулевого размера.
- `CGWindowListCreateImage` в SDK 15 устарел, `DebugSnapshot` берёт его через `dlsym`; запасной `cacheDisplay` не видит боковую панель.
- Данные, обновлённые до появления идентификаторов снимков, превью не дают: нужно заново обновить данные из Photos.

## Релиз

Тег `vX.Y.Z` запускает `.github/workflows/release.yml`: архив Release, экспорт с подписью Developer ID, DMG, нотаризация, лента Sparkle и DMG в Garage-бакет `pinpast` (`https://pinpast.perek.rest/appcast.xml`, `downloads/`, `Pinpast-latest.dmg`), GitHub Release. `CFBundleVersion` равен номеру запуска workflow. Первый релиз v1.0.0 вышел 14.09.2026.

- У Release цели ручная подпись `Developer ID Application`. С автоматической подписью `xcodebuild archive` в CI пытается выпустить сертификат разработчика и падает на лимите сертификатов аккаунта.
- Приватный ключ Sparkle хранится в связке ключей этого Mac (аккаунт `Pinpast`), в секрете `SPARKLE_ED25519_PRIVATE_KEY` и в бекапе у автора. Без него установленные копии не примут обновления.
- Список секретов: `README.md`, раздел «Релизы и обновления».
- Лендинг `web/html` выкладывает Jenkins по `Jenkinsfile` (бакет `pinpast`, `appcast.xml` и `downloads/` не трогает). Сервер описан кодом в `~/WebstormProjects/jenkins-installer`.

## Работа

- Коммиты и теги только по просьбе автора.
- Команды для других репозиториев (Tuku, jenkins-installer) давать с явным путём, например `git -C ~/XCode/Tuku ...`.
