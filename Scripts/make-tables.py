# /// script
# requires-python = ">=3.12"
# dependencies = ["tzdata==2026.6"]
# ///
"""Writes Raqam's tables of facts from open sources. NOTICE.md lists the sources and their licences.

    uv run Scripts/make-tables.py            uses the cached downloads, and fetches what is missing
    uv run Scripts/make-tables.py --refresh  downloads everything again

Downloads are kept in $RAQAM_TABLES_CACHE, or ~/.cache/raqam-tables. The same downloads give the same bytes.
"""

import csv
import hashlib
import io
import json
import os
import re
import shutil
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
import zipfile
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from math import asin, cos, radians, sin, sqrt
from pathlib import Path
from zoneinfo import ZoneInfo

sys.dont_write_bytecode = True
import case_forms
import unit_names

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Sources/Raqam/Resources"
CACHE = Path(os.environ.get("RAQAM_TABLES_CACHE", Path.home() / ".cache/raqam-tables"))

LANGUAGES = ["de", "en", "es", "fr", "it", "ja", "ko", "ru", "zh-Hans"]
CLDR = "https://cdn.jsdelivr.net/npm/cldr-{package}-full@49.0.0/main/{language}/{file}.json"
GEONAMES = "https://download.geonames.org/export/dump/"
AIRPORTS = "https://davidmegginson.github.io/ourairports-data/airports.csv"
EXCHANGE_RATES = "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@2026-12-22/v1/currencies/usd.json"
CONSUMER_PRICES = "https://api.bls.gov/publicAPI/v2/timeseries/data/"
FOODS = "https://fdc.nal.usda.gov/fdc-datasets/FoodData_Central_sr_legacy_food_csv_2018-04.zip"
WIKIDATA = "https://query.wikidata.org/sparql"


def download(url, name, data=None, headers=None):
    path = CACHE / name
    if path.exists():
        return path.read_bytes()
    print(f"downloading {name}", file=sys.stderr)
    request = urllib.request.Request(url, data=data, headers={"User-Agent": "make-tables/1.0", **(headers or {})})
    for wait in (5, 20, 60, None):
        try:
            with urllib.request.urlopen(request, timeout=180) as response:
                body = response.read()
            break
        except OSError as error:
            if wait is None:
                raise
            print(f"{name}: {error}, trying again in {wait} s", file=sys.stderr)
            time.sleep(wait)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(body)
    return body


def cldr(package, language, file):
    url = CLDR.format(package=package, language=language, file=file)
    return json.loads(download(url, f"cldr/{language}-{file}.json"))["main"][language]


def sparql(query, labels=False):
    name = "wikidata/" + hashlib.sha256(query.encode()).hexdigest()[:20] + ".json"
    body = download(WIKIDATA, name, urllib.parse.urlencode({"query": query}).encode(), {"Accept": "application/sparql-results+json"})
    rows = json.loads(body)["results"]["bindings"]
    return [{key: cell["value"] for key, cell in row.items()} | ({"label@": row["label"]["xml:lang"]} if labels else {}) for row in rows]


def geonames_rows(text):
    return [line.split("\t") for line in text.splitlines() if line and not line.startswith("#")]


def folded(text):
    """`text` in plain letters: `São Paulo` is `Sao Paulo`."""
    text = text.translate(str.maketrans({"ø": "o", "Ø": "O", "ł": "l", "Ł": "L", "đ": "d", "Đ": "D", "ß": "ss", "æ": "ae", "Æ": "Ae", "ı": "i", "ð": "d", "þ": "th", "ə": "a", "Ə": "A", "’": "'", "‘": "'", "ʻ": "'"}))
    return "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c))


def write(name, entries):
    """One entry per line, so a change to one row is a change to one line."""
    path = RESOURCES / f"{name}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    compact = lambda value: json.dumps(value, ensure_ascii=False)
    if isinstance(entries, dict):
        lines, ends = [f"{compact(key)}: {compact(value)}" for key, value in entries.items()], "{}"
    else:
        lines, ends = [compact(entry) for entry in entries], "[]"
    path.write_text(f"{ends[0]}\n" + ",\n".join(lines) + f"\n{ends[1]}\n", encoding="utf-8")
    print(f"{name}: {len(lines)}")


# Cities

# Chosen by hand: well-known places that population and fame leave out.
WANTED_CITIES = {
    "US": "Mobile,Palo Alto,Cupertino,Mountain View,Sunnyvale,Redmond,Bellevue,Aspen,Key West,Napa,Irvine,Berkeley,Pasadena,Santa Monica,Santa Barbara,Beverly Hills,Durham,Chapel Hill,Princeton,Hoboken,Brooklyn,Manhattan,Ann Arbor,Boulder,Santa Fe,Providence,Hartford,Charleston,Savannah,Cheyenne,Juneau,Fairbanks,Bismarck,Helena,Pierre,Montpelier,Annapolis,Harrisburg,Topeka,Lansing,Olympia,Carson City,Jefferson City",
    "CA": "Regina,Saskatoon,Victoria,Kelowna,Whistler,Banff,Yellowknife,Whitehorse,Iqaluit,Charlottetown,Fredericton,Moncton,St. John's,Halifax,Mississauga,London,Kitchener,Waterloo,Niagara Falls",
    "GB": "Cambridge,Oxford,York,Brighton,Belfast,Aberdeen,Inverness,Swansea,Exeter,Plymouth,Southampton,Portsmouth,Norwich,Canterbury,Milton Keynes,Reading,Bath",
    "IE": "Dublin,Cork,Galway,Limerick,Waterford",
    "AU": "Darwin,Hobart,Cairns,Gold Coast,Newcastle,Geelong,Townsville,Alice Springs,Byron Bay",
    "NZ": "Queenstown,Christchurch,Dunedin,Hamilton,Tauranga,Rotorua,Napier",
    "IT": "Venice,Pisa,Siena,Verona,Bologna,Florence,Genoa,Bari,Catania,Palermo,Trieste,Cagliari,Rimini,Parma,Perugia,Padua,Como,Sorrento",
    "ES": "Madrid,Palma,Ibiza,Bilbao,Malaga,Granada,Alicante,San Sebastian,Las Palmas de Gran Canaria,Santa Cruz de Tenerife,Santiago de Compostela,Salamanca,Toledo,Valladolid,Vigo,Marbella",
    "FR": "Nice,Cannes,Strasbourg,Bordeaux,Lille,Rennes,Grenoble,Avignon,Biarritz,Versailles,Chamonix-Mont-Blanc,Ajaccio,Annecy",
    "DE": "Heidelberg,Freiburg,Bonn,Potsdam,Weimar,Kiel,Mainz,Karlsruhe,Augsburg,Regensburg,Wuerzburg,Ulm,Trier",
    "AT": "Salzburg,Innsbruck,Graz,Linz", "CH": "Davos,Basel,Lausanne,Luzern,Lugano,Zug,Sankt Gallen,Interlaken,Zermatt",
    "NL": "Rotterdam,The Hague,Utrecht,Eindhoven,Groningen,Maastricht,Delft,Leiden", "BE": "Antwerp,Gent,Brugge,Liege",
    "PT": "Porto,Faro,Funchal,Braga,Coimbra", "GR": "Thessaloniki,Irakleion,Rhodes,Corfu,Mykonos,Patra", "SE": "Gothenburg,Malmoe,Uppsala",
    "NO": "Bergen,Trondheim,Stavanger,Tromso", "DK": "Arhus,Odense,Aalborg", "FI": "Tampere,Turku,Oulu,Rovaniemi,Espoo", "IS": "Akureyri",
    "AE": "Dubai,Sharjah,Al Ain City,Ajman,Ras Al Khaimah,Fujairah", "SA": "Jeddah,Makkah,Madinah,Dammam,Khobar,Tabuk,Abha,Ta'if",
    "OM": "Salalah,Sohar", "KW": "Al Ahmadi,As Salimiyah,Hawalli", "BH": "Al Muharraq", "QA": "Al Wakrah,Al Khawr", "EG": "Alexandria,Giza,Hurghada,Sharm el-Sheikh,Luxor,Aswan",
    "TR": "Istanbul,Izmir,Antalya,Bursa,Trabzon,Bodrum,Adana,Konya", "PS": "Ramallah,Gaza,Hebron,Bethlehem", "IL": "Tel Aviv,Haifa,Eilat,Beersheba", "MA": "Casablanca,Marrakesh,Fes,Tangier,Agadir",
    "TH": "Phuket,Chiang Mai,Pattaya,Hua Hin,Krabi", "ID": "Denpasar,Surabaya,Bandung,Yogyakarta,Medan,Ubud", "VN": "Da Nang,Nha Trang,Hue,Haiphong,Ho Chi Minh City",
    "PH": "Cebu City,Davao,Makati City,Quezon City,Iloilo,Baguio", "MY": "George Town,Johor Bahru,Kuching,Kota Kinabalu,Malacca", "KR": "Busan,Incheon,Daegu,Daejeon,Gwangju,Jeju City,Ulsan,Suwon",
    "JP": "Osaka,Kyoto,Nagoya,Sapporo,Fukuoka,Kobe,Yokohama,Hiroshima,Nagasaki,Sendai,Nara-shi,Naha,Kanazawa,Kawasaki,Niigata,Kumamoto,Kagoshima",
    "CN": "Shanghai,Guangzhou,Shenzhen,Chengdu,Hangzhou,Wuhan,Xi'an,Suzhou,Nanjing,Tianjin,Chongqing,Qingdao,Xiamen,Dalian,Harbin,Kunming,Guilin,Lhasa,Sanya", "TW": "Kaohsiung,Taichung,Tainan",
    "IN": "Mumbai,Bengaluru,Hyderabad,Chennai,Kolkata,Pune,Ahmedabad,Jaipur,Gurugram,Noida,Kochi,Panjim,Lucknow,Surat,Varanasi,Agra,Chandigarh,Amritsar,Thiruvananthapuram,Coimbatore,Visakhapatnam",
    "PK": "Karachi,Lahore,Rawalpindi,Peshawar,Faisalabad", "BD": "Chattogram,Sylhet", "NP": "Pokhara", "MV": "Male",
    "BR": "Rio de Janeiro,Sao Paulo,Salvador,Fortaleza,Recife,Belo Horizonte,Porto Alegre,Curitiba,Florianopolis,Manaus", "AR": "Mendoza,Cordoba,Rosario,San Carlos de Bariloche,Ushuaia,Mar del Plata",
    "MX": "Cancun,Guadalajara,Monterrey,Tijuana,Playa del Carmen,Puerto Vallarta,Oaxaca,Merida,Puebla,Cabo San Lucas,Acapulco de Juarez", "CO": "Medellin,Cartagena,Cali,Barranquilla",
    "PE": "Cusco,Arequipa", "EC": "Guayaquil,Cuenca", "BO": "La Paz,Santa Cruz de la Sierra", "CL": "Valparaiso,Vina del Mar,Punta Arenas", "UY": "Punta del Este",
    "ZA": "Johannesburg,Cape Town,Durban,Gqeberha", "KE": "Mombasa", "NG": "Lagos,Kano,Ibadan,Port Harcourt", "GH": "Kumasi", "TZ": "Dar es Salaam,Zanzibar,Arusha", "CI": "Abidjan",
    "RU": "Saint Petersburg,Sochi,Vladivostok,Kazan,Novosibirsk,Yekaterinburg", "UA": "Lviv,Odesa,Kharkiv,Dnipro", "PL": "Krakow,Gdansk,Wroclaw,Poznan,Lodz", "CZ": "Brno,Ostrava,Karlovy Vary",
    "HR": "Split,Dubrovnik,Zadar", "RO": "Cluj-Napoca,Timisoara,Iasi,Brasov", "BG": "Plovdiv,Varna", "KZ": "Almaty", "UZ": "Samarkand,Bukhara", "KG": "Osh", "KH": "Siem Reap,Sihanoukville", "LA": "Luang Prabang", "MM": "Yangon,Mandalay", "GE": "Batumi", "LB": "Tripoli", "SY": "Aleppo", "IQ": "Basrah,Erbil,Mosul", "IR": "Mashhad,Isfahan,Shiraz,Tabriz",
}

# Capitals that GeoNames files as an ordinary city, as its own country table names them.
CAPITALS = {("IL", "Jerusalem"), ("PS", "East Jerusalem")}

FAMILIAR_COUNTRIES = {"US", "GB", "CA", "AU", "NZ", "IE", "DE", "AT", "CH", "FR", "IT", "ES", "JP", "KR"}
CITY_COUNT = 1000
LARGE_CITY = 300_000

# English everyday words and names of other things: these cities take their country or state, `Nice, France`.
WORDY_CITIES = {
    "angers", "batman", "bath", "derby", "essen", "hue", "hull", "male", "mobile", "nice", "orange", "reading", "sale", "split", "surprise", "the valley", "tours", "tyre", "van", "worms",
    "oral", "erode", "samba", "warder", "natal", "tamale", "hail", "ganja", "반", "вон", "вона", "воне", "ван", "вана", "ване", "вине", "виня", "кота", "коте", "коту", "коты", "кита", "ките", "киту", "киты",
    "бата", "бате", "батам", "батом", "франка", "франке", "франки", "франку", "отой", "гае", "вены", "лимы",
}

# The usual English name, by GeoNames' plain name and country, where neither CLDR's nor Wikidata's is it.
ENGLISH_NAMES = {
    ("Washington", "US"): "Washington", ("Quebec", "CA"): "Quebec City", ("GJong Hoi", "VN"): "Dong Hoi", ("Davao", "PH"): "Davao", ("Gaza", "PS"): "Gaza",
    ("Malacca", "MY"): "Malacca", ("Oaxaca", "MX"): "Oaxaca", ("Zanzibar", "TZ"): "Zanzibar", ("Iloilo", "PH"): "Iloilo", ("Mariehamn", "AX"): "Mariehamn",
    ("Freiburg", "DE"): "Freiburg", ("San Sebastian", "ES"): "San Sebastián", ("Nara-shi", "JP"): "Nara", ("Makati City", "PH"): "Makati", ("Hong Kong", "HK"): "Hong Kong",
    ("Palma", "ES"): "Palma", ("Sankt Gallen", "CH"): "St. Gallen", ("Yaren", "NR"): "Yaren", ("Gurugram", "IN"): "Gurugram", ("Las Palmas de Gran Canaria", "ES"): "Las Palmas",
    ("Al Muharraq", "BH"): "Muharraq", ("Al Ahmadi", "KW"): "Ahmadi", ("New York City", "US"): "New York", ("Kyiv", "UA"): "Kyiv", ("Mysuru", "IN"): "Mysore",
    ("Bengaluru", "IN"): "Bengaluru", ("Macau", "MO"): "Macao", ("Chamonix-Mont-Blanc", "FR"): "Chamonix", ("Marrakesh", "MA"): "Marrakesh", ("Quezon City", "PH"): "Quezon City",
}

