# Лендинг Pinpast

Статический сайт `pinpast.perek.rest` на той же инфраструктуре, что и остальные сайты `*.perek.rest`: Garage S3 и Traefik.

## Файлы

- `html/index.html`: главная страница
- `html/privacy.html`: приватность
- `html/style.css`: стили (палитра иконки «Росчерк», шрифты общие с Tuku)
- `html/.version`: подставляет Jenkins при деплое

Скриншотов с настоящими поездками на сайте нет и не должно быть: на карте видны дом и распорядок. Иллюстрации нарисованы в SVG прямо в разметке.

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
