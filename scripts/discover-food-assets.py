#!/usr/bin/env python3
"""
Autonomous Food Asset Discovery Script (Openverse Commercial API)
Scores candidates on a 100-point rubric and outputs:
- asset-registry.json
- asset-progress.json
- asset-license-register.json
"""
import argparse
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
import requests

sys.path.insert(0, str(Path(__file__).resolve().parent))
from menu_parser import ROOT_DIR, parse_reference_menu

WIKIMEDIA_API = "https://commons.wikimedia.org/w/api.php"
OPENVERSE_API = "https://api.openverse.org/v1/images/"
USER_AGENT = "SmartCanteenAssetPipeline/1.0 (https://website-hazel-xi.vercel.app; contact@dscyber.in)"

ALLOWED_LICENSES = {"cc0", "pdm", "by", "by-sa", "cc-by-sa-4.0", "cc-by-4.0", "cc-by-sa-3.0", "cc-by-3.0", "cc by-sa 4.0", "cc by 4.0", "cc by-sa 3.0", "cc by 3.0", "cc0 1.0", "public domain"}
NON_VEG_REJECT_TERMS = {
    "beef", "pork", "bacon", "ham", "chicken", "mutton", "lamb", "fish",
    "shrimp", "prawn", "salmon", "tuna", "steak", "sausage", "pepperoni",
    "meat", "turkey", "duck", "crab", "lobster", "egg", "omelette"
}

