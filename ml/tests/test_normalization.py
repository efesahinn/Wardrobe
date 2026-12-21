import pytest

from src.normalization import UNKNOWN, KeywordTable, Normalizer, normalize_text


def test_normalize_text_ascii_only():
    assert normalize_text("Navy-Blue  T-Shirt!") == " navy blue t shirt "
    assert normalize_text("") == " "
    assert normalize_text(None) == " "
    assert normalize_text("Kırmızı") == " k rm z "  # non-ASCII letters are separators


@pytest.mark.parametrize(
    "raw, family",
    [
        ("Navy Blue", "navy"), ("navy", "navy"), ("dark blue", "navy"), ("Light-Blue", "blue"),
        ("off-white", "white"), ("Off White", "white"), ("GREY", "gray"), ("heather gray", "gray"),
        ("black and white", "black"), ("brownish red", "red"), ("Camel", "brown"), ("tan", "beige"),
        ("khaki green", "green"), ("light khaki", "beige"), ("burgundy", "red"), ("Mustard", "yellow"),
        ("Multicolor", UNKNOWN), ("leopard print", UNKNOWN), ("", UNKNOWN), (None, UNKNOWN), ("Siyah", UNKNOWN),
    ],
)
def test_color_families(vocab, raw, family):
    assert KeywordTable.from_config(vocab["color"]).lookup(raw) == family


@pytest.mark.parametrize(
    "raw, family",
    [
        ("Casual", "casual"), ("Smart Casual", "business"), ("business casual", "business"),
        ("minimalist casual top", "minimal"), ("casual basic top", "minimal"),
        ("vintage preppy black lace-up leather shoes", "vintage"), ("Streetwear", "street"), ("sporty", "sport"),
        ("Elegant", "formal"), ("sweet-cool casual sweater", "romantic"), ("outdoor cargo casual trousers", "outdoor"),
        ("wide-leg trousers", UNKNOWN), ("", UNKNOWN), (None, UNKNOWN), ("workwear", "outdoor"), ("work", "business"),
    ],
)
def test_style_families(vocab, raw, family):
    assert KeywordTable.from_config(vocab["style"]).lookup(raw) == family


@pytest.mark.parametrize(
    "raw, subtype",
    [
        ("Polo Shirt", "polo"), ("T-Shirt", "tshirt"), ("long-sleeve t-shirt", "tshirt"), ("t-shirt dress", "dress"),
        ("lightweight quilted down jacket", "puffer"), ("denim jacket", "jacket"), ("Brown Loafers", "loafers"),
        ("lace-up leather shoes", "dress_shoes"), ("knit sweater vest", "vest"), ("Top", UNKNOWN), ("casual shoes", UNKNOWN),
    ],
)
def test_subtypes_use_last_head_noun(vocab, raw, subtype):
    assert KeywordTable.from_config(vocab["subtype"]).lookup(raw) == subtype


def test_every_phrase_is_normalized_and_maps_to_a_declared_value(vocab):
    for name in ("color", "style", "subtype"):
        KeywordTable.from_config(vocab[name])  # raises on violations


def test_subtype_falls_back_to_name(vocab):
    normalizer = Normalizer.from_config(vocab)
    item = normalizer.normalize_item({"category": "tops", "color": "White", "subcategory": "", "name": "White Oxford Shirt"})
    assert item == {"category": "tops", "color": "white", "style": UNKNOWN, "subtype": "shirt"}
