#!/usr/bin/env python3
"""Vérifications statiques Phase 0 VoxelMouche (aucun device requis).

Contrôle les invariants du patch performance/correctifs dans les
sources : DDA sentinelle, LOD, scaler GPU, compaction recettes,
couvercle des bassins, plafond de briques prioritaire, porte qui
tombe sans encadrement, compteurs véhicule honnêtes.
Sortie non nulle si un invariant disparaît.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "VoxelMouche"

CHECKS = [
    ("Shaders.metal", "cachedBrick", "cache code brique DDA"),
    ("Shaders.metal", "skipBox(ro, rd, airMin, blockMax",
     "saut O(1) air au-dessus des strates"),
    ("Shaders.metal", "recipeLayerMaterial", "recettes couches kind 2"),
    ("Shaders.metal", "distMeters > 30.0", "early-out texture LOD"),
    ("Shaders.metal", "distMeters < 28", "LOD ombre/AO 28 m"),
    ("World.swift", "compactAllocatedBricks", "compaction briques"),
    ("World.swift", "lowPriority", "priorité destruction au plafond"),
    ("World.swift", "fireLightPositions(limit:", "lumières feu triées"),
    ("Renderer.swift", "dirtyIndexBricks", "upload index partiel"),
    ("VillaCotiereEstate.swift", "Mat.air)",
     "couvercle bassin retiré"),
    ("GameViewController.swift", "gpuMs > 17",
     "scaler recouplé GPU, objectif X1.60"),
    ("Doors.swift", "encadrement emporté", "battant tombe sans cadre"),
    ("Vehicles.swift", "Compteur honnête au plafond",
     "destruction véhicule vérifiée"),
]

failures = []
for name, needle, label in CHECKS:
    text = (SRC / name).read_text(encoding="utf-8")
    ok = needle in text
    print(("OK  " if ok else "FAIL") + f" {label} ({name})")
    if not ok:
        failures.append(label)

# Équilibre d'accolades grossier (hors chaînes/commentaires : les
# sources gardent les accolades de commentaire équilibrées).
for name in ["Shaders.metal", "World.swift", "Renderer.swift",
             "GameViewController.swift", "Doors.swift",
             "Vehicles.swift", "VillaCotiereEstate.swift"]:
    text = (SRC / name).read_text(encoding="utf-8")
    ok = text.count("{") == text.count("}")
    print(("OK  " if ok else "FAIL") + f" accolades {name} "
          f"{text.count('{')}/{text.count('}')}")
    if not ok:
        failures.append(f"accolades {name}")

if failures:
    print(f"\n{len(failures)} échec(s): " + ", ".join(failures))
    sys.exit(1)
print("\nPhase 0 statique : tous les invariants présents.")