CUSTOM_SEARCH_QUERIES = {
    "bg_01": ["aloo tikki burger", "indian veg burger potato patty", "veggie burger"],
    "bg_02": ["veg aloo tikki burger", "indian veggie burger lettuce tomato", "vegetable burger"],
    "bg_03": ["cheese veggie burger", "cheese potato burger", "cheeseburger vegetarian"],
    "bg_04": ["double cheese veggie burger", "loaded veggie burger", "paneer cheese burger"],
    "vd_01": ["vada pav", "mumbai vada pav", "batata vada pav"],
    "vd_02": ["dabeli", "kutchi dabeli", "indian street food dabeli"],
    "vd_03": ["samosa pav", "samosa bread indian street food", "samosa"],
    "ch_01": ["bhel puri", "bombay bhel", "indian bhel chaat"],
    "ch_02": ["papdi chaat", "dahi papdi chaat", "indian chaat"],
    "ch_03": ["dahi puri", "dahi batata puri", "chaat curd puri"],
    "ch_04": ["sev puri", "mumbai sev puri", "indian chaat sev"],
    "ch_05": ["pani puri chutney", "sev puri chutney", "indian chaat"],
    "ch_06": ["basket chaat", "tokri chaat", "katori chaat"],
    "ch_07": ["cheese chaat", "basket chaat", "indian chaat"],
    "ch_08": ["bhel puri", "indian bhel", "sev bhel"],
    "ch_09": ["papdi chaat", "dahi papdi chaat", "indian chaat"],
    "ch_10": ["samosa chaat", "chole samosa chaat", "indian samosa chaat"],
    "ch_11": ["kachori chaat", "raj kachori", "dahi kachori chaat"],
    "cn_01": ["veg manchurian dry", "gobi manchurian", "indo chinese manchurian"],
    "cn_02": ["veg manchurian gravy", "manchurian balls gravy", "indo chinese"],
    "cn_03": ["veg fried rice", "vegetable fried rice", "indian fried rice"],
    "cn_04": ["veg hakka noodles", "vegetable chowmein", "stir fry noodles"],
    "cn_05": ["penne pasta tomato", "indian masala pasta", "veg pasta"],
    "cn_06": ["manchurian fried rice", "indo chinese fried rice", "veg fried rice"],
    "cn_07": ["manchurian noodles", "hakka noodles manchurian", "veg noodles"],
    "cn_08": ["chilli paneer", "paneer chilli dry", "paneer stir fry"],
    "bs_01": ["samosa", "punjabi samosa", "indian samosa"],
    "bs_02": ["kachori", "indian kachori", "dal kachori"],
    "bs_03": ["poha", "kanda poha", "indian breakfast poha"],
    "pl_01": ["veg pulao", "vegetable pulav", "indian rice pulao"],
    "pl_02": ["paneer pulao", "paneer veg rice", "indian pulao"],
    "pr_01": ["aloo paratha", "indian stuffed paratha", "paratha curd"],
    "pr_02": ["cheese paratha", "stuffed paratha", "indian flatbread"],
    "pr_03": ["paneer paratha", "indian paratha", "stuffed flatbread"],
    "pr_04": ["aloo paratha", "cheese aloo paratha", "indian paratha"],
    "pr_05": ["paneer paratha", "indian stuffed paratha", "paratha"],
    "bv_01": ["masala chai", "indian tea cup", "chai glass"],
    "bv_02": ["hot coffee cup", "cappuccino coffee", "indian coffee"],
    "mb_01": ["bun maska", "butter bun", "soft bread bun butter"],
    "mb_02": ["jam bun", "bread bun jam", "sweet bun"],
    "mb_03": ["chocolate bun", "chocolate brioche bun", "chocolate bread"],
    "mg_01": ["maggi noodles", "masala noodles bowl", "instant noodles"],
    "mg_02": ["butter maggi noodles", "masala noodles", "instant noodles"],
    "mg_03": ["vegetable maggi noodles", "veg noodles bowl", "masala noodles"],
    "mg_04": ["masala maggi noodles", "spicy noodles bowl", "instant noodles"],
    "mg_05": ["cheese maggi noodles", "cheesy noodles", "mac and cheese noodles"],
    "mg_06": ["cheese vegetable noodles", "cheesy veg noodles", "instant noodles"],
    "pf_01": ["veg puff pastry", "indian bakery puff", "puff pastry"],
    "pf_02": ["butter puff pastry", "flaky puff pastry", "savory puff"],
    "pf_03": ["indian masala puff", "curry puff", "puff pastry"],
    "pf_04": ["cheese puff pastry", "cheese pastry", "baked puff"],
    "pf_05": ["veg puff pastry", "curry puff", "savory pastry"],
    "pf_06": ["cheese puff pastry", "savory puff", "baked puff"],
    "ff_01": ["french fries", "crispy potato fries", "salted french fries"],
    "ff_02": ["peri peri fries", "masala french fries", "spicy french fries"],
    "ff_03": ["cheese french fries", "loaded cheese fries", "cheesy fries"],
    "ff_04": ["loaded cheese fries", "spicy cheese fries", "cheese fries"],
    "mm_01": ["fried momos", "crispy veg dumplings", "fried dumplings"],
    "mm_02": ["fried momos chutney", "crispy dumplings", "momos"],
    "sw_01": ["bread butter", "butter sandwich", "white bread butter"],
    "sw_02": ["jam sandwich", "fruit jam bread", "strawberry jam sandwich"],
    "sw_03": ["green chutney sandwich", "bombay sandwich", "veg chutney sandwich"],
    "sw_04": ["bombay sandwich sev", "indian street sandwich", "veg sandwich"],
    "sw_05": ["butter toast", "toasted bread butter", "golden toast"],
    "sw_06": ["jam toast", "toast with jam", "breakfast toast"],
    "sw_07": ["chocolate sandwich", "nutella grilled sandwich", "chocolate toast"],
    "sw_08": ["grilled potato sandwich", "aloo masala sandwich", "grilled sandwich"],
    "sw_09": ["vegetable sandwich", "cucumber tomato sandwich", "club veg sandwich"],
    "sw_10": ["grilled vegetable sandwich", "bombay grilled sandwich", "veg sandwich"],
    "sw_11": ["grilled cheese sandwich", "crispy cheese toastie", "cheese toast"],
    "sw_12": ["veg club sandwich", "triple decker veg sandwich", "club sandwich"],
    "sw_13": ["grilled cheese potato sandwich", "masala cheese sandwich", "grilled sandwich"],
    "sw_14": ["cheese vegetable sandwich", "veg cheese grilled sandwich", "sandwich"],
    "sw_15": ["cheese chilli toast", "chilli cheese toast", "garlic cheese toast"],
    "sw_16": ["bombay club sandwich", "triple layer grilled sandwich", "grilled sandwich"],
    "sw_17": ["cheese club sandwich", "triple decker cheese sandwich", "club sandwich"],
    "sw_18": ["loaded grilled cheese sandwich", "triple cheese sandwich", "club sandwich"],
}

