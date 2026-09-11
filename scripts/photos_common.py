"""Общие функции: открыть копию Photos.sqlite только на чтение, классифицировать ассеты."""
import math
import pathlib
import sys

import osxphotos

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_DB = ROOT / "source" / "Photos.sqlite"

# Грубые группы источников для фильтров сайта; индекс в списке = значение в данных
SOURCE_GROUPS = ["camera", "messenger", "airdrop", "shared", "screenshot", "other"]
CAMERA, MESSENGER, AIRDROP, SHARED, SCREENSHOT, OTHER = range(len(SOURCE_GROUPS))

MESSENGERS = {
    "net.whatsapp.WhatsApp": "WhatsApp",
    "ph.telegra.Telegraph": "Telegram",
    "org.telegram.messenger": "Telegram",
    "com.apple.MobileSMS": "Messages",
    "com.facebook.Messenger": "Messenger",
    "com.burbn.instagram": "Instagram",
    "com.hammerandchisel.discord": "Discord",
    "com.viber.app": "Viber",
    "com.skype.skype": "Skype",
    "com.google.Gmail": "Gmail",
    "com.apple.mobilemail": "Mail",
    "com.tinyspeck.chatlyio": "Slack",
    "com.toyopagroup.picaboo": "Snapchat",
    "com.zhiliaoapp.musically": "TikTok",
}
CAMERA_BUNDLES = {"com.apple.camera", "com.apple.Camera", "com.apple.cameraapp"}
AIRDROP_BUNDLES = {"com.apple.sharingd", "com.apple.AirDrop", "com.apple.sharing"}
PHOTOS_BUNDLES = {"com.apple.mobileslideshow", "com.apple.Photos", "com.apple.photolibraryd"}


def log(*args):
    print(*args, file=sys.stderr, flush=True)


def open_db(path=None):
    """Открывает копию базы. Путь внутрь живой библиотеки отвергается намеренно."""
    db_path = pathlib.Path(path).expanduser().resolve() if path else DEFAULT_DB
    if ".photoslibrary" in str(db_path):
        sys.exit("Путь ведёт внутрь живой библиотеки Photos. Работаем только с копией (source/Photos.sqlite).")
    if not db_path.exists():
        sys.exit(f"Нет копии базы: {db_path}\nКак её сделать, описано в README.md.")
    log(f"Открываю {db_path} ({db_path.stat().st_size / 2**30:.2f} GB)...")
    return osxphotos.PhotosDB(dbfile=str(db_path), _skip_searchinfo=True)


def asset_meta(p):
    """Источник ассета: подробная метка для отчёта и грубая группа для сайта."""
    make = model = bundle = bundle_name = None
    try:
        exif = p.exif_info
        if exif:
            make, model = exif.camera_make, exif.camera_model
    except Exception:
        pass
    try:
        imported = p.imported_by
        if imported:
            bundle_name, bundle = imported
    except Exception:
        pass
    label, group = _classify(p, make, bundle, bundle_name)
    return {"make": make, "model": model, "bundle": bundle, "label": label, "group": group}


def _classify(p, make, bundle, bundle_name):
    if getattr(p, "screenshot", False):
        return "Скриншот", SCREENSHOT
    if getattr(p, "screen_recording", False):
        return "Запись экрана", SCREENSHOT
    if bundle in MESSENGERS:
        return "Мессенджер: " + MESSENGERS[bundle], MESSENGER
    if bundle in AIRDROP_BUNDLES:
        return "AirDrop / Sharing", AIRDROP
    if getattr(p, "shared", False):
        return "Shared album (iCloud)", SHARED
    if getattr(p, "syndicated", False):
        return "Shared with You (Messages)", SHARED
    if bundle in CAMERA_BUNDLES:
        return "Своя камера (Camera.app)", CAMERA
    if make:
        if make.lower().startswith("apple"):
            return "Своя камера (Apple EXIF)", CAMERA
        return f"Камера: {make}", CAMERA
    if bundle in PHOTOS_BUNDLES:
        return "Импорт через Photos (без EXIF-камеры)", OTHER
    if bundle:
        return f"Прочее приложение: {bundle_name or bundle}", OTHER
    return "Неизвестно (нет EXIF-камеры и bundle id)", OTHER


def junk_reason(lat, lon):
    """Почему координаты мусорные, или None, если они выглядят правдоподобно."""
    if not (math.isfinite(lat) and math.isfinite(lon)):
        return "NaN/Inf"
    if abs(lat) > 90 or abs(lon) > 180:
        return "вне диапазона"
    if lat == 0.0 and lon == 0.0:
        return "ровно (0, 0)"
    if abs(lat) < 0.001 and abs(lon) < 0.001:
        return "Null Island (<0.001)"
    if lat == lon:
        return "lat == lon"
    return None


def place_of(p):
    """(name, city, country, code, state) из reverse-geocoding Photos или None; code = ISO 3166-1 alpha-2."""
    try:
        place = p.place
    except Exception:
        return None
    if place is None:
        return None
    city = country = state = ""
    names = getattr(place, "names", None)
    if names is not None:
        states = getattr(names, "state_province", None) or []
        state = states[0] if states else ""
        cities = getattr(names, "city", None) or []
        countries = getattr(names, "country", None) or []
        city = cities[0] if cities else ""
        country = countries[0] if countries else ""
    code = (getattr(place, "country_code", None) or "").upper()
    if not country:
        country = code
    return getattr(place, "name", None) or "", city, country, code, state
