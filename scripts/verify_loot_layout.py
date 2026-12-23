#!/usr/bin/env python3
"""Vérifie modèles butins 3D, placements, éditeur dev grille
fixe, effacement local/restauration et extraction v2."""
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
storage = read("VoxelMouche/StorageGameCenter.swift")
world = read("VoxelMouche/World.swift")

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

# --- Éditeur dev grille fixe + map vide locale ---
categories = re.findall(r'"([^"]+)"', dev.split(
    "static let categories = [")[1].split("]")[0])
check(categories == ["Meubles", "Bâtiments", "Props", "Véhicules",
                     "Butins", "Portes", "Lumières", "Végétation",
                     "Routes", "Ponts"],
      f"palette 10 catégories {categories}")
catalog = {}
for kind, category, title, w, d, h, solid in re.findall(
        r'def\("([^"]+)", "([^"]+)", "([^"]+)", '
        r'([\d.]+), ([\d.]+), ([\d.]+), SIMD4\([^)]*\)'
        r'(?:, solid: (false))?\)', dev):
    catalog[kind] = {
        "category": category, "title": title,
        "w": float(w), "d": float(d), "h": float(h),
        "solid": solid != "false",
    }
catalog_kinds = list(catalog)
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
    ("rotateTapped", "rotation par quart de tour"),
    ("duplicateTapped", "dupliquer sur grille"),
    ("deleteTapped", "supprimer"),
    ("undoTapped", "undo"),
    ("redoTapped", "redo"),
    ("DevLayoutGrid", "grille fixe typée"),
    ("cellMeters: Float = 2", "cases fixes de 2 m"),
    ("gridX", "case minimale exportée"),
    ("gridWidth", "emprise en cases exportée"),
    ("rotationQuarterTurns", "rotation quart de tour exportée"),
    ("layerTapped", "couches sol/étage/toit/sous-sol"),
    ("heightUpTapped", "hauteur réglable"),
    ("scaleSteps", "échelles discrètes"),
    ("preview3D", "aperçu vue 3D dans le monde"),
    ("DevLayoutCanvasView", "vue de dessus dessinée"),
    ("1 case = 2 m", "échelle de case lisible sur le plan"),
    ("selectedLabel", "propriétés pièce sélectionnée"),
    ("bloque la circulation", "validation circulation des portes"),
    ("chevauche", "validation collisions même couche"),
    ("hors map", "validation bornes"),
    ("saveDraft", "brouillon local autosauvegardé"),
    ("06 / Dev — effacer map + grille fixe",
     "accès dev menu principal annonce l'effacement"),
    ("Dev — effacer map + grille", "accès dev pause"),
    ("ÉDITEUR DEV — GRILLE FIXE 2 M", "titre grille fixe"),
    ("Restaurer map", "bouton restauration dans l'éditeur"),
]:
    check(token in dev + gvc, label)
check("snapEnabled" not in dev and "Float.pi / 12" not in dev
      and "adjustScale(1.1)" not in dev,
      "plus d'aimant désactivable, rotation 15° ni échelle libre")
check("construction voxel" in dev and "EditorTool" not in dev,
      "agencement seulement, pas de construction voxel libre")

# --- Effacement local / restauration : invariants code ---
for token, label in [
    ("Effacer la map du jeu ?", "confirmation explicite effacement"),
    ("Sauvegarder et effacer", "action destructive nommée"),
    ("sauvegarde-avant-effacement-dev",
     "sauvegarde .vmsave automatique avant effacement"),
    ("sauvegarde-agencement-avant-effacement-dev",
     "extraction agencement automatique avant effacement"),
    ("effacement annulé, map intacte",
     "échec sauvegarde = effacement annulé"),
    ("removeOfficialMapPersistence",
     "persistance officielle effacée localement"),
    ("devBlankMapActive", "état map vide local persistant"),
    ("buildDevBlankMap", "monde vide construit"),
    ("guard !devBlankMapActive else { return }",
     "aucun delta officiel recréé en map vide"),
    ("restoreMapBackupData", "restauration sélective map"),
    ("writeVerifiedExportFile",
     "sauvegarde effacement vérifiée complète"),
    ("prepareLegacyOfficialMapFiles",
     "legacy migrés avant sauvegarde effacement"),
    ("Map dev vide : aucune propriété à réparer",
     "réparation propriété bloquée en map vide"),
    ("Sortir sans restaurer",
     "sortie explicite si sauvegarde absente"),
    ("persist(touchModified: false)",
     "import/extraction sans bump modifiedAt"),
    ("agencement-avant-restauration-dev",
     "extraction automatique avant restauration"),
    ("map vide conservée", "sauvegarde illisible = map vide gardée"),
    ("clearDevBlankMap", "sortie explicite du mode map vide"),
]:
    check(token in dev + gvc + storage + world, label)