def build_queries(dish: dict) -> list[str]:
    if dish["id"] in CUSTOM_SEARCH_QUERIES:
        return CUSTOM_SEARCH_QUERIES[dish["id"]]
    return [dish["name"].lower(), f"{dish['name'].lower()} indian food", dish["category"].lower()]

def score_candidate(dish: dict, item: dict) -> tuple[int, str, bool]:
    title = (item.get("title") or "").lower()
    tags = " ".join(t.get("name", "").lower() for t in (item.get("tags") or []))
    text = f"{title} {tags}"

    # Hard reject non-vegetarian terms for 100% veg campus canteen
    for bad in NON_VEG_REJECT_TERMS:
        if f" {bad}" in f" {text}" or text.startswith(bad):
            return 0, f"Rejected: contains non-veg term '{bad}'", False

    license_code = (item.get("license") or "").lower()
    if license_code not in ALLOWED_LICENSES:
        return 0, f"Rejected: license '{license_code}' not commercial-permitted", False

    width = int(item.get("width") or 0)
    height = int(item.get("height") or 0)
    if width < 400 or height < 300:
        return 0, f"Rejected: low resolution ({width}x{height})", False

    # 1. Dish identity accuracy (30)
    dish_words = [w for w in dish["name"].lower().split() if len(w) > 2]
    matched_words = sum(1 for w in dish_words if w in text)
    identity_score = min(30, 12 + matched_words * 9)

    # 2. Ingredient & preparation accuracy (20)
    desc_words = [w.strip(".,&") for w in dish["description"].lower().split() if len(w) > 3]
    ing_matches = sum(1 for w in desc_words[:10] if w in text)
    ing_score = min(20, 10 + ing_matches * 3)

    # 3. Photographic realism (15)
    realism_score = 15 if "illustration" not in text and "vector" not in text and "clipart" not in text else 5

    # 4. Resolution & clarity (15)
    if width >= 1000 and height >= 700:
        res_score = 15
    elif width >= 700 and height >= 500:
        res_score = 12
    else:
        res_score = 9

    # 5. Composition & background suitability (10)
    comp_score = 9 if width >= height else 7

    # 6. Brand presentation consistency (10)
    brand_score = 9 if (item.get("source") in ("wikimedia", "flickr", "rawpixel", "wordpress") or "food" in text) else 7

    total = identity_score + ing_score + realism_score + res_score + comp_score + brand_score
    evidence = (
        f"Matched {matched_words}/{len(dish_words)} dish keywords in {item.get('source', 'wikimedia')} metadata "
        f"({width}x{height}, license={license_code})."
    )
    return total, evidence, True