# Wikidata items of cities that Wikidata ties to another GeoNames entry and names another way.
CITY_ITEMS = {
    ("Hong Kong", "HK"): "Q8646", ("Palma", "ES"): "Q8826", ("Sankt Gallen", "CH"): "Q25607", ("Nara-shi", "JP"): "Q169134", ("San Sebastian", "ES"): "Q10313",
    ("Makati City", "PH"): "Q1508", ("Juneau", "US"): "Q29445", ("Baguio", "PH"): "Q1822", ("Yaren", "NR"): "Q31026",
}

# Other names people type, by the city's English name in lowercase.
CITY_NICKNAMES = {
    "new york": ["New York City", "NYC", "Big Apple"], "los angeles": ["LA"], "san francisco": ["SF", "San Fran"], "washington": ["Washington DC", "Washington, DC", "Washington D.C.", "Washington, D.C.", "DC"],
    "las vegas": ["Vegas"], "philadelphia": ["Philly"], "new orleans": ["NOLA"], "bengaluru": ["Bangalore"], "mumbai": ["Bombay"], "kolkata": ["Calcutta"], "chennai": ["Madras"],
    "pune": ["Poona"], "varanasi": ["Benares"], "thiruvananthapuram": ["Trivandrum"], "kochi": ["Cochin"], "gurugram": ["Gurgaon"], "mysore": ["Mysuru"], "vadodara": ["Baroda"],
    "panaji": ["Goa", "Panjim"], "ho chi minh city": ["Saigon", "HCMC"], "kuala lumpur": ["KL"], "beijing": ["Peking"], "guangzhou": ["Canton"], "yangon": ["Rangoon"], "kyiv": ["Kiev"],
    "odesa": ["Odessa"], "kharkiv": ["Kharkov"], "lviv": ["Lvov"], "dnipro": ["Dnepropetrovsk"], "saint petersburg": ["St. Petersburg", "St Petersburg"], "ulaanbaatar": ["Ulan Bator"],
    "rio de janeiro": ["Rio"], "são paulo": ["Sampa"], "gqeberha": ["Port Elizabeth"], "johannesburg": ["Joburg", "Jo'burg"], "astana": ["Nur-Sultan"], "chittagong": ["Chattogram"],
    "copenhagen": ["Kobenhavn"], "cologne": ["Koln"], "munich": ["Munchen", "Muenchen"], "rome": ["Roma"], "milan": ["Milano"], "turin": ["Torino"], "venice": ["Venezia"], "florence": ["Firenze"],
    "naples": ["Napoli"], "vienna": ["Wien"], "prague": ["Praha"], "warsaw": ["Warszawa"], "lisbon": ["Lisboa"], "seville": ["Sevilla"], "zürich": ["Zuerich"], "geneva": ["Geneve"],
    "the hague": ["Den Haag"], "mexico city": ["CDMX", "Ciudad de Mexico"], "tel aviv": ["Tel Aviv-Yafo"], "the bronx": ["Bronx"], "salt lake city": ["SLC"], "birmingham, alabama": ["Birmingham AL"],
    "quebec city": ["Québec City"], "palma": ["Palma de Mallorca", "Mallorca", "Majorca"], "denpasar": ["Bali"], "frankfurt": ["Frankfurt am Main"], "tashkent": ["Toshkent"], "santa cruz de tenerife": ["Tenerife"],
    "las palmas": ["Las Palmas de Gran Canaria", "Gran Canaria"], "luxembourg": ["Luxembourg City"], "ahmadi": ["Al Ahmadi"], "muharraq": ["Al Muharraq"], "marrakesh": ["Marrakech"], "macao": ["Macau"],
}

# Names in other languages where the sources give a long form.
LOCAL_NAMES = {
    "washington": {"de": "Washington", "es": "Washington", "fr": "Washington", "it": "Washington", "ja": "ワシントン", "ko": "워싱턴", "ru": "Вашингтон", "zh-Hans": "华盛顿"},
    "dusseldorf": {"zh-Hans": "杜塞尔多夫"},
    "saitama": {"zh-Hans": "埼玉"},
    "niigata": {"zh-Hans": "新潟"},
    "sakai": {"zh-Hans": "堺"},
    "takatsuki": {"zh-Hans": "高槻"},
    "virginia beach": {"zh-Hans": "弗吉尼亚海滩"},
    "sejong": {"zh-Hans": "世宗"},
    "sham shui po": {"zh-Hans": "深水埗"},
    "fredericton": {"zh-Hans": "弗雷德里克顿"},
}


HOME = {"ja": "JP", "ko": "KR", "zh-Hans": "CN"}


def all_cities():
    archive = zipfile.ZipFile(io.BytesIO(download(GEONAMES + "cities5000.zip", "geonames/cities5000.zip")))
    fields = ["geoname", "name", "ascii", "others", "latitude", "longitude", "class", "feature", "country", "cc2", "state", "a2", "a3", "a4", "population", "elevation", "dem", "zone", "modified"]
    cities = [dict(zip(fields, row)) for row in geonames_rows(archive.read("cities5000.txt").decode())]
    for city in cities:
        city["population"] = int(city["population"])
        city["capital"] = city["feature"] == "PPLC" or (city["country"], city["ascii"]) in CAPITALS
        city["wanted"] = city["ascii"] in WANTED_CITIES.get(city["country"], "").split(",")
    return cities


def in_batches(rows, size, query, labels=False):
    batches = [rows[start:start + size] for start in range(0, len(rows), size)]
    with ThreadPoolExecutor(4) as pool:
        return [row for result in pool.map(lambda batch: sparql(query(batch), labels), batches) for row in result]


def add_fame(cities):
    """The Wikidata item of each city and the number of Wikipedias that write about it."""
    by_geoname = {city["geoname"]: city for city in cities}
    for city in cities:
        city["fame"], city["item"] = 0, CITY_ITEMS.get((city["ascii"], city["country"]))

    def keep(city, row):
        if (city["ascii"], city["country"]) in CITY_ITEMS:
            return
        found = (int(row["n"]), row["item"].rsplit("/", 1)[1])
        if found > (city["fame"], city["item"] or ""):
            city["fame"], city["item"] = found

    rows = in_batches(sorted(by_geoname, key=int), 400, lambda batch: (
        "SELECT ?gid ?item ?n WHERE { VALUES ?gid { %s } ?item wdt:P1566 ?gid; wikibase:sitelinks ?n. }" % " ".join(f'"{gid}"' for gid in batch)))
    for row in rows:
        keep(by_geoname[row["gid"]], row)

    # Wikidata ties some cities to the GeoNames entry of their district: those are found by name and country.
    unknown = defaultdict(list)
    for city in cities:
        if city["fame"] < 60 and (city["population"] >= 200_000 or city["capital"] or city["wanted"]):
            for name in {city["name"], city["ascii"], ENGLISH_NAMES.get((city["ascii"], city["country"]), city["name"])}:
                unknown[name, city["country"]].append(city)
    rows = in_batches(sorted(unknown), 60, lambda batch: (
        'SELECT ?name ?cc ?item ?n WHERE { hint:Query hint:optimizer "None". VALUES (?name ?cc) { %s } ?item rdfs:label ?name; wikibase:sitelinks ?n. '
        'FILTER(?n > 20) ?item wdt:P17 ?country. ?country wdt:P297 ?cc. ?item wdt:P625 []. }'
        % " ".join(f'({json.dumps(name, ensure_ascii=False)}@en "{country}")' for name, country in batch)))
    for row in rows:
        keep(max(unknown[row["name"], row["cc"]], key=lambda city: city["population"]), row)


def chosen_cities():
    largest = {}
    for city in sorted(all_cities(), key=lambda city: city["population"]):
        largest[city["ascii"], city["country"]] = city
    cities = [city for city in largest.values() if city["population"] >= 50_000 or city["capital"] or city["wanted"]]
    add_fame(cities)
    score = lambda city: city["fame"] * max(city["population"], 1) ** 0.2 * (1.25 if city["country"] in FAMILIAR_COUNTRIES else 1)
    cities.sort(key=lambda city: (-score(city), int(city["geoname"])))
    fixed = [city for city in cities if city["capital"] or city["wanted"]]
    ranked = [city for city in cities if not (city["capital"] or city["wanted"]) and city["feature"] != "PPLX"]
    large = [city for city in ranked if city["population"] >= LARGE_CITY]
    chosen = {city["geoname"] for city in fixed + ranked[:max(0, CITY_COUNT - len(fixed))] + large}
    seen = set()
    return [city for city in cities if city["geoname"] in chosen and not (city["item"] in seen or city["item"] and seen.add(city["item"]))]


def add_labels(cities):
    """Each city's names by language: CLDR's where the city names a time zone, then Wikidata's."""
    codes = {**{language: [language] for language in LANGUAGES}, "zh-Hans": ["zh-hans", "zh-cn", "zh"]}
    language_of = {code: language for language, group in codes.items() for code in group}
    items = sorted({city["item"] for city in cities if city["item"]}, key=lambda item: int(item[1:]))
    rows = in_batches(items, 250, lambda batch: (
        "SELECT ?item ?label WHERE { VALUES ?item { %s } ?item rdfs:label ?label. FILTER(LANG(?label) IN (%s)) }"
        % (" ".join("wd:" + item for item in batch), ", ".join(f'"{code}"' for code in language_of))), labels=True)
    labels = defaultdict(dict)
    for row in rows:
        labels[row["item"].rsplit("/", 1)[1]][row["label@"]] = row["label"]
    zones = {language: cldr("dates", language, "timeZoneNames")["dates"]["timeZoneNames"]["zone"] for language in LANGUAGES}
    for city in cities:
        *area, place = city["zone"].split("/")
        named = folded(city["name"]).lower().replace(" ", "_") == place.lower() or ENGLISH_NAMES.get((city["ascii"], city["country"]), "").replace(" ", "_") == place
        city["labels"] = {}
        for language, group in codes.items():
            names = []
            if named:
                entry = zones[language]
                for step in [*area, place]:
                    entry = entry.get(step, {})
                names.append(entry.get("exemplarCity", place.replace("_", " ") if language in {"de", "en", "es", "fr", "it"} else None))
            found = labels.get(city["item"], {})
            names.append(next((found[code] for code in group if code in found), None))
            city["labels"][language] = [name for name in names if name]


ADMINISTRATIVE = re.compile(r"\b(District|Municipality|Governorate|Prefecture|County|Region|Metropolitan|City Council|urban|Subdistrict|locality)\b", re.I)


def tidy(name, language, country):
    """A label without what sets it apart from its namesakes (`Washington, D.C.`), and in Chinese, Japanese and Korean without the word for city."""
    name = re.split(r", | \(|（", name)[0].strip()
    if country in {"CN", "JP", "TW", "KR"}:
        if language in {"ja", "zh-Hans"} and len(name) > 2:
            name = name.removesuffix("市")
        if language == "ko" and len(name) > 2:
            name = re.sub("(특별자치시|특별시|광역시|시)$", "", name)
    return name


# Wikidata has some Chinese names only in the traditional script: the characters those names use.
SIMPLIFIED = str.maketrans(
    "爾區茲維亞灘達別頓馬蘭庫圖納寧貝約貢奧賓萊濟魯蘇齊龍費紮諾呂萬臺園莊紐連聖羅倫薩聯島東灣廣門長陽縣鎮鄉蓋內烏瑪麗盧圍羅華錫亞爾蒂",
    "尔区兹维亚滩达别顿马兰库图纳宁贝约贡奥宾莱济鲁苏齐龙费扎诺吕万台园庄纽连圣罗伦萨联岛东湾广门长阳县镇乡盖内乌玛丽卢围罗华锡亚尔蒂")


def is_simplified(name):
    try:
        name.encode("gb2312")
        return True
    except UnicodeEncodeError:
        return False


def without_repeats(names):
    kept = {}
    for name in names:
        kept.setdefault(name.lower(), name)
    return list(kept.values())


def english_name(city):
    if name := ENGLISH_NAMES.get((city["ascii"], city["country"])):
        return name
    labels = [tidy(label, "en", city["country"]) for label in city["labels"]["en"] if not ADMINISTRATIVE.search(label)]
    return (labels or [city["name"]])[0].replace("’", "'").replace("ʻ", "'")


def add_russian_cases(cities, taken, local):
    """A case form that is another city's name (`Парижа`) or an English one stays with that city."""
    for city in cities:
        forms = [form for name in city["names"]["ru"][:2] for form in case_forms.russian_place(name)]
        city["names"]["ru"] += [form for form in dict.fromkeys(forms) if form.lower() not in taken and form.lower() not in WORDY_CITIES and local.setdefault(form.lower(), city["id"]) == city["id"]]


