#!/usr/bin/env python3
"""Vérifie butins 3D, génération par phases strictes
(murs, escaliers, meubles, véhicules, butins), absence
éditeur dev et restauration automatique legacy."""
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
vehicles = read("VoxelMouche/Vehicles.swift")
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



# --- Génération par phases strictes ---
check("enum GenerationPhase" in types
      and "case walls = 1, stairs, furniture, vehicles, loot"
      in types,
      "phases 1 murs 2 escaliers 3 meubles 4 véhicules 5 butins")
for token, label in [
    ("beginGeneration", "ouverture génération"),
    ("advanceGenerationPhase", "transitions validées"),
    ("finishGeneration", "clôture génération"),
    ("generationPhaseLog", "journal de génération"),
    ("queueStairWork", "escaliers différés phase 2"),
    ("queueVehicleWork", "véhicules différés phase 4"),
    ("queueLoot", "butins différés phase 5"),
    ("validateGenerationPhase", "validation fin de phase"),
    ("validateVehicleSpawn", "spawns véhicules validés"),
    ("validateLootPlacements", "butins supportés/atteignables"),
    ("ordre violé", "retour de phase = violation nommée"),
]:
    check(token in world, label)
check("queueVehicleWork" in vehicles
      and vehicles.count("queueVehicleWork") >= 2,
      "voitures et bateaux matérialisés en phase 4")
check("loot.append(LootItem" not in cap + stream + villa,
      "aucun butin posé hors file phase 5")
for name, src in [("villa", villa), ("cap-saphir", cap),
                  ("stream", stream)]:
    check("beginGeneration" in src
          and "advanceGenerationPhase(to: .stairs)" in src
          and "advanceGenerationPhase(to: .furniture)" in src
          and "finishGeneration()" in src,
          f"builder {name} : phases murs->escaliers->meubles->fin")
check(cap.count("finishGeneration()") >= 8,
      "contrats, hangar, corniche, open world, QG : génération close")
check("chunk-" in stream and "addStreamEntities" in stream,
      "chunks streamés : entités après murs/escaliers/meubles")
check("builderVersion = 35" in storage,
      "builderVersion 35 (cache pristine invalidé)")

# Simulation ordre des phases : files matérialisées à leur phase
class Gen:
    ORDER = ["walls", "stairs", "furniture", "vehicles", "loot"]
    def __init__(self):
        self.phase = 0
        self.queues = {"stairs": [], "vehicles": [], "loot": []}
        self.done = []
        self.violations = []
    def queue(self, kind, item):
        if self.ORDER.index(kind) > self.phase:
            self.queues[kind].append(item)
        else:
            self.done.append((kind, item))
    def advance(self, target):
        idx = self.ORDER.index(target)
        if idx < self.phase:
            self.violations.append(target)
            return
        while self.phase < idx:
            self.phase += 1
            kind = self.ORDER[self.phase]
            for item in self.queues.get(kind, []):
                self.done.append((kind, item))
            self.queues[kind] = []
g = Gen()
g.queue("loot", "tableau"); g.queue("vehicles", "van")
g.queue("stairs", "volée")
check(g.done == [], "rien matérialisé pendant les murs")
g.advance("stairs")
check(g.done == [("stairs", "volée")], "escaliers en phase 2")
g.advance("furniture")
check(len(g.done) == 1, "meubles : ni véhicule ni butin")
g.advance("vehicles")
check(g.done[-1] == ("vehicles", "van"), "véhicules en phase 4")
g.advance("loot")
check(g.done[-1] == ("loot", "tableau"), "butins en phase 5")
g.advance("walls")
check(g.violations == ["walls"], "retour en arrière refusé")

# BFS pièces villa parsé du Swift : circulation prouvée
rooms = {}
for name, conns in re.findall(
        r'registerRoom\(name: "([^"]+)",\s+level: "[^"]+".*?'
        r'connections: \[(.*?)\]\)',
        villa, re.S):
    rooms[name] = re.findall(r'"([^"]+)"', conns)
check(len(rooms) >= 38, f"{len(rooms)} pièces villa déclarées")
seen, queue = set(), ["Extérieur"]
while queue:
    cur = queue.pop(0)
    if cur in seen or cur not in rooms:
        continue
    seen.add(cur)
    queue.extend(rooms[cur])
check(seen == set(rooms),
      f"BFS pièces villa {len(seen)}/{len(rooms)} atteignables")