def search_wikimedia(query: str) -> list[dict]:
    try:
        resp = requests.get(
            WIKIMEDIA_API,
            params={
                "action": "query",
                "generator": "search",
                "gsrsearch": query,
                "gsrnamespace": "6",
                "gsrlimit": "8",
                "prop": "imageinfo",
                "iiprop": "url|extmetadata|size|mime",
                "format": "json",
            },
            headers={"User-Agent": USER_AGENT},
            timeout=12,
        )
        if resp.status_code != 200:
            return []
        pages = resp.json().get("query", {}).get("pages", {})
        results = []
        for p in pages.values():
            ii_list = p.get("imageinfo") or []
            if not ii_list:
                continue
            ii = ii_list[0]
            mime = (ii.get("mime") or "").lower()
            if mime not in ("image/jpeg", "image/png", "image/webp"):
                continue
            ext = ii.get("extmetadata") or {}
            lic = (ext.get("LicenseShortName", {}).get("value") or "").strip()
            lic_lower = lic.lower()
            if not any(ok in lic_lower for ok in ("cc by-sa", "cc by", "cc0", "public domain")):
                continue
            if "nc" in lic_lower or "nd" in lic_lower:
                continue
            raw_url = (ii.get("url") or "").split("?")[0]
            creator_raw = ext.get("Artist", {}).get("value") or "Wikimedia Commons Contributor"
            import re as _re
            creator_clean = _re.sub(r"<[^>]+>", "", creator_raw).strip()[:80]
            results.append({
                "title": (p.get("title") or "").replace("File:", ""),
                "url": raw_url,
                "foreign_landing_url": ii.get("descriptionurl") or raw_url,
                "license": lic_lower,
                "license_version": "",
                "license_url": ext.get("LicenseUrl", {}).get("value") or "",
                "creator": creator_clean or "Wikimedia Commons Contributor",
                "width": int(ii.get("width") or 0),
                "height": int(ii.get("height") or 0),
                "source": "wikimedia",
                "tags": [],
            })
        return results
    except Exception:
        return []

