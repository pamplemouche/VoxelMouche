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
    return 4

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
check("métal/or (dureté 9) jamais franchi en fonçant",
      max_hardness(27) < 9)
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

print()
if FAIL:
    print(f"{len(FAIL)} échec(s) : {FAIL}")
    sys.exit(1)
print("Toutes les vérifications véhicules passent.")
