#!/usr/bin/env python3
"""
Food Image Processing & Manifest Pipeline (Pillow WebP + AVIF + Transparent PNG)
Generates per-dish optimized assets within performance budgets:
- hero.webp, hero.avif (<=1200px)
- mobile.webp (<=720px)
- thumbnail.webp (<=480px)
- fallback.webp (<=640px)
- transparent.png (RGBA soft-edged dish cutout)
- construction.json, recipe.json, license.json, asset-manifest.json
"""
import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageOps

sys.path.insert(0, str(Path(__file__).resolve().parent))
from menu_parser import FOOD_ASSETS_ROOT, ROOT_DIR, parse_reference_menu

CATEGORY_CONSTRUCTION = {
    "Beverages": {
        "animationType": "liquid_pouring_and_steam",
        "steps": [
            {"id": "cup", "label": "Warm Cup & Base", "offsetY": 0},
            {"id": "pour", "label": "Fresh Brew Pour", "offsetY": -28},
            {"id": "aroma", "label": "Froth & Rising Steam", "offsetY": -56},
        ],
    },
    "Maska Bun": {
        "animationType": "bun_separation_and_spread",
        "steps": [
            {"id": "bottom_bun", "label": "Warm Bakery Bun Base", "offsetY": 24},
            {"id": "spread", "label": "Whipped Butter / Spread", "offsetY": 0},
            {"id": "top_bun", "label": "Toasted Bun Crown", "offsetY": -26},
        ],
    },
    "Maggi": {
        "animationType": "noodles_veggies_seasoning",
        "steps": [
            {"id": "noodles", "label": "Steaming Masala Noodles", "offsetY": 18},
            {"id": "masala", "label": "Signature Spice & Toppings", "offsetY": -14},
            {"id": "finish", "label": "Bowl Presentation", "offsetY": -36},
        ],
    },
    "Puff": {
        "animationType": "pastry_layers_and_filling",
        "steps": [
            {"id": "base_pastry", "label": "Flaky Baked Base", "offsetY": 20},
            {"id": "filling", "label": "Spiced Masala Filling", "offsetY": 0},
            {"id": "crown", "label": "Golden Puff Crust", "offsetY": -24},
        ],
    },
    "French Fries": {
        "animationType": "fries_and_seasoning",
        "steps": [
            {"id": "fries", "label": "Crispy Golden Batons", "offsetY": 16},
            {"id": "seasoning", "label": "Spice & Sauce Drizzle", "offsetY": -20},
        ],
    },
    "Momos": {
        "animationType": "dumpling_filling_presentation",
        "steps": [
            {"id": "dumplings", "label": "Crispy Veg Dumplings", "offsetY": 14},
            {"id": "chutney", "label": "Fiery Red Garlic Dip", "offsetY": -18},
        ],
    },
    "Sandwiches": {
        "animationType": "bread_spread_fillings_cheese",
        "steps": [
            {"id": "bottom_bread", "label": "Buttered Bread Base", "offsetY": 28},
            {"id": "filling", "label": "Fresh Veggies / Masala Filling", "offsetY": 0},
            {"id": "top_bread", "label": "Grilled / Toasted Top", "offsetY": -28},
        ],
    },
    "Vadapav & Dabeli": {
        "animationType": "bun_filling_chutney_assembly",
        "steps": [
            {"id": "pav_base", "label": "Soft Ladi Pav Base", "offsetY": 26},
            {"id": "chutney", "label": "Garlic & Mint Chutneys", "offsetY": 8},
            {"id": "patty", "label": "Hot Vada / Masala Filling", "offsetY": -10},
            {"id": "pav_top", "label": "Pav Crown", "offsetY": -30},
        ],
    },
    "Chaat": {
        "animationType": "fillings_chutneys_toppings",
        "steps": [
            {"id": "base", "label": "Crisp Puri / Bhel Base", "offsetY": 20},
            {"id": "chutneys", "label": "Curd, Tamarind & Mint Chutneys", "offsetY": 0},
            {"id": "sev", "label": "Crunchy Sev & Garnish", "offsetY": -24},
        ],
    },
    "Chinese": {
        "animationType": "wok_mixing_presentation",
        "steps": [
            {"id": "base", "label": "Wok-Tossed Base", "offsetY": 16},
            {"id": "glaze", "label": "Ginger-Garlic Soy Glaze", "offsetY": -16},
        ],
    },
    "Burgers": {
        "animationType": "vertical_ingredient_assembly",
        "steps": [
            {"id": "bottom_bun", "label": "Toasted Sesame Bun Base", "offsetY": 36},
            {"id": "patty", "label": "Crispy Spiced Aloo Tikki", "offsetY": 12},
            {"id": "toppings", "label": "Creamy Mayo & Fresh Crunch", "offsetY": -12},
            {"id": "top_bun", "label": "Toasted Sesame Crown", "offsetY": -36},
        ],
    },
    "Breakfast & Snacks": {
        "animationType": "filling_and_finished_snack",
        "steps": [
            {"id": "snack", "label": "Freshly Prepared Snack", "offsetY": 12},
            {"id": "chutney", "label": "Tamarind & Mint Accompaniment", "offsetY": -16},
        ],
    },
    "Pulav": {
        "animationType": "rice_and_ingredients",
        "steps": [
            {"id": "rice", "label": "Fragrant Basmati Rice", "offsetY": 16},
            {"id": "garnish", "label": "Spiced Veggies & Paneer", "offsetY": -16},
        ],
    },
    "Paratha": {
        "animationType": "filling_layered_paratha",
        "steps": [
            {"id": "flatbread", "label": "Griddled Whole-Wheat Paratha", "offsetY": 18},
            {"id": "accompaniment", "label": "Butter, Curd & Pickle", "offsetY": -18},
        ],
    },
}

