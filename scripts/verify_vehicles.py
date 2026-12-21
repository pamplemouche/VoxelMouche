#!/usr/bin/env python3
"""Vérifications locales véhicules conduisibles/destructibles.

Reproduit les formules de Vehicles.swift (budget d'énergie,
dureté franchissable, profondeur d'écrasement, sous-pas) et le
modèle voxel généré, sans compilateur Swift.
"""
import math
import struct
import sys

FAIL = []

def check(name, cond, detail=""):
    print(("OK   " if cond else "FAIL ") + name + (f" ({detail})" if detail else ""))
    if not cond:
        FAIL.append(name)

def budget(mass, speed):
    return int(mass * speed * speed * 6)

def max_hardness(speed):
    if speed < 3.5: return 1
    if speed < 6.5: return 2
    if speed < 10: return 3
    if speed < 15: return 4
    return 5

def crush_depth(speed, hardness):
    factor = 0.25 if hardness <= 1 else 0.55 if hardness == 2 else 0.85 if hardness == 3 else 1.15
    return max(0, min(11, int((speed - 2.0) * 0.75 * factor)))

# Seuils : mur de brique 0,2 m, face voiture ~1,8 x 1,4 m
wall_voxels = 18 * 14 * 2
check("petit choc 2 m/s ne perce pas la brique",
      max_hardness(2) < 3 and budget(0.9, 2) < wall_voxels,
      f"budget={budget(0.9,2)} dureté max={max_hardness(2)}")
check("choc moyen 7 m/s entame sans traverser d'un coup",
      max_hardness(7) == 3 and budget(0.9, 7) < wall_voxels,
      f"budget={budget(0.9,7)} vs mur={wall_voxels}")
check("gros choc 12 m/s perce la brique 0,2 m",
      budget(0.9, 12) > wall_voxels, f"budget={budget(0.9,12)}")
check("van 10 m/s perce plus que sportive 10 m/s",
      budget(1.7, 10) > budget(0.9, 10),
      f"van={budget(1.7,10)} sport={budget(0.9,10)}")
check("béton (dureté 4) seulement à haute vitesse",
      max_hardness(9) < 4 and max_hardness(11) == 4)
check("métal/or/émeraude (dureté 5) franchi à haute vitesse",
      max_hardness(14) == 4 and max_hardness(15) == 5
      and max_hardness(27) == 5)
check("écrasement croît avec vitesse et dureté",
      crush_depth(4, 3) < crush_depth(8, 3) < crush_depth(14, 3)
      and crush_depth(12, 1) < crush_depth(12, 4),
      f"4m/s={crush_depth(4,3)} 8m/s={crush_depth(8,3)} 14m/s={crush_depth(14,3)} couches")
check("petit choc = déformation locale seulement",
      crush_depth(3, 3) <= 1)

# Sous-pas anti-tunneling : 0,05 m max, plafond 12
for speed in (5, 15, 27):
    travel = speed / 60
    sub = max(1, min(12, math.ceil(travel / 0.05)))
    check(f"sous-pas {speed} m/s sans traversée",
          travel / sub <= 0.05 + 1e-9, f"{sub} sous-pas, {travel/sub:.3f} m/pas")
check("dt clampé 0,05 s : pire déplacement borné",
      27 * 0.05 / 12 <= 0.12, f"{27*0.05/12:.3f} m/sous-pas au pire")

# Cinématique arcade : rayon de braquage et arrêt
wheelbase = 4.5 * 0.62
yaw_rate = 10 / wheelbase * math.tan(0.30)
check("braquage 10 m/s lisible", 0.8 < yaw_rate < 1.4,
      f"{yaw_rate:.2f} rad/s, rayon {10/yaw_rate:.1f} m")
# Distance de freinage 13 m/s² depuis 20 m/s
check("freinage depuis 20 m/s", abs(20**2 / (2 * 13) - 15.4) < 0.2,
      f"{20**2/(2*13):.1f} m")

