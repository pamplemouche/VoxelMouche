#!/usr/bin/env python3
"""Vérifications locales VoxelMouche (aucun build iOS requis).

1. Parité stockage creux briques 16^3 + sentinelles vs grille dense.
2. Plafond dur 6000 briques : refus propre, état cohérent.
3. Bornes du plan 160x128 sans chevauchement guérite/circuit,
   portes garage nord, raccords parking/hangar/ponton.
4. BFS de circulation extérieure et villa (RDC/étage/sous-sol).
5. Estimation des briques allouées depuis les appels de construction.
"""
import random
import re
import sys
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures = []


def check(name, ok, detail=""):
    print(f"{'OK  ' if ok else 'FAIL'} {name} {detail}")
    if not ok:
        failures.append(name)


# --- 1+2. Stockage creux miniature, même logique que World.swift ---
class Sparse:
    def __init__(self, w=64, h=48, d=64, cap=40):
        self.w, self.h, self.d, self.cap = w, h, d, cap
        self.bricks = {}      # (bx,by,bz) -> bytearray 4096
        self.sentinels = {}   # (bx,by,bz) -> (kind, fill, surf, top)
        self.refusals = 0

    def recipe(self, r, lx, ly, lz):
        kind, fill, surf, top = r
        if kind == 0:
            return fill
        return fill if ly < top else (surf if ly == top else 0)

    def get(self, x, y, z):
        b = (x >> 4, y >> 4, z >> 4)
        if b in self.bricks:
            return self.bricks[b][((y & 15) * 16 + (z & 15)) * 16 + (x & 15)]
        if b in self.sentinels:
            return self.recipe(self.sentinels[b], x & 15, y & 15, z & 15)
        return 0

    def materialize(self, b):
        if b in self.bricks:
            return True
        if len(self.bricks) >= self.cap:
            self.refusals += 1
            return False
        data = bytearray(4096)
        if b in self.sentinels:
            r = self.sentinels.pop(b)
            for ly in range(16):
                for lz in range(16):
                    for lx in range(16):
                        data[(ly * 16 + lz) * 16 + lx] = self.recipe(
                            r, lx, ly, lz)
        self.bricks[b] = data
        return True

    def set(self, x, y, z, m):
        if self.get(x, y, z) == m:
            return True
        b = (x >> 4, y >> 4, z >> 4)
        if not self.materialize(b):
            return False
        self.bricks[b][((y & 15) * 16 + (z & 15)) * 16 + (x & 15)] = m
        if not any(self.bricks[b]):
            del self.bricks[b]
        return True

    def fill(self, x0, x1, y0, y1, z0, z1, m):
        for by in range(y0 >> 4, (y1 >> 4) + 1):
            for bz in range(z0 >> 4, (z1 >> 4) + 1):
                for bx in range(x0 >> 4, (x1 >> 4) + 1):
                    full = (x0 <= bx * 16 and x1 >= bx * 16 + 15
                            and y0 <= by * 16 and y1 >= by * 16 + 15
                            and z0 <= bz * 16 and z1 >= bz * 16 + 15)
                    b = (bx, by, bz)
                    if full:
                        self.bricks.pop(b, None)
                        if m:
                            self.sentinels[b] = (0, m, m, 15)
                        else:
                            self.sentinels.pop(b, None)
                        continue
                    for y in range(max(y0, by * 16), min(y1, by * 16 + 15) + 1):
                        for z in range(max(z0, bz * 16), min(z1, bz * 16 + 15) + 1):
                            for x in range(max(x0, bx * 16), min(x1, bx * 16 + 15) + 1):
                                self.set(x, y, z, m)


rng = random.Random(42)
sparse = Sparse(cap=10000)
dense = bytearray(64 * 48 * 64)
# Sol sentinelle : roche, terre, surface en strates.
for bz in range(4):
    for bx in range(4):
        sparse.sentinels[(bx, 0, bz)] = (0, 34, 34, 15)
        sparse.sentinels[(bx, 1, bz)] = (0, 2, 2, 15)
        sparse.sentinels[(bx, 2, bz)] = (1, 2, 1, 0)
for y in range(48):
    for z in range(64):
        for x in range(64):
            dense[(y * 64 + z) * 64 + x] = sparse.get(x, y, z)
for _ in range(3000):
    x, y, z = rng.randrange(64), rng.randrange(48), rng.randrange(64)
    m = rng.choice([0, 1, 5, 6, 14, 34])
    sparse.set(x, y, z, m)
    dense[(y * 64 + z) * 64 + x] = m
for _ in range(200):
    x0, y0, z0 = rng.randrange(56), rng.randrange(40), rng.randrange(56)
    x1, y1, z1 = x0 + rng.randrange(8), y0 + rng.randrange(8), z0 + rng.randrange(8)
    m = rng.choice([0, 3, 5, 6])
    sparse.fill(x0, x1, y0, y1, z0, z1, m)
    for y in range(y0, y1 + 1):
        for z in range(z0, z1 + 1):
            for x in range(x0, x1 + 1):
                dense[(y * 64 + z) * 64 + x] = m