def search_openverse(query: str) -> list[dict]:
    results = search_wikimedia(query)
    if results:
        return results
    try:
        resp = requests.get(
            OPENVERSE_API,
            params={"q": query, "license_type": "commercial", "page_size": 8},
            headers={"User-Agent": USER_AGENT},
            timeout=10,
        )
        if resp.status_code == 200:
            return resp.json().get("results", [])
    except requests.RequestException:
        pass
    return []

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="Process only a specific dish ID (e.g. bg_01)")
    parser.add_argument("--resume", action="store_true", help="Keep already approved entries")
    args = parser.parse_args()

    dishes = parse_reference_menu()
    if args.only:
        dishes = [d for d in dishes if d["id"] == args.only]
        if not dishes:
            print(f"Dish ID '{args.only}' not found.")
            sys.exit(1)

    registry_path = ROOT_DIR / "asset-registry.json"
    progress_path = ROOT_DIR / "asset-progress.json"
    license_path = ROOT_DIR / "asset-license-register.json"

    existing_registry = {}
    if args.resume and registry_path.exists():
        for entry in json.loads(registry_path.read_text(encoding="utf-8")).get("dishes", []):
            existing_registry[entry["dishId"]] = entry

    existing_progress = {}
    if args.resume and progress_path.exists():
        existing_progress = json.loads(progress_path.read_text(encoding="utf-8")).get("dishes", {})

    registry_map = dict(existing_registry)
    progress_map = dict(existing_progress)

    for idx, dish in enumerate(dishes, 1):
        did = dish["id"]
        if args.resume and progress_map.get(did, {}).get("status") in ("DOWNLOADED", "PROCESSED", "APPROVED", "INTEGRATED", "TESTED"):
            continue

        queries = build_queries(dish)
        best_candidate = None
        best_score = -1
        best_evidence = ""
        best_query = queries[0]

        for q in queries:
            results = search_openverse(q)
            for item in results:
                sc, ev, eligible = score_candidate(dish, item)
                if eligible and sc > best_score:
                    best_score = sc
                    best_candidate = item
                    best_evidence = ev
                    best_query = q
            if best_score >= 88:
                break
            time.sleep(0.35)

        now_iso = datetime.now(timezone.utc).isoformat()
        if best_candidate:
            status = "LICENSE_VERIFIED"
            entry = {
                "dishId": did,
                "dishName": dish["name"],
                "category": dish["category"],
                "categorySlug": dish["categorySlug"],
                "dishSlug": dish["dishSlug"],
                "priceInr": dish["priceInr"],
                "originalSourceUrl": best_candidate.get("foreign_landing_url") or best_candidate.get("url"),
                "downloadUrl": best_candidate.get("url"),
                "creator": best_candidate.get("creator") or "Unknown Creator",
                "license": (best_candidate.get("license") or "").upper(),
                "licenseVersion": best_candidate.get("license_version") or "",
                "licenseUrl": best_candidate.get("license_url") or "",
                "attribution": f"\"{best_candidate.get('title') or dish['name']}\" by {best_candidate.get('creator') or 'Creator'} ({(best_candidate.get('license') or '').upper()})",
                "imageDimensions": {
                    "width": best_candidate.get("width"),
                    "height": best_candidate.get("height"),
                },
                "localPaths": {},
                "checksumSha256": None,
                "qualityScore": best_score,
                "qualityEvidence": best_evidence,
                "searchQuery": best_query,
                "visualVerificationStatus": "PENDING_REVIEW" if best_score < 85 else "AUTO_SCORED_HIGH",
                "recipeVerificationStatus": "PENDING_CHEF_VERIFICATION",
                "renderingMode": "MODE_B_2_5D",
                "threeDModelAvailable": False,
                "processingStatus": status,
                "failureReason": None,
                "lastVerificationTimestamp": now_iso,
            }
        else:
            status = "BLOCKED"
            entry = {
                "dishId": did,
                "dishName": dish["name"],
                "category": dish["category"],
                "categorySlug": dish["categorySlug"],
                "dishSlug": dish["dishSlug"],
                "priceInr": dish["priceInr"],
                "originalSourceUrl": None,
                "downloadUrl": None,
                "creator": None,
                "license": None,
                "attribution": None,
                "imageDimensions": None,
                "localPaths": {},
                "checksumSha256": None,
                "qualityScore": 0,
                "qualityEvidence": "No commercially licensed vegetarian candidate matched.",
                "searchQuery": queries[0],
                "visualVerificationStatus": "BLOCKED",
                "recipeVerificationStatus": "PENDING_CHEF_VERIFICATION",
                "renderingMode": "MODE_C_STATIC",
                "threeDModelAvailable": False,
                "processingStatus": status,
                "failureReason": "NO_COMMERCIAL_CANDIDATE_FOUND",
                "lastVerificationTimestamp": now_iso,
            }

        registry_map[did] = entry
        progress_map[did] = {
            "dishId": did,
            "dishName": dish["name"],
            "status": status,
            "qualityScore": entry["qualityScore"],
            "updatedAt": now_iso,
        }
        print(f"[{idx}/{len(dishes)}] {did} {dish['name']}: {status} (score={entry['qualityScore']})", flush=True)
        if idx % 10 == 0:
            all_entries = list(registry_map.values())
            registry_path.write_text(json.dumps({"generatedAt": datetime.now(timezone.utc).isoformat(), "totalDishes": len(all_entries), "dishes": all_entries}, indent=2), encoding="utf-8")
            progress_path.write_text(json.dumps({"updatedAt": datetime.now(timezone.utc).isoformat(), "dishes": progress_map}, indent=2), encoding="utf-8")

    all_entries = list(registry_map.values())
    registry_path.write_text(json.dumps({"generatedAt": datetime.now(timezone.utc).isoformat(), "totalDishes": len(all_entries), "dishes": all_entries}, indent=2), encoding="utf-8")
    progress_path.write_text(json.dumps({"updatedAt": datetime.now(timezone.utc).isoformat(), "dishes": progress_map}, indent=2), encoding="utf-8")

    licenses = [
        {
            "dishId": e["dishId"],
            "dishName": e["dishName"],
            "sourceUrl": e["originalSourceUrl"],
            "downloadUrl": e["downloadUrl"],
            "creator": e["creator"],
            "license": e["license"],
            "licenseVersion": e.get("licenseVersion", ""),
            "attribution": e["attribution"],
        }
        for e in all_entries if e["downloadUrl"]
    ]
    license_path.write_text(json.dumps({"generatedAt": datetime.now(timezone.utc).isoformat(), "records": licenses}, indent=2), encoding="utf-8")
    print(f"Saved registry ({len(all_entries)} dishes) and {len(licenses)} license records.")

if __name__ == "__main__":
    main()
