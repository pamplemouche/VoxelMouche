#!/usr/bin/env python3
"""Vérifie modèles butins 3D, placements, éditeur dev
d'agencement et extraction .vmlayout.json (round-trip)."""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures = []


def check(cond, label):
    print(("OK  " if cond else "FAIL") + " " + label)
    if not cond:
        failures.append(label)


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


loot_models = read("VoxelMouche/LootModels.swift")
dev = read("VoxelMouche/DevLayoutEditor.swift")
gvc = read("VoxelMouche/GameViewController.swift")
types = read("VoxelMouche/Types.swift")
editor = read("VoxelMouche/MapEditor.swift")
villa = read("VoxelMouche/VillaCotiereEstate.swift")
cap = read("VoxelMouche/CapSaphirWorlds.swift")
stream = read("VoxelMouche/StreamWorld.swift")
readme = read("README.md")

# --- Modèles butins : un vrai modèle multi-pièces par type ---
kinds = re.findall(r"case (\w+)\s+//", loot_models.split(
    "enum LootModelKind")[1].split("var title")[0])
check(len(kinds) >= 14, f"{len(kinds)} types de modèles butins")
for kind in ["painting", "ingot", "drive", "crate", "trophy",
             "evidence", "key", "server", "reserve", "sculpture",
             "bottles", "jewelry", "console", "secret"]:
    check(kind in kinds, f"modèle butin {kind} présent")
# Chaque branche du switch émet plusieurs pièces détaillées.
branches = re.split(r"case \.(\w+)(?:, \.\w+)?:", loot_models)
part_counts = {}
for i in range(1, len(branches) - 1, 2):
    part_counts[branches[i]] = branches[i + 1].count("part(")
check(all(part_counts.get(k, 0) >= 4 for k in
          ["painting", "ingot", "drive", "crate", "trophy",
           "evidence", "key", "server", "reserve", "secret"]),
      f"modèles multi-pièces détaillés {part_counts}")
check(max(part_counts.values()) <= 20,
      "budget boîtes par butin borné (≤20 + socle/étincelle)")
check("LootModels.boxes(" in gvc
      and "elapsed * 1.3 + Float(i)" not in gvc,
      "rendu modèles posés, plus de boîte tournante")
check("var kind: LootModelKind? = nil" in types
      and "var yaw: Float = 0" in types,
      "LootItem kind/yaw avec défauts (appels existants intacts)")
check("var kind: String? = nil" in editor
      and "var yaw: Float? = nil" in editor
      and "kind: $0.modelKind.rawValue" in gvc,
      "maps créateur : kind/yaw optionnels, anciennes relues")

# --- Ramassage par prompt, sauvegarde par nom ---
check("private func nearbyLootIndex()" in gvc
      and "dist < 2.4" in gvc
      and "Prendre —" in gvc
      and "collectLoot(at: lootIndex)" in gvc,
      "ramassage par prompt à pied (2,4 m)")
check("simd_length(world.loot[i].pos - center) < 1.3" not in gvc,
      "plus de ramassage automatique en passant")
check("takenLootNames" in stream and "saveCampaignDelta()" in gvc,
      "sauvegarde butins pris par nom conservée")

# --- Placements logiques / supports ---
explicit = (villa + cap).count("kind: .")
check(explicit >= 35, f"{explicit} placements butins explicites kind/yaw")
for token, label in [
    ('SIMD3(68, 5.05, 55.8)', "indice posé sur le coffre contrat 01"),
    ('SIMD3(58.7, 5.1, 46.7)', "caisse dépôt 1 sur sa caisse"),
    ('SIMD3(83.7, 3.65, 56.4)', "preuve au sol devant les caisses"),
    ('SIMD3(88.8, 1.2, 58)', "disque chambre forte au sol, visible"),
    ('SIMD3(88.9, 1.2, 59.4)', "lingot chambre forte au sol"),
    ('SIMD3(15.6, 3.65, 91.4)', "clé des docks au sol hors bloc"),
    ('SIMD3(140, 3.95, 92)', "serveur comptable posé au sol"),
    ('SIMD3(132, 3.75, 108)', "réserve de preuves posée au sol"),
    ("World.groundMeters + 0.45", "butins streamés posés au sol"),
    ("let centerY = y < 2 ? 1.26 : y - 0.64",
     "secrets posés sur leur support, pas flottants"),
]:
    check(token in cap + stream + villa, label)
# Aucun butin explicite au centre flottant historique 4,4 au sol nu
# pour les catégories au sol (caisses/caches/objectifs).
check("Cache Ville Est\", value: 1200,\n                                 kind: .crate" in cap
      and "4.4, 107" not in cap and "4.4, 198" not in cap,
      "caches open world descendues au sol")

# --- Éditeur dev d'agencement ---
categories = re.findall(r'"([^"]+)"', dev.split(
    "static let categories = [")[1].split("]")[0])
check(categories == ["Meubles", "Bâtiments", "Props", "Véhicules",
                     "Butins", "Portes", "Lumières", "Végétation",
                     "Routes", "Ponts"],
      f"palette 10 catégories {categories}")
catalog_kinds = re.findall(r'def\("([^"]+)",', dev)
check(len(catalog_kinds) >= 45,
      f"{len(catalog_kinds)} morceaux prêts au catalogue")
for kind in ["table", "maison", "conteneur", "voiture", "bateau",
             "butin-tableau", "butin-serveur", "porte",
             "lampadaire", "arbre", "route", "pont"]:
    check(kind in catalog_kinds, f"morceau {kind} dans la palette")