def name_cities(cities, country_names, state_names):
    """Gives each city its id and its names by language. A name belongs to 1 city: the best known one, and a city's main name comes before
    another's nickname. A city whose name is taken, or is an everyday word, takes its country (in the US its state) after a comma."""
    taken, ids, dropped, qualified = {}, set(), [], []
    for city in cities:
        name = english_name(city)
        if name.lower() in taken or name.lower() in WORDY_CITIES:
            area = state_names.get(f"US.{city['state']}") if city["country"] == "US" else country_names[city["country"]]
            if name.lower() in taken and not (city["capital"] or city["wanted"] or city["country"] in FAMILIAR_COUNTRIES) or f"{name}, {area}".lower() in taken:
                dropped.append(f"{name} ({city['country']})")
                continue
            qualified.append(f"{name}, {area}")
            city["names"], city["plain"] = {"en": [f"{name}, {area}", f"{name} {area}"]}, name
        else:
            city["names"], city["plain"] = {"en": [name]}, None
        identifier = folded(name).lower()
        if identifier in ids or identifier in WORDY_CITIES or city["plain"]:
            identifier += f" {folded(country_names[city['country']]).lower()}"
        if identifier in ids:
            identifier = folded(city["names"]["en"][1]).lower()
        city["id"] = identifier
        ids.add(identifier)
        for known in city["names"]["en"]:
            taken[known.lower()] = identifier
    named = [city for city in cities if "names" in city]
    for city in named:
        main = city["names"]["en"][0]
        others = CITY_NICKNAMES.get(main.lower(), [])
        if (city["plain"] or folded(main)).lower() in WORDY_CITIES:
            areas = [country_names[city["country"]], *(["UK"] if city["country"] == "GB" else [])]
            others = others + [f"{city['plain'] or folded(main)}{mark} {area}" for area in areas for mark in (",", "")]
        if not city["plain"]:
            others = [folded(main), *others, *(name for name in (city["name"], city["ascii"]) if "ue" not in name.lower() or "ue" in main.lower())]
            if main.startswith(("St. ", "Saint ")):
                rest = main.split(" ", 1)[1]
                others += [f"St. {rest}", f"St {rest}", f"Saint {rest}"]
        else:
            others = [folded(name) for name in city["names"]["en"]] + others
        for other in without_repeats(others):
            if taken.setdefault(other.lower(), city["id"]) == city["id"] and other.lower() not in WORDY_CITIES:
                city["names"]["en"].append(other)
        city["names"]["en"] = without_repeats(city["names"]["en"])
    for language in LANGUAGES:
        if language == "en":
            continue
        local = {}
        # A name written alike at home and abroad (`안산`, a city in Korea and one in China) is the one at home.
        nearest = sorted(named, key=lambda city: city["country"] != HOME.get(language))
        for full in (False, True):
            for city in nearest:
                labels = city["labels"][language]
                if language == "zh-Hans":
                    labels = [label for label in (label.translate(SIMPLIFIED) for label in labels) if is_simplified(label)]
                if ours := LOCAL_NAMES.get(city["id"], {}).get(language):
                    labels = [ours, *labels]
                labels = [label.replace("’", "'") for label in labels]
                names = [tidy(label, language, city["country"]) for label in labels] if not full else labels + [folded(label) for label in labels if language in {"de", "es", "fr", "it"}]
                kept = city["names"].setdefault(language, [])
                for name in names:
                    key = name.lower()
                    if key not in WORDY_CITIES and taken.get(key, city["id"]) == city["id"] and local.setdefault(key, city["id"]) == city["id"]:
                        kept.append(name)
                city["names"][language] = without_repeats(kept)
        if language == "ru":
            add_russian_cases(named, taken, local)
    print("cities named with their country or state:", "; ".join(sorted(qualified)), file=sys.stderr)
    print("cities left out, their name is another's:", "; ".join(sorted(dropped)), file=sys.stderr)
    return named


# Countries

COUNTRY_NAMES = {
    "US": ["United States", "USA", "US", "United States of America", "America"], "GB": ["United Kingdom", "UK", "Great Britain", "Britain"],
    "AE": ["United Arab Emirates", "UAE", "Emirates"], "SA": ["Saudi Arabia", "KSA"], "TR": ["Turkey", "Türkiye"], "NL": ["Netherlands", "The Netherlands", "Holland"],
    "KR": ["South Korea", "Korea", "Republic of Korea"], "KP": ["North Korea"], "CZ": ["Czechia", "Czech Republic"], "HK": ["Hong Kong"], "MO": ["Macao", "Macau"], "MM": ["Myanmar", "Burma"],
    "CD": ["DR Congo", "DRC", "Congo", "Democratic Republic of the Congo", "Congo-Kinshasa"], "CG": ["Republic of the Congo", "Congo-Brazzaville"], "CI": ["Ivory Coast", "Côte d'Ivoire"],
    "PS": ["Palestine"], "RU": ["Russia", "Russian Federation"], "CN": ["China", "PRC"], "VA": ["Vatican City", "Vatican", "Holy See"], "BA": ["Bosnia and Herzegovina", "Bosnia & Herzegovina", "Bosnia"],
    "MK": ["North Macedonia", "Macedonia"], "SZ": ["Eswatini", "Swaziland"], "CV": ["Cape Verde", "Cabo Verde"], "TL": ["Timor-Leste", "East Timor"], "NZ": ["New Zealand", "Aotearoa"],
    "GE": ["Georgia", "Republic of Georgia", "Sakartvelo"], "IE": ["Ireland", "Republic of Ireland"], "GM": ["Gambia", "The Gambia"], "BS": ["Bahamas", "The Bahamas"], "PH": ["Philippines", "The Philippines"],
    "FM": ["Micronesia", "Federated States of Micronesia"], "FK": ["Falkland Islands", "Falklands"], "MV": ["Maldives", "The Maldives"], "SX": ["Sint Maarten"], "MF": ["Saint Martin"], "SY": ["Syria"], "LA": ["Laos"],
    "TT": ["Trinidad and Tobago", "Trinidad & Tobago", "Trinidad", "Tobago"], "AG": ["Antigua and Barbuda", "Antigua & Barbuda", "Antigua", "Barbuda"], "KN": ["Saint Kitts and Nevis", "St. Kitts & Nevis", "Saint Kitts"],
    "VC": ["Saint Vincent and the Grenadines", "St. Vincent & Grenadines", "Saint Vincent"], "ST": ["São Tomé and Príncipe", "São Tomé & Príncipe"], "TC": ["Turks and Caicos Islands", "Turks & Caicos Islands", "Turks and Caicos"],
}


# Everyday names in the other languages, and German and French names with the article that follows `in` and `aux`.
LOCAL_COUNTRY_NAMES = {
    "GB": "Großbritannien,Grossbritannien,Grande-Bretagne,Gran Bretaña,Gran Bretagna,Inghilterra,Inglaterra,Angleterre,Англия,Британия,영국,英國,イギリス,英国",
    "US": "den USA,die USA,EE. UU.,EEUU,EE.UU.,Estados Unidos de América,Stati Uniti d'America,États-Unis d'Amérique,Amerika,America,Amérique,США,Америка,アメリカ,米国",
    "NL": "Holland,Hollande,Holanda,Olanda,den Niederlanden,Голландия,オランダ", "CH": "der Schweiz", "TR": "der Türkei", "UA": "der Ukraine", "SK": "der Slowakei", "MN": "der Mongolei",
    "PH": "den Philippinen", "AE": "den Emiraten,VAE,den VAE,Emirats,Emiratos,Emirati,EAU,ОАЭ,Эмираты,UAE,아랍에미리트,阿联酋", "IR": "dem Iran", "IQ": "dem Irak", "LB": "dem Libanon", "CZ": "Tschechische Republik,República Checa,Чешская Республика",
    "RU": "РФ,Российская Федерация,러시아", "CN": "КНР", "KR": "Südkorea,Corée du Sud,Corea del Sur,Corea del Sud,Корея,한국,韩国,韓国", "KP": "Nordkorea,Corée du Nord,Corea del Norte,Corea del Nord,КНДР,북한,朝鲜,北朝鮮",
    "BY": "Белоруссия", "CI": "Costa de Marfil,Costa d'Avorio,Берег Слоновой Кости", "SA": "KSA,Саудовская Аравия,沙特", "NZ": "Neuseeland,ニュージーランド",
}


def local_country_names(code, local, taken):
    """What people write besides CLDR's name in each language; the file of a language holds a single name, so these go with the shared ones."""
    names = [name for name in LOCAL_COUNTRY_NAMES.get(code, "").split(",") if name]
    russian = [local["ru"], *(name for name in names if re.search("[а-я]", name))]
    return [name for name in [*names, *(form for name in russian for form in case_forms.russian_place(name))] if name.lower() not in taken]


def all_countries(capitals):
    territories = {language: cldr("localenames", language, "territories")["localeDisplayNames"]["territories"] for language in LANGUAGES}
    money = cldr("numbers", "en", "currencies")["numbers"]["currencies"]
    countries = []
    fields = ["code", "iso3", "number", "fips", "country", "capital", "area", "population", "continent", "tld", "currency"]
    for row in geonames_rows(download(GEONAMES + "countryInfo.txt", "geonames/countryInfo.txt").decode()):
        record = dict(zip(fields, row))
        code = record["code"]
        if code not in capitals or code not in territories["en"] or not record["currency"]:
            continue
        names = COUNTRY_NAMES.get(code) or [territories["en"].get(f"{code}-alt-short") or territories["en"][code]]
        names = [form for name in names for form in (name, folded(name), *spellings(name))]
        if code in ARTICLED:
            names += [f"the {name}" for name in names if not name.startswith("The ") and (name.isupper() or name.startswith("United") or name[-1] in "sc")]
        symbols = money.get(record["currency"], {})
        countries.append({
            "code": code, "names": without_repeats(name.replace("’", "'") for name in names), "currency": record["currency"],
            "symbol": symbols.get("symbol-alt-narrow") or symbols.get("symbol") or record["currency"],
            "local": {language: territories[language].get(f"{code}-alt-short" if code in {"HK", "MO", "PS", "MM"} else code) or territories[language][code] for language in LANGUAGES},
        })
    return countries


# Countries people write with an article.
ARTICLED = {"US", "GB", "AE", "NL", "PH", "BS", "GM", "MV", "CZ", "CD", "DO", "VA"}


def spellings(name):
    if name.startswith("St. "):
        yield from (f"St {name[4:]}", f"Saint {name[4:]}")
    if " & " in name:
        for spelled in (name, *([f"Saint {name[4:]}", f"St {name[4:]}"] if name.startswith("St. ") else [])):
            yield spelled.replace(" & ", " and ")


# States, provinces and nations

# The short names people type. Those that are words, IN, OR, ME, HI, OK, OH, LA, DE, AL, ID, ON, ACT and AB, or units, MB and NS, are left out, and
# so are Canadian ones few type.
REGION_SHORT_NAMES = {
    "US": {"Alaska": "AK", "Arizona": "AZ", "Arkansas": "AR", "California": "CA", "Colorado": "CO", "Connecticut": "CT", "Florida": "FL", "Georgia": "GA", "Illinois": "IL", "Iowa": "IA", "Kansas": "KS",
           "Kentucky": "KY", "Maryland": "MD", "Massachusetts": "MA", "Michigan": "MI", "Minnesota": "MN", "Mississippi": "MS", "Missouri": "MO", "Montana": "MT", "Nebraska": "NE", "Nevada": "NV",
           "New Hampshire": "NH", "New Jersey": "NJ", "New Mexico": "NM", "New York": "NY", "North Carolina": "NC", "North Dakota": "ND", "Pennsylvania": "PA", "Rhode Island": "RI", "South Carolina": "SC",
           "South Dakota": "SD", "Tennessee": "TN", "Texas": "TX", "Utah": "UT", "Vermont": "VT", "Virginia": "VA", "Washington": "WA", "West Virginia": "WV", "Wisconsin": "WI", "Wyoming": "WY",
           "Alabama": "", "Delaware": "", "Hawaii": "", "Idaho": "", "Indiana": "", "Louisiana": "", "Maine": "", "Ohio": "", "Oklahoma": "", "Oregon": ""},
    "CA": {"Alberta": "", "British Columbia": "BC", "Manitoba": "", "New Brunswick": "", "Newfoundland and Labrador": "Newfoundland", "Northwest Territories": "NWT", "Nova Scotia": "", "Nunavut": "",
           "Ontario": "", "Prince Edward Island": "PEI", "Quebec": "QC", "Saskatchewan": "", "Yukon": ""},
    "AU": {"New South Wales": "NSW", "Victoria": "VIC", "Queensland": "QLD", "Western Australia": "", "South Australia": "", "Tasmania": "TAS", "Northern Territory": "", "Australian Capital Territory": ""},
}

# Name, capital, zone.
OTHER_REGIONS = [
    ("England", "London", "Europe/London"), ("Scotland", "Edinburgh", "Europe/London"), ("Wales", "Cardiff", "Europe/London"), ("Northern Ireland", "Belfast", "Europe/London"),
    ("Bavaria", "Munich", "Europe/Berlin"), ("Saxony", "Dresden", "Europe/Berlin"), ("Hesse", "Wiesbaden", "Europe/Berlin"),
    ("Catalonia", "Barcelona", "Europe/Madrid"), ("Andalusia", "Seville", "Europe/Madrid"), ("Basque Country", "Vitoria-Gasteiz", "Europe/Madrid"), ("Galicia", "Santiago de Compostela", "Europe/Madrid"),
    ("Canary Islands", "Las Palmas", "Atlantic/Canary"), ("Balearic Islands", "Palma", "Europe/Madrid"), ("Azores", "Ponta Delgada", "Atlantic/Azores"), ("Madeira", "Funchal", "Atlantic/Madeira"),
    ("Sicily", "Palermo", "Europe/Rome"), ("Sardinia", "Cagliari", "Europe/Rome"), ("Tuscany", "Florence", "Europe/Rome"), ("Lombardy", "Milan", "Europe/Rome"),
    ("Brittany", "Rennes", "Europe/Paris"), ("Normandy", "Rouen", "Europe/Paris"), ("Corsica", "Ajaccio", "Europe/Paris"), ("Flanders", "Brussels", "Europe/Brussels"), ("Wallonia", "Namur", "Europe/Brussels"),
    ("Kerala", "Thiruvananthapuram", "Asia/Kolkata"), ("Maharashtra", "Mumbai", "Asia/Kolkata"), ("Karnataka", "Bengaluru", "Asia/Kolkata"), ("Tamil Nadu", "Chennai", "Asia/Kolkata"), ("Gujarat", "Gandhinagar", "Asia/Kolkata"),
    ("Hokkaido", "Sapporo", "Asia/Tokyo"), ("Okinawa", "Naha", "Asia/Tokyo"), ("Sabah", "Kota Kinabalu", "Asia/Kuching"), ("Sarawak", "Kuching", "Asia/Kuching"), ("Easter Island", "Hanga Roa", "Pacific/Easter"),
]


def regions(cities):
    """The capital of a US, Canadian or Australian state is its GeoNames seat of government."""
    codes = {row[0]: row[1] for row in geonames_rows(download(GEONAMES + "admin1CodesASCII.txt", "geonames/admin1.txt").decode())}
    seats = {(city["country"], codes.get(f"{city['country']}.{city['state']}")): city for city in cities if city["feature"] in {"PPLA", "PPLC"}}
    rows = []
    for country, names in REGION_SHORT_NAMES.items():
        for name, short in names.items():
            seat = seats.get((country, name)) or seats[country, {"Quebec": "Quebec", "Yukon": "Yukon"}[name]]
            rows.append({"name": name, "names": [short] if short else [], "capital": ENGLISH_NAMES.get((seat["ascii"], country), seat["name"]), "zone": seat["zone"]})
    rows += [{"name": name, "names": [], "capital": capital, "zone": zone} for name, capital, zone in OTHER_REGIONS]
    return rows


# Airports