# --- Éditeur dev retiré, restauration automatique ---
swift_all = gvc + world + cap + stream + villa + storage + types
for token in ["DevLayoutEditor", "devLayoutView",
              "buildDevBlankMap", "effacer map + grille",
              "VoxelMoucheDevLayout", "writeExtraction"]:
    check(token not in swift_all + readme,
          f"éditeur dev retiré : {token} absent")
check(not (ROOT / "VoxelMouche/DevLayoutEditor.swift").exists(),
      "fichier éditeur dev supprimé")
check("restoreLegacyDevBlankMapIfNeeded" in storage
      and "restoreLegacyDevBlankMapIfNeeded" in gvc,
      "restauration automatique au lancement")
check("restoreMapBackupData" in storage
      and "campagne.json" in storage
      and 'path.hasPrefix("Sauvegardes/delta-")' in storage,
      "restauration sélective map, progression exclue")
check("Map officielle restaurée" in gvc,
      "toast restauration, progression conservée")

# Simulation restauration : map seule, progression intacte, idempotent
MAP_PREFIXES = ("Sauvegardes/delta-", "Sauvegardes/chunk-",
                "Sauvegardes/sandbox-")
def restore(device, backup):
    if not device.get("legacyBlank"):
        return device, False
    out = dict(device)
    for path in list(out):
        if path.startswith(MAP_PREFIXES):
            del out[path]
    if backup:
        for path, data in backup.items():
            if path.startswith(MAP_PREFIXES):
                out[path] = data
    out["legacyBlank"] = False
    return out, True
device = {"legacyBlank": True, "Sauvegardes/campagne.json": "cash-actuel",
          "Maps/ma-map.vmm": "créateur"}
backup = {"Sauvegardes/delta-openworld.bin": "ravage",
          "Sauvegardes/campagne.json": "ancien-cash",
          "Maps/ma-map.vmm": "ancien"}
restored, did = restore(device, backup)
check(did and restored["Sauvegardes/delta-openworld.bin"] == "ravage"
      and restored["Sauvegardes/campagne.json"] == "cash-actuel"
      and restored["Maps/ma-map.vmm"] == "créateur",
      "restauration auto : map restaurée, progression/créateur intacts")
again, did2 = restore(restored, backup)
check(not did2 and again == restored, "second lancement : no-op")
pristine, did3 = restore(device, None)
check(did3 and not any(k.startswith(MAP_PREFIXES) for k in pristine)
      and pristine["Sauvegardes/campagne.json"] == "cash-actuel",
      "sauvegarde absente : map pristine, jamais coincé")

# --- Régression map cassée (run #46, device 2026-12-31) ---
# Villa invisible + masse/explosif morts : reset imbriqué qui
# effaçait l'offset île, phase parente polluée, raycast clampé
# à 10000 voxels, fenêtre nord-ouest au spawn open world.
check("if generationDepth > 0 {" in world
      and "estateOffsetMeters = (Float(buildOffsetX) / 10"
      in world,
      "reset imbriqué : offset villa île préservé")
reset_body = world.split("func resetSparseWorld()")[1].split(
    "func unloadAll()")[0]
check(reset_body.index("if generationDepth > 0")
      < reset_body.index("buildOffsetX = 0"),
      "offset remis à zéro seulement hors génération parente")
check("generationStack" in world
      and "generationStack.popLast()" in world
      and "sous-génération terminée" in world,
      "pile de générations : phase parente restaurée")
check("clampf(o.x, -10000" not in world
      and "Float(World.width + 64)" in world
      and "Float(World.depth + 64)" in world,
      "raycast borné aux dimensions réelles 19200x15360")
check("ChunkWindow(centerX: 0, centerZ: 1)" not in gvc
      and "chunkWindow.recenter(player: world.spawn)" in gvc,
      "fenêtre simulation open world centrée spawn île")
check("while true {" in cap and "boucle de rattrapage" in cap.lower(),
      "fenêtre simulation : rattrapage téléportation en un appel")
check("architecture absente" in world
      and "Pièce sans support" in world,
      "validation positive : matière à l'emprise déclarée")
check("|| dx == 0 && dz == 0" not in world,
      "validation butins : tautologie reachable retirée")
check("stairSpecs[i].start += d" not in world
      and "buildingSpecs[i].footprint = shiftRect" not in world,
      "registres offset-aware : pas de double translation")
check("func offsetRect" in world and "offsetPoint(SIMD3(x, y, z))"
      in cap,
      "routes/protections/marqueurs en coordonnées monde")