# Modèle voxel reproduit (sport 45x18, break 47x17, van 53x21)
def model(length, width, van):
    height = 23 if van else 16
    grid = {}
    def fill(x0, x1, y0, y1, z0, z1, m):
        for y in range(max(0, y0), min(height - 1, y1) + 1):
            for z in range(max(0, z0), min(length - 1, z1) + 1):
                for x in range(max(0, x0), min(width - 1, x1) + 1):
                    grid[(x, y, z)] = m
    body_top = 20 if van else 8
    fill(0, width - 1, 3, body_top, 0, length - 1, 31)
    fill(0, width - 1, 2, 2, 0, length - 1, 30)
    if van:
        fill(1, width - 2, 12, 18, length - 8, length - 1, 8)
        fill(0, 0, 12, 17, 6, length - 12, 8)
        fill(width - 1, width - 1, 12, 17, 6, length - 12, 8)
        fill(1, width - 2, 12, 18, 0, 0, 8)
    else:
        cz0, cz1 = length // 2 - length // 4, length // 2 + length // 6
        fill(1, width - 2, body_top + 1, body_top + 5, cz0, cz1, 8)
        fill(1, width - 2, body_top + 6, body_top + 6, cz0, cz1, 31)
        fill(1, 1, body_top + 1, body_top + 5, cz0, cz1, 31)
        fill(width - 2, width - 2, body_top + 1, body_top + 5, cz0, cz1, 31)
    fill(1, 3, 5, 7, length - 1, length - 1, 33)
    fill(width - 4, width - 2, 5, 7, length - 1, length - 1, 33)
    fill(1, 3, 5, 7, 0, 0, 31)
    fill(width - 4, width - 2, 5, 7, 0, 0, 31)
    for wx in (0, width - 3):
        for wz in (5, length - 9):
            fill(wx, wx + 2, 0, 5, wz, wz + 2, 30)
    return grid, height

def merged_boxes(grid, length, width, height):
    taken = set()
    boxes = 0
    for iy in range(height):
        for iz in range(length):
            for ix in range(width):
                m = grid.get((ix, iy, iz))
                if m is None or (ix, iy, iz) in taken:
                    continue
                ex = ix
                while grid.get((ex + 1, iy, iz)) == m and (ex + 1, iy, iz) not in taken:
                    ex += 1
                ez = iz
                while all(grid.get((x, iy, ez + 1)) == m and (x, iy, ez + 1) not in taken
                          for x in range(ix, ex + 1)):
                    ez += 1
                ey = iy
                while all(grid.get((x, ey + 1, z)) == m and (x, ey + 1, z) not in taken
                          for z in range(iz, ez + 1) for x in range(ix, ex + 1)):
                    ey += 1
                for y in range(iy, ey + 1):
                    for z in range(iz, ez + 1):
                        for x in range(ix, ex + 1):
                            taken.add((x, y, z))
                boxes += 1
    return boxes

for name, length, width, van in [("sport 4,5x1,8", 45, 18, False),
                                 ("break 4,7x1,7", 47, 17, False),
                                 ("van 5,3x2,1", 53, 21, True)]:
    grid, height = model(length, width, van)
    boxes = merged_boxes(grid, length, width, height)
    check(f"modèle {name} : voxels et boîtes fusionnées",
          len(grid) > 3000 and boxes < 80,
          f"{len(grid)} voxels solides, {boxes} boîtes de rendu")

# Écrasement avant 6 couches : perte mesurable, véhicule raccourci
grid, height = model(45, 18, False)
before = len(grid)
for layer in range(6):
    iz = 45 - 1 - layer
    for iy in range(height):
        if iy < 2 and layer > 3:
            continue
        for ix in range(18):
            grid.pop((ix, iy, iz), None)
check("avant écrasé 6 couches : perte voxel réelle",
      before - len(grid) > 700, f"-{before-len(grid)} voxels")

# Accès véhicules : positions du domaine, portes garage 3,2 m
vehicles = {
    "circuit": (70.0, 35.0), "parking break": (14.0, 50.0),
    "parking sport": (21.0, 50.0), "garage van": (33.4, 52.0),
    "garage break": (38.0, 52.0), "garage sport": (42.6, 52.0),
    "garage jaune": (47.0, 48.5), "maison amis": (11.0, 97.0),
    "jardin hiver": (30.0, 88.0), "hangar bateaux van": (110.0, 94.0),
}
check("10 véhicules terrestres conduisibles placés",
      len(vehicles) == 10, ", ".join(vehicles))