# Codes match in any letter case, so these, all words people type, are left out.
WORDY_CODES = set("""
    ace act add age air ale all alp and ant any apt are arm art ask bad bag bah bar bat bay bed bee beg ben bet bid big bin bit bob bod bog bon boo bow box boy bud bug bum bun bus but buy bye cab
    can cap car cat cay cob cod con coo cop cos cot cow cry cub cue cup cur cut dab dad dal dam day deb den did die dig dim din dip dog dot dry due dug ear eat ebb egg ego elf elk elm end era eve eye fan far fat fax fed fee
    few fez fig fin fit fix flu fly foe fog for fox fry fun fur gag gal gan gap gas gel gem get gig gin god got gum gun gut guy gym had ham has hat hay hem hen her hey hid him hip his hit hog hop hot how
    hub hug hut ice ill ink inn ion its jam jan jar jaw jet job jog joy jug key kid kin kit lab lad lag lap law lay led leg let lid lie lip lit log lot low mad man map mar mat may men met mid mix mob
    mom mop mud mug nag nan nap nat nay net new nil nod nor not now nun nut oak oar oat odd ode off oil old one opt ore our out owe owl own pad pan pap par pat paw pay pea pee peg pen pep per pet pew pie
    pig pin pit pod pop pot pro pub pun pup pus put rag ram ran rap rat raw ray red rib rid rig rim rip rob roc rod rot row rub rug rum run rye sad sag sal sap sat saw say sea see set sew she shy sic sir sit six ski
    sky sob sod son sow spa spy sub sue sum sun tab tag tan tap tar tax tea ten the thy tie tin tip toe tom ton too top tow toy try tub tug tun two use van vat vet via vow war was wax way web wed wee wet who why
    wig win wit won wow yam yap yaw yes yet you yow zag zip zoo avg max min sec mon tue thu fri feb apr jun jul aug sep oct nov dec exp abs log tan
""".split()) - {"den"}

# The city an airport serves, where neither its name nor its municipality says so.
AIRPORT_CITIES = {"NRT": "tokyo"}

AIRPORT_NICKNAMES = {
    "LHR": ["Heathrow"], "LGW": ["Gatwick"], "STN": ["Stansted"], "LTN": ["Luton"], "LCY": ["London City Airport"], "LGA": ["LaGuardia", "La Guardia"], "JFK": ["John F Kennedy", "Kennedy Airport"], "EWR": ["Newark Airport"],
    "ORD": ["O'Hare", "Chicago O'Hare"], "IAD": ["Dulles"], "DCA": ["Reagan National"], "BOS": ["Logan Airport"], "CDG": ["Charles de Gaulle", "Roissy"], "ORY": ["Orly"], "AMS": ["Schiphol"], "NRT": ["Narita"], "HND": ["Haneda"],
    "SIN": ["Changi"], "ICN": ["Incheon Airport"], "GMP": ["Gimpo"], "FCO": ["Fiumicino"], "CIA": ["Ciampino"], "MXP": ["Malpensa"], "LIN": ["Linate"], "BCN": ["El Prat"], "YYZ": ["Pearson"], "TLV": ["Ben Gurion"],
    "SVO": ["Sheremetyevo"], "DME": ["Domodedovo"], "VKO": ["Vnukovo"], "ARN": ["Arlanda"], "CPH": ["Kastrup"], "OSL": ["Gardermoen"], "BKK": ["Suvarnabhumi"], "DMK": ["Don Mueang"], "PHX": ["Sky Harbor"],
    "ATL": ["Hartsfield-Jackson"], "KIX": ["Kansai"], "SAW": ["Sabiha Gokcen"], "GRU": ["Guarulhos"], "CGH": ["Congonhas"], "EZE": ["Ezeiza"], "TPE": ["Taoyuan"], "PVG": ["Pudong"], "SHA": ["Hongqiao"],
}


def distance(a, b):
    """Kilometres between 2 (latitude, longitude) points."""
    (lat1, long1), (lat2, long2) = ([radians(x) for x in point] for point in (a, b))
    return 12742 * asin(sqrt(sin((lat2 - lat1) / 2) ** 2 + cos(lat1) * cos(lat2) * sin((long2 - long1) / 2) ** 2))


def airports(cities, place_names):
    by_country = defaultdict(list)
    for city in cities:
        by_country[city["country"]].append(city)
    rows, wordy, flat = [], [], []
    for row in csv.DictReader(io.StringIO(download(AIRPORTS, "airports.csv").decode())):
        code = row["iata_code"]
        if row["type"] != "large_airport" or row["scheduled_service"] != "yes" or not code:
            continue
        point = (float(row["latitude_deg"]), float(row["longitude_deg"]))
        served = folded(row["municipality"]).lower()
        near = [(distance(point, (float(city["latitude"]), float(city["longitude"]))), city) for city in by_country[row["iso_country"]]]
        near = [(kilometres, city) for kilometres, city in near if kilometres < 80]
        called = folded(row["name"]).lower()
        named = [pair for pair in near if AIRPORT_CITIES.get(code) == pair[1]["id"]] or [pair for pair in near if called.startswith(folded(city_plain(pair[1])).lower() + " ")]
        named = named or [pair for pair in near if any(folded(name).lower() in served for name in (city_plain(pair[1]), pair[1]["ascii"]))]
        close = [pair for pair in near if pair[0] < 40]
        if not named and not close:
            continue
        city = min(named, key=lambda pair: pair[0])[1] if named else max(close, key=lambda pair: pair[1]["population"])[1]
        if code.lower() in WORDY_CODES:
            wordy.append(code)
            continue
        if not row["elevation_ft"]:
            flat.append(code)
            continue
        name = row["name"].replace("’", "'").strip()
        others = without_repeats([name, *AIRPORT_NICKNAMES.get(code, [])])
        rows.append({
            "code": code, "name": name, "names": [other for other in others if other.lower() not in place_names] or None, "city": city["id"],
            "elevation": round(int(row["elevation_ft"]) * 0.3048), "longitude": row["longitude_deg"], "latitude": row["latitude_deg"],
        })
    rows.sort(key=lambda row: row["code"])
    print("airport codes left out, everyday words:", " ".join(sorted(wordy)), file=sys.stderr)
    print("airports left out, no elevation:", " ".join(sorted(flat)), file=sys.stderr)
    return rows


def city_plain(city):
    return city["plain"] or city["names"]["en"][0]


def write_places():
    everywhere = all_cities()
    capitals = {city["country"]: city for city in everywhere if city["capital"]}
    countries = all_countries(capitals)
    country_names = {country["code"]: country["names"][0] for country in countries}
    states = {row[0]: row[1] for row in geonames_rows(download(GEONAMES + "admin1CodesASCII.txt", "geonames/admin1.txt").decode())}
    cities = [city for city in chosen_cities() if city["country"] in country_names]
    add_labels(cities)
    for country in countries:
        country["names"] = without_repeats([*country["names"], *local_country_names(country["code"], country["local"], {name.lower() for other in countries if other is not country for name in other["names"]})])
    cities = name_cities(cities, country_names, states)
    seat = {city["country"]: city for city in cities if city["capital"]}
    write("tables/cities", [{"id": city["id"], "country": city["country"], "zone": city["zone"], "latitude": city["latitude"], "longitude": city["longitude"]} for city in cities])
    write("tables/countries", [
        {"code": country["code"], "name": country["names"][0], "names": country["names"][1:] or None, "capital": city_plain(seat[country["code"]]), "zone": seat[country["code"]]["zone"],
         "currency": country["currency"], "symbol": country["symbol"]} for country in countries])
    areas = regions(everywhere)
    write("tables/regions", areas)
    for language in LANGUAGES:
        write(f"{language}/cities", {city["id"]: city["names"][language] for city in cities if city["names"][language]})
        write(f"{language}/countries", {country["code"]: country["names"][0] if language == "en" else country["local"][language].replace("’", "'") for country in countries})
    names = {name.lower() for city in cities for name in city["names"]["en"]} | {name.lower() for country in countries for name in country["names"]}
    names |= {name.lower() for area in areas for name in (area["name"], *area["names"])}
    write("tables/airports", airports(cities, names))


# Money

# Replaced currencies, whose names go to the ones that replaced them.
OLD_CURRENCIES = {"ANG", "CUC", "HRK", "LTL", "LVL", "SLL", "STD", "ZMK", "ZWL"}


def currency_codes():
    """The currencies the package has a unit for."""
    source = (ROOT / "Sources/Raqam/Core/Identifiers.swift").read_text()
    return re.findall(r"^\s*case currency([A-Z]{3,5})$", source, re.M)


# Words the sources give that would read a sentence as money: `I won $50`.
WORDY_MONEY = {"en": {"won"}, "ja": {"金", "銀"}, "ko": {"금"}, "zh-Hans": {"银"}}
# Names that are a place once their bracket is gone.
PLACES_FOR_MONEY = {("ko", "CLF"), ("zh-Hans", "CLF"), ("ja", "FKP")}

CRYPTO_NAMES = {
    "ADA": "Cardano", "AVAX": "Avalanche", "BCH": "Bitcoin Cash", "BNB": "Binance Coin", "BSV": "Bitcoin SV", "BTC": "Bitcoin", "DASH": "", "DOGE": "Dogecoin", "DOT": "Polkadot", "EOS": "", "ETC": "Ethereum Classic",
    "ETH": "Ethereum", "LINK": "Chainlink", "LTC": "Litecoin", "LUNA": "", "NEO": "", "POL": "Polygon", "SHIB": "Shiba Inu", "SOL": "Solana", "TON": "Toncoin", "TRX": "Tron", "UNI": "Uniswap", "USDT": "Tether",
    "XLM": "Stellar Lumens", "XMR": "Monero", "XRP": "Ripple",
}

# The currency most people mean by a sign. `$` and `¥` are not here: they follow the locale, and a sign listed with a currency beats the
# locale's (`$5` would be 5 US dollars in Australia). `dollar` follows the locale in the code too, and a bare `pound` is the weight.
SIGNS = {"£": "GBP", "₩": "KRW", "€": "EUR", "zł": "PLN", "Kč": "CZK", "R$": "BRL"}
LOCAL_SIGNS = {"$", "¥", "￥"}