harness = read("scripts/verify_runtime_harness.swift")
workflow = read(".github/workflows/build.yml")
for token in ["buildCapSaphirOpenWorld", "islandSolid > 400",
              "raycast sol", "destroySphere",
              "fenêtre active rattrape le spawn île"]:
    check(token in harness, f"harness runtime : {token}")
check("verify_runtime_harness.swift" in workflow
      and workflow.index("verify_runtime_harness.swift")
      < workflow.index("xcodebuild -project"),
      "CI : harness runtime avant compilation IPA")
# Simulation imbriquée : parent murs, villa meubles, retour murs.
class NestedGen:
    def __init__(self):
        self.phase = 1
        self.stack = []
    def begin(self):
        self.stack.append(self.phase)
        self.phase = 1
    def advance(self, target):
        assert target >= self.phase
        self.phase = target
    def finish(self):
        self.phase = self.stack.pop()
nested = NestedGen()
nested.advance(1)          # parent open world : murs
nested.begin()             # villa imbriquée
nested.advance(3)          # villa : escaliers puis meubles
nested.finish()            # retour parent
check(nested.phase == 1,
      "simulation imbriquée : parent reprend en phase murs")
nested.advance(2)
nested.advance(3)
nested.advance(4)
nested.advance(5)
check(nested.phase == 5,
      "simulation imbriquée : parent finit 2->3->4->5 dans l'ordre")
# Simulation raycast est : origine x=1600 m = 16000 voxels.
def clamp_origin(voxel, limit):
    return max(-64, min(limit + 64, voxel))
check(clamp_origin(16000, 19200) == 16000
      and clamp_origin(12960, 15360) == 12960,
      "simulation raycast : centre-ville/circuit non clampés")
renderer = read("VoxelMouche/Renderer.swift")
check("maskedIndexBricks" in renderer
      and ".subtracting(maskedIndexBricks)" in renderer
      and "dirtyIndexBricks.formUnion(allocatedBrickSet)" in world,
      "atlas : index lointain masqué conservé en file, republié")
check("if !restored {" in storage
      and "removeOfficialMapPersistence()" in storage.split(
          "restoreLegacyDevBlankMapIfNeeded")[1].split(
          "mapsDirectory")[0],
      "legacy map vide sans backup : retour pristine réel")

# Plafond briques génération (run 57 : 6000 saturé, génération
# tronquée, files véhicules/butins vidées à la fermeture).
check("evictFarthestBricks(count: 256, from: bi)" in world
      and "generationActive" in world.split(
          "func materializeBrick")[1].split("guard let slot")[0],
      "plafond génération : éviction par lots, jamais tronquée")
check("case .evicted:" in world.split("func voxel(")[1].split(
          "func voxelAtIndex")[0]
      and "decodeBrickRLE(snap)" in world,
      "voxel() lit la matière évincée à travers le snapshot")
finish = world.split("func finishGeneration()")[1].split(
    "private func materializeGenerationPhase")[0]
check(finish.index("advanceGenerationPhase(to: .loot)")
      < finish.index("generationDepth = 0"),
      "fermeture génération : files matérialisées avant depth=0")
check("allocatedBrickCount > 5600" in finish,
      "résidence finale bornée : marge de destruction")
check("registerCamera(camera)" in read(
          "VoxelMouche/VillaCotiereEstate.swift")
      and "registerCamera(camera)" in cap
      and "registerPropane" in cap,
      "caméras/propane translatés à l'enregistrement")
check("brickCapRefusals == 0" in harness
      and "allocatedBrickCount <= 5800" in harness,
      "harness : refus plafond et marge en échec dur")
# Run 59 : 11 -> 2 FAIL (architecture absente, pièce sans
# support), briques 5600, refus 0, évincées 6604. Causes :
# présence échantillonnée en 9 points intérieurs (coques
# creuses manquées) et support cherché depuis centre.y-0,15
# (dalle au dessus exactement à centre.y sautée).
check("func architecturePresent" in world
      and "allocatedBrickData(bi)" in world.split(
          "func architecturePresent")[1].split(
          "func validateArchitecture")[0],
      "présence architecture : scan briques, snapshots évincés lus")
check("solidSamples" not in world,
      "présence architecture : plus d'échantillon 9 points intérieurs")
check("room.center.y - 0.05" in world
      and "room.center.y - 0.15" not in world
      and "item.pos.y - 0.05" in world,
      "support pièce/butin : dalle sous les pieds incluse")

print()
if failures:
    print(f"{len(failures)} ÉCHEC(S)")
    sys.exit(1)
print("Génération par phases + butins 3D + restauration auto : OK")
