"""The case forms CLDR leaves out: it gives a counted name in the nominative (and in Russian the genitive), while people also write
`in polnischen Złoty` and `в польских рублях`. Names of places come in the nominative alone."""

import re

GERMAN_ENDINGS = ("er", "es", "en", "em", "e")


def german(names):
    """Each adjective before the noun in every ending: `polnischer złoty` gives `polnischen złoty`."""
    forms = []
    for name in names:
        *adjectives, noun = name.split(" ")
        if not adjectives or not all(re.search(r"(isch|neu|konvertibl)(er|es|en|em|e)$", word) for word in adjectives):
            continue
        stems = [re.sub(r"(er|es|en|em|e)$", "", word) for word in adjectives]
        forms += [" ".join([*(stem + ending for stem in stems), noun]) for ending in GERMAN_ENDINGS]
    return forms


def russian_adjective(word):
    """(plural nominative, genitive, dative, instrumental), (singular genitive, dative, prepositional; feminine: genitive, accusative), or
    None for a word that is no adjective."""
    match = re.fullmatch(r"(.{2,})(ий|ый|ой|ая|ое)", word)
    if not match:
        return None
    stem, ending = match.groups()
    vowel = "и" if stem[-1] in "гкхжчшщ" else "ы"
    plural = [stem + vowel + rest for rest in ("е", "х", "м", "ми")]
    return plural, [stem + "ой", stem + "ую"] if ending == "ая" else [stem + "ого", stem + "ому", stem + "ом"]


PLURAL_CASES, MASCULINE_CASES = 4, 3


def russian_noun(singular):
    """(plural nominative, accusative, dative, prepositional, instrumental), (singular dative, prepositional, instrumental or accusative)."""
    if adjective := russian_adjective(singular):
        plural, other = adjective
        return [plural[0], plural[1], plural[2], plural[3]], other
    vowel = "и" if re.search(r"[гкхжчшщ](а)?$", singular) else "ы"
    if singular.endswith("ия"):
        stem = singular[:-1]
        return [stem + "и", stem + "ям", stem + "ях", stem + "ями"], [stem + "ю", stem + "и", stem + "ей"]
    if singular.endswith("я"):
        stem = singular[:-1]
        return [stem + "и", stem + "ям", stem + "ях", stem + "ями"], [stem + "ю", stem + "е", stem + "ей"]
    if singular.endswith("а"):
        stem = singular[:-1]
        return [stem + vowel, stem + "ам", stem + "ах", stem + "ами"], [stem + "у", stem + "е", stem + "ой"]
    if singular.endswith(("ь", "й")):
        stem = singular[:-1]
        return [stem + "и", stem + "ям", stem + "ях", stem + "ями"], [stem + "ю", stem + "е", stem + "ем"]
    if re.search(r"[бвгдзклмнпрстфхчшщж]$", singular):
        return [singular + vowel, singular + "ам", singular + "ах", singular + "ами"], [singular + "у", singular + "е", singular + "ом"]
    return [], []


def russian(singular):
    """The cases of `польский рубль`, `доллар сша`: adjectives, a noun, then words that stay. Nothing for a noun that never changes."""
    words = singular.split(" ")
    adjectives = []
    while len(adjectives) < len(words) - 1 and (forms := russian_adjective(words[len(adjectives)])):
        adjectives.append(forms)
    noun, rest = words[len(adjectives)], words[len(adjectives) + 1:]
    plural, other = russian_noun(noun)
    join = lambda heads, noun: " ".join([*heads, noun, *rest])
    if not plural:
        numbers = range(PLURAL_CASES)
        return [join([forms[0][case] for forms in adjectives], noun) for case in numbers] if adjectives else []
    # The nominative, dative, prepositional and instrumental: an adjective's prepositional is its genitive.
    adjective_case = [0, 2, 1, 3]
    if russian_adjective(noun):
        adjective_case = [0, 1, 2, 3]
    forms = [join([forms[0][case] for forms in adjectives], noun) for case, noun in zip(adjective_case, plural)]
    masculine = [adjective[1] for adjective in adjectives]
    if all(len(cases) == MASCULINE_CASES for cases in masculine):
        order = [1, 2] if not russian_adjective(noun) else [0, 1, 2]
        forms += [join([cases[case] for cases in masculine], noun) for case, noun in zip(order, other)]
    else:
        order = [1, 0] if not russian_adjective(noun) else [0, 1]
        forms += [join([cases[case] for cases in masculine], noun) for case, noun in zip(order, other)]
    return forms