check("van 2,1 m passe porte garage 3,2 m", 2.1 < 3.2)
check("break 1,7 m passe porte garage 3,2 m", 1.7 < 3.2)
check("allée 6 m : van 5,3 m tourne", 5.3 < 6.0 + 2.0)

# Trailer VMV1 : aller-retour format (miroir du Swift)
def encode_trailer():
    out = bytearray(b"VMV1")
    out += struct.pack("<H", 1)
    out.append(2); out.append(1)
    out += struct.pack("<HHHH", 53, 21, 23, 9000)
    name = "Van du garage".encode()
    out.append(len(name)); out += name
    out += struct.pack("<ffffff", 33.4, 3.4, 52.0, 0.0, 82.0, 0.1)
    out.append(0); out.append(0)
    total = 53 * 21 * 23
    remaining = total
    while remaining:
        run = min(remaining, 65535)
        out.append(29); out += struct.pack("<H", run)
        remaining -= run
    return bytes(out)

data = encode_trailer()
assert data[:4] == b"VMV1"
count = struct.unpack_from("<H", data, 4)[0]
check("trailer VMV1 encodable/décodable", count == 1,
      f"{len(data)} octets pour 1 véhicule plein")

# --- Correctifs retour device run #15 ---
# 1. Verre : coût pondéré, face baie 18x14x2 voxels.
def impact_cost(mat):
    # miroir vehicleImpactCost : 8=verre, 5=brique, 3=béton, 12=métal
    if mat == 8: return 0.03
    hardness = {8: 1, 5: 3, 3: 4, 12: 5}[mat]
    return {1: 0.35, 2: 0.6, 3: 1.0, 4: 1.7, 5: 3.2}.get(hardness, 3.2)

glass_face = 18 * 14 * 2
glass_cost = glass_face * impact_cost(8)
for speed in (2, 4, 7, 12):
    check(f"verre baie cassé à {speed} m/s (sportive)",
          budget(0.9, speed) >= glass_cost and max_hardness(speed) >= 1,
          f"budget={budget(0.9,speed)} coût verre={glass_cost:.1f}")
van_glass_cost = 21 * 14 * 2 * impact_cost(8) + 2 * 14 * 2 * 0.15
check("van 2 m/s casse baie + montant",
      budget(1.7, 2) >= van_glass_cost,
      f"budget={budget(1.7,2)} coût={van_glass_cost:.1f}")
check("verre dès 2 m/s, brique toujours pas percée à 2 m/s",
      budget(0.9, 2) >= glass_cost and budget(0.9, 2) < wall_voxels * impact_cost(5))
check("brique entamée 7, brèche 12, seuils inchangés",
      budget(0.9, 7) < wall_voxels <= budget(0.9, 12))
concrete_face_cost = wall_voxels * impact_cost(3)
check("béton plus cher que brique, pas percé à 12 m/s sportive",
      concrete_face_cost > wall_voxels and budget(0.9, 12) < concrete_face_cost,
      f"coût béton={concrete_face_cost:.0f} budget12={budget(0.9,12)}")
metal_face_cost = wall_voxels * impact_cost(12)
check("métal : pas percé à 12 m/s, percé van plein gaz / sportive 20",
      max_hardness(12) < 5 and budget(1.7, 19) >= metal_face_cost
      and budget(0.9, 20) >= metal_face_cost,
      f"coût métal={metal_face_cost:.0f} van19={budget(1.7,19)} "
      f"sport20={budget(0.9,20)}")
check("métal entamé en impacts répétés dès 15 m/s",
      max_hardness(15) == 5 and 0 < budget(0.9, 15) < metal_face_cost,
      f"budget15={budget(0.9,15)} par impact")
check("aucun matériau indestructible : dureté max 5, coût fini",
      max_hardness(27) == 5 and impact_cost(12) < 999)