EVERYDAY_MONEY = {
    "en": {
        "USD": "bucks,buck,greenbacks,US$,american dollar,american dollars", "GBP": "quid,sterling,pound sterling,pounds sterling,pounds stg,british pound,british pounds,uk pounds",
        "EUR": "euro,euros", "JPY": "yen", "CNY": "yuan,renminbi,rmb,chinese renminbi", "INR": "rupee,rupees", "MXN": "peso,pesos,MX$", "CHF": "franc,francs,swiss francs",
        "KRW": "korean won,korean wons", "ZAR": "rand,rands", "THB": "baht,bahts", "VND": "dong,dongs", "TRY": "lira,liras", "RUB": "ruble,rubles,rouble,roubles,russian rouble,russian roubles",
        "ILS": "shekel,shekels,israeli shekel,israeli shekels", "PLN": "zloty,zlotys,zloties,polish zloties", "HUF": "forint,forints", "CZK": "koruna,korunas,koruny,czech crown,czech crowns",
        "UAH": "hryvnia,hryvnias", "AED": "dirham,dirhams,uae dirham,uae dirhams,emirati dirham,emirati dirhams", "SAR": "riyal,riyals,saudi rial,saudi rials",
        "SEK": "krona,kronor,swedish crown,swedish crowns", "DKK": "krone,kroner,danish crown,danish crowns", "BRL": "reais,brazilian real,brazilian reais,real brasileiro", "NGN": "naira,nairas",
        "IDR": "rupiah,rupiahs", "MYR": "ringgit,ringgits", "PHP": "philippine peso,philippine pesos", "AUD": "aussie dollar,aussie dollars,A$,AU$", "NZD": "kiwi dollar,kiwi dollars,NZ$",
        "BTC": "bitcoins", "ETH": "ether", "XAU": "ounces of gold,ounce of gold", "XAG": "ounces of silver,ounce of silver", "BYN": "belarusian ruble,belarusian rubles", "CAD": "C$,CA$", "HKD": "HK$",
        "SGD": "S$,SG$", "TWD": "NT$,taiwan dollar,taiwan dollars,taiwanese dollar,taiwanese dollars", "GYD": "guyanese dollar,guyanese dollars",
        "TTD": "trinidad dollar,trinidad dollars,trinidadian dollar,trinidadian dollars", "BAM": "bosnian mark,bosnian marks,convertible mark,convertible marks",
        "SHP": "saint helena pound,saint helena pounds,st helena pound,st helena pounds", "GGP": "guernsey pound,guernsey pounds", "JEP": "jersey pound,jersey pounds",
        "IMP": "manx pound,manx pounds,isle of man pound,isle of man pounds", "NOK": "norwegian crown,norwegian crowns", "ISK": "icelandic crown,icelandic crowns",
        "ZMW": "zambian kwacha,zambian kwachas", "GHS": "cedi,cedis", "KZT": "tenge", "MMK": "kyat,kyats", "GEL": "lari", "GMD": "dalasi", "ETB": "birr", "BDT": "taka", "KHR": "riel,riels",
        "MNT": "tugrik,tugriks", "HNL": "lempira,lempiras", "GTQ": "quetzal,quetzales,quetzals", "BOB": "boliviano,bolivianos", "PYG": "guarani,guaranies", "PAB": "balboas",
        "CRC": "colones,costa rican colones", "PEN": "peruvian soles,soles", "VES": "bolivars,bolivares", "RON": "romanian lei", "AZN": "manat,manats", "KGS": "kyrgyzstani som", "UZS": "uzbek sum",
        "XAF": "central african franc,central african francs", "XOF": "west african franc,west african francs",
    },
    "de": {
        "GBP": "pfund sterling,britische pfund,pfund stg", "JPY": "yen", "CNY": "yuan,renminbi", "RUB": "rubel,rubeln", "CHF": "franken", "INR": "rupien,rupie", "TRY": "lira", "PLN": "zloty",
        "USD": "us-dollar,amerikanische dollar,amerikanischer dollar,us dollar", "BTC": "bitcoins", "THB": "baht", "HUF": "forint", "ILS": "schekel,israelischer schekel,israelische schekel",
        "AED": "dirham", "VND": "dong", "KZT": "tenge", "UAH": "hrywnja,hrywna,griwna", "MXN": "peso,pesos", "TTD": "trinidad-dollar", "BAM": "konvertible mark,bosnische mark",
        "SHP": "sankt-helena-pfund,helena-pfund", "BGN": "lewa,bulgarische lewa", "NGN": "naira", "MYR": "ringgit", "IDR": "rupiah", "NZD": "neuseeländischer dollar,neuseeländische dollar",
        "SGD": "singapurischer dollar,singapurische dollar", "TWD": "taiwan-dollar,taiwanischer dollar,taiwanische dollar", "KRW": "won,koreanische won,koreanischer won", "HKD": "hongkong dollar",
        "SAR": "saudi-riyal,saudische riyal,saudischer riyal", "BRL": "brasilianische reais,reais", "CRC": "costa-ricanische colones", "CZK": "tschechenkronen", "GGP": "guernsey-pfund",
        "JEP": "jersey-pfund", "IMP": "isle-of-man-pfund,manx-pfund", "RON": "rumänische lei", "KES": "kenianischer schilling,kenianische schilling",
        "UGX": "ugandischer schilling,ugandische schilling", "TZS": "tansanischer schilling,tansanische schilling", "JMD": "jamaikanischer dollar,jamaikanische dollar",
        "KWD": "kuwaitischer dinar,kuwaitische dinar", "BHD": "bahrainischer dinar,bahrainische dinar", "QAR": "katarischer riyal,katarische riyal",
        "AZN": "aserbaidschanischer manat,aserbaidschanische manat", "NAD": "namibischer dollar,namibische dollar", "LKR": "sri-lankische rupie,sri-lankische rupien", "ETH": "ether",
    },
    "es": {
        "EUR": "euro,euros", "USD": "dólar,dólares,dolar,dolares,dólar americano,dólares americanos,US$", "GBP": "libras esterlinas,libra esterlina,libra británica,libras británicas",
        "JPY": "yen,yenes", "MXN": "peso,pesos", "CNY": "yuan,yuanes,renminbi,yuan chino,yuanes chinos", "RUB": "rublo,rublos", "CHF": "franco,francos", "BTC": "bitcoins",
        "THB": "baht,bahts,baht tailandés,bahts tailandeses", "PLN": "zloty,zlotys,zloty polaco,zlotys polacos", "INR": "rupia,rupias", "HUF": "forinto,forintos",
        "ILS": "shekel,shekels,séquel,séqueles,shekel israelí,shekels israelíes", "AED": "dírham,dírhams,dírham emiratí,dírhams emiratíes,dírham de los emiratos,dírhams de los emiratos",
        "BAM": "marco convertible,marcos convertibles,marco bosnio,marcos bosnios", "TTD": "dólar trinitense,dólares trinitenses,dólar de trinidad,dólares de trinidad", "PEN": "soles",
        "GTQ": "quetzal,quetzales", "HNL": "lempira,lempiras", "PYG": "guaraní,guaraníes", "BOB": "boliviano,bolivianos", "CRC": "colones", "VES": "bolívares", "PAB": "balboas",
        "KRW": "won,wones,won coreano,wones coreanos", "TRY": "lira,liras", "VND": "dong,dongs", "GGP": "libra de guernsey,libras de guernsey", "JEP": "libra de jersey,libras de jersey",
        "IMP": "libra manesa,libras manesas,libra de la isla de man,libras de la isla de man", "UAH": "grivna,grivnas", "ZAR": "rand,rands", "NIO": "córdobas", "RON": "lei rumanos",
        "ETH": "ether,ethers",
    },
    "fr": {
        "USD": "dollar américain,dollars américains,dollar us,dollars us,US$", "GBP": "livre sterling,livres sterling,livre britannique,livres britanniques,livre anglaise,livres anglaises",
        "JPY": "yen,yens", "CHF": "franc,francs", "CNY": "yuan,yuans,renminbi,yuan chinois,yuans chinois", "RUB": "rouble,roubles", "BTC": "bitcoins", "THB": "baht,bahts",
        "PLN": "zloty,zlotys,zloty polonais,zlotys polonais", "INR": "roupie,roupies", "HUF": "forint,forints", "ILS": "shekel,shekels,shekel israélien,shekels israéliens", "MXN": "peso,pesos",
        "TRY": "lire turque,lires turques", "KRW": "won,wons,won coréen,wons coréens", "VND": "dong,dongs", "ZAR": "rand,rands",
        "TTD": "dollar trinidadien,dollars trinidadiens,dollar de trinidad,dollars de trinidad,dollar de trinité,dollars de trinité",
        "BAM": "mark convertible,marks convertibles,mark bosniaque,marks bosniaques", "PGK": "kina papou,kinas papous", "TOP": "pa'anga", "XAG": "once d'argent,onces d'argent",
        "XAU": "once d'or,onces d'or", "GGP": "livre de guernesey,livres de guernesey", "JEP": "livre de jersey,livres de jersey",
        "IMP": "livre mannoise,livres mannoises,livre de l'île de man,livres de l'île de man", "UAH": "hryvnia,hryvnias", "SGD": "dollar singapourien,dollars singapouriens",
        "HKD": "dollar hongkongais,dollars hongkongais", "TWD": "dollar taïwanais,dollars taïwanais", "AED": "dirham émirati,dirhams émiratis", "XOF": "cfa", "RON": "lei roumains",
        "ETH": "ether,ethers",
    },
    "it": {
        "USD": "dollaro,dollari,dollaro americano,dollari americani,dollaro usa,dollari usa,US$", "GBP": "sterlina,sterline,sterlina inglese,sterline inglesi", "JPY": "yen", "CHF": "franco,franchi",
        "CNY": "yuan,renminbi,yuan cinese,yuan cinesi", "RUB": "rublo,rubli", "THB": "baht", "PLN": "zloty,zloty polacchi", "INR": "rupia,rupie", "HUF": "forint,fiorino ungherese,fiorini ungheresi",
        "ILS": "shekel,shekel israeliano,shekel israeliani", "AED": "dirham,dirham degli emirati", "KRW": "won", "VND": "dong", "ZAR": "rand", "TTD": "dollaro di trinidad,dollari di trinidad",
        "BAM": "marco convertibile,marchi convertibili,marco bosniaco,marchi bosniaci", "SHP": "sterlina di santa elena,sterline di santa elena", "GGP": "sterlina di guernsey,sterline di guernsey",
        "JEP": "sterlina di jersey,sterline di jersey", "IMP": "sterlina di man,sterline di man,sterlina dell'isola di man,sterline dell'isola di man", "TRY": "lira turca,lire turche", "STD": "dobra",
        "UAH": "grivnia,grivnie", "XAG": "once d'argento,oncia d'argento", "XAU": "once d'oro,oncia d'oro", "MXN": "pesos,pesos messicani", "BTC": "bitcoin",
    },
    "ja": {
        "JPY": "円,日本円", "USD": "ドル,米ドル,米国ドル,アメリカドル", "EUR": "ユーロ,欧州ユーロ", "GBP": "英ポンド,イギリスポンド,英国ポンド", "CNY": "元,人民元,中国元,人民幣", "KRW": "ウォン,大韓民国ウォン", "BTC": "ビットコイン", "ETH": "イーサリアム", "TWD": "台湾ドル",
        "HKD": "香港ドル", "THB": "バーツ", "RUB": "ルーブル", "INR": "ルピー", "TRY": "リラ,トルコリラ", "CHF": "フラン", "AUD": "豪ドル", "CAD": "加ドル", "NZD": "nzドル,ニュージードル", "SGD": "星ドル", "PLN": "ズウォティ,ズロチ,ポーランドズロチ",
        "HUF": "フォリント", "MYR": "リンギット,リンギ", "IDR": "ルピア", "VND": "ドン", "ZAR": "ランド", "BRL": "レアル", "AED": "ディルハム,uaeディルハム", "SAR": "リヤル,サウジリアル,サウジアラビアリヤル", "ILS": "シェケル,イスラエルシェケル",
        "UAH": "フリヴニャ,ウクライナフリヴニャ", "KZT": "テンゲ", "CZK": "コルナ", "FKP": "フォークランドポンド,フォークランド諸島ポンド", "GGP": "ガーンジーポンド", "JEP": "ジャージーポンド", "IMP": "マン島ポンド,マンクスポンド", "BAM": "兌換マルク", "TTD": "トリニダードドル",
        "MOP": "パタカ",
    },
    "ko": {
        "KRW": "원,한국 원,원화", "USD": "달러,미국 달러,미 달러,달러화,미화", "EUR": "유로,유로화", "JPY": "엔,엔화,일본 엔", "CNY": "위안,위안화,인민폐", "GBP": "영국 파운드,파운드화", "BTC": "비트코인", "ETH": "이더리움", "THB": "바트", "RUB": "루블",
        "INR": "루피", "TRY": "리라,터키 리라", "CHF": "프랑,스위스 프랑", "MYR": "링깃", "IDR": "루피아", "ZAR": "랜드,남아공 랜드", "BRL": "헤알,브라질 헤알", "PLN": "즈워티", "HUF": "포린트", "ILS": "세켈,이스라엘 세켈,셰켈", "UAH": "그리브나,흐리우냐",
        "KZT": "텡게", "AED": "디르함,uae 디르함", "SAR": "사우디 리얄", "TWD": "대만 달러,타이완 달러,신대만 달러", "KPW": "북한 원", "CZK": "코루나", "BAM": "태환 마르크,보스니아 마르크", "TTD": "트리니다드 달러", "GGP": "건지 파운드", "JEP": "저지 파운드",
        "IMP": "맨섬 파운드", "VND": "베트남동", "NIO": "코르도바 오로",
    },
    "ru": {
        "RUB": "рубль,рубля,рублей,рубли,рублях,рублям,руб", "USD": "доллар,доллара,долларов,доллары,долларах,бакс,бакса,баксов,американский доллар,американских доллара,американских долларов",
        "EUR": "евро", "GBP": "фунт стерлингов,фунта стерлингов,фунтов стерлингов,британский фунт,британских фунта,британских фунтов,английский фунт,английских фунта,английских фунтов",
        "JPY": "иена,иены,иен,йена,йены,йен,японская йена,японских йены,японских йен", "CNY": "юань,юаня,юаней,юани,юанях,китайский юань,китайских юаня,китайских юаней",
        "UAH": "гривна,гривны,гривен,гривня,гривень", "KZT": "тенге", "BTC": "биткоин,биткоина,биткоинов,биткойн,биткойна,биткойнов", "ETH": "эфириум,эфириума", "THB": "бат,бата,батов,тайский бат",
        "PLN": "злотый,злотых", "CHF": "франк,франка,франков", "INR": "рупия,рупии,рупий", "TRY": "лира,лиры,лир", "HUF": "форинт,форинта,форинтов",
        "ILS": "шекель,шекеля,шекелей,израильский шекель,израильских шекеля,израильских шекелей", "AED": "дирхам,дирхама,дирхамов", "AZN": "манат,маната,манатов", "GEL": "лари",
        "KRW": "корейская вона,корейских воны,корейских вон", "MXN": "песо", "UZS": "сумов", "BYN": "белрубль,белрублей", "VND": "донг,донга,донгов",
        "TWD": "тайваньский доллар,тайваньских доллара,тайваньских долларов",
        "BAM": "конвертируемая марка,конвертируемых марки,конвертируемых марок,боснийская марка,боснийских марки,боснийских марок",
        "TTD": "тринидадский доллар,тринидадских доллара,тринидадских долларов", "GGP": "гернсийский фунт,гернсийских фунта,гернсийских фунтов",
        "JEP": "джерсийский фунт,джерсийских фунта,джерсийских фунтов", "IMP": "мэнский фунт,мэнских фунта,мэнских фунтов", "STD": "добра сан-томе,добры сан-томе", "KGS": "сомов",
        "ZAR": "рэнд,рэнда,рэндов", "SAR": "саудовский риял,саудовских рияла,саудовских риялов",
    },
    "zh-Hans": {
        "CNY": "元,人民币,块,人民币元,块钱,元人民币", "USD": "美元,美金,美刀,美圆", "EUR": "欧元", "GBP": "英镑", "JPY": "日元,日圆,日币", "HKD": "港元,港币", "TWD": "新台币,台币", "KRW": "韩元,韩币,韩圆", "BTC": "比特币", "ETH": "以太坊",
        "THB": "泰国铢,泰币", "RUB": "卢布", "INR": "卢比", "CHF": "法郎,瑞郎", "TRY": "里拉", "ZAR": "兰特", "BRL": "雷亚尔,巴西里亚尔", "AUD": "澳元,澳币,澳大利亚元", "CAD": "加元,加币", "SGD": "新元,新币,新加坡币,坡币", "NZD": "纽元,纽币,新西兰币",
        "MYR": "林吉特,马币,令吉,马来西亚令吉", "IDR": "印尼盾,印尼卢比,印尼卢比亚", "VND": "越盾", "AED": "迪拉姆", "HUF": "福林", "PLN": "兹罗提", "ILS": "谢克尔,以色列谢克尔", "UAH": "格里夫纳", "KZT": "坚戈", "MMK": "缅币,缅元", "PHP": "菲律宾披索,菲币",
        "TTD": "特多元,特立尼达元", "BAM": "可兑换马克,波黑马克", "SHP": "圣赫勒拿镑", "GGP": "根西镑,根西岛镑", "JEP": "泽西镑,泽西岛镑", "IMP": "马恩岛镑,曼岛镑", "ANG": "荷属安的列斯盾", "KPW": "朝鲜圆,朝币", "CUC": "可兑换比索",
    },
}

# Hundredths, by the names `CurrencyCatalogue.identifier` reads them under.
SMALL_MONEY = {
    "en": {"cents": "cent,cents", "euro cents": "euro cent,euro cents,eurocent,eurocents", "pence": "pence,penny"},
    "de": {"cents": "cent,cents", "euro cents": "eurocent,euro-cent"}, "es": {"cents": "centavo,centavos", "euro cents": "céntimo,céntimos"}, "fr": {"cents": "cents", "euro cents": "centime,centimes"},
    "it": {"cents": "cents", "euro cents": "centesimo,centesimi"}, "ja": {"cents": "セント", "euro cents": "ユーロセント"}, "ko": {"cents": "센트", "euro cents": "유로센트"},
    "ru": {"cents": "цент,цента,центов,центы", "euro cents": "евроцент,евроцента,евроцентов"}, "zh-Hans": {"cents": "美分", "euro cents": "欧分", "pence": "便士"},
}


# Russian money words that stand alone, to be put into every case.
RUSSIAN_NOUNS = set("рубль,доллар,бакс,цент,юань,иена,йена,гривна,гривня,биткоин,биткойн,эфириум,бат,франк,рупия,лира,форинт,шекель,дирхам,донг,рэнд,злотый".split(","))


def korean_direction(name):
    """`달러로`, `원으로`: the particle a conversion ends in, which the lexer cuts off units but not off money."""
    final = (ord(name[-1]) - 0xAC00) % 28 if "가" <= name[-1] <= "힣" else 0
    return name + ("로" if final in {0, 8} else "으로")