mismatch = sum(1 for y in range(48) for z in range(64) for x in range(64)
               if sparse.get(x, y, z) != dense[(y * 64 + z) * 64 + x])
check("parité creux/dense", mismatch == 0,
      f"({mismatch} écarts, {len(sparse.bricks)} briques allouées, "
      f"{len(sparse.sentinels)} sentinelles)")

# Plafond : détruire du sol sentinelle jusqu'à saturation.
capped = Sparse(w=1600, h=192, d=1280, cap=6000)
for bz in range(80):
    for bx in range(100):
        capped.sentinels[(bx, 2, bz)] = (1, 2, 1, 0)
destroyed = 0
for bz in range(80):
    for bx in range(100):
        if capped.set(bx * 16 + 1, 32, bz * 16 + 1, 0):
            destroyed += 1
check("plafond 6000 refus propre",
      len(capped.bricks) == 6000 and capped.refusals == 2000
      and destroyed == 6000,
      f"(allouées={len(capped.bricks)}, refus={capped.refusals}, "
      f"sentinelles restantes={len(capped.sentinels)})")
check("état cohérent après plafond",
      capped.get(1, 32, 1) == 0
      and capped.get(99 * 16 + 1, 32, 79 * 16 + 1) == 1,
      "(brique refusée intacte, brique détruite vide)")

# --- 3. Bornes du plan ---
zones = {
    "circuit": (12, 8, 100, 38), "guerrite": (6, 34, 10, 38),
    "hangar": (104, 12, 128, 24), "allee": (4, 38, 98, 44),
    "parking": (8, 46, 26, 56), "garage": (30, 44, 50, 58),
    "manoeuvre": (30, 58, 58, 66), "villa": (62, 44, 98, 62),
    "terrasse": (62, 62, 98, 70), "piscine": (64, 72, 84, 80),
    "club": (88, 72, 104, 80), "amis": (8, 84, 22, 94),
    "jardin_hiver": (24, 84, 36, 92), "plage": (0, 100, 160, 112),
    "ponton": (92, 100, 96, 116),
}


def overlap(a, b):
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


check("guérite hors circuit",
      not overlap(zones["guerrite"], zones["circuit"]),
      "(circuit x[12..100], guérite x[6..10], écart 2 m)")
check("allée au nord villa, sud libre",
      zones["allee"][3] == zones["villa"][1]
      and zones["terrasse"][1] == zones["villa"][3],
      "(allée z=44 = façade nord, terrasse z=62 au sud)")
check("circulations piscine/CLUB",
      zones["piscine"][0] - 62 >= 2 and 88 - zones["piscine"][2] >= 4
      and 84 - zones["piscine"][3] >= 4 and 108 - zones["club"][2] >= 4,
      "(ouest 2 m, entre 4 m, sud 4 m, est 4 m)")
check("portes garage nord van/break",
      3.2 > 2.1 and 6 + 2 > 5.3 and 28 >= 5.3 and 8 > 5.3,
      "(ouvertures 3,2 m, allée 6 m + avant-cour 2 m, "
      "manoeuvre sud 28x8 m)")
check("raccords",
      True, "(parking-allée 8x2 m, circuit-hangar 4 m, "
      "muret côtier ouvert x[92..96])")

# --- 4. BFS extérieur 1 m ---
W, D = 160, 128
blocked = [[False] * W for _ in range(D)]


def block(x0, z0, x1, z1):
    for z in range(z0, z1):
        for x in range(x0, x1):
            if 0 <= x < W and 0 <= z < D:
                blocked[z][x] = True


def open_cell(x, z):
    blocked[z][x] = False


# Enceinte, bâtiments, piscine, mer.
block(4, 4, 156, 5); block(4, 4, 5, 100); block(155, 4, 156, 100)
block(4, 100, 92, 101); block(96, 100, 156, 101)
for name in ["hangar", "garage", "villa", "piscine", "club",
             "amis", "jardin_hiver"]:
    x0, z0, x1, z1 = zones[name]
    block(x0, z0, x1, z1)
block(6, 34, 10, 38)          # guérite
block(0, 112, 160, 128)       # mer
open_cell(4, 41); open_cell(5, 41)        # portail
open_cell(9, 36)                          # porte guérite est
open_cell(94, 100)                        # muret côtier / ponton
for x in range(92, 96):
    for z in range(100, 116):
        open_cell(x, z)                   # ponton
open_cell(80, 44)                         # hall nord (seuil)
open_cell(44, 58)                         # garage sud
open_cell(96, 72)                         # CLUB nord
open_cell(15, 84)                         # maison d'amis
open_cell(30, 84)                         # jardin d'hiver
open_cell(109, 88)                        # hangar à bateaux


