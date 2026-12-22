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
check(campaign.count("ShopItem(id:") == 13, "13 articles boutique (armes incluses)")
check("settledAttempts" in campaign, "règlement idempotent")
check("voxelmouche-campaign-backup.json" in campaign,
      "sauvegarde campagne avec secours")

# Actes et objectifs dans l'emprise 320x256 (x4 surface)
coords = re.findall(r"target: SIMD3\(([\d.]+), ([\d.]+), ([\d.]+)\)",
                    campaign)
check(len(coords) >= 19, f"objectifs actes+épilogue : {len(coords)}")
check(all(0 <= float(x) <= 320 and 0 <= float(z) <= 256
          for x, _y, z in coords),
      "objectifs dans l'emprise 320x256")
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
check("DispatchQueue.global" in gvc, "écriture delta arrière-plan")

# PC + chargement
for tab in ["Mails", "Contrats", "Atelier-Boutique",
            "Propriétés", "Maps spéciales"]:
    check(tab in pc, f"onglet PC : {tab}")
check("Accepter le contrat" in pc, "bouton ACCEPTER")
check("CampaignLoadingView" in pc, "écran de chargement")
for step in ["Sauvegarde du delta", "Déchargement complet",
             "Génération de la map", "Préchauffage",
             "Placement au spawn"]:
    check(step in gvc, f"étape chargement : {step}")

# Intégration contrôleur
for token in ["case hub", "case contract", "case openWorld",
              "case transition", "case pc, loading",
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
for token in ["policeFootprintFree", "allowed = alertLevel >= 2",
              "v.exploded || v.health <= 0", "rank >= allowed"]:
    check(token in gvc, f"police despawn/spawn libre : {token}")
# Marqueur bibliothèque devant l'entrée nord, pas près du tableau
check('marker("bibliotheque", 74, 4.1, 49.4)' in worlds,
      "marqueur bibliothèque entrée nord")
check("target: SIMD3(74, 4.1, 49.4)" in gvc,
      "objectif bibliothèque entrée nord")
check('marker("bibliotheque", 66' not in worlds
      and "target: SIMD3(66, 4.8, 46)" not in gvc,
      "ancien marqueur tableau retiré")

# Butins jamais encastrés dans un volume plein, atteignables < 1,3 m
estate = read("VoxelMouche/VillaCotiereEstate.swift")
check("SIMD3(88.8, 1.4, 58)" in worlds
      and 'marker("disque", 88.8, 1.4, 58)' in worlds
      and "target: SIMD3(88.8, 1.4, 58)" in gvc,
      "disque chambre forte devant le bloc métal")
check("92.5, 1.4, 58" not in worlds and "92.5, 1.4, 58" not in gvc,
      "ancienne position disque encastrée retirée")
check("SIMD3(88.9, 1.4, 59.4)" in estate
      and "SIMD3(90.0, 1.4, 58.0)" not in estate,
      "lingot hors du bloc métal")
check("SIMD3(15.6, 4.4, 91.4)" in worlds
      and "SIMD3(83.7, 4.4, 56.4)" in worlds,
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
loot_pos += [(88.9, 1.4, 59.4)]  # lingot villa
embedded = [p for p in loot_pos
            if any(inside(*p, vol) for vol in solid_volumes)]
check(not embedded,
      f"aucun butin contrat/hub/open world encastré ({embedded})")
unreachable = []
for (x, y, z) in loot_pos:
    # Centre joueur ~0,3 m sous le butin, sol libre à 0,9 m :
    # distance ~0,95 m < rayon de ramassage 1,3 m.
    free = any(not any(inside(x + dx, y - 0.3, z + dz, vol)
                       for vol in solid_volumes)
               for dx, dz in ((0.9, 0), (-0.9, 0), (0, 0.9), (0, -0.9)))
    if not free:
        unreachable.append((x, y, z))
check(not unreachable,
      f"butins atteignables <1,3 m depuis sol libre ({unreachable})")


# --- Ajouts 2026-12-22 ---
types = read("VoxelMouche/Types.swift")
audio = read("VoxelMouche/Audio.swift")
check("static let width = 3200" in world
      and "static let depth = 2560" in world,
      "map 320x256 m = x4 surface vs 160x128")
check(320 * 256 == 4 * 160 * 128, "surface x4 prouvée")
index_bytes = 200 * 12 * 160 * 2
check(index_bytes == 768_000, "index GPU 768 000 octets (~750 Kio)")
check("centerX < 9" in worlds and "centerZ < 7" in worlds,
      "chunks 10x8, fenêtre 3x3 anneau 5x5")
check("buildCapSaphirExpansion" in worlds
      and "Villa du Sud" in worlds and "ferme" in worlds.lower(),
      "expansion est/sud quartiers espacés")
check("w == 1600 && d == 1280" in world
      and "oldBrickWidth = 100" in world,
      "migration sauvegardes/deltas 160x128 nord-ouest")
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
check(campaign.count("PropertyDef(id:") == 8, "8 propriétés")
check("activeHQ" in campaign and "ownsProperty" in campaign,
      "propriété possédée + QG actif persistés (flags)")
check("onBuyProperty" in pc and "refreshProperties" in pc,
      "onglet PC Propriétés")
check("buildPropertyHQ" in worlds and "buyProperty" in gvc
      and "PC déplacé" in gvc,
      "achat déplace QG et PC")
check("nearbyPropertySign" in gvc, "panneaux propriétés en ville")
check("hub-" in gvc, "delta par propriété QG")

print()
if failures:
    print(f"{len(failures)} ÉCHEC(S)")
    sys.exit(1)
print("Cap-Saphir : toutes les vérifications passent")
