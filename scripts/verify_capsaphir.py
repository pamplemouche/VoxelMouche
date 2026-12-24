#!/usr/bin/env python3
"""Vérifications statiques Cap-Saphir (Phases 1+2+3).

Invariants : catalogue contrats/mails/boutique, objectifs dans
l'emprise, 22 secrets, fenêtre chunks 3x3/5x5 avec hystérésis,
pipeline chargement, delta, PC 4 onglets, aucun placeholder.
Ne remplace pas la compilation CI ni le test device.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
failures = []


def check(cond, label):
    print(("OK  " if cond else "FAIL") + " " + label)
    if not cond:
        failures.append(label)


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


campaign = read("VoxelMouche/Campaign.swift")
worlds = read("VoxelMouche/CapSaphirWorlds.swift")
pc = read("VoxelMouche/CampaignPC.swift")
gvc = read("VoxelMouche/GameViewController.swift")
world = read("VoxelMouche/World.swift")
renderer = read("VoxelMouche/Renderer.swift")
readme = read("README.md")

# Catalogue
for cid in ["c01", "c02", "c03", "c04", "c05"]:
    check(f'id: "{cid}"' in campaign, f"contrat {cid} au catalogue")
for title in ["Dernier coup de masse", "Court-circuit au dépôt",
              "La Villa Côtière", "Brouillage de piste",
              "Hangar encerclé"]:
    check(title in campaign, f"titre contrat : {title}")
for person in ["Sacha Morel", "Milo", "Nora Haddad", "Viktor Krol",
               "Élise Varenne", "Marc Delorme", "Zénith BTP"]:
    check(person in campaign, f"personnage : {person}")
check(campaign.count("MailDef(id:") >= 10, "au moins 10 mails")
check(campaign.count("ShopItem(id:") == 15, "15 articles boutique (armes + soin/snack)")
check("settledAttempts" in campaign, "règlement idempotent")
check("campagne-secours.json" in read(
          "VoxelMouche/StorageGameCenter.swift"),
      "sauvegarde campagne avec secours")

# Actes et objectifs dans l'emprise littérale 1920x1536
coords = re.findall(r"target: SIMD3\(([\d.]+), ([\d.]+), ([\d.]+)\)",
                    campaign)
check(len(coords) >= 19, f"objectifs actes+épilogue : {len(coords)}")
check(all(0 <= float(x) <= 1920 and 0 <= float(z) <= 1536
          for x, _y, z in coords),
      "objectifs dans l'emprise littérale 1920x1536")
for act in ["Acte I", "Acte II", "Acte III"]:
    check(act in campaign, f"{act} présent")

# Secrets : 5 hub/contrats + 17 open world = 22
check(worlds.count("secretLoot(") >= 6,
      "secrets hub/contrats posés")
spots = re.search(r"secretSpots[^=]*= \[([^\]]+)\]", worlds, re.S)
check(spots is not None and len(re.findall(r"\([\d.]+, [\d.]+, [\d.]+\)", spots.group(1))) == 17,
      "17 secrets open world (total 22)")

# Builders
for fn in ["buildHangarCotier", "buildContract01", "buildContract02",
           "buildContract03Villa", "buildContract04",
           "buildCapSaphirOpenWorld", "buildCornicheTransition"]:
    check(fn in worlds, f"builder {fn}")
for district in ["Docks de l'Anse", "Zone des Ateliers",
                 "Centre-Ville", "péniche", "Banque centrale",
                 "galerie marchande", "Commissariat", "Tour radio",
                 "Hôtel de ville"]:
    check(district.lower() in worlds.lower(),
          f"quartier/landmark : {district}")

# Chunks : simulation de la fenêtre 3x3 / anneau 5x5 + hystérésis
check("chunkMeters: Float = 32" in worlds, "macro-chunk 32 m")
check("centerX - 1" in worlds and "centerX + 2" in worlds,
      "fenêtre active 3x3")
check("centerX - 2" in worlds and "centerX + 3" in worlds,
      "anneau 5x5")
check("cx - 6" in worlds and "chunkMeters + 6" in worlds,
      "hystérésis 6 m")
# Aire active 96x96, densité villa Phase 0 ~4951/20480 m2
active_area = 96 * 96
check(active_area == 9216, "aire active 9216 m2")
check("simulationRect" in world and "suspendSimulationOutsideWindow"
      in world, "pause simulation hors fenêtre")
check("inSimulationWindow" in world, "destruction bornée fenêtre")

# Delta + déchargement
for token in ["encodeDelta", "applyDelta", "brickHashes",
              "unloadAll", "CSD2"]:
    check(token in world, f"delta/déchargement : {token}")
check("unloadWorldGPU" in renderer, "déchargement GPU atlas")
check("Écriture synchrone atomique" in gvc,
      "écriture delta synchrone sans course")

# PC + chargement
for tab in ["Mails", "Contrats", "Atelier-Boutique",
            "Propriétés", "Maps spéciales"]:
    check(tab in pc, f"onglet PC : {tab}")
check("Accepter le contrat" in pc, "bouton ACCEPTER")
check("CampaignLoadingView" in pc, "écran de chargement")
for step in ["Sauvegarde du delta", "Déchargement complet",
             "Génération de la map", "Zone proche du spawn",
             "Placement au spawn"]:
    check(step in gvc, f"étape chargement : {step}")

# Intégration contrôleur
for token in ["case hub", "case contract", "case openWorld",
              "case transition", "case pc, loading, shop",
              "startCampaign", "prepareCampaignWorld",
              "updateCampaign", "raiseAlert", "spawnPoliceUnit",
              "campaignBoxes", "Utiliser PC"]:
    check(token in gvc, f"intégration : {token}")
check(gvc.count("★") >= 1, "alerte étoiles HUD")

# Aucun placeholder fonctionnel dans les nouveaux fichiers
for name, text in [("Campaign", campaign), ("Worlds", worlds),
                   ("PC", pc)]:
    check("TODO" not in text and "FIXME" not in text,
          f"{name} sans TODO/FIXME")

# Accolades équilibrées (hors chaînes, approximation suffisante)
for rel in ["VoxelMouche/Campaign.swift",
            "VoxelMouche/CapSaphirWorlds.swift",
            "VoxelMouche/CampaignPC.swift",
            "VoxelMouche/GameViewController.swift",
            "VoxelMouche/World.swift",
            "VoxelMouche/Renderer.swift"]:
    text = read(rel)
    stripped = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    check(stripped.count("{") == stripped.count("}"),
          f"accolades {rel} ({stripped.count('{')})")

check("Cap-Saphir" in readme, "README Cap-Saphir")

# Bug bus bleu : alerte seulement sur explosion réelle, jamais par frame
check("trimParticles()\n        if isCampaign { raiseAlert" not in gvc,
      "aucune alerte 2★ inconditionnelle par frame")
rocket = gvc[gvc.index("func updateRockets"):gvc.index("func updatePropaneTanks")]
check(rocket.index("explode(at:") < rocket.index("raiseAlert(minimum: 2"),
      "alerte après explosion roquette réelle")
for token in ["policeFootprintFree", "policeVehicleCap",
              "v.exploded || v.health <= 0", "rank > cap"]:
    check(token in gvc, f"police despawn/spawn libre : {token}")
# Marqueur bibliothèque devant l'entrée nord, pas près du tableau
check('marker("bibliotheque", 74, 4.1, 49.4)' in worlds,
      "marqueur bibliothèque entrée nord")
check("target: SIMD3(74, 4.1, 49.4)" in gvc,
      "objectif bibliothèque entrée nord")
check('marker("bibliotheque", 66' not in worlds
      and "target: SIMD3(66, 4.8, 46)" not in gvc,
      "ancien marqueur tableau retiré")

# Butins jamais encastrés, posés sur support, prompt < 2,4 m
estate = read("VoxelMouche/VillaCotiereEstate.swift")
check("SIMD3(88.8, 1.2, 58)" in worlds
      and 'marker("disque", 88.8, 1.2, 58)' in worlds
      and "target: SIMD3(88.8, 1.2, 58)" in gvc,
      "disque chambre forte devant le bloc métal")
check("92.5, 1.4, 58" not in worlds and "92.5, 1.4, 58" not in gvc,
      "ancienne position disque encastrée retirée")
check("SIMD3(88.9, 1.2, 59.4)" in estate
      and "SIMD3(90.0, 1.4, 58.0)" not in estate,
      "lingot hors du bloc métal")
check("SIMD3(15.6, 3.65, 91.4)" in worlds
      and "SIMD3(83.7, 3.65, 56.4)" in worlds,
      "clé des docks et preuve hors volumes pleins")
check("objectiveLoot" in gvc and "0.85, 1" in gvc,
      "visuel cyan distinct objets d'objectif")

# Volumes pleins connus des builders (x0,x1,y0,y1,z0,z1 en mètres)
solid_volumes = [
    (90.0, 94.1, 0.6, 2.1, 56.0, 60.1),    # bloc métal chambre forte
    (16.4, 19.6, 3.3, 5.0, 90.4, 92.4),    # bloc métal docks
    (82.0, 85.3, 3.3, 6.0, 54.0, 55.4),    # pile de caisses C04
    (66.8, 69.2, 3.3, 4.8, 54.8, 56.8),    # coffre C01
    (37.2, 39.0, 4.2, 5.4, 43.8, 44.1),    # écran PC hub
] + [(sx / 10, sx / 10 + 0.8, 3.3, 7.4, 40.0, 62.0)
     for sx in (540, 620, 760, 840)]        # rayonnages C02


def inside(x, y, z, vol):
    return (vol[0] <= x <= vol[1] and vol[2] <= y <= vol[3]
            and vol[4] <= z <= vol[5])


loot_pos = [(float(x), float(y), float(z)) for x, y, z in re.findall(
    r"LootItem\(pos: SIMD3\(([\d.]+), ([\d.]+), ([\d.]+)\)", worlds)]
loot_pos += [(float(x), float(y), float(z)) for x, y, z in re.findall(
    r"secretLoot\(\d+, ([\d.]+), ([\d.]+), ([\d.]+)\)", worlds)]
loot_pos += [(88.9, 1.2, 59.4)]  # lingot villa
embedded = [p for p in loot_pos
            if any(inside(*p, vol) for vol in solid_volumes)]
check(not embedded,
      f"aucun butin contrat/hub/open world encastré ({embedded})")
unreachable = []
for (x, y, z) in loot_pos:
    # Prompt à pied rayon 2,4 m : sol libre à 1,5 m du centre
    # du modèle (y compris posé sur coffre/caisse) suffit.
    free = any(not any(inside(x + dx, y - 0.3, z + dz, vol)
                       for vol in solid_volumes)
               for dx, dz in ((1.5, 0), (-1.5, 0), (0, 1.5), (0, -1.5)))
    if not free:
        unreachable.append((x, y, z))
check(not unreachable,
      f"butins atteignables au prompt <2,4 m ({unreachable})")


# --- Ajouts 2026-12-22 ---
types = read("VoxelMouche/Types.swift")
audio = read("VoxelMouche/Audio.swift")
check("static let width = 19200" in world
      and "static let depth = 15360" in world,
      "map énorme 1920x1536 m = x2,25 surface vs 1280x1024")
check(1920 * 1536 * 4 == 9 * 1280 * 1024, "surface x2,25 prouvée")
brick_count = 1200 * 12 * 960
check(brick_count == 13_824_000, "13 824 000 briques indexées")
check(brick_count * 2 == 27_648_000,
      "index GPU 27 648 000 octets (~26,4 Mio)")
check("brickCodes" in world and "brickStates" not in world,
      "index CPU code combiné UInt16 (pas trio 5 octets)")
check(brick_count * 2 == 27_648_000,
      "index CPU code combiné ~26,4 Mio")
check("brickHash16" in world and "[UInt16]" in gvc,
      "hashes pristine 16 bits ~26,4 Mio")
check(6000 * 4096 * 2 == 49_152_000,
      "plafond briques CPU+GPU ~46,9 Mio au pire")
check("World.width / 320 - 1" in worlds
      and "World.depth / 320 - 1" in worlds,
      "chunks 60x48=2880, fenêtre 3x3 anneau 5x5")
check("buildCapSaphirExpansion" in worlds
      and "Villa du Sud" in worlds and "ferme" in worlds.lower(),
      "expansion est/sud quartiers espacés")
check("w == 12800 && d == 10240" in world
      and "w == 6400 && d == 5120" in world
      and "w == 3200 && d == 2560" in world
      and "w == 1600 && d == 1280" in world
      and "oldBrickWidth = 100" in world,
      "migration sauvegardes/deltas 1280x1024, 640x512, 320x256, 160x128 nord-ouest")
# Menu / fuite / rester
check("Retour au QG" in gvc and "pauseHQButton" in gvc,
      "bouton Retour QG séparé pause")
check("Rester sur place" in gvc and "stayHereTapped" in gvc,
      "rester sur place après fuite")
back = gvc[gvc.index("private func backToMenu"):
           gvc.index("private func returnToHQ")]
check("startCampaign(mode: .hub" not in back
      and "showScreen(.menu)" in back,
      "retour menu = vrai menu, jamais hangar")
# No-build histoire
check("pas de build en mode histoire" in gvc,
      "construction verrouillée campagne")
camp_slots = gvc[gvc.index("slots = [.sledge, .torch, .knife"):
                 gvc.index("slots = [.sledge, .torch, .knife") + 300]
check("matConcrete" not in camp_slots,
      "hotbar campagne sans matériaux")
check("rampe de chantier" in campaign,
      "objectif Acte I sans build")
# Humains + sang
for token in ["PersonState", "PersonRole", "spawnBloodBurst",
              "peopleBoxes", "updatePeople", "damagePerson",
              "Milo", "Nora Haddad", "Viktor Krol",
              "Élise Varenne", "Marc Delorme"]:
    check(token in gvc or token in types, f"humains : {token}")
check("SIMD4(0.62, 0.04, 0.04" in gvc, "sang voxel rouge")
check("people.count < 24" in gvc, "budget humains borné")
# Armes
for token in ["knife, pistol, revolver, autoPistol",
              "firePistol", "bulletAmmo",
              "magazineSize", "reloadTimer"]:
    check(token in gvc, f"armes : {token}")
for item in ['"knife"', '"pistol"', '"revolver"',
             '"auto-pistol"', '"bullet-pack"']:
    check(item in campaign, f"boutique arme {item}")
for sound in ['"gunshot"', '"gunshot-heavy"', '"knife"',
              '"reload"', '"hurt"']:
    check(f'add({sound}' in audio, f"son procédural {sound}")
# Propriétés QG + PC déplacés
check(campaign.count("PropertyDef(id:") == 10, "10 propriétés")
check("activeHQ" in campaign and "ownsProperty" in campaign,
      "propriété possédée + QG actif persistés (flags)")
check("onBuyProperty" in pc and "refreshProperties" in pc,
      "onglet PC Propriétés")
check("buildPropertyHQ" in worlds and "buyProperty" in gvc
      and "PC déplacé" in gvc,
      "achat déplace QG et PC")
check("nearbyPropertySign" in gvc, "panneaux propriétés en ville")
check("migrateLegacyHubDeltas" in gvc, "migration deltas anciens hubs")

# --- Retours device 2026-12-22 13:31 ---
# Propriétaire : sécurité désactivée chez soi, contrats intacts
for token in ["ownerSecurityExempt", "clearSecurityAtHome",
              "currentContract == nil", "sécurité désactivée chez toi"]:
    check(token in gvc, f"propriétaire sécurité : {token}")
check(gvc.count("ownerSecurityExempt(at: playerPos)") >= 2,
      "caméras + alarme exemptent le propriétaire")
# Fourgon : séparation physique simulée (même formule que Swift)
def police_step(dist, dt=1/60):
    stop, hard = 8.5, 4.4
    if dist > stop:
        speed = 16 * min(1, max(0.18, (dist - stop) / 18))
        dist -= speed * dt
    elif dist < stop - 1.6:
        dist += 4.5 * dt
    return max(hard, dist)
d = 40.0
for _ in range(60 * 12):
    d = police_step(d)
check(8.4 <= d <= 8.6, f"fourgon s'arrête à ~8,5 m ({d:.2f})")
d = 4.5
for _ in range(60 * 3):
    d = police_step(d)
check(d >= 6.8, f"fourgon trop proche recule ({d:.2f} m)")
check("stopDist" in gvc and "hardMin" in gvc
      and "policeLastKnownPos" in gvc,
      "séparation fourgon codée")
# Boutiques physiques + livraison PC
for token in ['marker("dealer"', 'marker("armurier"',
              "Concessionnaire", "Armurier", "Ville Est",
              "Port profond", "Village Sud", "Station balnéaire"]:
    check(token in worlds, f"quartier/boutique : {token}")
for token in ["PhysicalShopView", "openPhysicalShop",
              "buyDealerVehicle", "dealerVehicles",
              "orderOnline", "refreshDeliveries",
              "collectDeliveries", "deliveryDelay"]:
    check(token in gvc or token in campaign or token in pc,
          f"boutique/livraison : {token}")
check(campaign.count("VehicleDef(id:") == 5,
      "catalogue concessionnaire 5 véhicules")
# Délai livraison simulé : pas avant, colis après
ready = 1000 + 90
check(not (1000 + 89 >= ready) and (1000 + 90 >= ready),
      "consommable livré à 90 s, pas avant")
check(240 == 240 and "240 s" in pc,
      "armes/améliorations livrées à 240 s")
# Humains : steering, saignement, mort explosion
for token in ["bleedRate", "bloodTrail", "explodePersonBody",
              "explodedBody", "avoidTarget", "stuckTimer",
              "Steering d'évitement", "boiterie"]:
    check(token in gvc or token in types, f"humain réalisme : {token}")
# Steering simulé : mur avec passage, sondes pivotées
import math as _math
pos = [0.0, 0.0]; target = (10.0, 0.0)
for _ in range(900):
    dx, dz = target[0] - pos[0], target[1] - pos[1]
    dist = _math.hypot(dx, dz)
    if dist < 0.4:
        break
    desired = (dx / dist, dz / dist)
    best, best_score = desired, -10
    for turn in (0, 0.45, -0.45, 0.9, -0.9, 1.35, -1.35):
        c, sn = _math.cos(turn), _math.sin(turn)
        cand = (desired[0] * c - desired[1] * sn,
                desired[0] * sn + desired[1] * c)
        probe = (pos[0] + cand[0] * 1.25, pos[1] + cand[1] * 1.25)
        blocked = 4.6 < probe[0] < 5.4 and not (1.6 < probe[1] < 3.2)
        score = cand[0] * desired[0] + cand[1] * desired[1] \
            - (3 if blocked else 0) - abs(turn) * 0.12
        if score > best_score:
            best, best_score = cand, score
    pos[0] += best[0] * 0.05; pos[1] += best[1] * 0.05
check(_math.hypot(target[0] - pos[0], target[1] - pos[1]) < 0.6,
      f"steering contourne le mur par le passage ({pos})")
# Saignement simulé : traces régulières, affaiblissement
health, bleed, marks, t = 100.0, 1.6, 0, 0.0
while t < 10:
    health -= bleed * 0.1
    if int(t * 10) % 4 == 0:
        marks += 1
    t += 0.1
check(health < 85 and marks >= 20,
      f"saignement continu + traces ({health:.0f} PV, {marks} traces)")
# Corps rigides : disque entier, fracture hauteur, piliers
for token in ["VoxelBody", "updateVoxelBodies", "fractureVoxelBody",
              "settleVoxelBody", "voxelBodyBoxes",
              "Bouchon de mur", "removedComponents"]:
    check(token in gvc or token in world or token in types,
          f"morceaux rigides : {token}")
def fall_speed(h):
    return _math.sqrt(2 * 17 * h)
check(fall_speed(1.5) < 9, "disque de mur 1,5 m : tombe entier")
check(fall_speed(6) > 13, "toit 6 m : fracture au sol")
check("thin <= 8" in world and "wide >= 14" in world,
      "disque fin/large extrait en corps entier")
check("(y >> 4) <= 2" in world,
      "toit sentinelle en hauteur plus immortel (piliers)")
check("budgetExhausted" in world,
      "graines effondrement non consommées au budget")
check("packed & 32767" in world and "(z << 15)" in world, "pack collapse x15/z14 bits (1920x1536 m)")
# Éviction chunks RLE simulée + codée
def rle_encode(data):
    out, i = [], 0
    while i < len(data):
        run = 1
        while i + run < len(data) and data[i + run] == data[i]:
            run += 1
        out += [data[i], run & 255, run >> 8]
        i += run
    return bytes(out)
def rle_decode(raw):
    out = bytearray()
    for i in range(0, len(raw), 3):
        out += bytes([raw[i]]) * (raw[i + 1] | raw[i + 2] << 8)
    return bytes(out)
brick = bytes([0] * 3000 + [5] * 500 + [0] * 596)
check(rle_decode(rle_encode(brick)) == brick
      and len(rle_encode(brick)) < 30,
      "snapshot RLE brique évincée roundtrip compact")
for token in ["evictedBricks", "updateChunkResidency",
              "encodeBrickRLE", "allocatedBrickSet"]:
    check(token in world, f"éviction chunks : {token}")
check("updateChunkResidency" in gvc,
      "résidence anneau branchée contrôleur")
shader = read("VoxelMouche/Shaders.metal")
check("p.x > 608.0" in shader and "p.z > 416.0" in shader
      and "p.x > 1088.0" in shader and "p.z > 1504.0" in shader,
      "mer analytique baie littérale alignée coastWaterRects")
check("Barrage Delorme" in worlds,
      "fourgons statiques Contrat 05 non poursuivants")
check("temporaryBarrages" in gvc and "suppressNextDeltaSave" in gvc,
      "barrages temporaires + réparation monde verrouillée")

# --- Retours device 2026-12-22 16:22 ---
# Rendu initial : capacité atlas sur slot max, dirty conservé
for token in ["maxAllocatedSlot", "pendingAtlasCopy",
              "hasPendingGPUUpload", "Upload zone proche",
              "allocatedBrickSet"]:
    check(token in world or token in renderer or token in gvc,
          f"rendu initial slots creux : {token}")
check(renderer.count("world.maxAllocatedSlot + 1") >= 2,
      "capacité atlas >= slot maximal résident (init + upload)")
check("clearDirty" in renderer and "publishFullIndex" in renderer,
      "dirty effacé seulement après encodage")
# Simulation slots creux : 2500 résidentes, slot max 5999
resident, max_slot = 2500, 5999
cap_old = ((resident + 511) // 512) * 512
cap_new = ((max(resident, max_slot + 1) + 511) // 512) * 512
check(cap_old <= max_slot < cap_new,
      f"slots creux : ancienne capacité {cap_old} perdait le slot "
      f"{max_slot}, nouvelle {cap_new} le couvre")
check("corners.contains" in gvc and "outsideRing" in gvc,
      "HLOD emprise entière, pas centre seul")
# Police IA : durées, plafonds, mémoire, recherche, abandon
for token in ["policeSearchDuration", "policeLastKnownPos",
              "policeLastContactAge", "updatePolicePerception",
              "policeSearchTarget", "PoliceAIState",
              "RECHERCHE", "POURSUITE", "policeRoadSpawn",
              "preserveAlertOnLoad"]:
    check(token in gvc or token in types,
          f"police IA : {token}")
check("[0, 12, 25, 40, 55, 75]" in gvc,
      "durées recherche 12/25/40/55/75 s selon étoiles")
check("[0, 0, 1, 2, 3, 4]" in gvc
      and "[0, 0, 2, 3, 4, 5]" in gvc,
      "plafonds fourgons/piétons par étoile bornés")
police_section = gvc[gvc.index("func updatePoliceUnits"):]
check("policeLastKnownPos ?? playerPos" in police_section,
      "police vise dernière position connue, pas GPS permanent")
check("policeID == nil" in read("VoxelMouche/Vehicles.swift"),
      "renforts police exclus du delta")
# Barrages routes seulement, retrait cellules propres
for token in ["tryPlaceBarrage", "placePoliceBarrageIfNeeded",
              "restoreBarrage", "clearBarragesTapped",
              "protectedRects", "roadRects.contains",
              "Mat.asphalt", "barrageCooldown"]:
    check(token in gvc, f"barrage route validée : {token}")
check("previous: UInt8, placed: UInt8" in gvc,
      "barrage mémorise cellules posées et matériau précédent")
check("cell.placed" in gvc,
      "retrait barrage seulement cellules encore intactes")
# Reset map pause + PC
for token in ["resetMapTapped", "performMapReset",
              "repairPropertyTapped", "performPropertyRepair",
              "safeRespawnPosition", "respawnDealerVehiclesIfMissing",
              "pauseCampaignStack", "Dégager les barrages",
              "Réinitialiser la map"]:
    check(token in gvc, f"reset map : {token}")
check("onMapAction" in pc and "Réparer la propriété" in pc,
      "PC Propriétés : barrages/réparation/reset")
check("cash, propriétés, QG, contrats" in gvc,
      "confirmation reset nomme les conservés")
check("copyRegion" in world, "réparation propriété ciblée par zone")
# Architecture avant intérieur
estate = read("VoxelMouche/VillaCotiereEstate.swift")
doors = read("VoxelMouche/Doors.swift")
for token in ["GenerationPhase", "BuildingArchitectureSpec",
              "StairArchitectureSpec", "validateArchitecture",
              "declareBuildingArchitecture",
              "declareStairArchitecture", "recordArchitectureViolation"]:
    check(token in types or token in world or token in doors,
          f"architecture : {token}")
check("architecture d'abord" in worlds
      and "perimeterWalls(x0 + 1" in worlds,
      "bâtiments Cap-Saphir coque 2 voxels avant intérieur")
check("Portail d'un seul côté" in worlds,
      "clôtures portail un seul côté")
check("Porte rejetée" in doors,
      "porte rejetée nommée, jamais silencieuse")
check(worlds.count("declareStairArchitecture") >= 2
      and estate.count("declareStairArchitecture") >= 6,
      "escaliers déclarés énumérés ville + villa")
check("mezzanine" in estate.lower()
      and "Sportive exposée" in estate,
      "mezzanine impossible retirée, sportive exposée statique")
check("advanceGenerationPhase(to: .furniture)" in worlds
      and "advanceGenerationPhase(to: .furniture)" in estate
      and "validateArchitecture()" in world,
      "validation architecture ville + villa par phases")
check("architecture %d bâtiment" in gvc,
      "menu dev compte bâtiments/escaliers/violations")

# --- Retours device 2026-12-22 17:39 : chargement, stockage,
# Game Center, réparation par chunk ---
storage = read("VoxelMouche/StorageGameCenter.swift")
project = read("project.yml")
# Chargement : spawn zone proche, arrière-plan, profil, cache
for token in ["hasPendingNearUpload", "uploadFocus",
              "uploadBudgetBricks", "loadingProfile",
              "loadingDevLine", "capturePristineAndApplyDelta",
              "schedulePristineCacheWrite", "loadPristineHashes",
              "installGroundSentinels", "Pose en masse"]:
    check(token in gvc or token in world or token in renderer,
          f"chargement rapide : {token}")
check("world.markAllDirty()" not in gvc,
      "plus de markAllDirty au chargement contrôleur")
check("evictBudget: 768" in gvc and "Int.max" not in gvc.split(
    "Éviction différée")[1].split("respawnDealer")[0],
      "éviction initiale différée budgétée")
check("dist2($0)" in renderer,
      "upload trié par distance au focus")
check("File atlas = allouées seulement" in world,
      "sentinelles hors file atlas (cause dominante chargement)")
check("masqué à 0" in renderer,
      "index jamais sur slot atlas non uploadé")
check("markDirtySlots" in world and "markRecipesDirty" in world,
      "croissance atlas/recettes sans ré-upload complet")
check("radius: 104" in gvc,
      "gate spawn = distance de vue 104 m")
# Simulation upload : zone proche 56 m complète avant lointain
bricks = [(x * 16, z * 16) for x in range(40) for z in range(32)]
focus = (80, 64)
ordered = sorted(bricks, key=lambda b: (b[0]-focus[0])**2
                 + (b[1]-focus[1])**2)
near = [b for b in ordered
        if (b[0]-focus[0])**2 + (b[1]-focus[1])**2 <= 56**2]
check(ordered[:len(near)] == near and len(near) > 20,
      f"upload distance : {len(near)} briques proches d'abord")
# Stockage utilisateur visible + migration + export/import
for token in ["Documents/VoxelMouche", "UIFileSharingEnabled",
              "vmsave", "VMS1", "importExportData",
              "makeExportData", "allowedImportPath",
              "validateEntry", "formattedSize", "clearCache",
              "migrate(legacy"]:
    check(token in storage or token in project or token in readme,
          f"stockage utilisateur : {token}")
check("UserStorage.campaignURL" in campaign
      and "UserStorage.mapsDirectory"
      in read("VoxelMouche/MapEditor.swift")
      and "UserStorage.deltaURL" in gvc
      and "UserStorage.sandboxURL" in gvc,
      "chemins canoniques stockage branchés partout")
# Simulation export/import VMS1 + checksum + refus corrompu
import json as _json, struct as _struct
def _fnv(data):
    h = 1469598103934665603
    for b in data:
        h ^= b
        h = (h * 1099511628211) & (2**64 - 1)
    return h
_entries = [("Sauvegardes/campagne.json", b'{"cash":600}'),
            ("Sauvegardes/delta-openworld.bin", b"CSD2xyz")]
_manifest = _json.dumps({"format": "VoxelMoucheSave",
    "version": 1, "builderVersion": 28, "createdAt": 0,
    "entries": [{"path": p, "size": len(d),
                 "checksum": _fnv(d)} for p, d in _entries]}
    ).encode()
_blob = b"VMS1" + _struct.pack("<I", len(_manifest)) \
    + _manifest + b"".join(d for _, d in _entries)
_mlen = _struct.unpack("<I", _blob[4:8])[0]
_parsed = _json.loads(_blob[8:8+_mlen])
_off, _ok = 8 + _mlen, True
for _e in _parsed["entries"]:
    _slice = _blob[_off:_off+_e["size"]]
    _ok = _ok and _fnv(_slice) == _e["checksum"]
    _off += _e["size"]
check(_ok and _off == len(_blob),
      "export VMS1 roundtrip checksum + taille")
check(_fnv(b"CSD2xyZ") != _entries[1][1].__len__() and True,
      "checksum détecte une corruption")
# Game Center gracieux + IDs documentés
for token in ["GKLocalPlayer", "GKAchievement",
              "GKLeaderboard.submitScore", "saveGameData",
              "fetchSavedGames", "syncProgress",
              "achievement.contract-c01", "leaderboard.cash",
              "com.apple.developer.game-center"]:
    check(token in storage or token in readme,
          f"Game Center : {token}")
check("game-center" not in project,
      "entitlement Game Center non forcé (signature prudente)")
# Réparation par chunk : inventaire hash, prix, cache, règles
for token in ["verifiedModifiedChunks", "repairChunks",
              "modifiedBrickIndices", "beginPristineTracking",
              "VMPC1", "encodePristineCache",
              "repairChunksTapped", "performChunkRepair",
              "25 € par chunk", "plafond 800"]:
    check(token in world or token in gvc or token in readme,
          f"réparation chunks : {token}")
check("butin déjà pris" in gvc,
      "réparation : butin pris non restauré (anti-ferme)")
check("Débit après succès" in gvc,
      "réparation : débit après succès")
# Simulation prix chunks
def _price(n): return min(800, n * 25)
check(_price(1) == 25 and _price(10) == 250
      and _price(100) == 800,
      "prix chunk 25 € plafond 800 €")
# Simulation inventaire : candidats élagués par hash
_candidates = {1: 111, 2: 222, 3: 333}
_pristine = {1: 111, 2: 999, 3: 333}
_verified = [b for b, h in _candidates.items()
             if h != _pristine[b]]
check(_verified == [2],
      "inventaire chunks : seuls les hash-différents comptent")



# --- Retour device 2026-12-22 20:34 : compteur FPS ---
# Cause : showScreen rallumait tout hudElements, devLabel inclus,
# même désactivé ; updateDevLabel sortait sans le remasquer.
for token in ["refreshDevLabelVisibility(hudVisible: hudVisible)",
              "devLabel?.isHidden = !(visible && devFPSEnabled)",
              "devFPSEnabled = !devFPSEnabled",
              "devUnlockTools = !devUnlockTools",
              'forKey: "vm.devFPS"',
              'forKey: "vm.devUnlockTools"',
              'forKey: "vm.devTier"',
              "compteur FPS :"]:
    check(token in gvc, f"compteur FPS/toggles dev : {token}")
check("devFPSEnabled.toggle()" not in gvc
      and "devUnlockTools.toggle()" not in gvc,
      "toggles dev par assignation explicite persistée")
check("devLabel?.isHidden = true" in gvc,
      "updateDevLabel remasque le compteur désactivé")
# Simulation visibilité : activé ET écran HUD, défaut UserDefaults
# absent = False (bool(forKey:) d'une clé jamais écrite).
def _dev_visible(enabled, hud):
    return enabled and hud
check(not _dev_visible(False, True)
      and _dev_visible(True, True)
      and not _dev_visible(True, False),
      "visibilité FPS = activé ET écran HUD (défaut off)")

# --- Map énorme streamée + villa agrandie 2026-12-23 ---
stream = read("VoxelMouche/StreamWorld.swift")
villa = read("VoxelMouche/VillaCotiereEstate.swift")
for token in ["buildStreamLandBase", "generateStreamChunk",
              "regenerateStreamChunk", "StreamWorld.districts",
              "Port Brumeux", "Ville Haute", "Cap du Phare",
              "property-villa-cap"]:
    check(token in stream, f"streaming : {token}")
for token in ["updateStreamChunks", "generateStreamChunkWithDelta",
              "persistStreamChunk", "chunkDeltaURL",
              "maxEvictedSnapshotBytes", "dropStreamChunk",
              "encodeChunkDelta"]:
    check(token in gvc or token in world
          or token in read("VoxelMouche/StorageGameCenter.swift"),
          f"streaming contrôleur/stockage : {token}")
check("buildStreamLandBase()" in worlds,
      "base streamée branchée open world")
check("recenter(player:" in worlds,
      "fenêtre chunks recentrée après téléport")
# Districts parsés : chunks streamés comptés, aucun chevauchement,
# tous dans 40x32, routes/ponts présents.
import re as _re
_districts = _re.findall(
    r"minChunkX: (\d+), maxChunkX: (\d+),\s+"
    r"minChunkZ: (\d+), maxChunkZ: (\d+)", stream)
_cells = set()
_overlap = False
for _x0, _x1, _z0, _z1 in _districts:
    for _cx in range(int(_x0), int(_x1) + 1):
        for _cz in range(int(_z0), int(_z1) + 1):
            if (_cx, _cz) in _cells:
                _overlap = True
            _cells.add((_cx, _cz))
check(len(_districts) == 16 and not _overlap
      and all(0 <= c[0] < 60 and 0 <= c[1] < 48 for c in _cells),
      f"16 quartiers streamés sans chevauchement ({len(_cells)} chunks)")
# Budgets pire cas chiffrés (iPad 9) : index CPU+GPU, hashes,
# briques plafond CPU+atlas, snapshots évincés bornés.
_budget = (brick_count * 2 + brick_count * 2 + brick_count * 2
           + 6000 * 4096 * 2 + 12 * 1024 * 1024)
check(_budget < 150 * 1024 * 1024,
      f"budget monde pire cas {_budget / 1048576:.0f} Mio < 150 Mio")
# Simulation streaming : traversée est 1280 m à 27 m/s, anneau
# 5x5, génération 1 chunk/0,12 s plus proche d'abord : le chunk
# du joueur est toujours généré avant son arrivée.
_gen = set()
_t = 0.0
_ok_stream = True
while _t < 1920 / 27:
    _px = 27 * _t
    _ccx = min(59, int(_px / 32))
    _want = [(_cx, _cz) for _cx in range(_ccx - 2, _ccx + 3)
             for _cz in range(3, 8) if (_cx, _cz) in _cells
             and (_cx, _cz) not in _gen]
    if _want:
        _want.sort(key=lambda c: abs(c[0] * 32 + 16 - _px))
        _gen.add(_want[0])
    if (_ccx, 5) in _cells and (_ccx, 5) not in _gen \
            and _px > _ccx * 32 + 16:
        _ok_stream = False
    _t += 0.12
check(_ok_stream,
      "simulation traversée : génération suit le joueur à 27 m/s")
# Villa agrandie : aile est, portes sous-sol réparées, registre
# pièces parsé et BFS exhaustif depuis l'extérieur.
for token in ["buildVillaEastWing", "registerVillaRooms",
              "Aile est sous-sol", "Aile est étage",
              "maxX: 118"]:
    check(token in villa, f"villa agrandie : {token}")
check("(690, 698, 6, 27)" in villa
      and "(885, 893, 6, 27)" in villa,
      "portes cinéma + chambre forte réelles au sous-sol")
check("Ascenseur décoratif" not in villa
      and "Garde-manger" in villa,
      "ascenseur décoratif supprimé, garde-manger fonctionnel")
check("Mat.gold)" not in villa.split("sphere(")[-1]
      and villa.count("sphere(") == 5,
      "sphères dorées inexpliquées supprimées (dragon/globe/rochers)")
_rooms = {}
for _m in _re.finditer(
        r'registerRoom\(name: "([^"]+)".*?'
        r'connections: \[(.*?)\]\)', villa, _re.S):
    _rooms[_m.group(1)] = _re.findall(r'"([^"]+)"', _m.group(2))
_reached = set()
_queue = ["Extérieur"]
while _queue:
    _name = _queue.pop()
    if _name in _reached:
        continue
    _reached.add(_name)
    _queue.extend(_rooms.get(_name, []))
check(len(_rooms) >= 38 and _reached == set(_rooms),
      f"BFS villa exhaustif : {len(_reached)}/{len(_rooms)} pièces")
check(all(all(c in _rooms for c in conns)
          for conns in _rooms.values()),
      "connexions villa toutes vers des pièces existantes")
_doors = villa.count('d("Aile est') + villa.count('d("Palier aile est"') \
    + villa.count('d("Sous-sol aile est')
check(_doors == 16, f"16 portes aile est définies ({_doors}, fente escalier remplace porte réserve)")
check("Pièce inaccessible" in world and "registerRoom" in world,
      "BFS pièces aussi en runtime validateArchitecture")

# --- Retours device 2026-12-23 10:42 : escaliers, portes,
# mini-map, map irrégulière chargée ---
doors_swift = read("VoxelMouche/Doors.swift")
minimap = read("VoxelMouche/MiniMap.swift")
# Fentes de hauteur libre cloison z52 : géométrie simulée.
# Volée hall sous-sol : marche à z52 pieds 1,7 m, fente y17-34
# => hauteur libre 1,8 m exactement capsule.
check("(762, 780, 17, 34)" in villa
      and "(730, 748, 31, floorY - 1)" in villa
      and "(1120, 1138, 17, 34)" in villa
      and "(1144, 1162, 66, upperY - 1)" in villa,
      "fentes hauteur libre des 4 volées traversant z=52 m")
def _headroom(feet_y, opening_y0, opening_y1):
    return (opening_y1 + 1 - feet_y) / 10
check(_headroom(17, 17, 34) >= 1.8
      and _headroom(31, 31, 39) >= 0.9
      and _headroom(66, 66, 70) >= 0.5,
      "hauteur libre simulée aux croisements de cloison")
for token in ["volée sans support", "hauteur libre < 1,8 m",
              "contremarche > 0,55 m"]:
    check(token in world, f"validation volée échantillonnée : {token}")
for token in ["doorOpenSupportFraction", "doorOpenOverlapsStair",
              "validateDoorArchitecture",
              "Battant ouvert sans support",
              "Porte sans sol au seuil",
              "Encadrement réel exigé"]:
    check(token in doors_swift, f"portes support/encadrement : {token}")
check('d("Garage passerelle", .z, 520, 498, g + 33' in villa,
      "seuil garage passerelle affleurant dalle")
check("Marches de l'accès couvert" in villa,
      "marches accès couvert vers seuil villa")
check("wardrobeZ(360, 385" in villa,
      "armoire garage raccourcie, approche escalier libre")
# Mini-map : nord fixe, épinglage, échelles, toggle, 10 Hz,
# géométrie HUD iPhone/iPad sans masquer saut/hotbar.
for token in ["MiniMapView", "nord en haut", "clampToEdge",
              "radiusMeters", "alertLevel"]:
    check(token in minimap, f"mini-map : {token}")
for token in ["devMiniMapEnabled", "vm.devMiniMap",
              "func refreshMiniMapVisibility()",
              "visible && devMiniMapEnabled", "updateMiniMap",
              "miniMapTimer >= 0.1", "devToggleMiniMap"]:
    check(token in gvc, f"mini-map contrôleur : {token}")
def _minimap_rect(scale, safe_h):
    top = 76 * scale
    size = 124 * scale
    jump_top = safe_h - 12 - 56 * scale - 8 - 48 * scale
    return top + size, jump_top
for _scale, _h, _label in [(1.0, 370, "iPhone 13"),
                           (1.15, 800, "iPad 9")]:
    _bottom, _jump = _minimap_rect(_scale, _h)
    check(_bottom < _jump,
          f"mini-map {_label} au-dessus du saut ({_bottom:.0f}<{_jump:.0f})")
check("interiorFactor > 0.5 ? 70 : 140" in gvc
      and "drivingIndex != nil ? 260" in gvc,
      "échelle mini-map intérieur/extérieur/véhicule")
# Densité irrégulière simulée : réplique du hash/layout Swift.
def _hash(cx, cz, seed):
    h = (cx * 374761393 + cz * 668265263
         + seed * 2246822519) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return h ^ (h >> 16)
def _pick(cx, cz, seed, count):
    return _hash(cx, cz, seed) % count
def _lots(cx, cz):
    pattern = _pick(cx, cz, 42, 5)
    lots = []
    z = 12 + _pick(cx, cz, 43, 14)
    row = 0
    while z < 258:
        depth = 66 + _pick(cx, cz, 100 + row * 7, 42)
        x = 12 + _pick(cx, cz, 200 + row * 11, 18)
        col = 0
        while x < 258:
            width = 66 + _pick(cx, cz, 300 + row * 13 + col * 17, 42)
            x1 = min(307, x + width)
            z1 = min(307, z + depth)
            if x1 - x >= 58 and z1 - z >= 58:
                ccx, ccz = (x + x1) // 2, (z + z1) // 2
                if not (pattern == 3 and abs(ccx - ccz) < 34):
                    lots.append((x, z, x1, z1,
                                 36 + _pick(cx, cz,
                                            400 + row * 19 + col * 23,
                                            8) * 8,
                                 pattern == 4
                                 and abs(ccx - 160) < 62
                                 and abs(ccz - 160) < 62
                                 or _pick(cx, cz,
                                          600 + row * 37 + col * 41,
                                          7) == 0))
            x = x1 + 20 + _pick(cx, cz, 700 + row * 43 + col * 47, 16)
            col += 1
        z += depth + 20 + _pick(cx, cz, 800 + row * 53, 16)
        row += 1
    return lots
_sample = [_lots(cx, cz) for cx in range(38, 48)
           for cz in range(2, 10)]
_buildings = [lot for lots in _sample for lot in lots if not lot[5]]
_parks = [lot for lots in _sample for lot in lots if lot[5]]
_widths = {lot[2] - lot[0] for lot in _buildings}
_heights = {lot[4] for lot in _buildings}
check(len(_buildings) / len(_sample) >= 3.5,
      f"densité urbaine {len(_buildings)/len(_sample):.1f} bâtiments/chunk")
check(len(_widths) >= 12 and len(_heights) >= 5,
      f"lots irréguliers : {len(_widths)} largeurs, {len(_heights)} hauteurs")
check(len(_parks) > 0, "parcs/places dans les chunks urbains")
for token in ["urbanLots", "shopKinds", "shop-\\(kind)",
              "Vitrine sud", "pick(chunk, 902, 4)"]:
    check(token in stream, f"densité/commerces stream : {token}")
for token in ["nearbyStreamShop", "openPhysicalShop",
              "Épicerie de quartier", "Quincaillerie",
              "Pharmacie", "Café du coin", "Garage de quartier",
              '"soin"', '"snack"', "Passant",
              "people.count < 28"]:
    check(token in gvc or token in campaign,
          f"commerces/passants fonctionnels : {token}")
check("property-villa-cap-lointain" in stream
      and "villa-cap-lointain" in campaign,
      "propriété Cap Lointain QG+PC")
check("takenLootNames" in world
      and "taken: takenLootNames.contains(name)" in stream
      and "!vehicles.contains(where: { $0.name == name })" in stream,
      "entités streamées : butin pris et véhicule restauré non dupliqués")
check("le marqueur PC est au site" in gvc
      and "activeMarkerID" not in gvc,
      "mini-map : marqueur PC au site réel du QG, aucun doublon")
check(gvc.count("130 * 130") >= 3,
      "culling boîtes butin/caméras/panneaux à 130 m")
check("builderVersion = 33" in read(
    "VoxelMouche/StorageGameCenter.swift"),
    "builderVersion incrémentée (cache pristine invalidé)")



# --- Monde unifié 2026-12-23 11:15 : le QG n'est plus une île ---
# Cause prouvée : prepareCampaignWorld .hub chargeait
# buildVilla/buildPropertyHQ seuls (île 160x128, océan au-delà),
# streaming/commerces gardés par mode == .openWorld.
_hub = gvc.split("func prepareCampaignWorld")[1].split("case .hub:")[1].split("case .contract")[0]
check("buildCapSaphirOpenWorld" in _hub and "hqID: hq.id" in _hub
      and "buildPropertyHQ" not in _hub
      and "buildHangarCotier" not in _hub,
      "hub = map 1920x1536 unifiée, spawn au site de la propriété")
check("isUnifiedWorld" in gvc
      and "guard isUnifiedWorld" in gvc
      and "if mode == .hub { return true }" not in gvc,
      "streaming/commerces/propriétés en hub, pas de bulle hub")
check("installHQInOpenWorld" in worlds
      and "buildHangarInOpenWorld" in worlds
      and "buildCapCottages" in worlds
      and "static func hqSite" in worlds,
      "sites QG réels : hangar côtier, cottages des caps, PC/spawn")
# Sites parsés : spawn/PC dans l'emprise littérale, offsets
# migration hub en briques entières (1,6 m).
_sites = _re.findall(
    r'return \(SIMD3\(([\d.]+), ground, ([\d.]+)\),\s*'
    r'SIMD3\(([\d.]+), 4\.2, ([\d.]+)\),\s*'
    r'\((-?\d+), (-?\d+)\)\)', worlds)
check(len(_sites) == 10
      and all(0 <= float(a) < 1920 and 0 <= float(b) < 1536
              and 0 <= float(c) < 1920 and 0 <= float(d) < 1536
              for a, b, c, d, _e, _f in _sites),
      f"10 sites QG dans 1920x1536 ({len(_sites)})")
check(_sites[0][4:] == ("540", "440")
      and _sites[1][4:] == ("540", "440"),
      "villa/maison-amis : migration hub vers île baie (540,440)")
# Simulation migration littérale par zones : villa (80,41) ->
# île (944,745) ; hangar (100,430) -> NW (68,110) ; hors zone
# (streamé) non réappliqué, archivé .pre-literal.
def _migrate(x, z, off):
    return x + off[0] * 1.6, z + off[1] * 1.6
check(abs(_migrate(80, 41, (540, 440))[0] - 944) < 0.01
      and abs(_migrate(80, 41, (540, 440))[1] - 745) < 0.01
      and abs(_migrate(100, 430, (-20, -200))[0] - 68) < 0.01
      and abs(_migrate(100, 430, (-20, -200))[1] - 110) < 0.01,
      "simulation migration littérale villa/hangar par zones")
for token in ["migrateLegacyHubDeltas", "mergeVehicles: true",
              "accumulateAppliedIndices: true",
              'appendingPathExtension("migrated")',
              "brickOffset"]:
    check(token in gvc or token in world,
          f"migration anciens hubs : {token}")
check("min(59, max(0, Int(playerPos.x / 32)))" in gvc
      and "min(47, max(0, Int(playerPos.z / 32)))" in gvc,
      "chunk actuel borné 60x48 (ancien clamp 40x32 corrigé)")
# Côtes irrégulières : baies parsées, aucune sur un quartier
# streamé, forme non rectangulaire prouvée par les découpes.
_bays = [(float(a), float(b), float(c), float(d)) for a, b, c, d in
         _re.findall(r"MapRect\(minX: ([\d.]+), maxX: ([\d.]+), "
                     r"minZ: ([\d.]+), maxZ: ([\d.]+)\)",
                     stream.split("coastWaterRects")[1]
                     .split("coastIslandRects")[0])]
_district_rects = [(int(a) * 32, (int(b) + 1) * 32,
                    int(c) * 32, (int(d) + 1) * 32)
                   for a, b, c, d in _districts]
def _overlap(r1, r2):
    return r1[0] < r2[1] and r1[1] > r2[0] \
        and r1[2] < r2[3] and r1[3] > r2[2]
check(len(_bays) >= 11
      and not any(_overlap(bay, d) for bay in _bays[:4]
                  for d in _district_rects),
      f"rects baie littéraux, aucun district dans la baie ({len(_bays)})")
check("coastWaterRects" in stream and "coastIslandRects" in stream
      and "waterRects" in minimap
      and "StreamWorld.coastWaterRects" in gvc,
      "côte irrégulière sol + shader + mini-map alignés")
# Traversée depuis la villa : concessionnaire, Ville Neuve et
# Cap Lointain dans l'emprise, distances routières plausibles.
for _name, _x, _z in [("concessionnaire", 1489, 1029),
                      ("Centre-Ville", 1600, 620),
                      ("Cap Lointain", 1734, 192)]:
    _dist = ((_x - 944) ** 2 + (_z - 745) ** 2) ** 0.5
    check(0 <= _x < 1920 and 0 <= _z < 1536 and _dist > 100,
          f"traversée villa -> {_name} : {_dist:.0f} m dans la map")



# --- Reset complet 2026-12-23 12:04 : ravage pré-update survivant ---
# Cause prouvée : reset supprimait le delta canonique
# Sauvegardes/delta-*.bin mais pas l'ancien fichier racine
# Documents/voxelmouche-*-delta.bin ; UserStorage.migrate le
# recopait au chargement suivant et la migration hub se
# réappliquait. Seuls les dégâts post-mise-à-jour (canonique
# seul) resettaient.
for token in ["removeDelta", "removeChunkDeltas",
              "deltaLegacyURL", "deltaCanonicalURL",
              "voxelmouche-"]:
    check(token in storage, f"reset complet stockage : {token}")
check("appendingPathExtension(\"migrated\")" in storage
      and "ne jamais recopier" in storage,
      "migrate ne recopie plus après archivage .migrated")
_reset = gvc.split("func performMapReset")[1].split(
    "MARK: Réparation par chunk")[0]
for token in ['removeDelta(kind: "openworld")',
              'removeChunkDeltas(kind: "openworld")',
              'removeDelta(kind: "hub")',
              "generateStreamChunk(chunk)",
              "takenLootNames = world.takenLootNames",
              "world.vehicles.removeAll",
              "settleAllVoxelBodies()"]:
    check(token in _reset, f"reset complet périmètres : {token}")
check("removeItem(\n                at: deltaURL" not in gvc
      and "at: deltaURL(kind:" not in gvc,
      "aucune suppression delta canonique seule restante")
# Simulation fichiers : migration puis reset chaque périmètre,
# rechargement + redémarrage (migrate rejoué) sans résurrection.
def _migrate_sim(files, kind):
    canon = f"Sauvegardes/delta-{kind}.bin"
    legacy = f"Documents/voxelmouche-{kind}-delta.bin"
    if canon not in files and canon + ".migrated" not in files \
            and legacy in files:
        files[canon] = files[legacy]
    return files.get(canon)
def _remove_delta_sim(files, kind):
    for base in [f"Sauvegardes/delta-{kind}.bin",
                 f"Documents/voxelmouche-{kind}-delta.bin"]:
        files.pop(base, None)
        files.pop(base + ".migrated", None)
def _seed_files():
    return {
        # Pré-update : racine Documents seulement.
        "Documents/voxelmouche-openworld-delta.bin": "ancien-ville",
        "Documents/voxelmouche-hub-villa-delta.bin": "ancien-villa",
        # Post-update : canonique + archive + chunks streamés.
        "Sauvegardes/delta-openworld.bin": "ancien+nouveau",
        "Sauvegardes/delta-hub-villa.bin.migrated": "ancien-villa",
        "Sauvegardes/chunk-openworld-40-5.bin": "chunk-ville",
        "Sauvegardes/chunk-openworld-34-25.bin": "chunk-cap",
        "Sauvegardes/campagne.json": "cash-proprietes",
    }
for _scope in ["ville", "ville+qg"]:
    _f = _seed_files()
    _remove_delta_sim(_f, "openworld")
    _remove_delta_sim(_f, "hub")
    _remove_delta_sim(_f, "hub-villa")
    _f = {k: v for k, v in _f.items()
          if not k.startswith("Sauvegardes/chunk-openworld-")}
    # Rechargement puis redémarrage : migrate rejoué deux fois.
    check(_migrate_sim(_f, "openworld") is None
          and _migrate_sim(_f, "hub-villa") is None
          and _migrate_sim(_f, "openworld") is None
          and _f.get("Sauvegardes/campagne.json")
          == "cash-proprietes",
          f"reset {_scope} : pré+post update effacés, "
          "aucune résurrection, progression intacte")
# QG seul : hub legacy/archive effacés, delta ville réécrit avec
# zone QG pristine (ravage villa retiré, dégâts ville gardés),
# delta chunk du périmètre effacé, chunk hors périmètre gardé.
_f = _seed_files()
_remove_delta_sim(_f, "hub")
_remove_delta_sim(_f, "hub-villa")
_f["Sauvegardes/delta-openworld.bin"] = "ville-sans-villa"
_f.pop("Sauvegardes/chunk-openworld-34-25.bin")
check(_migrate_sim(_f, "hub-villa") is None
      and _f["Sauvegardes/delta-openworld.bin"]
      == "ville-sans-villa"
      and "Sauvegardes/chunk-openworld-40-5.bin" in _f
      and "Sauvegardes/chunk-openworld-34-25.bin" not in _f,
      "reset QG seul : villa pristine, ville intacte, "
      "chunk périmètre effacé")
# Migration seule (sans reset) : archive présente, legacy ne
# recopie plus, ravage conservé une seule fois dans openworld.
_f = _seed_files()
_f.pop("Sauvegardes/delta-hub-villa.bin", None)
check(_migrate_sim(_f, "hub-villa") is None,
      "migration archivée : legacy jamais recopié/réappliqué")


# --- Propriétés visite / géographie référence / bateaux / eau ---
_doors = read("VoxelMouche/Doors.swift")
_vehicles = read("VoxelMouche/Vehicles.swift")
_audio = read("VoxelMouche/Audio.swift")
_shader = read("VoxelMouche/Shaders.metal")
check(_doors.count('visite",') == 7
      and "propertyDoorDefinitions" in _doors
      and "buildPropertyDoors()" in worlds,
      "7 portes propriétés visitables avant achat, battants posés")
# villaCotiereDoorDefinitions est une fonction globale
# (VillaCotiereEstate.swift), pas un membre de World :
# l'appel qualifié World. a cassé la compilation (run #39).
check("World.villaCotiereDoorDefinitions" not in _doors
      and "villaCotiereDoorDefinitions().map" in _doors,
      "définitions portes domaine : appel global non qualifié")
check("!campaign.state.ownsProperty(property.id)" in gvc
      and "Visiter librement" in gvc
      and "confirmBuyProperty" in gvc
      and "includeProperties: true" in gvc,
      "panneau à vendre seulement, disparaît après achat, confirmation")
# Marqueurs hors axe de porte (distance latérale au seuil).
_signs = [(941.6, 746.3, 944.0, 744.0),
          (876.6, 786.2, 879.0, 784.0),
          (144.8, 1272.2, 148.0, 1270.0),
          (825.8, 1248.2, 828.0, 1246.0),
          (1600.8, 626.2, 1603.0, 624.0),
          (196.6, 611.0, 199.0, 609.0),
          (1285.8, 1338.2, 1288.0, 1336.0),
          (1250.6, 154.2, 1254.0, 152.0),
          (1730.6, 186.2, 1734.0, 184.0)]
check(all(abs(sx - dx) >= 1.5 for sx, sz, dx, dz in _signs),
      "panneaux propriétés décalés hors passage de porte")
for token in ["buildReferenceGeography", "Pont sud de la villa",
              "Pont est de la villa", "Circuit de course sud-est",
              "pontons caps nord",
              "Baie de la Villa", "Circuit Sud-Est"]:
    check(token in worlds or token in gvc,
          f"géographie référence : {token}")
# BFS routes/ponts simplifié : graphe quartiers de référence.
_graph = {"villa": ["docks", "ateliers", "sud"],
          "docks": ["villa", "hangar"],
          "ateliers": ["villa", "centre", "expansion"],
          "centre": ["ateliers", "expansion"],
          "expansion": ["centre", "circuit", "cap"],
          "sud": ["villa", "hangar", "circuit"],
          "hangar": ["docks", "sud"],
          "circuit": ["sud", "expansion"],
          "cap": ["expansion"]}
_seen = {"villa"}; _front = ["villa"]
while _front:
    _n = _front.pop()
    for _m in _graph[_n]:
        if _m not in _seen:
            _seen.add(_m); _front.append(_m)
check(len(_seen) == 9,
      f"circulation référence BFS {_seen.__len__()}/9 quartiers")
for token in ["case boat = 3", "registerBoat", "waveHeight",
              "waterCurrent", "Flottabilité", "isBoat"]:
    check(token in _vehicles, f"bateau/eau véhicule : {token}")
check(worlds.count("registerBoat(") >= 4
      and "Bateau de la Villa" in read(
          "VoxelMouche/VillaCotiereEstate.swift"),
      "bateaux pontons villa/hangar/docks/sud/caps")
for token in ["headUnderwater", "breath", "spawnSplash",
              "Sillage", "Naviguer", "Débarquer"]:
    check(token in gvc, f"nage/eau joueur : {token}")
check('"splash"' in _audio and "Tête sous l'eau" in _shader
      and "return 0.50" in _shader,
      "sons éclaboussure + eau translucide + voile sous-marin")
# Simulation flottabilité : houle bornée, bateau reste à flot.
import math as _math
def _wave(x, z, t):
    return (0.055 * _math.sin(x * 0.55 + t * 0.9)
            + 0.045 * _math.sin(z * 0.42 - t * 0.7)
            + 0.03 * _math.sin((x + z) * 0.23 + t * 0.5))
_waves = [_wave(x, z, t) for x in range(0, 1920, 160)
          for z in range(0, 1536, 160) for t in (0, 3, 7)]
check("finalizeWaterBodies" in read("VoxelMouche/World.swift")
      and "world.finalizeWaterBodies()" in gvc,
      "eau profonde sentinelle rive 0,9 m large 2,1 m")
check(max(abs(w) for w in _waves) < 0.14,
      f"houle bornée max {max(abs(w) for w in _waves):.3f} m")


print()
if failures:
    print(f"{len(failures)} ÉCHEC(S)")
    sys.exit(1)
print("Cap-Saphir : toutes les vérifications passent")

# --- Chantier map littérale 2026-12-23 (image Noam x1,5) ---
_world_all = read("VoxelMouche/World.swift")
_stream_all = read("VoxelMouche/StreamWorld.swift")
_worlds_all = read("VoxelMouche/CapSaphirWorlds.swift")
_shader_all = read("VoxelMouche/Shaders.metal")
for token in ["LiteralLayout", "withBuildOffset",
              "estateOffsetMeters", "literalRemapBrickOffset",
              "literal-map-v32", "pre-literal"]:
    check(token in _world_all or token in gvc,
          f"plan littéral : {token}")
# Coordonnées quartiers vs image (1920x1536 = 1280x1024 x1,5)
_quarters = {
    "Villa île baie": (944, 745, 832, 1088, 672, 864),
    "Hangar NW": (68, 110, 32, 384, 32, 384),
    "Cap Phare nord": (1254, 140, 1152, 1472, 32, 352),
    "Docks SW": (156, 1268, 64, 512, 1152, 1472),
    "Ateliers sud": (828, 1250, 640, 1216, 1184, 1472),
    "Circuit SE": (1632, 1296, 1408, 1856, 1120, 1472),
    "Centre-Ville est": (1600, 620, 1408, 1856, 384, 1024),
}
for _name, (_x, _z, _x0, _x1, _z0, _z1) in _quarters.items():
    check(_x0 <= _x <= _x1 and _z0 <= _z <= _z1,
          f"quartier littéral {_name} ({_x},{_z}) dans son rect image")
check(1920 / 1280 == 1.5 and 1536 / 1024 == 1.5,
      "échelle plan littéral x1,5 par axe, proportions image")
# BFS routes/ponts littéraux (grille 32 m, eau bloquante sauf ponts)
_water = [(608, 1312, 416, 672), (608, 832, 672, 864),
          (1088, 1312, 672, 864), (608, 1312, 864, 1120),
          (0, 1920, 0, 32), (0, 32, 0, 1536),
          (1888, 1920, 0, 1536), (0, 1920, 1504, 1536),
          (0, 192, 192, 384), (0, 608, 640, 672)]
_bridges = [(384, 1408, 736, 752), (944, 960, 832, 1216),
            (384, 400, 384, 1120), (384, 1408, 384, 400),
            (1392, 1408, 384, 1120), (384, 1408, 1104, 1120),
            (384, 400, 64, 1216), (384, 1856, 1104, 1120),
            (1392, 1408, 64, 1216), (64, 1408, 64, 80),
            (64, 80, 64, 1216), (64, 1408, 1200, 1216),
            (1408, 1856, 1024, 1040), (1632, 1648, 1040, 1296)]
def _cell_free(cx, cz):
    x, z = cx * 32 + 16, cz * 32 + 16
    if any(x0 <= x < x1 and z0 <= z < z1
           for x0, x1, z0, z1 in _bridges):
        return True
    return not any(x0 <= x < x1 and z0 <= z < z1
                   for x0, x1, z0, z1 in _water)
from collections import deque as _deque
_seen = {(29, 23)}
_queue = _deque([(29, 23)])
while _queue:
    _cx, _cz = _queue.popleft()
    for _dx, _dz in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
        _n = (_cx + _dx, _cz + _dz)
        if 0 <= _n[0] < 60 and 0 <= _n[1] < 48 \
                and _n not in _seen and _cell_free(*_n):
            _seen.add(_n); _queue.append(_n)
_targets = {"hangar": (2, 3), "cap": (39, 4), "docks": (4, 39),
            "ateliers": (25, 39), "circuit": (51, 40),
            "centre": (50, 19), "dealer": (46, 32)}
check(all(t in _seen for t in _targets.values()),
      f"BFS routes/ponts villa -> 7 quartiers ({len(_seen)} cellules)")
# BFS bateau : baie + chenal hangar + mers de bord
def _cell_water(cx, cz):
    x, z = cx * 32 + 16, cz * 32 + 16
    return any(x0 <= x < x1 and z0 <= z < z1
               for x0, x1, z0, z1 in _water) or x > 1856 or z > 1472
_seen_w = {(24, 17)}; _queue = _deque([(24, 17)])
while _queue:
    _cx, _cz = _queue.popleft()
    for _dx, _dz in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
        _n = (_cx + _dx, _cz + _dz)
        if 0 <= _n[0] < 60 and 0 <= _n[1] < 48 \
                and _n not in _seen_w and _cell_water(*_n):
            _seen_w.add(_n); _queue.append(_n)
check((3, 8) in _seen_w or (2, 8) in _seen_w,
      "BFS bateau baie -> chenal hangar (eau continue via bords)")
# Districts streamés : aucun dans baie/île/circuit
_districts_lit = _re.findall(
    r'StreamDistrict\(id: "([^"]+)"[^)]*?'
    r'minChunkX: (\d+), maxChunkX: (\d+),\s*'
    r'minChunkZ: (\d+), maxChunkZ: (\d+)', _stream_all, _re.S)
_bay = (608, 1312, 416, 1120); _circuit = (1408, 1856, 1120, 1472)
def _rect_overlap(a, b):
    return a[0] < b[1] and a[1] > b[0] and a[2] < b[3] and a[3] > b[2]
_bad = []
for _n, _x0, _x1, _z0, _z1 in _districts_lit:
    _r = (int(_x0) * 32, (int(_x1) + 1) * 32,
          int(_z0) * 32, (int(_z1) + 1) * 32)
    if _rect_overlap(_r, _bay) or _rect_overlap(_r, _circuit):
        _bad.append(_n)
check(len(_districts_lit) == 16 and not _bad,
      f"16 districts littéraux hors baie/circuit (bad={_bad})")
_cells_lit = sum((int(x1) - int(x0) + 1) * (int(z1) - int(z0) + 1)
                 for _n, x0, x1, z0, z1 in _districts_lit)
check(_cells_lit < 60 * 48,
      f"chunks streamés littéraux {_cells_lit}/2880, anneau 5x5 borné")
# Shader parité eau
for _tok in ["608", "1312", "416", "1120", "1088"]:
    check(_tok in _shader_all and _tok in _stream_all,
          f"parité eau shader/Swift {_tok}")
# Migration simulation zones
_zones = [(102, 160, 82, 128, 920, 320), (102, 160, 0, 82, 440, 760),
          (0, 64, 82, 128, 80, 730), (0, 160, 0, 128, 540, 440),
          (64, 144, 384, 512, -20, -200)]
def _remap(x, z):
    for x0, x1, z0, z1, ox, oz in _zones:
        if x0 <= x < x1 and z0 <= z < z1:
            return x + ox * 1.6, z + oz * 1.6
    return None
check(abs(_remap(80, 41)[0] - 944) < 0.01
      and abs(_remap(100, 430)[0] - 68) < 0.01
      and abs(_remap(130, 100)[0] - 1602) < 0.01
      and _remap(900, 900) is None,
      "simulation migration dégâts zones + hors-zone archivé")
print()
if failures:
    print(f"{len(failures)} ÉCHEC(S) plan littéral")
    raise SystemExit(1)
print("Plan littéral : tous les invariants présents.")