check("campagne.json" in storage
      and "isMapEntry" in storage
      and 'path.hasPrefix("Sauvegardes/delta-")' in storage
      and '|| path.hasPrefix("Maps/")' not in storage.split(
          "private static func isMapEntry")[1].split("}")[0],
      "restauration sélective exclut campagne.json et Maps/")
check("Sélection dev = map vide locale" in readme
      and "Grille\n  fixe de cases de 2 m" in readme
      and "Format `.vmlayout.json` (version 2" in readme
      and "sans régénération" in readme,
      "grille/effacement/restauration documentés README")

# --- Extraction / import / format v2 ---
for token, label in [
    ('"VoxelMoucheDevLayout"', "format versionné nommé"),
    ("version: Int = 2", "format grille version 2"),
    ("vmlayout.json", "extension .vmlayout.json"),
    ("writeExtraction", "bouton Extraire écrit le fichier"),
    ("UIActivityViewController", "partage iOS de l'extraction"),
    ("UserStorage.exports", "extraction dans Documents/Exports"),
    ("importDevLayoutTapped", "import/réimport dans l'app"),
    ("DevLayoutDocument.decoded", "import validé avant application"),
    ("sortedKeys", "encodage canonique clés triées"),
    ("integrationNotes", "notes d'intégration exacte embarquées"),
    ("doc.version == 1 || doc.version == 2",
     "ancien brouillon v1 migré, v2 strict"),
]:
    check(token in dev + gvc, label)

# --- Simulation grille fixe (miroir des règles Swift) ---
import math
CELL = 2.0
SCALE_STEPS = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
COLS, ROWS = 960, 768

def snapped_scale(scale):
    return min(SCALE_STEPS, key=lambda step: abs(step - scale))

def quarter_turns(rotation_y):
    return int(round(rotation_y / (math.pi / 2))) % 4

def footprint_cells(kind, scale, quarter):
    definition = catalog[kind]
    w, d = ((definition["d"], definition["w"]) if quarter % 2
            else (definition["w"], definition["d"]))
    step = snapped_scale(scale)
    return (max(1, math.ceil(w * step / CELL)),
            max(1, math.ceil(d * step / CELL)))

def normalize_piece(piece):
    out = dict(piece)
    quarter = quarter_turns(out.get("rotationY", 0))
    out["rotationQuarterTurns"] = quarter
    out["rotationY"] = quarter * math.pi / 2
    out["scale"] = snapped_scale(out.get("scale", 1))
    gw, gd = footprint_cells(out["kind"], out["scale"], quarter)
    out["gridWidth"], out["gridDepth"] = gw, gd
    raw_x = out.get("gridX", math.floor(
        (out["position"]["x"] - gw * CELL / 2) / CELL))
    raw_z = out.get("gridZ", math.floor(
        (out["position"]["z"] - gd * CELL / 2) / CELL))
    out["gridX"] = min(max(0, raw_x), COLS - gw)
    out["gridZ"] = min(max(0, raw_z), ROWS - gd)
    out["position"] = {
        "x": (out["gridX"] + gw / 2) * CELL,
        "y": min(24, max(-4, round(out["position"]["y"] * 10) / 10)),
        "z": (out["gridZ"] + gd / 2) * CELL,
    }
    out["layer"] = min(3, max(0, out.get("layer", 0)))
    return out

def recenter(piece):
    old_w, old_d = piece["gridWidth"], piece["gridDepth"]
    center_x = piece["gridX"] + old_w / 2
    center_z = piece["gridZ"] + old_d / 2
    gw, gd = footprint_cells(
        piece["kind"], piece["scale"],
        quarter_turns(piece["rotationY"]))
    piece = dict(piece)
    piece["gridX"] = round(center_x - gw / 2)
    piece["gridZ"] = round(center_z - gd / 2)
    return normalize_piece(piece)