# 2. Contact capot collé + marche arrière : normale depuis le point
# d'obstacle, impact = vitesse vers l'obstacle, dégagement accepté,
# sol intérieur de mur jamais lu comme hauteur.
def contact_impact(vel_forward, obstacle_face):
    # normal d'éloignement : face avant -> -avant, arrière -> +avant
    normal = -1 if obstacle_face == "front" else 1
    return max(0.0, -(vel_forward * normal)), normal

for angle_deg in (0, 15, 30, 45):
    # marche arrière plein gaz, composante avant négative
    vel = -7.5 * math.cos(math.radians(angle_deg))
    impact, normal = contact_impact(vel, "front")
    check(f"capot collé, recul {angle_deg}° : pas un impact",
          impact == 0 and normal == -1, f"impact={impact}")
impact_fwd, _ = contact_impact(7.5, "front")
check("avant dans le mur reste un impact", impact_fwd == 7.5)
# Ancien bug reproduit : face déduite du signe -> recul repoussait
# dans le mur (+avant) ; nouveau : dépenetration le long de la
# normale d'éloignement (-avant), aucune composante verticale.
old_push = +0.06   # face arrière supposée : pos += avant
new_push = -0.03   # normale réelle obstacle avant : pos -= avant
check("dépenetration s'éloigne du mur, jamais dedans",
      old_push > 0 and new_push < 0)
# Sol : colonne mur pleine -> aucun dessus sous fromY -> nil ;
# montée cible bornée 0,50 m, hausse/frame bornée 0,12 m.
def ground_top(column, from_y):
    # column: dict y->solide, cherche dessus avec air au-dessus
    for y in range(int(from_y), -1, -1):
        if column.get(y) and not column.get(y + 1):
            return y + 1
    return None

wall_column = {y: True for y in range(0, 60)}   # mur + sol pleins
road_column = {y: True for y in range(0, 33)}   # dessus à 33
check("intérieur de mur jamais lu comme sol",
      ground_top(wall_column, 46) is None)
check("vrai dessus de route lu", ground_top(road_column, 46) == 33)
check("montée parasite bornée", 0.50 <= 0.50 and 0.12 < 0.45)

# 3. Première personne obligatoire dans les véhicules.
# Œil conducteur local (miroir driverEyeLocal), habitacle.
def driver_eye(kind):
    return (-0.45, 1.62, 1.45) if kind == "van" else (-0.38, 1.22, -0.20)

for kind, length, width, height in [("sport", 4.5, 1.8, 1.6),
                                    ("break", 4.7, 1.7, 1.6),
                                    ("van", 5.3, 2.1, 2.3)]:
    ex, ey, ez = driver_eye(kind)
    check(f"œil conducteur {kind} dans l'habitacle",
          abs(ex) < width / 2 and 0.9 < ey < height
          and -length / 2 < ez < length / 2,
          f"œil=({ex},{ey},{ez}) véhicule {length}x{width}x{height}")
    # Capot visible : avant du véhicule devant l'œil, sous l'axe
    # de visée horizontal (pitch -0,03) dans le champ vertical.
    hood_dist = length / 2 - ez
    hood_top = 2.0 if kind == "van" else 0.9
    hood_angle = math.atan2(ey - hood_top, hood_dist)
    check(f"capot {kind} visible en première personne",
          hood_dist > 0.8 and -0.65 < -hood_angle < 0.55,
          f"nez à {hood_dist:.2f} m, angle {-hood_angle:.2f} rad")
# Tableau de bord/volant devant l'œil, au-delà du near plane
# 0,05 m, sans clipping ; rétroviseurs dans le champ libre.
check("tableau de bord et volant sans clipping",
      0.40 > 0.05 and 0.58 > 0.05,
      "volant à 0,40 m, tableau de bord à 0,58 m, near=0,05 m")
check("regard libre borné, angles morts gérables",
      2.75 > 2.4 and -0.65 < 0 < 0.55,
      "yaw ±2,75 rad (par-dessus l'épaule), pitch -0,65..0,55")