# The rarer currencies by one word, without the country CLDR puts before it. A word that means something else in its language is left out:
# French `gourde` (bottle), Italian `lei` (she), English `dram`, Spanish `tala`, Russian `сом` (catfish), Japanese `チャット` (chat).
ONE_WORD_MONEY = {
    "en": (
        "PGK kina,kinas|ZMW kwacha,kwachas|RON leu,lei|ALL lek,leks|BGN lev,leva,levs|LAK kip,kips|HTG gourde,gourdes|ERN nakfa,nakfas|BWP pula,pulas|"
        "MZN metical,meticals,meticais|MGA ariary,ariaries|VUV vatu,vatus|WST tala,talas|TOP pa'anga,pa'angas,paanga|KGS som,soms|TJS somoni,somonis|MOP pataca,patacas|BTN ngultrum,ngultrums|"
        "MVR rufiyaa,rufiyaas|MKD denar,denars|AOA kwanza,kwanzas|SLL leone,leones|LSL loti,maloti|SZL lilangeni,emalangeni|MRU ouguiya,ouguiyas|NIO cordobas,córdobas|AFN afghani,afghanis"
    ),
    "de": (
        "PGK kina|GEL lari|ILS shekel|RON leu,lei|ALL lek|BGN lew|UAH hrywnja|BDT taka|MMK kyat|"
        "LAK kip|KHR riel|MNT tögrög,tugrik|HTG gourde,gourdes|HNL lempira|GTQ quetzal,quetzales|PYG guaraní,guarani,guaranis|BOB boliviano,bolivianos|GHS cedi,cedis|"
        "GMD dalasi|ETB birr|ERN nakfa|BWP pula|MZN metical,meticais|MGA ariary|VUV vatu|WST tala|TOP pa'anga|"
        "AZN manat|KGS som|TJS somoni|AMD dram|MOP pataca,patacas|BTN ngultrum|MVR rufiyaa|MKD denar,denare|AOA kwanza|"
        "LSL loti|SZL lilangeni|MRU ouguiya|PAB balboa|PEN soles|AFN afghani|SLL leone,leones"
    ),
    "fr": (
        "PGK kina,kinas|ZMW kwacha,kwachas|GEL lari,laris|KZT tenge,tenges|MYR ringgit,ringgits|RON leu,lei|ALL lek,leks|BGN lev,leva,levs|BDT taka,takas|"
        "MMK kyat,kyats|LAK kip,kips|KHR riel,riels|MNT tugrik,tugriks|HNL lempira,lempiras|GTQ quetzal,quetzals|PYG guaraní,guarani,guaranis|BOB boliviano,bolivianos|NGN naira,nairas|"
        "GHS cedi,cédi,cedis,cédis|GMD dalasi,dalasis|ETB birr,birrs|ERN nakfa,nakfas|BWP pula,pulas|MZN metical,meticals|MGA ariary,ariarys|VUV vatu,vatus|WST tala,talas|"
        "AZN manat,manats|KGS som,soms|TJS somoni,somonis|AMD dram,drams|MOP pataca,patacas|BTN ngultrum,ngultrums|MVR rufiyaa,rufiyaas|MKD denar,denars|AOA kwanza,kwanzas|"
        "SLL leone,leones|IDR rupiah,rupiahs|LSL loti,maloti|SZL lilangeni,emalangeni|MRU ouguiya,ouguiyas|PAB balboa,balboas|AFN afghani,afghanis"
    ),
    "es": (
        "PGK kina,kinas|ZMW kwacha,kwachas|GEL lari,laris|KZT tenge,tenges,tengue,tengues|MYR ringgit,ringgits,ringit|RON leu,lei|ALL lek,leks|BGN lev,levs,leva|UAH hryvnia,hryvnias,grivnia,grivnias|"
        "BDT taka,takas|MMK kyat,kyats,kiat,kiats|LAK kip,kips|KHR riel,rieles|MNT tugrik,tugriks|HTG gourde,gourdes,gurde,gurdes|NGN naira,nairas|GHS cedi,cedis|GMD dalasi,dalasis|"
        "ETB birr,birrs|ERN nakfa,nakfas|BWP pula,pulas|MZN metical,meticales|MGA ariary,ariarys|VUV vatu,vatus|TOP pa'anga|AZN manat,manats|KGS som,soms|"
        "TJS somoni,somonis|AMD dram,drams|MOP pataca,patacas|BTN ngultrum|MVR rufiyaa,rufiyaas|MKD denar,denares|AOA kwanza,kwanzas|IDR rupiah,rupiahs|LSL loti,maloti|"
        "SZL lilangeni|MRU ouguiya,ouguiyas|AFN afgani,afganis"
    ),
    "it": (
        "PGK kina|ZMW kwacha|GEL lari|KZT tenge|MYR ringgit|RON leu|ALL lek|BGN lev|UAH hryvnia,grivnia,grivnie|"
        "BDT taka|MMK kyat|LAK kip|KHR riel|MNT tugrik|HTG gourde|HNL lempira|GTQ quetzal|PYG guaraní,guarani|"
        "NGN naira|GHS cedi|GMD dalasi|ETB birr|ERN nakfa|BWP pula|MZN metical|MGA ariary|VUV vatu|"
        "WST tala|TOP pa'anga|AZN manat|KGS som|TJS somoni|AMD dram|MOP pataca|BTN ngultrum|MVR rufiyaa|"
        "MKD denar|AOA kwanza|IDR rupiah|LSL loti|SZL lilangeni|MRU ouguiya|PAB balboa|PEN soles"
    ),
    "ru": (
        "ZMW квача,квачи,квач|MYR ринггит,ринггита,ринггитов,ринггиты,ринггитах|RON лей,лея,леев,леи,леях|ALL лека,леков,леках|BGN лева,левов,левы,левах|LAK кип,кипа,кипов,кипы|KHR риель,риеля,риелей,риели|MNT тугрик,тугрика,тугриков,тугрики,тугриках|HTG гурд,гурда,гурдов|"
        "HNL лемпира,лемпиры,лемпир|GTQ кетсаль,кетсаля,кетсалей|PYG гуарани|BOB боливиано|NGN найра,найры,найр|GHS седи|GMD даласи|ETB быр,быра,быров|ERN накфа,накфы,накф|"
        "MZN метикал,метикала,метикалов|MGA ариари|TOP паанга|KGS сомов|TJS сомони|AMD драм,драмов,драмах|MOP патака,патаки,патак|BTN нгултрум,нгултрума,нгултрумов|MVR руфия,руфии,руфий|"
        "MKD денар,денара,денаров,денары,денарах|AOA кванза,кванзы,кванз|SZL лилангени|MRU угия,угии,угий|PAB бальбоа|BDT така|MMK кьят,кьята,кьятов,кьяты"
    ),
    "ja": (
        "PGK キナ|ZMW クワチャ|GEL ラリ|ALL レク|BGN レフ|KHR リエル|MNT トゥグルグ,トグログ|HTG グールド|HNL レンピラ|"
        "GTQ ケツァル|PYG グアラニ|BOB ボリビアーノ|NGN ナイラ|GHS セディ|GMD ダラシ|ERN ナクファ|MZN メティカル|MGA アリアリ|"
        "TOP パアンガ|AZN マナト|UZS スム|KGS ソム|TJS ソモニ|BTN ニュルタム|MVR ルフィア|MKD デナル|AOA クワンザ|"
        "SZL リランゲニ|MRU ウギア|PAB バルボア|AFN アフガニー"
    ),
    "ko": (
        "PGK 키나|RON 레우|ALL 레크|BGN 레프|BDT 타카|KHR 리엘|HTG 구르드|HNL 렘피라|GTQ 케트살|"
        "PYG 과라니|BOB 볼리비아노|NGN 나이라|GMD 달라시|ETB 비르|ERN 낙파|BWP 풀라|MZN 메티칼|MGA 아리아리|"
        "WST 탈라|AZN 마나트|TJS 소모니|AMD 드람|MOP 파타카|MKD 데나르|SZL 릴랑게니|MRU 우기야|PAB 발보아|"
        "AFN 아프가니"
    ),
    "zh-Hans": (
        "PGK 基那|ZMW 克瓦查|GEL 拉里|RON 列伊|ALL 列克|BGN 列弗|MNT 图格里克|HNL 伦皮拉|GTQ 格查尔|"
        "PYG 瓜拉尼|NGN 奈拉|GMD 达拉西|ERN 纳克法|BWP 普拉|MZN 梅蒂卡尔,美提卡|MGA 阿里亚里|VUV 瓦图|AZN 马纳特|"
        "UZS 苏姆|KGS 索姆|TJS 索莫尼|AMD 德拉姆|BTN 努尔特鲁姆|MVR 卢菲亚|SZL 里兰吉尼|MRU 乌吉亚|PAB 巴波亚|"
        "NIO 科多巴|CVE 埃斯库多"
    ),
}


TRAVEL_MONEY = {"JPY", "USD", "EUR", "GBP", "CNY", "KRW", "TWD", "HKD", "THB", "VND", "SGD", "PHP", "IDR", "MYR", "INR", "AUD", "NZD", "CAD", "CHF"}


def korean_question(name):
    """`원이야` and `원인가요` in `10달러는 몇 원이야`."""
    closed = "가" <= name[-1] <= "힣" and (ord(name[-1]) - 0xAC00) % 28
    return [name + ("이야" if closed else "야"), name + "인가요"]


def money_forms(names, language, code):
    """The other ways to write each name: case forms, a plural in -s, plain letters, and in Japanese and Korean no space or a middle dot."""
    if language == "de":
        names = names + case_forms.german(names)
        names += [f"{name}s" for name in names if name.endswith("dollar")]
        return names + [folded(name) for name in names]
    if language == "ru":
        singular = [name for name in names if name in names[:1] or name in RUSSIAN_NOUNS or re.match("[а-я]+(ый|ий|ая) [а-я]", name)]
        return [form for name in singular for form in case_forms.russian(name)]
    if language in {"ja", "ko"}:
        names = names + [name.replace(" ", mark) for name in names if " " in name for mark in (("", "・") if language == "ja" else ("",))]
        local = [name for name in names if not name.isascii()]
        # A word glued on both sides of a name is not cut off it, so the name is listed with it: `は何円`, `を円に`, `원으로`.
        # Every form costs startup time, so rare money has the short forms of its names in one word.
        around = ("は何{}", "を{}に", "{}に") + (("何{}", "は何{}ですか", "を{}に換算", "{}で", "を{}で", "は{}でいくら", "は{}で", "は{}でいくらですか") if code in TRAVEL_MONEY else ())
        return names + ([form.format(name) for name in local if not re.search("[ ・]", name) for form in around] if language == "ja" else [korean_direction(name) for name in local] + [form for name in local if code in TRAVEL_MONEY for form in korean_question(name)])
    if language == "zh-Hans":
        return [f"多少{name}" for name in names if not name.isascii()]
    return [folded(name) for name in names]


def write_currencies():
    codes = currency_codes()
    for language in LANGUAGES:
        described = cldr("numbers", language, "currencies")["numbers"]["currencies"]
        everyday = {code: names.split(",") for code, names in EVERYDAY_MONEY[language].items()}
        one_word = {code: names.split(",") for code, names in (row.split(" ", 1) for row in ONE_WORD_MONEY[language].split("|"))}
        taken = {name: code for source in (one_word, everyday) for code, names in source.items() for name in names}
        rows = {}
        for code in sorted(codes, key=lambda code: code in OLD_CURRENCIES):
            entry = described.get(code, {})
            sign = "₿" if code == "BTC" else entry.get("symbol-alt-narrow") or entry.get("symbol") or code
            if SIGNS.get(sign) != code and (sign in LOCAL_SIGNS or sign in SIGNS or not any(unicodedata.category(c) == "Sc" for c in sign) or not re.fullmatch(r"\W", sign)):
                sign = code
            names = [name for key, name in entry.items() if key.startswith("displayName") and not (code in {"XAU", "XAG"} and key == "displayName")]
            if crypto := CRYPTO_NAMES.get(code):
                names = [crypto]
            if (language, code) in PLACES_FOR_MONEY:
                names = []
            names = [re.sub(r" ?[(（].*", "", name).replace("’", "'").replace("\u00a0", " ").lower() for name in names] + everyday.get(code, [])
            names += money_forms(names, language, code) + one_word.get(code, [])
            rows[code] = {"symbol": sign, "names": [name for name in without_repeats(names) if name not in WORDY_MONEY.get(language, set()) and taken.setdefault(name, code) == code and name != code.lower()]}
        for unit, names in SMALL_MONEY["en"].items():
            rows[unit] = {"symbol": {"cents": "¢"}.get(unit, unit), "names": [name for name in SMALL_MONEY[language].get(unit, "").split(",") if name and name != unit]}
        rows["Satoshi"] = {"symbol": "Satoshi", "names": ["satoshi", "satoshis", "sats"]}
        write(f"{language}/currencies", {code: rows[code] for code in [*codes, *SMALL_MONEY["en"], "Satoshi"]})


def write_units():
    """CLDR's unit names after the ones already in each file. A currency's name or a word of the language's grammar stays out."""
    known = set(re.findall(r"\w+", (ROOT / "Sources/Raqam/Core/Identifiers.swift").read_text()))
    english = {entry["unit"]: entry["symbol"] for entry in json.loads((RESOURCES / "en/units.json").read_text())}
    for language in LANGUAGES:
        read = lambda name, language=language: json.loads((RESOURCES / language / f"{name}.json").read_text())
        taken = {name for money in read("currencies").values() for name in money["names"]} | {word for words in read("words").values() for word in words}
        entries = unit_names.add_names(language, cldr("units", language, "units")["units"], read("units"), english, known, taken)
        write(f"{language}/units", entries)


def write_rates():
    rates = json.loads(download(EXCHANGE_RATES, "rates.json"), parse_float=Decimal, parse_int=Decimal)["usd"]
    codes = currency_codes()
    print("currencies without a rate:", " ".join(code for code in codes if code.lower() not in rates), file=sys.stderr)
    known = {code: rates[code.lower()] for code in codes if code.lower() in rates}
    path = RESOURCES / "tables/rates.json"
    path.write_text("{\n" + ",\n".join(f'"{code}": {rate:f}' for code, rate in known.items()) + "\n}\n")
    print(f"tables/rates: {len(known)}")


# Income taxes