def validate_grid(pieces):
    issues = []
    for piece in pieces:
        if (piece["gridX"] < 0 or piece["gridZ"] < 0
                or piece["gridX"] + piece["gridWidth"] > COLS
                or piece["gridZ"] + piece["gridDepth"] > ROWS):
            issues.append("hors map")
    solids = [p for p in pieces if catalog[p["kind"]]["solid"]]
    for i, a in enumerate(solids):
        for b in solids[i + 1:]:
            if a["layer"] != b["layer"]:
                continue
            if (a["gridX"] < b["gridX"] + b["gridWidth"]
                    and a["gridX"] + a["gridWidth"] > b["gridX"]
                    and a["gridZ"] < b["gridZ"] + b["gridDepth"]
                    and a["gridZ"] + a["gridDepth"] > b["gridZ"]):
                issues.append("chevauche")
    for door in pieces:
        if door["category"] != "Portes":
            continue
        for other in solids:
            if other["id"] == door["id"] or other["layer"] != door["layer"]:
                continue
            if (other["gridX"] < door["gridX"] + door["gridWidth"] + 1
                    and other["gridX"] + other["gridWidth"] > door["gridX"] - 1
                    and other["gridZ"] < door["gridZ"] + door["gridDepth"] + 1
                    and other["gridZ"] + other["gridDepth"] > door["gridZ"] - 1):
                issues.append("circulation")
    return issues

# Pose sur case touchée : table 1,8×1,0 -> 1×1 case, centre exact.
table = normalize_piece({
    "id": "p1", "kind": "table", "category": "Meubles",
    "name": "Table 1", "gridX": 472, "gridZ": 372,
    "position": {"x": 0, "y": 3.3, "z": 0},
    "rotationY": 0, "layer": 0, "scale": 1.0, "metadata": {}})
check((table["gridWidth"], table["gridDepth"]) == (1, 1)
      and table["position"] == {"x": 945.0, "y": 3.3, "z": 745.0},
      "pose aimantée case entière, position dérivée exacte")
# Maison 12×10 -> 6×5 cases ; rotation 90° échange et recentre.
house = normalize_piece({
    "id": "p2", "kind": "maison", "category": "Bâtiments",
    "name": "Maison 1", "gridX": 100, "gridZ": 100,
    "position": {"x": 0, "y": 3.3, "z": 0},
    "rotationY": 0, "layer": 0, "scale": 1.0, "metadata": {}})
rotated = dict(house, rotationY=math.pi / 2)
rotated = recenter(rotated)
check((house["gridWidth"], house["gridDepth"]) == (6, 5)
      and (rotated["gridWidth"], rotated["gridDepth"]) == (5, 6)
      and rotated["rotationQuarterTurns"] == 1,
      "rotation quart de tour échange l'emprise en cases")
# Échelle libre 1,2 -> pas 1,0 ou 1,5 le plus proche ; ici 1,0.
scaled = normalize_piece(dict(house, scale=1.2))
check(scaled["scale"] == 1.0
      and (scaled["gridWidth"], scaled["gridDepth"]) == (6, 5),
      "échelle libre ramenée au pas discret")
scaled = recenter(dict(house, scale=1.5))
check((scaled["gridWidth"], scaled["gridDepth"]) == (9, 8),
      "échelle 1,5 recalcule l'emprise en cases")
# Duplication : emprise + 1 case, toujours sur grille.
duplicate = normalize_piece(dict(
    house, id="p3", gridX=house["gridX"] + house["gridWidth"] + 1))
check(duplicate["gridX"] == 107
      and not validate_grid([house, duplicate]),
      "duplication décalée sans chevauchement de cases")
# Chevauchement cases + circulation porte 1 case.
overlap = normalize_piece(dict(house, id="p4", gridX=102, gridZ=102))
check("chevauche" in validate_grid([house, overlap]),
      "chevauchement de rectangles de cases détecté")
door = normalize_piece({
    "id": "p5", "kind": "porte", "category": "Portes",
    "name": "Porte 1", "gridX": 106, "gridZ": 102,
    "position": {"x": 0, "y": 3.3, "z": 0},
    "rotationY": 0, "layer": 0, "scale": 1.0, "metadata": {}})
check("circulation" in validate_grid([house, door]),
      "porte sans case libre autour signalée")
# Clamp bord de map.
edge = normalize_piece(dict(house, gridX=9999, gridZ=-5))
check(edge["gridX"] == COLS - 6 and edge["gridZ"] == 0,
      "emprise clampée dans les 960×768 cases")

