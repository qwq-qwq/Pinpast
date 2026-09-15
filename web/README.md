# Лендинг Pinpast

Статический сайт `pinpast.perek.rest` на той же инфраструктуре, что и остальные сайты `*.perek.rest`: Garage S3 и Traefik.

## Файлы

- `html/index.html`: главная страница
- `html/privacy.html`: приватность
- `html/style.css`: стили (палитра иконки «Перекрёсток в аксонометрии», шрифты общие с Tuku)
- `html/.version`: подставляет Jenkins при деплое

Лендинг и интерфейс приложения на английском.

Скриншоты настоящие, но с правилом: только прошлые поездки вдали от дома и без личных фотографий. На карте с домом
виден адрес и распорядок, а панель фото показала бы личный снимок. Кадры снимает отладочный режим приложения
(окно целиком, вместе с боковой панелью):

```bash
open -W -n Pinpast.app --args -PinpastSnapshotPath /tmp/shot.png -PinpastRange 2025-08-25,2025-08-25 \
  -mapMode sequence -PinpastPlayback 0.8 -playbackRate 60 -playbackPhoto NO -listTab cities -baseMap physical -AppleLocale en_US -mineOnly YES
```

`screenshots/trip-replay.jpg` это кадр целиком в 2400 px, `screenshots/replay-detail.jpg` его фрагмент (след и панель плеера):
кроп 1640×1040 от точки 700,440 исходного кадра 2880×1800, уменьшенный до 1400 px.
Прозрачные углы окна залиты цветом фона страницы #0F0F0E.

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