def straight(tax, edges):
    """The brackets of a tax that is straight between `edges`. A credit every earner gets becomes part of them: a lower band at 0%, and a
    steeper one where the credit is withdrawn."""
    edges = [Decimal(edge) for edge in edges]
    rows = [{"upTo": high, "rate": (tax(high) - tax(low)) / (high - low)} for low, high in zip([Decimal(0), *edges], edges)]
    return joined(rows + [{"rate": tax(edges[-1] + 1000) - tax(edges[-1])}], last=1000)


def joined(rows, last=1):
    rows[-1]["rate"] /= last
    kept = []
    for row in rows:
        rate = float(round(row["rate"], 12))
        if kept and kept[-1]["rate"] == rate:
            kept.pop()
        kept.append({**({"upTo": plain(row["upTo"])} if "upTo" in row else {}), "rate": rate})
    return kept


def plain(number):
    number = round(Decimal(number), 9)
    return int(number) if number == int(number) else float(number)


def banded(bands, income):
    """The tax on `income` by (upper bound or None, rate) bands."""
    tax = low = Decimal(0)
    for high, rate in bands:
        top = income if high is None else min(income, Decimal(high))
        tax += max(top - low, 0) * Decimal(rate)
        if high is None or income <= high:
            break
        low = Decimal(high)
    return tax


def bands(text):
    """`12800 0.10, 0.37`: 10% up to 12,800, then 37%."""
    rows = [entry.split() for entry in text.split(", ")]
    return [(Decimal(row[0]) if len(row) == 2 else None, row[-1]) for row in rows]


def rates(text):
    return joined([{**({"upTo": bound} if bound else {}), "rate": Decimal(rate)} for bound, rate in bands(text)])


def canada():
    federal = bands("60044 0.14, 120088 0.205, 186157 0.26, 265203 0.29, 0.33")
    most, least, start, end = Decimal(16879), Decimal(15214), Decimal(186157), Decimal(265203)

    def tax(income):
        amount = most - (most - least) * min(max(income - start, 0), end - start) / (end - start)
        return max(banded(federal, income) - amount * Decimal("0.14"), 0)
    return straight(tax, [most, 60044, 120088, start, end])


def australia():
    resident = bands("18200 0, 45000 0.15, 135000 0.30, 190000 0.37, 0.45")

    def tax(income):
        offset = 700 - Decimal("0.05") * max(min(income, 45000) - 37500, 0) - Decimal("0.015") * max(income - 45000, 0)
        return max(banded(resident, income) - max(offset, 0), 0)
    return straight(tax, [18200 + Decimal(700) / Decimal("0.15"), 37500, 45000, 45000 + Decimal(325) / Decimal("0.015"), 135000, 190000])