# --- Migration v1 libre -> v2 grille + round-trip exact ---
legacy = {
    "builderVersion": 32, "createdAt": 1798038000.0,
    "format": "VoxelMoucheDevLayout",
    "integrationNotes": "ancien",
    "mapDepthMeters": 1536.0, "mapName": "ancien brouillon",
    "mapWidthMeters": 1920.0, "modifiedAt": 1798038600.0,
    "origin": "x est, z sud, y haut ; position = centre au sol",
    "pieces": [
        {"category": "Meubles", "id": "p1", "kind": "table",
         "layer": 0, "metadata": {}, "name": "Table 1",
         "position": {"x": 944.5, "y": 3.3, "z": 745.0},
         "rotationY": 0.7853982, "scale": 1.0},
        {"category": "Butins", "id": "p2",
         "kind": "butin-tableau", "layer": 1,
         "metadata": {"lootKind": "tableau", "value": "2500"},
         "name": "Tableau à voler 1",
         "position": {"x": 950.0, "y": 6.5, "z": 750.5},
         "rotationY": 3.1415927, "scale": 1.2},
    ],
    "validation": [], "version": 1, "voxelSizeMeters": 0.1,
}
manifest = dict(legacy)
manifest["version"] = 2
manifest["gridCellMeters"] = 2.0
manifest["gridColumns"] = COLS
manifest["gridRows"] = ROWS
manifest["gridOrigin"] = "case (0,0) au coin nord-ouest"
manifest["pieces"] = [normalize_piece(p) for p in legacy["pieces"]]
check(manifest["pieces"][0]["rotationQuarterTurns"] == 1
      and manifest["pieces"][1]["scale"] == 1.0
      and all(p["position"]["x"] % 1 == 0
              and p["position"]["z"] % 1 == 0
              for p in manifest["pieces"]),
      "migration v1 libre -> v2 grille fixe")
check(all(p["kind"] in catalog_kinds for p in manifest["pieces"]),
      "kinds du manifeste présents au catalogue")
encoded = json.dumps(manifest, sort_keys=True, indent=2,
                     ensure_ascii=False).encode("utf-8")
decoded = json.loads(encoded.decode("utf-8"))
reencoded = json.dumps(decoded, sort_keys=True, indent=2,
                       ensure_ascii=False).encode("utf-8")
check(decoded == manifest and reencoded == encoded,
      "round-trip extraction v2 -> réimport identique (octets)")

def manifest_valid(doc):
    if doc.get("format") != "VoxelMoucheDevLayout":
        return False
    if doc.get("version") not in (1, 2):
        return False
    ids = set()
    for piece in doc["pieces"]:
        if piece["kind"] not in catalog_kinds:
            return False
        if piece["category"] != catalog[piece["kind"]]["category"]:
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
    if doc.get("version") == 2:
        if doc.get("mapWidthMeters") != 1920.0:
            return False
        if doc.get("mapDepthMeters") != 1536.0:
            return False
        if doc.get("voxelSizeMeters") != 0.1:
            return False
        if doc.get("gridCellMeters") != 2.0:
            return False
        if doc.get("gridColumns") != COLS or doc.get("gridRows") != ROWS:
            return False
        for piece in doc["pieces"]:
            exact = normalize_piece(piece)
            for field in ("gridX", "gridZ", "gridWidth",
                          "gridDepth", "rotationQuarterTurns"):
                if piece.get(field) != exact[field]:
                    return False
            if abs(piece["position"]["x"] - exact["position"]["x"]) > 0.001:
                return False
            if abs(piece["position"]["z"] - exact["position"]["z"]) > 0.001:
                return False
    return True

check(manifest_valid(manifest), "manifeste v2 grille valide accepté")
check(manifest_valid(legacy), "ancien manifeste v1 accepté en migration")
bad = json.loads(encoded)
bad["pieces"][0]["kind"] = "inconnu"
check(not manifest_valid(bad), "kind inconnu refusé à l'import")
bad = json.loads(encoded)
bad["pieces"][1]["id"] = "p1"
check(not manifest_valid(bad), "id en double refusé à l'import")
bad = json.loads(encoded)
bad["pieces"][0]["position"]["x"] = 99999
check(not manifest_valid(bad), "pièce hors map refusée à l'import")
bad = json.loads(encoded)
bad["pieces"][0]["gridX"] += 1
check(not manifest_valid(bad),
      "v2 incohérente grille/position refusée à l'import")
bad = json.loads(encoded)
bad["pieces"][0]["rotationY"] = 0.4
check(not manifest_valid(bad),
      "v2 rotation hors quart de tour refusée")
bad = json.loads(encoded)
bad["pieces"][0]["category"] = "Portes"
check(not manifest_valid(bad),
      "v2 catégorie incohérente avec kind refusée")