UNCHANGING = {"сочи", "баку", "тбилиси", "хельсинки", "дели", "мумбаи", "нагасаки"}
FEMININE_SOFT = {"казань", "рязань", "пермь", "тверь", "тюмень", "астрахань", "сызрань", "керчь"}
# Places whose names are plurals, with their genitive.
PLURAL_PLACES = {
    "афины": "Афин", "нидерланды": "Нидерландов", "штаты": "Штатов", "эмираты": "Эмиратов", "филиппины": "Филиппин", "мальдивы": "Мальдив", "багамы": "Багам", "салоники": "Салоник",
    "сейшелы": "Сейшел", "канны": "Канн",
}


def russian_place_word(word):
    """(genitive, prepositional, instrumental, accusative) of the last word of a place's name, or None where it never changes."""
    low = word.lower()
    if low in UNCHANGING or not re.search(r"[а-яё]$", low):
        return None
    if adjective := re.fullmatch(r"(.{2,})(ий|ый|ой|ая|ое|ые|ие)", word):
        stem, ending = adjective.groups()
        if ending in {"ые", "ие"}:
            vowel = "и" if ending == "ие" else "ы"
            return stem + vowel + "х", stem + vowel + "х", stem + vowel + "ми", word
        if ending == "ая":
            return stem + "ой", stem + "ой", stem + "ой", stem + "ую"
        if ending == "ий" and stem[-1] in "нчщ":
            return stem + "его", stem + "ем", stem + "им", word
        return stem + "ого", stem + "ом", stem + ("им" if stem[-1] in "гкхжчшщ" else "ым"), word
    if low.endswith("ия"):
        return word[:-1] + "и", word[:-1] + "и", word[:-1] + "ей", word[:-1] + "ю"
    if low.endswith("я"):
        return word[:-1] + "и", word[:-1] + "е", word[:-1] + "ей", word[:-1] + "ю"
    if low.endswith("а"):
        stem = word[:-1]
        return stem + ("и" if stem[-1] in "гкхжчшщ" else "ы"), stem + "е", stem + ("ей" if stem[-1] in "жчшщц" else "ой"), stem + "у"
    if low.endswith("ь"):
        stem = word[:-1]
        return (stem + "и", stem + "и", word + "ю", word) if low in FEMININE_SOFT else (stem + "я", stem + "е", stem + "ем", word)
    if low.endswith("й"):
        stem = word[:-1]
        return stem + "я", stem + "е", stem + "ем", word
    if low in PLURAL_PLACES:
        return PLURAL_PLACES[low], word[:-1] + "ах", word[:-1] + "ами", word
    if re.search(r"[бвгджзклмнпрстфхцчшщ]$", low):
        stem = word[:-2] + "ц" if low.endswith("ец") and len(low) > 4 else word
        return stem + "а", stem + "е", stem + ("ем" if low[-1] in "жчшщц" else "ом"), word
    return None


def russian_place(name):
    """`Москва` gives `Москвы`, `Москве`, `Москвой`, `Москву`: people ask for the time in, from and between places."""
    if match := re.fullmatch(r"([^ -]+)(-на-.+)", name):
        return [form + match.group(2) for form in russian_place(match.group(1))]
    words = name.split(" ")
    if len(words) > 3 or any(word.islower() for word in words):
        return []
    changed = [russian_place_word(word) for word in words]
    if not all(changed):
        return []
    if len(words) > 1 and not all(re.search(r"(ий|ый|ой|ая|ое|ые|ие)$", word) for word in words[:-1]):
        changed = [(word,) * 4 for word in words[:-1]] + changed[-1:]
    return [form for form in dict.fromkeys(" ".join(parts) for parts in zip(*changed)) if form != name]