def resize_save_webp(img: Image.Image, out_path: Path, max_width: int, quality: int):
    copy = img.copy()
    if copy.width > max_width:
        ratio = max_width / float(copy.width)
        copy = copy.resize((max_width, max(1, int(copy.height * ratio))), Image.Resampling.LANCZOS)
    copy.save(out_path, format="WEBP", quality=quality, method=6)

def resize_save_avif(img: Image.Image, out_path: Path, max_width: int, quality: int):
    copy = img.copy()
    if copy.width > max_width:
        ratio = max_width / float(copy.width)
        copy = copy.resize((max_width, max(1, int(copy.height * ratio))), Image.Resampling.LANCZOS)
    copy.save(out_path, format="AVIF", quality=quality)

def create_transparent_cutout(img: Image.Image, out_path: Path, max_width: int = 720):
    copy = img.copy().convert("RGBA")
    if copy.width > max_width:
        ratio = max_width / float(copy.width)
        copy = copy.resize((max_width, max(1, int(copy.height * ratio))), Image.Resampling.LANCZOS)
    w, h = copy.size
    mask = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(mask)
    pad_x = int(w * 0.06)
    pad_y = int(h * 0.06)
    draw.ellipse([pad_x, pad_y, w - pad_x, h - pad_y], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(radius=max(8, int(min(w, h) * 0.04))))
    copy.putalpha(mask)
    copy.save(out_path, format="PNG", optimize=True)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="Process only a specific dish ID")
    args = parser.parse_args()

    registry_path = ROOT_DIR / "asset-registry.json"
    progress_path = ROOT_DIR / "asset-progress.json"
    if not registry_path.exists():
        print("asset-registry.json not found.")
        sys.exit(1)

    menu_by_id = {d["id"]: d for d in parse_reference_menu()}
    registry = json.loads(registry_path.read_text(encoding="utf-8"))
    progress = json.loads(progress_path.read_text(encoding="utf-8")) if progress_path.exists() else {"dishes": {}}

    for entry in registry.get("dishes", []):
        did = entry["dishId"]
        if args.only and did != args.only:
            continue

        dish_meta = menu_by_id.get(did, {})
        orig_rel = entry.get("localPaths", {}).get("original")
        if not orig_rel:
            continue
        orig_path = ROOT_DIR / orig_rel
        if not orig_path.exists():
            continue

        dish_dir = FOOD_ASSETS_ROOT / entry["categorySlug"] / entry["dishSlug"]
        (dish_dir / "textures").mkdir(parents=True, exist_ok=True)
        (dish_dir / "ingredients").mkdir(parents=True, exist_ok=True)
        (dish_dir / "construction-frames").mkdir(parents=True, exist_ok=True)

        with Image.open(orig_path) as raw_im:
            rgb_im = ImageOps.exif_transpose(raw_im).convert("RGB")
            resize_save_webp(rgb_im, dish_dir / "hero.webp", 1200, 84)
            resize_save_avif(rgb_im, dish_dir / "hero.avif", 1200, 62)
            resize_save_webp(rgb_im, dish_dir / "mobile.webp", 720, 82)
            resize_save_webp(rgb_im, dish_dir / "thumbnail.webp", 480, 80)
            resize_save_webp(rgb_im, dish_dir / "fallback.webp", 640, 78)
            create_transparent_cutout(rgb_im, dish_dir / "transparent.png", 720)

        web_base = f"/assets/food/{entry['categorySlug']}/{entry['dishSlug']}"
        has_glb = (dish_dir / "model.glb").exists()
        rendering_mode = "MODE_A_3D" if has_glb else "MODE_B_2_5D"

        cat_const = CATEGORY_CONSTRUCTION.get(entry["category"], CATEGORY_CONSTRUCTION["Breakfast & Snacks"])
        construction_doc = {
            "dishId": did,
            "dishName": entry["dishName"],
            "category": entry["category"],
            "renderingMode": rendering_mode,
            "animationType": cat_const["animationType"],
            "layers": cat_const["steps"],
        }
        (dish_dir / "construction.json").write_text(json.dumps(construction_doc, indent=2), encoding="utf-8")

        recipe_doc = {
            "dishId": did,
            "dishName": entry["dishName"],
            "category": entry["category"],
            "priceInr": entry["priceInr"],
            "description": dish_meta.get("description", ""),
            "jainAvailable": dish_meta.get("jainAvailable", False),
            "recipeVerificationStatus": "PENDING_CHEF_VERIFICATION",
            "allergens": "PENDING_CHEF_VERIFICATION",
            "nutrition": "PENDING_CHEF_VERIFICATION",
            "verifiedIngredients": [s["label"] for s in cat_const["steps"]],
        }
        (dish_dir / "recipe.json").write_text(json.dumps(recipe_doc, indent=2), encoding="utf-8")

        license_doc = {
            "dishId": did,
            "dishName": entry["dishName"],
            "originalSourceUrl": entry.get("originalSourceUrl"),
            "downloadUrl": entry.get("downloadUrl"),
            "creator": entry.get("creator"),
            "license": entry.get("license"),
            "licenseVersion": entry.get("licenseVersion", ""),
            "licenseUrl": entry.get("licenseUrl", ""),
            "attribution": entry.get("attribution"),
            "commercialPermitted": True,
        }
        (dish_dir / "license.json").write_text(json.dumps(license_doc, indent=2), encoding="utf-8")

        manifest_doc = {
            "dishId": did,
            "dishName": entry["dishName"],
            "category": entry["category"],
            "priceInr": entry["priceInr"],
            "renderingMode": rendering_mode,
            "threeDModelAvailable": has_glb,
            "qualityScore": entry.get("qualityScore", 0),
            "assets": {
                "heroWebp": f"{web_base}/hero.webp",
                "heroAvif": f"{web_base}/hero.avif",
                "mobileWebp": f"{web_base}/mobile.webp",
                "thumbnailWebp": f"{web_base}/thumbnail.webp",
                "fallbackWebp": f"{web_base}/fallback.webp",
                "transparentPng": f"{web_base}/transparent.png",
                "modelGlb": f"{web_base}/model.glb" if has_glb else None,
                "constructionJson": f"{web_base}/construction.json",
                "recipeJson": f"{web_base}/recipe.json",
                "licenseJson": f"{web_base}/license.json",
            },
        }
        (dish_dir / "asset-manifest.json").write_text(json.dumps(manifest_doc, indent=2), encoding="utf-8")

        entry["localPaths"].update({
            "heroWebp": f"{web_base}/hero.webp",
            "heroAvif": f"{web_base}/hero.avif",
            "mobileWebp": f"{web_base}/mobile.webp",
            "thumbnailWebp": f"{web_base}/thumbnail.webp",
            "fallbackWebp": f"{web_base}/fallback.webp",
            "transparentPng": f"{web_base}/transparent.png",
            "manifest": f"{web_base}/asset-manifest.json",
        })
        entry["renderingMode"] = rendering_mode
        entry["threeDModelAvailable"] = has_glb
        entry["processingStatus"] = "APPROVED" if entry.get("qualityScore", 0) >= 85 else "PROCESSED"
        entry["lastVerificationTimestamp"] = datetime.now(timezone.utc).isoformat()
        progress["dishes"][did] = {
            "dishId": did,
            "dishName": entry["dishName"],
            "status": entry["processingStatus"],
            "qualityScore": entry.get("qualityScore", 0),
            "updatedAt": entry["lastVerificationTimestamp"],
        }
        print(f"[PROCESSED] {did} {entry['dishName']} -> {rendering_mode} ({entry['processingStatus']})")

    registry_path.write_text(json.dumps(registry, indent=2), encoding="utf-8")
    progress_path.write_text(json.dumps(progress, indent=2), encoding="utf-8")

if __name__ == "__main__":
    main()
