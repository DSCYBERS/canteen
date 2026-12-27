#!/usr/bin/env python3
"""
Resumable Food Asset Download Engine
- Validates content-type & Pillow image integrity
- Computes SHA-256 checksums
- Enforces path confinement inside website/public/assets/food/
- Never overwrites verified assets unless --force is passed
"""
import argparse
import hashlib
import io
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
import requests
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from menu_parser import FOOD_ASSETS_ROOT, ROOT_DIR

USER_AGENT = "SmartCanteenAssetPipeline/1.0 (https://website-hazel-xi.vercel.app; contact@dscyber.in)"

def safe_target_dir(category_slug: str, dish_slug: str) -> Path:
    target = (FOOD_ASSETS_ROOT / category_slug / dish_slug).resolve()
    root_resolved = FOOD_ASSETS_ROOT.resolve()
    if root_resolved not in target.parents:
        raise ValueError(f"Unsafe path escape blocked: {target}")
    return target

def download_image(url: str) -> tuple[bytes, str] | tuple[None, str]:
    last_err = "Max retries exceeded"
    for attempt in range(3):
        try:
            resp = requests.get(
                url,
                headers={"User-Agent": USER_AGENT, "Accept": "image/*"},
                timeout=20,
                stream=True,
            )
            if resp.status_code == 429:
                time.sleep(2 * (attempt + 1))
                continue
            if resp.status_code != 200:
                return None, f"HTTP {resp.status_code}"
            ctype = (resp.headers.get("Content-Type") or "").lower()
            if "image/" not in ctype and "octet-stream" not in ctype:
                return None, f"Invalid content-type: {ctype}"
            data = resp.content
            if len(data) < 4096:
                return None, f"File too small ({len(data)} bytes)"
            # Verify integrity with Pillow
            img = Image.open(io.BytesIO(data))
            img.verify()
            ext = (img.format or "jpg").lower()
            if ext == "jpeg":
                ext = "jpg"
            return data, ext
        except Exception as exc:
            time.sleep(1.0 * (attempt + 1))
            last_err = str(exc)
    return None, last_err

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="Download only a specific dish ID")
    parser.add_argument("--force", action="store_true", help="Overwrite existing original files")
    args = parser.parse_args()

    registry_path = ROOT_DIR / "asset-registry.json"
    progress_path = ROOT_DIR / "asset-progress.json"
    if not registry_path.exists():
        print("asset-registry.json not found. Run discover-food-assets.py first.")
        sys.exit(1)

    registry = json.loads(registry_path.read_text(encoding="utf-8"))
    progress = json.loads(progress_path.read_text(encoding="utf-8")) if progress_path.exists() else {"dishes": {}}
    dishes = registry.get("dishes", [])

    for entry in dishes:
        did = entry["dishId"]
        if args.only and did != args.only:
            continue
        url = entry.get("downloadUrl")
        if not url:
            continue

        dish_dir = safe_target_dir(entry["categorySlug"], entry["dishSlug"])
        orig_dir = dish_dir / "original"
        orig_dir.mkdir(parents=True, exist_ok=True)

        existing_orig = list(orig_dir.glob("source.*"))
        if existing_orig and not args.force:
            raw_bytes = existing_orig[0].read_bytes()
            sha = hashlib.sha256(raw_bytes).hexdigest()
            entry["checksumSha256"] = sha
            entry["localPaths"]["original"] = str(existing_orig[0].relative_to(ROOT_DIR)).replace("\\", "/")
            if entry.get("processingStatus") == "LICENSE_VERIFIED":
                entry["processingStatus"] = "DOWNLOADED"
            progress["dishes"].setdefault(did, {})["status"] = entry["processingStatus"]
            continue

        data, ext_or_err = download_image(url)
        now_iso = datetime.now(timezone.utc).isoformat()
        if data is None:
            entry["processingStatus"] = "BLOCKED"
            entry["failureReason"] = f"DOWNLOAD_FAILED: {ext_or_err}"
            entry["lastVerificationTimestamp"] = now_iso
            progress["dishes"][did] = {"dishId": did, "dishName": entry["dishName"], "status": "BLOCKED", "updatedAt": now_iso}
            print(f"[FAIL] {did} {entry['dishName']}: {ext_or_err}")
            continue

        out_file = orig_dir / f"source.{ext_or_err}"
        out_file.write_bytes(data)
        sha = hashlib.sha256(data).hexdigest()

        with Image.open(io.BytesIO(data)) as im:
            w, h = im.size

        entry["checksumSha256"] = sha
        entry["imageDimensions"] = {"width": w, "height": h}
        entry["localPaths"]["original"] = str(out_file.relative_to(ROOT_DIR)).replace("\\", "/")
        entry["processingStatus"] = "DOWNLOADED"
        entry["failureReason"] = None
        entry["lastVerificationTimestamp"] = now_iso
        progress["dishes"][did] = {
            "dishId": did,
            "dishName": entry["dishName"],
            "status": "DOWNLOADED",
            "qualityScore": entry["qualityScore"],
            "updatedAt": now_iso,
        }
        print(f"[OK] {did} {entry['dishName']} -> {out_file.name} ({w}x{h}, {len(data)//1024} KB)")
        time.sleep(0.25)

    registry_path.write_text(json.dumps(registry, indent=2), encoding="utf-8")
    progress_path.write_text(json.dumps(progress, indent=2), encoding="utf-8")

if __name__ == "__main__":
    main()