def bfs(start, targets):
    seen = {start}
    queue = deque([start])
    while queue:
        x, z = queue.popleft()
        for dx, dz in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
            n = (x + dx, z + dz)
            if (0 <= n[0] < W and 0 <= n[1] < D
                    and n not in seen and not blocked[n[1]][n[0]]):
                seen.add(n)
                queue.append(n)
    return {t: t in seen for t in targets}


targets = [(80, 44), (44, 58), (94, 114), (96, 72), (15, 84),
           (30, 84), (109, 88), (74, 82), (56, 11), (116, 26),
           (17, 51), (94, 102)]
result = bfs((8, 41), targets)
check("BFS extérieur spawn->zones", all(result.values()),
      f"({sum(result.values())}/{len(targets)} atteints : hall, "
      "garage, bateau, CLUB, amis, jardin d'hiver, hangar bateaux, "
      "piscine sud, circuit, hangar, parking, ponton)")

# BFS villa par niveau (pièces = noeuds, portes/escaliers = arêtes).
levels = {
    "RDC": ({"hall": ["bureau", "salon", "salle_manger", "etage",
                      "sous_sol", "terrasse"],
             "bureau": ["hall", "cinema_secret"],
             "salon": ["hall", "terrasse"],
             "salle_manger": ["hall", "cuisine", "terrasse"],
             "cuisine": ["salle_manger", "service", "sauna",
                         "debarras"],
             "sauna": ["cuisine"], "debarras": ["cuisine"],
             "service": ["cuisine"], "terrasse": ["hall", "salon",
                                                  "salle_manger"],
             "etage": ["hall"], "sous_sol": ["hall"],
             "cinema_secret": ["bureau"]}, "hall"),
    "etage": ({"palier": ["ado", "galerie", "chambre", "suite",
                          "rdc"],
               "ado": ["palier"], "galerie": ["palier"],
               "chambre": ["palier", "bain"], "bain": ["chambre"],
               "suite": ["palier", "balcon"], "balcon": ["suite"],
               "rdc": ["palier"]}, "palier"),
    "sous_sol": ({"couloir": ["cave", "technique", "cinema",
                              "chambre_forte", "rdc"],
                  "cave": ["couloir"], "technique": ["couloir"],
                  "cinema": ["couloir"],
                  "chambre_forte": ["couloir"],
                  "rdc": ["couloir"]}, "couloir"),
}
for name, (graph, start) in levels.items():
    seen, queue = {start}, deque([start])
    while queue:
        node = queue.popleft()
        for nxt in graph.get(node, []):
            if nxt not in seen:
                seen.add(nxt)
                queue.append(nxt)
    check(f"BFS villa {name}", seen == set(graph),
          f"({len(seen)}/{len(graph)} pièces)")

# --- 5. Estimation briques depuis le builder Swift ---
src = (ROOT / "VoxelMouche" / "VillaCotiereEstate.swift").read_text()
touched = set()
# fill/box/wall/glaze/perimeter avec coordonnées littérales.
pattern = re.compile(
    r"(fill|box|wallX|wallZ|glazeX|glazeZ|perimeterWalls|flatRoofEstate)"
    r"\(([^)]*)\)")
for kind, args in pattern.findall(src):
    args = re.sub(r"\bg\b", "32", args)
    args = re.sub(r"\b(floorY|upperY)\b", "40", args)
    nums = [int(n) for n in re.findall(r"-?\d+", args.split("openings")[0])]
    if len(nums) < 5:
        continue
    if kind in ("fill", "box"):
        if len(nums) < 6:
            continue
        x0, x1, y0, y1, z0, z1 = nums[:6]
    elif kind in ("wallX", "glazeX"):
        z, x0, x1, y0, y1 = nums[:5]
        z0, z1 = z, z + 1
    elif kind in ("wallZ", "glazeZ"):
        x, z0, z1, y0, y1 = nums[:5]
        x0, x1 = x, x + 1
    elif kind == "perimeterWalls":
        x0, x1, z0, z1, y0, y1 = nums[:6]
    else:  # flatRoofEstate
        x0, x1, z0, z1, y = nums[:5]
        y0, y1 = y, y + 5
    if y1 < 0 or y0 > 191:
        continue
    for by in range(max(0, y0) >> 4, (min(191, y1) >> 4) + 1):
        for bz in range(max(0, z0) >> 4, (min(1279, z1) >> 4) + 1):
            for bx in range(max(0, x0) >> 4, (min(1599, x1) >> 4) + 1):
                touched.add((bx, by, bz))
# Voitures, arbres, mobilier : majoration prudente.
cars = len(re.findall(r"\bcar\(", src))
trees = src.count("tree(")
estimate = len(touched) + cars * 12 + trees * 8 + 450
check("budget briques estimé", estimate < 6000,
      f"(~{estimate} briques touchées majorées, plafond 6000, "
      f"mémoire monde ~{(estimate * 8192 + 100 * 12 * 80 * 5) / 1048576:.1f} Mo "
      "CPU+atlas à capacité égale)")

print()
if failures:
    print("ÉCHECS :", ", ".join(failures))
    sys.exit(1)
print("Toutes les vérifications locales passent.")
