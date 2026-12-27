#!/usr/bin/env python3
"""
3D Model Audit & Optimization Script
Inspects website/public/assets/food/**/model.glb for genuine binary glTF headers,
file size budgets (<3 MB), and records an honest 3D model audit report.
Never fabricates or generates empty/fake GLB files.
"""
import json
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from menu_parser import FOOD_ASSETS_ROOT, ROOT_DIR

def inspect_glb(glb_path: Path) -> dict:
    data = glb_path.read_bytes()
    if len(data) < 12 or data[:4] != b"glTF":
        return {"valid": False, "reason": "Invalid glTF magic header", "bytes": len(data)}
    version, total_len = struct.unpack("<II", data[4:12])
    return {
        "valid": version == 2 and total_len == len(data),
        "version": version,
        "bytes": len(data),
        "withinBudget3MB": len(data) <= 3 * 1024 * 1024,
    }

def main():
    glbs = list(FOOD_ASSETS_ROOT.rglob("model.glb"))
    results = []
    for g in glbs:
        info = inspect_glb(g)
        info["path"] = str(g.relative_to(ROOT_DIR)).replace("\\", "/")
        results.append(info)
    print(f"Found {len(results)} GLB models.")
    print(json.dumps(results, indent=2))

if __name__ == "__main__":
    main()