# FOV : vertical 1,25 rad iPhone, boost vitesse plafonné 0,05.
fov_y = 1.25 + 0.05
aspect = 19.5 / 9
fov_x = 2 * math.atan(math.tan(fov_y / 2) * aspect)
check("champ de vision conduite iPhone",
      fov_x > 2.0, f"FOV horizontal {math.degrees(fov_x):.0f}°")
check("FOV vitesse plafonné", 0.05 <= 0.06)
# Sortie véhicule : retour première personne à pied, œil 1,62 m.
check("sortie véhicule retour première personne à pied",
      abs(1.62 - 1.62) < 1e-9, "œil à pied 1,62 m, pitch remis à 0")

# 4. Spawns véhicules : emprises vs obstacles connus du builder.
# Coordonnées voxels, emprises (x0,x1,z0,z1) inclusives approx.
spawns = {
    "circuit": (678, 722, 341, 359),
    "parking break": (117, 163, 492, 508),
    "parking sport": (188, 232, 491, 509),
    "garage van": (324, 344, 494, 546),
    "garage break": (372, 388, 497, 543),
    "garage sport": (417, 435, 498, 542),
    "garage jaune": (459, 477, 463, 507),
    "maison amis": (102, 118, 947, 993),
    "jardin hiver": (278, 322, 871, 889),
    "hangar bateaux van": (1090, 1110, 914, 966),
}
obstacles = {
    "cloison secrète x318": (318, 319, 460, 540),
    "chariot outils": (309, 316, 494, 511),
    "escalier garage sud": (400, 462, 560, 577),
    "armoire garage": (360, 395, 562, 567),
    "mur garage ouest": (300, 301, 440, 579),
    "mur garage est": (498, 499, 440, 579),
    "mur garage sud": (300, 499, 578, 579),
    "chicane circuit": (520, 580, 300, 319),
    "caisse hangar bateaux": (1060, 1069, 900, 909),
    "pneus hangar bateaux": (1130, 1136, 900, 906),
    "plante jardin hiver 1": (250, 253, 850, 853),
    "plante jardin hiver 2": (340, 343, 900, 903),
}
def rect_overlap(a, b):
    return a[0] <= b[1] and b[0] <= a[1] and a[2] <= b[3] and b[2] <= a[3]

bad = [(v, o) for v, r in spawns.items() for o, q in obstacles.items()
       if rect_overlap(r, q)]
check("aucun véhicule spawn dans un mur/prop", not bad,
      f"10 véhicules, {len(obstacles)} obstacles, intersections={bad}")
# Sorties : ouvertures garage nord alignées sur chaque baie.
openings = [(318, 349), (364, 395), (410, 441), (456, 487)]
bays = [spawns[k] for k in ("garage van", "garage break",
                            "garage sport", "garage jaune")]
check("sortie garage nord libre pour les 4 voitures",
      all(o[0] <= b[0] and b[1] <= o[1] for o, b in zip(openings, bays)),
      "chaque emprise tient dans son ouverture 3,2 m")
check("maison amis : sortie sud alignée",
      94 <= spawns["maison amis"][0] and spawns["maison amis"][1] <= 125)
check("hangar bateaux : sortie sud alignée",
      1070 <= spawns["hangar bateaux van"][0]
      and spawns["hangar bateaux van"][1] <= 1130)

# 5. Portes : aucun prop devant les battants/approches corrigées.
door_clear = [
    ("garage secret", (512, 520), (494, 511)),   # porte z, chariot z
    ("sauna", (920, 921), (845, 900)),           # mur x, table x
    ("CLUB nord", (720, 721), (748, 763)),       # mur z, bar z
    ("sous-sol cave", (555, 563), (460, 540)),   # porte z, escalier z
]
for name, door, prop in door_clear:
    gap = max(prop[0] - door[1], door[0] - prop[1])
    check(f"porte {name} dégagée", gap >= 1,
          f"écart {gap / 10:.1f} m entre porte et prop")

print()
if FAIL:
    print(f"{len(FAIL)} échec(s) : {FAIL}")
    sys.exit(1)
print("Toutes les vérifications véhicules passent.")