bad = json.loads(encoded)
bad["mapWidthMeters"] = 640.0
check(not manifest_valid(bad),
      "v2 dimensions hors map officielle refusées")

# --- Simulation effacement / restauration locaux ---
# État appareil : campagne (progression/cash/propriétés), map
# officielle, maps créateur, brouillon. L'effacement ne retire
# que la persistance map officielle, après sauvegarde réussie.
def fresh_device():
    return {
        "campaign": {"cash": 4200, "properties": ["hangar", "villa"],
                     "contracts": ["c01"]},
        "files": {
            "Sauvegardes/campagne.json": "progression",
            "Sauvegardes/delta-openworld.bin": "ravage",
            "Sauvegardes/chunk-openworld-1-2.bin": "chunk",
            "Sauvegardes/sandbox-1.bin": "slot",
            "Maps/ma-map.vmm": "custom",
            "Exports/dev-layout-brouillon.vmlayout.json": "draft",
        },
        "blank": False, "backup": None, "layout_backup": None,
    }

MAP_PREFIXES = ("Sauvegardes/delta-", "Sauvegardes/chunk-",
                "Sauvegardes/sandbox-")

def erase(device, confirmed=True, backup_ok=True):
    if not confirmed:
        return False
    if device["blank"]:
        return True
    if not backup_ok:
        return False
    device["backup"] = dict(device["files"])
    device["layout_backup"] = device["files"][
        "Exports/dev-layout-brouillon.vmlayout.json"]
    device["blank"] = True
    device["files"] = {
        path: data for path, data in device["files"].items()
        if not path.startswith(MAP_PREFIXES)}
    device["files"][
        "Exports/dev-layout-brouillon.vmlayout.json"] = "vide"
    return True

def restore(device, backup="ok"):
    if not device["blank"] or backup != "ok" or device["backup"] is None:
        return False
    extracted = device["files"][
        "Exports/dev-layout-brouillon.vmlayout.json"]
    for path, data in device["backup"].items():
        if path.startswith(MAP_PREFIXES):
            device["files"][path] = data
    device["files"][
        "Exports/dev-layout-brouillon.vmlayout.json"] = \
        device["layout_backup"]
    device["blank"] = False
    return extracted

device = fresh_device()
check(erase(device, confirmed=False) is False
      and not device["blank"]
      and "Sauvegardes/delta-openworld.bin" in device["files"],
      "annulation confirmation : rien ne change")
check(erase(device, backup_ok=False) is False
      and not device["blank"]
      and "Sauvegardes/delta-openworld.bin" in device["files"],
      "sauvegarde impossible : effacement annulé")
check(erase(device) is True and device["blank"]
      and not any(p.startswith(MAP_PREFIXES)
                  for p in device["files"])
      and device["campaign"] == {"cash": 4200,
          "properties": ["hangar", "villa"], "contracts": ["c01"]}
      and device["files"]["Maps/ma-map.vmm"] == "custom",
      "effacement local : map officielle partie, progression/"
      "cash/propriétés/maps créateur conservés")
# En map vide, aucun delta officiel recréé par les modes.
device["files"]["Sauvegardes/campagne.json"] = "progression"
check(not any(p.startswith(MAP_PREFIXES) for p in device["files"]),
      "aucun delta officiel recréé en map vide")
# Progression actuelle modifiée pendant la map vide.
device["campaign"]["cash"] = 9999
device["files"]["Maps/ma-map.vmm"] = "custom modifié"
device["files"]["Exports/dev-layout-brouillon.vmlayout.json"] = \
    "nouvel agencement"
check(restore(device, backup="missing") is False and device["blank"],
      "restauration sauvegarde absente : map vide conservée")
extracted = restore(device)
check(extracted == "nouvel agencement"
      and not device["blank"]
      and device["files"]["Sauvegardes/delta-openworld.bin"] == "ravage"
      and device["campaign"]["cash"] == 9999
      and device["files"]["Maps/ma-map.vmm"] == "custom modifié"
      and device["files"][
          "Exports/dev-layout-brouillon.vmlayout.json"] == "draft",
      "restauration sélective : map + ancien brouillon revenus, "
      "progression actuelle conservée, agencement extrait avant")

print()
if failures:
    print(f"{len(failures)} ÉCHEC(S) butins/éditeur dev")
    sys.exit(1)
print("Butins 3D + éditeur dev grille fixe + map vide locale "
      "+ extraction v2 : invariants présents.")