def germany():
    def tax(income):
        if income <= 12348:
            return Decimal(0)
        if income <= 17799:
            y = (income - 12348) / 10000
            return (Decimal("914.51") * y + 1400) * y
        if income <= 69878:
            z = (income - 17799) / 10000
            return (Decimal("173.10") * z + 2397) * z + Decimal("1034.87")
        if income <= 277825:
            return Decimal("0.42") * income - Decimal("11135.63")
        return Decimal("0.45") * income - Decimal("19470.38")
    low = [12348 + (17799 - 12348) * step // 9 for step in range(10)]
    high = [17799 + (69878 - 17799) * step // 36 for step in range(1, 37)]
    return straight(tax, [*low, *high, 277825])


def france():
    scale = bands("11600 0, 29579 0.11, 84577 0.30, 181917 0.41, 0.45")
    reduction, share = Decimal(897), Decimal("0.4525")

    def tax(income):
        gross = banded(scale, income)
        return max(gross - max(reduction - share * gross, 0), 0)
    first = Decimal("0.11")
    return straight(tax, [11600 + reduction / (1 + share) / first, 29579, 29579 + (reduction / share - banded(scale, Decimal(29579))) / Decimal("0.30"), 84577, 181917])


def india():
    slabs = bands("400000 0, 800000 0.05, 1200000 0.10, 1600000 0.15, 2000000 0.20, 2400000 0.25, 0.30")
    free = Decimal(1200000)

    def tax(income):
        return min(banded(slabs, income), max(income - free, 0)) * Decimal("1.04")
    return straight(tax, [free, free + banded(slabs, free) / Decimal("0.85"), 1600000, 2000000, 2400000])


def japan():
    scale = bands("1950000 0.05, 3300000 0.10, 6950000 0.20, 9000000 0.23, 18000000 0.33, 40000000 0.40, 0.45")
    steps = [(4_890_000, 1_040_000), (6_550_000, 670_000), (23_500_000, 620_000), (24_000_000, 480_000), (24_500_000, 320_000), (25_000_000, 160_000)]

    def tax(income):
        deduction = next((amount for bound, amount in steps if income <= bound), 0)
        return banded(scale, max(income - deduction, Decimal(0))) * Decimal("1.021")
    edges = {bound for bound, _ in steps} | {bound + 1000 for bound, _ in steps}
    low = 0
    for (high, amount) in [*steps, (10 ** 12, 0)]:
        edges |= {int(bound) + amount for bound, _ in [(0, 0), *scale[:-1]] if low < bound + amount < high}
        low = high
    return straight(tax, sorted(edges))


def write_taxes():
    """One resident adult's national income tax by the year in which the tax year starts. Each comment names the authority's page read on
    23 December 2026 and what is simplified; none counts social insurance, state or local tax, or a deduction only employees get."""
    write("tables/taxes", {
        # irs.gov, IR-2026-133, tax year 2027 (Rev. Proc. 2026-35): a single filer.
        "US": {"2027": {"currency": "USD", "standardDeduction": 16600, "brackets": rates("12800 0.10, 52025 0.12, 109125 0.22, 208325 0.24, 264550 0.32, 661375 0.35, 0.37")}},
        # gov.uk/income-tax-rates, 2026 to 2027: England, Wales and Northern Ireland; no National Insurance.
        "GB": {"2026": {"currency": "GBP", "brackets": rates("12570 0, 50270 0.20, 125140 0.40, 0.45"), "personalAllowanceTaper": {"startAt": 100000, "rate": 0.5}}},
        # canada.ca, indexation adjustment for 2027 and current year rates: federal only, less the basic personal amount credit.
        "CA": {"2027": {"currency": "CAD", "brackets": canada()}},
        # ato.gov.au, resident rates 2026-27, low income tax offset, Medicare levy: the levy's phase-in between $28,011 and $35,013 is left out.
        "AU": {"2026": {"currency": "AUD", "brackets": australia(), "levies": [{"name": "Medicare levy", "rate": 0.02, "threshold": 28011}]}},
        # gesetze-im-internet.de, section 32a EStG from 2026: the curved zones in straight steps, under 1 euro off; no solidarity surcharge or church tax.
        "DE": {"2026": {"currency": "EUR", "brackets": germany()}},
        # service-public.gouv.fr, the 2026 scale on 2025 income: 1 part, with the décote; the income is after the 10% for work expenses.
        "FR": {"2025": {"currency": "EUR", "brackets": france()}},
        # revenue.ie, 2026: the personal credit and the employee or earned income credit, 4,000 euros, as a 0% band; no USC or PRSI.
        "IE": {"2026": {"currency": "EUR", "brackets": rates("20000 0, 44000 0.20, 0.40")}},
        # ird.govt.nz, from 1 April 2025: no ACC levy.
        "NZ": {"2026": {"currency": "NZD", "brackets": rates("15600 0.105, 53500 0.175, 78100 0.30, 180000 0.33, 0.39")}},
        # incometax.gov.in, assessment year 2026-27, new regime: the section 87A rebate with its marginal relief and the 4% cess; no surcharge above 50 lakh.
        "IN": {"2025": {"currency": "INR", "brackets": india()}},
        # nta.go.jp, No. 2260 and No. 1199, 2026 and 2027: total income less the basic deduction, whose drops are spread over 1,000 yen, with the 2.1% surtax.
        "JP": {"2027": {"currency": "JPY", "brackets": japan()}},
        # iras.gov.sg, residents from assessment year 2024: chargeable income, before reliefs.
        "SG": {"2026": {"currency": "SGD", "brackets": rates("20000 0, 30000 0.02, 40000 0.035, 80000 0.07, 120000 0.115, 160000 0.15, 200000 0.18, 240000 0.19, 280000 0.195, 320000 0.20, 500000 0.22, 1000000 0.23, 0.24")}},
        # sars.gov.za, 2027 tax year from 1 March 2026: under 65, the primary rebate of R17,820 as a 0% band.
        "ZA": {"2026": {"currency": "ZAR", "brackets": rates("99000 0, 245100 0.18, 383100 0.26, 530200 0.31, 695800 0.36, 887000 0.39, 1878600 0.41, 0.45")}},
    })


# The consumer price index

def write_prices():
    series, last = "CUUR0000SA0", datetime.fromisoformat("2026-12-22").year - 1
    prices = {}
    for start in range(1913, last + 1, 10):
        query = {"seriesid": [series], "startyear": str(start), "endyear": str(min(start + 9, last)), "annualaverage": True}
        body = json.loads(download(CONSUMER_PRICES, f"bls/{start}.json", json.dumps(query).encode(), {"Content-Type": "application/json"}))
        for row in body["Results"]["series"][0]["data"]:
            if row["period"] == "M13":
                prices[row["year"]] = float(row["value"])
    missing = [year for year in range(1913, last + 1) if str(year) not in prices]
    if missing:
        raise SystemExit(f"the BLS gave no annual average for {missing}; delete those files in {CACHE / 'bls'} and run again")
    write("tables/prices", dict(sorted(prices.items())))


# Time zones

# Each abbreviation, the zone that uses it, and whether it is that zone's summer time. Where one has several meanings the most used one is
# here: BST is British, not Bangladesh, CST is US Central, not China, IST is India, not Israel or Ireland, AST is Atlantic, not Arabia.
# Left out as everyday words: ART, CAT, COT, EAT, GET, MET, PET, VET, WAT and BOT.
# An abbreviation that went out of use names a month in which it was in use.
ABBREVIATIONS = """
    PST America/Los_Angeles, PDT America/Los_Angeles summer, MST America/Denver, MDT America/Denver summer, CST America/Chicago, CDT America/Chicago summer, EST America/New_York, EDT America/New_York summer,
    AST America/Halifax, ADT America/Halifax summer, NST America/St_Johns, NDT America/St_Johns summer, AKST America/Anchorage, AKDT America/Anchorage summer, HST Pacific/Honolulu, HAST Pacific/Honolulu,
    BST Europe/London summer, CET Europe/Paris, CEST Europe/Paris summer, EET Europe/Athens, EEST Europe/Athens summer, MSK Europe/Moscow, TRT Europe/Istanbul, SAMT Europe/Samara,
    IST Asia/Kolkata, IDT Asia/Jerusalem summer, PKT Asia/Karachi, NPT Asia/Kathmandu, BDT Asia/Dhaka, BTT Asia/Thimphu, SLST Asia/Colombo, MVT Indian/Maldives, AFT Asia/Kabul, IRST Asia/Tehran, GST Asia/Dubai, AZT Asia/Baku, AMT America/Manaus,
    UZT Asia/Tashkent, TJT Asia/Dushanbe, TMT Asia/Ashgabat, KGT Asia/Bishkek, ALMT Asia/Almaty, YEKT Asia/Yekaterinburg, OMST Asia/Omsk, NOVT Asia/Novosibirsk, KRAT Asia/Krasnoyarsk, IRKT Asia/Irkutsk, YAKT Asia/Yakutsk, VLAT Asia/Vladivostok,
    MAGT Asia/Magadan, SAKT Asia/Sakhalin, PETT Asia/Kamchatka, ICT Asia/Bangkok, MMT Asia/Yangon, WIB Asia/Jakarta, WITA Asia/Makassar, SGT Asia/Singapore, MYT Asia/Kuala_Lumpur, BNT Asia/Brunei, PHT Asia/Manila, HKT Asia/Hong_Kong, JST Asia/Tokyo, KST Asia/Seoul,
    ULAT Asia/Ulaanbaatar, HOVT Asia/Hovd, AWST Australia/Perth, ACST Australia/Adelaide, ACDT Australia/Adelaide summer, AEST Australia/Sydney, AEDT Australia/Sydney summer, NZST Pacific/Auckland, NZDT Pacific/Auckland summer,
    CHAST Pacific/Chatham, CHADT Pacific/Chatham summer, CHST Pacific/Guam, PGT Pacific/Port_Moresby, SBT Pacific/Guadalcanal, NCT Pacific/Noumea, VUT Pacific/Efate, FJT Pacific/Fiji, TVT Pacific/Funafuti, WAKT Pacific/Wake, SST Pacific/Pago_Pago, TAHT Pacific/Tahiti,
    SAST Africa/Johannesburg, MUT Indian/Mauritius, RET Indian/Reunion, SCT Indian/Mahe, CVT Atlantic/Cape_Verde, AZOT Atlantic/Azores, AZOST Atlantic/Azores summer,
    BRT America/Sao_Paulo, FNT America/Noronha, CLT America/Santiago, CLST America/Santiago summer, PYT America/Asuncion, UYT America/Montevideo, ECT America/Guayaquil, GALT Pacific/Galapagos, GYT America/Guyana, SRT America/Paramaribo, GFT America/Cayenne, FKT Atlantic/Stanley,
    WET Europe/Lisbon, WEST Europe/Lisbon summer, WIT Asia/Jayapura, MSD Europe/Moscow 2010-07, SAMST Europe/Samara 2009-07, YEKST Asia/Yekaterinburg 2010-07, OMSST Asia/Omsk 2010-07, NOVST Asia/Novosibirsk 2010-07,
    KRAST Asia/Krasnoyarsk 2010-07, IRKST Asia/Irkutsk 2010-07, YAKST Asia/Yakutsk 2010-07, VLAST Asia/Vladivostok 2010-07, MAGST Asia/Magadan 2010-07, PETST Asia/Kamchatka 2009-07, SRET Asia/Srednekolymsk, ANAT Asia/Anadyr,
    ANAST Asia/Anadyr 2009-07, CHOT Asia/Choibalsan 2007-01, ULAST Asia/Ulaanbaatar 2016-07, HOVST Asia/Hovd 2016-07, AZST Asia/Baku 2015-07, AMST America/Manaus 1994-01, IRDT Asia/Tehran 2022-07, PKST Asia/Karachi 2009-07, HKST Asia/Hong_Kong 1979-07,
    BRST America/Sao_Paulo 2018-12, ARST America/Argentina/Buenos_Aires 2008-01, WARST America/Argentina/San_Luis 2008-01, PYST America/Asuncion 2023-01, UYST America/Montevideo 2014-12, FKST Atlantic/Stanley, ACT America/Rio_Branco,
    EASST Pacific/Easter summer, HADT America/Adak summer, HDT America/Adak summer, PMST America/Miquelon, PMDT America/Miquelon summer, EGT America/Scoresbysund 2023-01, EGST America/Scoresbysund 2023-07, WGT America/Nuuk 2022-01, WGST America/Nuuk 2022-07,
    LHST Australia/Lord_Howe, LHDT Australia/Lord_Howe summer, ACWST Australia/Eucla, NFT Pacific/Norfolk, NFDT Pacific/Norfolk summer, FJST Pacific/Fiji 2020-12, TOT Pacific/Tongatapu, WST Pacific/Apia, WSDT Pacific/Apia 2020-12, TKT Pacific/Fakaofo,
    PHOT Pacific/Enderbury, LINT Pacific/Kiritimati, GILT Pacific/Tarawa, MHT Pacific/Majuro, NRT Pacific/Nauru, KOST Pacific/Kosrae, CHUT Pacific/Chuuk, PONT Pacific/Pohnpei, PWT Pacific/Palau, WFT Pacific/Wallis, NUT Pacific/Niue, CKT Pacific/Rarotonga,
    MART Pacific/Marquesas, GAMT Pacific/Gambier, WAST Africa/Windhoek 2016-12, IOT Indian/Chagos, CCT Indian/Cocos, CXT Indian/Christmas, TFT Indian/Kerguelen, QYZT Asia/Qyzylorda, AQTT Asia/Aqtau, ORAT Asia/Oral, TLT Asia/Dili
"""


def write_zones():
    """Hours from UTC, read from the IANA database in the zone's standard or summer time of 2026."""
    offsets = {}
    for entry in ABBREVIATIONS.split(","):
        name, zone, *when = entry.split()
        summer = when == ["summer"]
        months = [(2026, 1), (2026, 7)] if summer or not when else [tuple(map(int, when[0].split("-")))]
        days = [datetime(year, month, 15, 12, tzinfo=timezone.utc).astimezone(ZoneInfo(zone)) for year, month in months]
        found = max(day.utcoffset() for day in days) if summer else min(day.utcoffset() for day in days)
        if summer and len({day.utcoffset() for day in days}) == 1:
            raise SystemExit(f"{zone} has no summer time for {name}")
        offsets[name] = str(Decimal(found // timedelta(minutes=1)) / 60)
    write("tables/zones", {name: offset if "." in offset else f"{offset}.0" for name, offset in sorted(offsets.items())})


# Densities

MILLILITRES = {"cup": Decimal("236.5882365"), "fl oz": Decimal("29.5735295625"), "tbsp": Decimal("14.78676478125"), "tsp": Decimal("4.92892159375")}

# FoodData Central's id and the start of its measure, then the names people type.
INGREDIENTS = """
168894 cup: flour, all-purpose flour, all purpose flour, plain flour, white flour, wheat flour
168895 cup: self-rising flour, self rising flour, self-raising flour
168896 cup: bread flour
169723 cup: cake flour
168893 cup: whole wheat flour, wholemeal flour, whole-wheat flour
169714 cup: rice flour
168885 cup: rye flour
170687 cup: buckwheat flour
169741 cup: oat flour
174288 cup: chickpea flour, gram flour, besan
174273 cup: soy flour
168446 cup: potato flour
168867 cup: cornmeal, polenta
169698 cup: cornstarch, corn starch, cornflour
169717 cup: tapioca
168933 cup: semolina
169722 cup: wheat bran, bran
168892 cup: wheat germ
168872 cup: oat bran
173904 cup: oats, rolled oats, oatmeal, porridge oats
174928 cup: breadcrumbs, bread crumbs
169655 cup: sugar, white sugar, granulated sugar, caster sugar, castor sugar, superfine sugar
168833 cup packed: brown sugar
169656 cup unsifted: powdered sugar, icing sugar, confectioners sugar, confectioner's sugar, confectioners' sugar
169640 cup: honey
169661 cup: maple syrup
168837 cup: corn syrup
168820 cup: molasses, treacle
170277 tsp: agave, agave syrup, agave nectar
173410 cup: butter, salted butter
173430 cup: unsalted butter
172346 cup: margarine
173412 cup: ghee, clarified butter
171011 cup: shortening, vegetable shortening
171401 cup: lard
171413 cup: olive oil
172336 cup: canola oil, rapeseed oil
172370 cup: oil, vegetable oil, cooking oil, soybean oil
171412 cup: coconut oil
171410 cup: peanut oil, groundnut oil
171017 cup: sunflower oil
171016 cup: sesame oil
171029 cup: corn oil
171015 cup: palm oil
173573 cup: avocado oil
167702 cup: flaxseed oil, linseed oil
171026 cup: safflower oil
171265 cup: milk, whole milk
171267 cup: 2% milk, reduced fat milk, semi-skimmed milk
171269 cup: skim milk, skimmed milk, nonfat milk
170874 cup: buttermilk
171275 cup: condensed milk, sweetened condensed milk
171276 cup: evaporated milk
172195 cup: milk powder, powdered milk, dry milk
171278 cup: goat milk, goat's milk
172446 cup: soy milk, soya milk
174832 cup: almond milk
171942 fl oz: rice milk
170173 cup: coconut milk
170580 cup: coconut cream
170174 cup: coconut water
170859 cup, fluid: cream, heavy cream, whipping cream, double cream
170857 cup: light cream, single cream
171255 cup: half and half, half-and-half
171257 cup: sour cream
171284 cup: yogurt, yoghurt
170885 cup: whey
171247 cup: parmesan, grated parmesan
170845 cup, shredded: mozzarella
170844 cup, shredded: grated cheese, shredded cheese
168114 cup: cottage cheese
171287 cup: egg, eggs
172183 cup: egg white, egg whites
172184 cup: egg yolk, egg yolks
169593 cup: cocoa, cocoa powder, unsweetened cocoa
167976 cup chips: chocolate chips, dark chocolate chips
167587 cup: milk chocolate chips
167571 cup chips: white chocolate chips
173468 cup: salt, table salt
172803 tsp: baking powder
175040 tsp: baking soda, bicarbonate of soda, bicarb
175041 tsp: cream of tartar
175043 tbsp: yeast, dry yeast, active dry yeast
173471 cup: vanilla extract, vanilla
170919 tsp: cardamom
170922 tsp: coriander seeds
170923 tsp: cumin seeds
168877 cup: rice, white rice, long grain rice, basmati rice
168881 cup: short grain rice, sushi rice
168878 cup: cooked rice
168874 cup: quinoa
169699 cup: couscous
170688 cup: bulgur, bulgur wheat
170284 cup: barley, pearl barley
169702 cup: millet
170286 cup: buckwheat
168897 cup: cooked wild rice
169736 cup elbows: pasta, macaroni
171654 cup: grits
172420 cup: lentils
173756 cup: chickpeas, garbanzo beans
173734 cup: black beans
173744 cup: kidney beans
175199 cup: pinto beans
175202 cup: white beans
174256 cup: mung beans
172428 cup: split peas
170419 cup: peas, green peas
168410 cup: edamame
169998 cup: sweetcorn, corn kernels
170567 cup, whole: almonds
168588 cup: almond butter
170187 cup, chopped: walnuts
170182 cup, halves: pecans
170581 cup, whole: hazelnuts
170184 cup: pistachios
170178 cup: macadamia nuts, macadamias
170591 cup: pine nuts
172430 cup: peanuts
172470 cup: peanut butter
170169 cup: shredded coconut
168586 cup: desiccated coconut
169414 cup, whole: flaxseed, flax seeds, linseed
170150 cup: sesame seeds
170562 cup: sunflower seeds
169415 cup: pumpkin seeds
168604 tbsp: tahini
168165 cup (not: raisins, sultanas
171724 cup: currants
171723 cup: dried cranberries
171726 cup: dates, chopped dates
173941 cup: dried apricots
168162 cup: prunes
171711 cup: blueberries
167762 cup, sliced: strawberries
167755 cup: raspberries
173946 cup: blackberries
171722 cup, whole: cranberries
171719 cup, without: cherries
174683 cup: grapes
169124 cup: pineapple
169910 cup: mango
167765 cup, diced: watermelon
173944 cup, mashed: mashed banana, mashed bananas
171705 cup, pureed: mashed avocado
171695 cup: applesauce, apple sauce
168450 cup: pumpkin puree, canned pumpkin
170000 cup, chopped: onion, onions, chopped onion
170393 cup grated: grated carrot, grated carrots
170393 cup chopped: carrots
169988 cup: celery
168462 cup: spinach
168421 cup: kale
170379 cup: broccoli
169975 cup, shredded: cabbage
169251 cup, pieces: mushrooms
170457 cup, chopped: tomatoes, chopped tomatoes
169230 tsp: garlic, minced garlic
170416 cup: parsley
170493 cup: mashed potatoes, mashed potato
170054 cup: tomato sauce, passata
168556 cup: ketchup, catsup
172234 cup: mustard
171009 cup: mayonnaise, mayo
174277 cup: soy sauce
171610 cup: worcestershire sauce
171167 cup: teriyaki sauce
174524 cup: salsa
172454 cup: hummus
172237 cup: vinegar, white vinegar
173469 cup: apple cider vinegar, cider vinegar
172241 cup: balsamic vinegar
169641 tbsp: jam
168819 cup: marmalade
169098 cup: orange juice
167747 cup: lemon juice
168156 cup: lime juice
173933 cup: apple juice
173041 cup: grape juice
173039 cup: grapefruit juice
168187 cup: pineapple juice
170545 cup: tomato juice
168117 cup: cranberry juice
167787 cup: pomegranate juice
170491 cup: carrot juice
171890 cup: coffee
171891 fl oz: espresso
168746 fl oz: beer
171872 fl oz: wine, red wine
171919 fl oz: spirits, vodka, gin, rum, whisky, whiskey
171538 cup: broth, stock, beef broth, beef stock, chicken stock, chicken broth
173141 cup: popcorn
171646 cup: granola
"""

# Water by definition; the others are Wikidata's densities (property P2054) at room temperature.
LIQUIDS = {"water": "1", "ethanol": "0.79", "alcohol": "0.79", "methanol": "0.79", "acetone": "0.7902", "glycerin": "1.2613", "glycerine": "1.2613", "glycerol": "1.2613", "gasoline": "0.72", "petrol": "0.72", "mercury": "13.6"}


# What a kitchen calls the commonest ingredients, by their English name: German, Spanish, French, Italian, Japanese, Korean, Russian (as it
# stands after an amount) and Chinese.
LOCAL_INGREDIENTS = """
    water: wasser, agua, eau, d'eau, acqua, d'acqua, 水, 물, вода, воды, воду
    flour: mehl, weizenmehl, harina, farine, de farine, farina, 小麦粉, 薄力粉, 밀가루, мука, муки, муку, 面粉
    sugar: zucker, azúcar, azucar, sucre, zucchero, 砂糖, 上白糖, 설탕, сахар, сахара, 糖, 白糖
    brown sugar: brauner zucker, azúcar moreno, cassonade, sucre roux, zucchero di canna, 黒砂糖, 흑설탕, коричневый сахар, коричневого сахара, 红糖
    powdered sugar: puderzucker, azúcar glas, sucre glace, zucchero a velo, 粉砂糖, 슈가파우더, сахарная пудра, сахарной пудры, 糖粉
    butter: mantequilla, beurre, burro, バター, 버터, сливочное масло, сливочного масла, 黄油
    milk: milch, leche, lait, latte, 牛乳, 우유, молоко, молока, 牛奶
    honey: honig, miel, miele, 蜂蜜, はちみつ, 꿀, мёд, мед, мёда, меда
    salt: salz, sal, sel, sale, 塩, 소금, соль, соли, 盐, 食盐
    rice: reis, arroz, riz, riso, 米, お米, 쌀, рис, риса, 大米
    olive oil: olivenöl, aceite de oliva, huile d'olive, olio d'oliva, olio di oliva, オリーブオイル, 올리브유, 올리브 오일, оливковое масло, оливкового масла, 橄榄油
    vegetable oil: pflanzenöl, aceite vegetal, huile végétale, olio vegetale, サラダ油, 植物油, 식용유, растительное масло, растительного масла
    oats: haferflocken, avena, flocons d'avoine, fiocchi d'avena, オートミール, 귀리, 오트밀, овсянка, овсянки, овсяные хлопья, овсяных хлопьев, 燕麦
    cocoa powder: kakao, kakaopulver, cacao en polvo, cacao en poudre, cacao in polvere, ココアパウダー, ココア, 코코아 가루, 코코아가루, какао, 可可粉
    cornstarch: speisestärke, maisstärke, maicena, maïzena, amido di mais, maizena, コーンスターチ, 片栗粉, 옥수수전분, крахмал, крахмала, 玉米淀粉
    yogurt: joghurt, yogur, yaourt, ヨーグルト, 요거트, 요구르트, йогурт, йогурта, 酸奶
"""


def add_local_ingredients(densities):
    for line in LOCAL_INGREDIENTS.strip().splitlines():
        english, names = line.strip().split(": ")
        for name in names.split(", "):
            densities.setdefault(name, densities[english])


def write_densities():
    archive = zipfile.ZipFile(io.BytesIO(download(FOODS, "usda.zip")))
    portions = defaultdict(list)
    with archive.open("FoodData_Central_sr_legacy_food_csv_2018-04/food_portion.csv") as file:
        for row in csv.DictReader(io.TextIOWrapper(file, encoding="utf-8")):
            portions[row["fdc_id"]].append((row["modifier"], Decimal(row["amount"]), Decimal(row["gram_weight"])))
    densities = dict(LIQUIDS)
    for line in INGREDIENTS.strip().splitlines():
        source, names = line.split(": ")
        food, measure = source.split(" ", 1)
        amount, grams = next((amount, grams) for modifier, amount, grams in sorted(portions[food], key=lambda portion: (portion[0] != measure, -portion[1])) if modifier.startswith(measure))
        volume = next(millilitres for unit, millilitres in MILLILITRES.items() if measure.startswith(unit))
        for name in names.split(", "):
            if name in densities:
                raise SystemExit(f"{name} is listed twice")
            densities[name] = str(round(grams / amount / volume, 4).normalize())
    add_local_ingredients(densities)
    write("tables/densities", dict(sorted(densities.items())))


if __name__ == "__main__":
    if "--refresh" in sys.argv:
        shutil.rmtree(CACHE, ignore_errors=True)
    write_places()
    write_currencies()
    write_units()
    write_rates()
    write_taxes()
    write_prices()
    write_zones()
    write_densities()