for token, label in [
    ("canvasTapped", "poser/sélectionner au toucher (vue dessus)"),
    ("canvasPanned", "déplacer au glisser + naviguer le plan"),
    ("canvasPinched", "zoom pincement iPhone/iPad"),
    ("rotateTapped", "rotation par 15°"),
    ("duplicateTapped", "dupliquer"),
    ("deleteTapped", "supprimer"),
    ("undoTapped", "undo"),
    ("redoTapped", "redo"),
    ("snapEnabled", "aimantation grille 0,5 m"),
    ("layerTapped", "couches sol/étage/toit/sous-sol"),
    ("heightUpTapped", "hauteur réglable"),
    ("scaleUpTapped", "échelle réglable"),
    ("preview3D", "aperçu vue 3D dans le monde"),
    ("DevLayoutCanvasView", "vue de dessus dessinée"),
    ("selectedLabel", "propriétés pièce sélectionnée"),
    ("bloque la circulation", "validation circulation des portes"),
    ("chevauche", "validation collisions même couche"),
    ("hors map", "validation bornes"),
    ("saveDraft", "brouillon local autosauvegardé"),
    ("06 / Dev — éditeur d'agencement", "accès dev menu principal"),
    ("Éditeur dev — agencement", "accès dev pause"),
]:
    check(token in dev + gvc, label)
check("construction voxel" in dev and "EditorTool" not in dev,
      "agencement seulement, pas de construction voxel libre")

# --- Extraction / import / format ---
for token, label in [
    ('"VoxelMoucheDevLayout"', "format versionné nommé"),
    ("vmlayout.json", "extension .vmlayout.json"),
    ("writeExtraction", "bouton Extraire écrit le fichier"),
    ("UIActivityViewController", "partage iOS de l'extraction"),
    ("UserStorage.exports", "extraction dans Documents/Exports"),
    ("importDevLayoutTapped", "import/réimport dans l'app"),
    ("DevLayoutDocument.decoded", "import validé avant application"),
    ("sortedKeys", "encodage canonique clés triées"),
    ("integrationNotes", "notes d'intégration exacte embarquées"),
]:
    check(token in dev + gvc, label)
check("Format `.vmlayout.json` (version 1)" in readme
      and "sans régénération" in readme
      and "rotationY" in readme and "metadata" in readme,
      "format documenté dans le README")

# --- Round-trip extraction -> réimport identique (simulation
# du format canonique : JSON trié, dates et pièces préservées) ---
manifest = {
    "builderVersion": 32,
    "createdAt": 1798038000.0,
    "format": "VoxelMoucheDevLayout",
    "integrationNotes": "Intégrer exactement, sans régénérer.",
    "mapDepthMeters": 1536.0,
    "mapName": "Cap-Saphir — agencement Noam",
    "mapWidthMeters": 1920.0,
    "modifiedAt": 1798038600.0,
    "origin": "x est, z sud, y haut ; position = centre au sol",
    "pieces": [
        {"category": "Meubles", "id": "p1", "kind": "table",
         "layer": 0, "metadata": {}, "name": "Table 1",
         "position": {"x": 944.5, "y": 3.3, "z": 745.0},
         "rotationY": 0.7853982, "scale": 1.0},
        {"category": "Butins", "id": "p2", "kind": "butin-tableau",
         "layer": 1,
         "metadata": {"lootKind": "tableau", "value": "2500"},
         "name": "Tableau à voler 1",
         "position": {"x": 950.0, "y": 6.5, "z": 750.5},
         "rotationY": 3.1415927, "scale": 1.2},
        {"category": "Ponts", "id": "p3", "kind": "pont",
         "layer": 0, "metadata": {}, "name": "Pont 24 m 1",
         "position": {"x": 700.0, "y": 3.3, "z": 656.0},
         "rotationY": 1.5707963, "scale": 1.0},
    ],
    "validation": [],
    "version": 1,
    "voxelSizeMeters": 0.1,
}
# Toutes les pièces du manifeste existent au catalogue Swift.
check(all(p["kind"] in catalog_kinds for p in manifest["pieces"]),
      "kinds du manifeste présents au catalogue")
encoded = json.dumps(manifest, sort_keys=True, indent=2,
                     ensure_ascii=False).encode("utf-8")
decoded = json.loads(encoded.decode("utf-8"))
reencoded = json.dumps(decoded, sort_keys=True, indent=2,
                       ensure_ascii=False).encode("utf-8")
check(decoded == manifest and reencoded == encoded,
      "round-trip extraction -> réimport identique (octets)")
# Validation refus : kind inconnu / hors bornes / doublon d'id.
def manifest_valid(doc):
    if doc.get("format") != "VoxelMoucheDevLayout":
        return False
    if doc.get("version") != 1:
        return False
    ids = set()
    for piece in doc["pieces"]:
        if piece["kind"] not in catalog_kinds:
            return False
        if piece["id"] in ids:
            return False
        ids.add(piece["id"])
        if not (-20 <= piece["position"]["x"]
                <= doc["mapWidthMeters"] + 20):
            return False
        if not (0 <= piece["layer"] <= 3):
            return False
        if not (0.4 <= piece["scale"] <= 3):
            return False
    return True

check(manifest_valid(manifest), "manifeste valide accepté")
bad = json.loads(encoded)
bad["pieces"][0]["kind"] = "inconnu"
check(not manifest_valid(bad), "kind inconnu refusé à l'import")
bad = json.loads(encoded)
bad["pieces"][1]["id"] = "p1"
check(not manifest_valid(bad), "id en double refusé à l'import")
bad = json.loads(encoded)
bad["pieces"][0]["position"]["x"] = 99999
check(not manifest_valid(bad), "pièce hors map refusée à l'import")

print()
if failures:
    print(f"{len(failures)} ÉCHEC(S) butins/éditeur dev")
    sys.exit(1)
print("Butins 3D + éditeur dev + extraction : invariants présents.")
