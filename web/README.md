# Лендинг Pinpast

Статический сайт `pinpast.perek.rest` на той же инфраструктуре, что и остальные сайты `*.perek.rest`: Garage S3 и Traefik.

## Файлы

- `html/index.html`: главная страница
- `html/privacy.html`: приватность
- `html/images/`: иллюстрации раздела Getting started
- `html/style.css`: стили (палитра иконки «Перекрёсток в аксонометрии», шрифты общие с Tuku)
- `html/.version`: подставляет Jenkins при деплое

Лендинг и интерфейс приложения на английском.

Скриншоты настоящие, но с правилом: только прошлые поездки вдали от дома и без личных фотографий. На карте с домом
виден адрес и распорядок. Панель текущего снимка включена (это главная функция хронологии), поэтому кадр выбирается так,
чтобы в ней был снимок места без людей: доля `-PinpastPlayback` подбирается перебором, каждый результат нужно посмотреть. Кадры снимает отладочный режим приложения
(окно целиком, вместе с боковой панелью):

```bash
open -W -n Pinpast.app --args -PinpastSnapshotPath /tmp/shot.png -PinpastRange 2025-08-25,2025-08-25 \
  -mapMode sequence -PinpastPlayback 0.63 -playbackRate 60 -playbackPhoto YES -playbackPhotoPlacement 0.0,1.0,10.0,46.0,440.0,330.0 \
  -listTab cities -baseMap physical -AppleLocale en_US -distanceUnit kilometers -mineOnly YES -PinpastAppearance dark
```

`screenshots/trip-replay.jpg` это кадр целиком в 2400 px, `screenshots/replay-detail.jpg` его фрагмент (карта с панелью снимка,
следом и плеером): кроп 2140×1357 от точки 740,110 исходного кадра 2880×1800, уменьшенный до 1400 px.
Панель снимка в кадре горизонтальная 440×330 в правом верхнем углу карты (`-playbackPhotoPlacement`).
Прозрачные углы окна залиты цветом фона страницы #0F0F0E.

`-distanceUnit kilometers` обязателен: с локалью `en_US` единицы по умолчанию становятся милями.

Иллюстрации шагов первого запуска `html/images/step-*.jpg` (1200×800) сгенерированы генератором картинок Codex CLI 25.12.2026:
изометрический линейный рисунок на фоне #121110, линии #F2EDE0, один розовый акцент #F0479B, без текста.
При замене держать тот же стиль и фон: карточка `.step img` залита этим же цветом.

## Как устроен деплой

Как у Tuku, Chronoface, Logram:

- файлы лежат в S3-бакете `pinpast` (= поддомен) на `s3.perek.rest` (Garage);
- Traefik маршрутизирует `pinpast.perek.rest` на веб-эндпоинт Garage;
- Jenkins берёт `Jenkinsfile` из корня репозитория и выполняет `aws s3 sync web/html/ s3://pinpast/ --delete`,
  не трогая `appcast.xml` и `downloads/`: их заливает релизный workflow GitHub Actions;
- запускается при пуше в main (настраивается в задаче Jenkins).

## Разовая настройка инфраструктуры

Сервер описан кодом в репозитории `jenkins-installer`, Pinpast там уже добавлен:

- `config/traefik/dynamic/static-sites.yml`: маршрут `pinpast.perek.rest`;
- `scripts/apply.sh`: бакет `pinpast` в `STATIC_BUCKETS` (создание, доступ ключу `jenkins`, website);
- `config/jenkins/casc/jobs.groovy`: задача `pinpast` на `Jenkinsfile` этого репозитория.

Осталось:

1. DNS: A-запись `pinpast.perek.rest` на сервер (или wildcard `*.perek.rest`).
2. Применить из `jenkins-installer`: `./scripts/apply.sh --host perek.rest`.

Релизный workflow заливает DMG и `appcast.xml` в тот же бакет ключом `jenkins`: `apply.sh` записывает его в `.env`
как `GARAGE_S3_ACCESS_KEY` / `GARAGE_S3_SECRET_KEY`, те же значения лежат в одноимённых секретах GitHub, как у Tuku.

## Локальный просмотр

```bash
cd web/html
python3 -m http.server 8000
# открыть http://localhost:8000
```
