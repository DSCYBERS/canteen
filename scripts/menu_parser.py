import json
import re
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
REFERENCE_MENU_PATH = ROOT_DIR / "website" / "src" / "data" / "referenceMenu.ts"
FOOD_ASSETS_ROOT = ROOT_DIR / "website" / "public" / "assets" / "food"
PUBLIC_ASSETS_MIRROR = ROOT_DIR / "public" / "assets" / "food"

CATEGORY_SLUG_MAP = {
    "Vadapav & Dabeli": "vadapav-dabeli-samosa-pav",
    "Chaat": "chaat",
    "Chinese": "chinese",
    "Burgers": "burger",
    "Breakfast & Snacks": "snacks",
    "Pulav": "pulav",
    "Paratha": "paratha",
    "Beverages": "beverages",
    "Maska Bun": "maskabun",
    "Maggi": "maggi",
    "Puff": "puff",
    "French Fries": "fries",
    "Momos": "momos",
    "Sandwiches": "sandwiches",
}

def slugify(text: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return s

def parse_reference_menu() -> list[dict]:
    content = REFERENCE_MENU_PATH.read_text(encoding="utf-8")
    # Match raw('id', 'name', 'category', 'desc', price, prep, jain, best, ...)
    pattern = re.compile(
        r"raw\(\s*'([^']+)'\s*,\s*'((?:\\'|[^'])+)'\s*,\s*'([^']+)'\s*,\s*'((?:\\'|[^'])+)'\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(true|false)\s*,\s*(true|false)"
    )
    dishes = []
    for m in pattern.finditer(content):
        dish_id, name, category, desc, price, prep, jain, best = m.groups()
        name_clean = name.replace("\\'", "'")
        desc_clean = desc.replace("\\'", "'")
        cat_slug = CATEGORY_SLUG_MAP.get(category, slugify(category))
        dish_slug = slugify(name_clean)
        dishes.append({
            "id": dish_id,
            "name": name_clean,
            "category": category,
            "categorySlug": cat_slug,
            "dishSlug": dish_slug,
            "description": desc_clean,
            "priceInr": int(price),
            "prepMinutes": int(prep),
            "jainAvailable": jain == "true",
            "bestseller": best == "true",
        })
    return dishes

if __name__ == "__main__":
    items = parse_reference_menu()
    print(f"Parsed {len(items)} dishes")
    if items:
        print(json.dumps(items[0], indent=2))
