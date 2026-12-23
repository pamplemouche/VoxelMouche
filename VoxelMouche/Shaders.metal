// Shaders.metal — VoxelMouche
// Ray-marching voxel creux : index de briques 16^3 (vide / slot
// atlas / recette sentinelle), atlas de briques allouées, décor
// côtier analytique (mer, collines lointaines), boîtes, particules.

#include <metal_stdlib>
using namespace metal;

// ---------------------------------------------------------------------------
// Structures partagées avec Renderer.swift (que des float4 / float4x4,
// alignement 16, layout identique des deux côtés).
// ---------------------------------------------------------------------------
struct Uniforms {
    float4 cameraPosTime;      // xyz = caméra (mètres), w = temps (s)
    float4 camRightTan;        // xyz = right, w = tan(fovY/2)
    float4 camUpAspect;        // xyz = up, w = aspect (largeur/hauteur)
    float4 camForwardDaylight; // xyz = forward, w = daylight 0..1
    float4 sunDirAlarm;        // xyz = direction VERS le soleil, w = alarme 0/1
    float4 viewportNearFar;    // x,y = drawable (px), z = near, w = far
    float4 gridDims;           // x = W, y = H, z = D (voxels), w = voxelSize (m)
    float4 misc;               // x = nb lumières de feu, y = distance
                               // de vue (m), z = distance d'ombre (m),
                               // w = palier qualité
    float4 atlasDims;          // tuiles x, z, couches, sol y (voxels)
    float4x4 viewProj;
};

struct RecipeGPU {
    uint4 a; // kind, fill, surface, overlay
    uint4 b; // topLocal+1, rect x0|x1<<8, rect z0|z1<<8, -
    uint4 c; // kind 2 : couches y0..7, 4 matériaux par uint
    uint4 d; // kind 2 : couches y8..15
};

uint recipeLayerMaterial(RecipeGPU r, int ly) {
    uint packed = ly < 4 ? r.c.x : ly < 8 ? r.c.y
        : ly < 12 ? r.d.x : r.d.y;
    return (packed >> uint((ly & 3) * 8)) & 255u;
}

struct BoxInstanceGPU {
    float4x4 model;
    float4 color;              // rgb, a
    float4 params;             // x = émissif, y = 1 si viewmodel
};

struct ParticleGPU {
    float4 posSize;            // xyz = position (mètres), w = taille (mètres)
    float4 color;              // rgb, a (alpha déjà calculé côté CPU)
};

struct ConeVertexGPU {
    float4 position;           // xyz mètres, w = 1
    float4 color;
};

// ---------------------------------------------------------------------------
// Palette des matériaux (indices = Mat dans Types.swift, couleurs reprises
// de Mat.color). Ne jamais réordonner.
// ---------------------------------------------------------------------------
float3 materialColor(uint m) {
    switch (m) {
        case 1:  return float3(0.30, 0.62, 0.25); // grass
        case 2:  return float3(0.42, 0.30, 0.19); // dirt
        case 3:  return float3(0.62, 0.62, 0.64); // concrete
        case 4:  return float3(0.92, 0.90, 0.85); // wallWhite
        case 5:  return float3(0.62, 0.30, 0.22); // brick
        case 6:  return float3(0.72, 0.52, 0.32); // wood
        case 7:  return float3(0.45, 0.30, 0.17); // woodDark
        case 8:  return float3(0.65, 0.85, 0.95); // glass
        case 9:  return float3(0.55, 0.28, 0.20); // roof
        case 10: return float3(0.88, 0.87, 0.84); // marble
        case 11: return float3(1.00, 0.78, 0.25); // gold
        case 12: return float3(0.45, 0.48, 0.52); // metal
        case 13: return float3(0.22, 0.50, 0.22); // leaves
        case 14: return float3(0.15, 0.45, 0.85); // water
        case 15: return float3(0.65, 0.16, 0.20); // carpet
        case 16: return float3(0.22, 0.22, 0.24); // asphalt
        case 17: return float3(0.85, 0.75, 0.52); // sand
        case 18: return float3(0.72, 0.42, 0.28); // terracotta
        case 19: return float3(0.15, 0.85, 0.45); // emerald
        case 20: return float3(0.90, 0.15, 0.12); // alarm
        case 21: return float3(0.12, 0.12, 0.14); // cameraDark
        case 22: return float3(0.45, 0.35, 0.55); // fabric
        case 23: return float3(0.85, 0.78, 0.66); // plaster
        case 24: return float3(0.70, 0.70, 0.68); // pavement
        case 25: return float3(0.35, 0.75, 0.85); // poolTile
        case 26: return float3(0.55, 0.35, 0.60); // books
        case 27: return float3(1.00, 0.50, 0.10); // fire
        case 28: return float3(0.38, 0.26, 0.15); // trunk
        case 29: return float3(0.96, 0.96, 0.96); // white
        case 30: return float3(0.08, 0.08, 0.09); // black
        case 31: return float3(0.80, 0.18, 0.16); // red
        case 32: return float3(0.18, 0.32, 0.75); // blue
        case 33: return float3(0.95, 0.80, 0.22); // yellow
        case 34: return float3(0.52, 0.52, 0.55); // stone
        case 35: return float3(0.16, 0.42, 0.20); // hedge
        case 36: return float3(0.48, 0.42, 0.36); // rubble (gravats)
        case 37: return float3(0.30, 0.29, 0.28); // ash (cendre)
        default: return float3(1.0, 0.0, 1.0);
    }
}

float materialAlpha(uint m) {
    if (m == 8u || m == 45u) return 0.35; // glass + éclats de verre
    if (m == 14u) return 0.50; // water : vraie eau translucide, fond visible
    return 1.0;
}

// Variantes gravats texturées : id = original + 37 (38...72, voir
// Types.swift). Le rendu utilise toujours le matériau d'origine.
uint baseMaterial(uint m) {
    return (m > 37u && m <= 72u) ? (m - 37u) : m;
}

// Hash entier des coordonnées voxel -> 0..1 (variation de teinte, feu).
float hash01(int3 p) {
    uint h = uint(p.x) * 374761393u
           + uint(p.y) * 668265263u
           + uint(p.z) * 1274126177u;
    h = (h ^ (h >> 13)) * 1274126177u;
    h = h ^ (h >> 16);
    return float(h & 1023u) / 1023.0;
}

float fract1(float x) { return x - floor(x); }

// UV de face en unités voxel, depuis une position voxel et une normale.
float2 faceUV(float3 p, float3 n) {
    float3 a = fabs(n);
    if (a.y >= a.x && a.y >= a.z) return p.xz;
    if (a.x >= a.z) return p.zy;
    return p.xy;
}

// Hash d'une cellule 2D de motif (dalle, brique, planche, tuile...) :
// variation par élément, stable dans le monde comme sur un morceau
// en chute (uv locales) ou un gravat posé (uv monde).
float cellHash(float2 cell, float seed) {
    return hash01(int3(int(floor(cell.x)), int(floor(cell.y)),
                       int(seed)));
}

// Texture procédurale d'un matériau : motif reconnaissable et riche
// (pavés en appareil, coffrage du béton, mortier de brique, grain et
// nœuds du bois de quai, tôles rivetées et rouille de la coque,
// strates du rocher, touffes du végétal, caustiques de l'eau du
// bassin, veines du marbre, tuiles, dos de livres...), pas
// seulement la couleur moyenne. Même fonction pour le voxel intact,
// le morceau en chute, le cube matériau du viewmodel et le gravat
// posé : un voxel non brûlé garde donc exactement sa texture du
// début à la fin (ids gravats 38-72 = original + 37, voir
// baseMaterial).
//
// Trois échelles dosées, tout procédural, aucune texture externe :
//   - élément (dalle/brique/planche/tuile, 0,15 à 0,5 m) : hash par
//     cellule, lisible de loin, c'est elle qui fait la richesse
//     type capture de référence à distance de jeu ;
//   - usure basse fréquence (taches, saleté, mousse, rouille,
//     ~1,4 m) : un hash de cellule, palier >= 1 seulement ;
//   - micro-détail (grain, granulats, brins, 1,5 à 3 cm) : hash
//     fin existant, contraste fondu avec la distance (microFade)
//     pour ne jamais moirer sur une pente d'herbe ou un toit vus
//     de loin ; les joints d'appareil fondent plus tard
//     (patFade) vers leur teinte moyenne.
// Coûts : aucune lecture tex3D ajoutée. Palier 0 : les deux hash
// historiques + l'arithmétique d'appareil (quelques à ~15 flops
// selon le matériau, les sin remplacent ceux déjà là). Palier 1 :
// +1 hash d'usure (+1 hash d'élément là où le motif en demande un,
// +knots/veine fine/caustiques sur les seuls matériaux concernés).
// Palier 2 : +1 hash micro et les fissures/rayures fines. Les
// branches qualité sont uniformes (même palier pour tout l'écran),
// donc sans divergence. distMeters/quality/time viennent des
// uniforms existants aux sites d'appel : aucun uniform nouveau,
// layout Swift<->Metal inchangé.
float3 texturedMaterialColor(uint mRaw, float2 uv, float3 p,
                             float distMeters, float quality,
                             float time) {
    uint m = baseMaterial(mRaw);
    float3 base = materialColor(m);
    // LOD Phase 0 : au-delà de 30 m, motif fin sous le pixel et
    // fog déjà présent. Une teinte moyenne stable suffit ; on ne
    // paie ni les hash fins ni le switch complet. Le verre et
    // l'eau gardent leur couleur de base, le fresnel du trace
    // porte le reflet.
    if (distMeters > 30.0) {
        float patch = cellHash(uv * 0.08, float(m));
        return base * (0.94 + 0.12 * patch);
    }
    float voxelNoise = hash01(int3(floor(p)));
    float fineNoise = hash01(int3(floor(p * 3.0)));
    float microFade = 1.0 - smoothstep(9.0, 26.0, distMeters);
    float patFade = 1.0 - smoothstep(26.0, 58.0, distMeters);
    // Anti-moiré par empreinte analytique (pas de dérivées écran :
    // indéfinies dans la boucle DDA divergente) : un motif haute
    // fréquence sous le pixel fond vers sa moyenne au lieu de
    // rayer (sol bleu/blanc de la piscine).
    float deriv = distMeters * 0.02;
    float derivFade = 1.0 - smoothstep(0.30, 1.10, deriv);
    microFade *= derivFade;
    patFade *= mix(0.25, 1.0, derivFade);
    float jointAmt = (0.40 + 0.60 * patFade) * mix(0.35, 1.0, derivFade);
    float stain = 0.5;
    if (quality > 0.5) {
        stain = hash01(int3(int(floor(p.x * 0.07)),
                            int(floor(p.y * 0.07)),
                            int(floor(p.z * 0.07)))
                       + int3(int(m) * 17, 3, 11));
    }
    float micro = fineNoise;
    if (quality > 1.5) {
        micro = hash01(int3(floor(p * 7.0)));
    }
    float fFine = mix(0.5, fineNoise, microFade);
    float fMicro = mix(0.5, micro, microFade);
    float wear = 0.95 + 0.10 * stain;
    float vShade = 0.94 + 0.12 * mix(0.5, voxelNoise,
                                     0.35 + 0.65 * microFade);

    switch (m) {
        case 1u: { // grass : plaques de verts, herbe sèche, brins, fleurs
            // Patch interpolé bilinéairement : plus de damier
            // franc aligné sur les cellules/briques de 1,6 m.
            float2 patchP = uv * 0.16;
            float2 patchI = floor(patchP);
            float2 patchF = patchP - patchI;
            float2 patchW = patchF * patchF * (3.0 - 2.0 * patchF);
            float patch = mix(
                mix(cellHash(patchI, 1.0),
                    cellHash(patchI + float2(1.0, 0.0), 1.0), patchW.x),
                mix(cellHash(patchI + float2(0.0, 1.0), 1.0),
                    cellHash(patchI + float2(1.0, 1.0), 1.0), patchW.x),
                patchW.y);
            float3 col = mix(base * 0.70, base * 1.20, patch);
            col = mix(col, float3(0.55, 0.62, 0.22),
                      smoothstep(0.62, 0.92, stain) * 0.38);
            col *= 0.82 + 0.36 * fFine;
            col = mix(col, float3(0.95, 0.85, 0.35),
                      step(0.985, micro) * microFade * 0.75);
            return col * vShade;
        }
        case 2u: { // dirt : mottes, terre humide, cailloux
            float clod = cellHash(uv * 0.8, 2.0);
            float3 col = base * (0.74 + 0.38 * clod)
                       * (0.84 + 0.32 * fFine);
            col = mix(col, base * 0.55,
                      smoothstep(0.60, 0.92, stain) * 0.45);
            col = mix(col, float3(0.56, 0.51, 0.45),
                      step(0.88, micro) * microFade * 0.65);
            return col * vShade;
        }
        case 3u: { // concrete : coffrage, trous de banche, coulures
            float2 panel = float2(fract1(uv.x * 0.1),
                                  fract1(uv.y * 0.1));
            float2 pd = min(panel, 1.0 - panel);
            float joint = 1.0 - smoothstep(0.008, 0.028,
                                           min(pd.x, pd.y));
            float tie = 1.0 - smoothstep(0.020, 0.042,
                                         length(panel - 0.5));
            float dripHash = cellHash(float2(uv.x * 0.5, 0.0), 3.0);
            float drip = smoothstep(0.68, 0.95, dripHash)
                       * (1.0 - panel.y) * 0.20;
            float3 col = base * (0.87 + 0.26 * fFine) * wear;
            col = mix(col, float3(0.42, 0.40, 0.36), drip);
            col *= 1.0 - 0.30 * joint * jointAmt
                   - 0.35 * tie * microFade;
            if (quality > 1.5) { // fissure fine, palier haut seul
                float crack = fabs(fract1(uv.x * 0.23 + uv.y * 0.31
                                          + stain * 0.7) - 0.5);
                col *= 1.0 - 0.28 * smoothstep(0.484, 0.5, crack)
                       * microFade * step(0.55, stain);
            }
            return col;
        }
        case 4u:  // wallWhite : enduit clair, coulures discrètes
        case 23u: { // plaster : enduit chaud, plus patiné
            float warm = (m == 23u) ? 1.0 : 0.45;
            float dripHash = cellHash(float2(uv.x * 0.4, 1.0), 4.0);
            float drip = smoothstep(0.72, 0.96, dripHash)
                       * (1.0 - fract1(uv.y * 0.08)) * 0.16 * warm;
            float3 col = base * (0.93 + 0.14 * fFine)
                       * (0.97 + 0.06 * stain);
            col = mix(col, float3(0.62, 0.57, 0.48), drip);
            if (quality > 1.5) {
                float crack = fabs(fract1(uv.x * 0.19 - uv.y * 0.27
                                          + stain) - 0.5);
                col *= 1.0 - 0.20 * smoothstep(0.487, 0.5, crack)
                       * microFade * warm;
            }
            return col * vShade;
        }
        case 5u: { // brick : appareil, mortier sableux, briques cuites
            float ry = uv.y * 1.4;
            float row = floor(ry);
            float off = fract1(row * 0.5) < 0.25 ? 0.0 : 1.05;
            float bx = (uv.x + off) / 2.1;
            float bh = cellHash(float2(bx, row), 5.0);
            float mortar = max(1.0 - smoothstep(0.09, 0.16,
                                                fract1(ry)),
                               1.0 - smoothstep(0.035, 0.07,
                                                fract1(bx)));
            float3 col = mix(base * 0.76, base * 1.22, bh);
            col = mix(col, float3(0.74, 0.38, 0.23),
                      step(0.80, bh) * 0.50);
            col = mix(col, float3(0.36, 0.21, 0.17),
                      step(0.93, bh) * 0.55);
            col *= 0.90 + 0.20 * fFine;
            col = mix(col, float3(0.88, 0.85, 0.79),
                      smoothstep(0.80, 0.96, stain) * 0.16);
            float3 mortarCol = float3(0.76, 0.71, 0.63)
                             * (0.90 + 0.20 * fFine);
            return mix(col, mortarCol, mortar * jointAmt) * vShade;
        }
        case 6u: // wood : planches de quai/pont, grain, nœuds, grisaille
        case 7u: { // woodDark : planches sombres, grain riche
            float prow = floor(uv.y / 1.5);
            float ph = cellHash(float2(prow, 0.0), float(m));
            float pf = fract1(uv.y / 1.5);
            float gap = 1.0 - smoothstep(0.03, 0.10,
                                         min(pf, 1.0 - pf));
            float seg = fract1((uv.x + ph * 7.0) / 12.0);
            float segJoint = 1.0 - smoothstep(0.006, 0.02,
                                              min(seg, 1.0 - seg));
            float grain = 0.5 + 0.5 * sin((uv.y * 13.0 + ph * 9.0
                + sin(uv.x * 0.55 + ph * 4.0) * 1.2) * 3.14159);
            float3 col = mix(base * 0.80, base * 1.16, ph);
            if (m == 6u) {
                col = mix(col, float3(0.58, 0.52, 0.44),
                          smoothstep(0.55, 0.90, stain) * 0.36);
            } else {
                col = mix(col, float3(0.54, 0.33, 0.18), ph * 0.45);
            }
            col *= 0.86 + 0.28 * mix(0.5, grain, microFade);
            if (quality > 0.5) { // nœuds, paliers 1 et 2
                float kh = cellHash(float2(uv.x / 7.0, prow), 9.0);
                float2 kc = float2(fract1(uv.x / 7.0) - 0.5,
                                   pf - 0.5);
                float knot = step(0.78, kh)
                    * (1.0 - smoothstep(0.08, 0.22,
                                        length(kc * float2(1.0, 2.0))));
                col = mix(col, base * 0.42, knot * 0.70 * microFade);
            }
            col *= 1.0 - 0.48 * max(gap, segJoint) * jointAmt;
            return col * vShade;
        }
        case 8u: { // glass : reflets diagonaux, grands carreaux
            float diag = fract1((uv.x + uv.y) * 0.30);
            float streak = smoothstep(0.40, 0.48, diag)
                         - smoothstep(0.56, 0.64, diag);
            float diag2 = fract1((uv.x + uv.y) * 0.30 + 0.45);
            float streak2 = smoothstep(0.44, 0.50, diag2)
                          - smoothstep(0.54, 0.60, diag2);
            float2 pane = float2(fract1(uv.x / 6.0),
                                 fract1(uv.y / 6.0));
            float2 pd = min(pane, 1.0 - pane);
            float frame = 1.0 - smoothstep(0.01, 0.03,
                                           min(pd.x, pd.y));
            float glassFade = patFade * derivFade;
            float3 col = base * (0.90 + 0.20 * stain)
                       + float3(0.38) * streak * glassFade
                       + float3(0.16) * streak2 * glassFade;
            return col * (1.0 - 0.18 * frame * jointAmt * glassFade);
        }
        case 9u: { // roof : tuiles courbes, lèvre d'ombre, mousse
            float ry = uv.y * 0.85;
            float row = floor(ry);
            float off = fract1(row * 0.5) < 0.25 ? 0.0 : 0.8;
            float tx = (uv.x + off) / 1.6;
            float th = cellHash(float2(tx, row), 10.0);
            float curve = 0.82 + 0.30 * sin(fract1(tx) * 3.14159);
            float lip = 0.60 + 0.40 * smoothstep(0.02, 0.28,
                                                 fract1(ry));
            float sideGap = 1.0 - smoothstep(0.03, 0.09,
                                             fract1(tx));
            float3 col = mix(base * 0.78, base * 1.20, th);
            col = mix(col, float3(0.72, 0.40, 0.26),
                      step(0.82, th) * 0.45);
            col = mix(col, float3(0.34, 0.44, 0.26),
                      smoothstep(0.72, 0.95, stain) * 0.32);
            col *= mix(1.0, curve, patFade)
                 * mix(1.0, lip, jointAmt)
                 * (0.92 + 0.16 * fFine);
            col *= 1.0 - 0.35 * sideGap * jointAmt;
            return col * vShade;
        }
        case 10u: { // marble : veines grises et dorées, dalles polies
            float warp = stain * 2.0 + fFine * 1.5;
            float vein = fabs(sin((uv.x * 0.9 + uv.y * 1.6 + warp)
                                  * 3.14159));
            float v1 = 1.0 - smoothstep(0.02, 0.15, vein);
            float3 col = base * (0.96 + 0.07 * fFine) * wear;
            col = mix(col, float3(0.45, 0.47, 0.52), v1 * 0.55);
            if (quality > 0.5) { // veine fine dorée, paliers 1 et 2
                float vein2 = fabs(sin((uv.x * 2.3 - uv.y * 1.1
                                        + warp * 1.7) * 3.14159));
                float v2 = 1.0 - smoothstep(0.01, 0.07, vein2);
                col = mix(col, float3(0.72, 0.58, 0.35), v2 * 0.28);
            }
            float2 tile = float2(fract1(uv.x / 6.0),
                                 fract1(uv.y / 6.0));
            float2 td = min(tile, 1.0 - tile);
            float joint = 1.0 - smoothstep(0.008, 0.025,
                                           min(td.x, td.y));
            return col * (1.0 - 0.22 * joint * jointAmt);
        }
        case 11u: { // gold : facettes, brossé, éclats
            float facet = cellHash(uv * 1.5, 11.0);
            float3 col = base * (0.82 + 0.36 * facet);
            col *= 0.96 + 0.08 * mix(0.5,
                0.5 + 0.5 * sin(uv.y * 28.0), microFade);
            col = mix(col, base * 1.55,
                      step(0.93, micro) * microFade * 0.7);
            return col;
        }
        case 12u: { // metal : tôles de coque/conteneur, rivets, rouille
            float rib = 0.93 + 0.12
                * (0.5 + 0.5 * sin(uv.x * 5.24));
            float seamX = fract1(uv.x / 12.0);
            float seamY = fract1(uv.y / 8.0);
            float seam = max(1.0 - smoothstep(0.006, 0.02,
                                              min(seamX, 1.0 - seamX)),
                             1.0 - smoothstep(0.008, 0.025,
                                              min(seamY, 1.0 - seamY)));
            float2 rp = float2(fract1(uv.x * 0.5) - 0.5,
                               fract1((uv.y + 0.4) * 0.125) - 0.5);
            float rivet = 1.0 - smoothstep(0.05, 0.11,
                                           length(rp * float2(1.0, 4.0)));
            float3 col = base * mix(1.0, rib, patFade)
                       * (0.92 + 0.16 * fMicro) * wear;
            float rust = smoothstep(0.66, 0.92, stain)
                       * (0.35 + 0.65 * fFine);
            col = mix(col, float3(0.46, 0.27, 0.16), rust * 0.55);
            col *= 1.0 - 0.38 * seam * jointAmt;
            col = mix(col, base * 1.35, rivet * 0.45 * microFade);
            if (quality > 1.5) { // rayures claires, palier haut seul
                float scratch = fabs(fract1(uv.x * 0.31 + uv.y * 0.83
                                            + stain) - 0.5);
                col += float3(0.10) * smoothstep(0.488, 0.5, scratch)
                     * microFade * step(0.6, stain);
            }
            return col;
        }
        case 13u: { // leaves : masses de feuillage, pointes au soleil
            float clump = hash01(int3(floor(p * 0.5)));
            float leaf = mix(0.5, fineNoise, microFade);
            float3 col = mix(base * 0.52, base * 1.38,
                             clump * 0.65 + leaf * 0.35);
            col = mix(col, float3(0.48, 0.68, 0.24),
                      step(0.86, clump) * 0.38);
            col = mix(col, base * 0.40, step(clump, 0.16) * 0.55);
            col = mix(col, float3(0.62, 0.24, 0.20),
                      step(0.992, micro) * microFade * 0.6);
            return col * vShade;
        }
        case 14u: { // water : bassin/piscine, caustiques, reflets animés
            float3 col = mix(base * 0.72,
                             float3(0.16, 0.58, 0.78), stain);
            float caustic;
            if (quality > 0.5) {
                float v = sin(uv.x * 1.15 + time * 1.3)
                        + sin(uv.y * 1.35 - time * 1.1)
                        + sin((uv.x + uv.y) * 0.8 + time * 0.7);
                float c = clamp(v / 3.0 * 0.5 + 0.5, 0.0, 1.0);
                caustic = c * c * c;
            } else {
                caustic = 0.5 + 0.5 * sin((uv.x * 2.0 + uv.y * 3.0
                                           + time * 0.8) * 3.14159);
                caustic *= caustic;
            }
            col += float3(0.16, 0.24, 0.26) * caustic
                 * (0.35 + 0.65 * patFade);
            col = mix(col, float3(0.85, 0.95, 0.97),
                      step(0.97, micro) * microFade * 0.35);
            return col;
        }
        case 15u: { // carpet : losanges, médaillon, usure au passage
            float2 cell = float2(fract1(uv.x), fract1(uv.y));
            float diamond = fabs(cell.x - 0.5) + fabs(cell.y - 0.5);
            float3 col = base * (0.88 + 0.24 * fMicro);
            col = mix(col, base * 1.45,
                      (1.0 - smoothstep(0.18, 0.26, diamond)) * 0.8);
            col = mix(col, float3(0.85, 0.72, 0.45),
                      (1.0 - smoothstep(0.03, 0.08, diamond)) * 0.7);
            col = mix(col, base * 1.18,
                      smoothstep(0.62, 0.92, stain) * 0.30);
            return col * vShade;
        }
        case 16u: { // asphalt : granulats, rustines, taches d'huile
            float3 col = base * (0.82 + 0.36 * fFine) * wear;
            col = mix(col, float3(0.42, 0.42, 0.44),
                      step(0.88, micro) * microFade * 0.55);
            col = mix(col, base * 0.55,
                      smoothstep(0.64, 0.92, stain) * 0.50);
            col = mix(col, base * 1.35,
                      (1.0 - smoothstep(0.05, 0.30, stain)) * 0.35);
            if (quality > 1.5) { // fissures goudronnées, palier haut
                float crack = fabs(fract1(uv.x * 0.17 + uv.y * 0.41
                                          + stain * 1.3) - 0.5);
                col *= 1.0 - 0.35 * smoothstep(0.482, 0.5, crack)
                       * microFade;
            }
            return col;
        }
        case 17u: { // sand : rides, grains, sable humide, coquillages
            float ripple = 0.5 + 0.5 * sin((uv.x * 1.8 + uv.y * 0.6
                                            + stain * 3.0) * 3.14159);
            float3 col = base * (0.90 + 0.20 * fMicro)
                       * (0.94 + 0.12 * mix(0.5, ripple, microFade));
            col = mix(col, float3(0.62, 0.50, 0.34),
                      smoothstep(0.66, 0.94, stain) * 0.42);
            col = mix(col, float3(0.96, 0.92, 0.84),
                      step(0.965, micro) * microFade * 0.6);
            return col * vShade;
        }
        case 18u: { // terracotta : carreaux cuits, joints, chaux usée
            float2 cell = float2(uv.x / 3.0, uv.y / 3.0);
            float th = cellHash(cell, 18.0);
            float2 cf = float2(fract1(cell.x), fract1(cell.y));
            float2 cd = min(cf, 1.0 - cf);
            float grout = 1.0 - smoothstep(0.015, 0.04,
                                           min(cd.x, cd.y));
            float3 col = mix(base * 0.80, base * 1.18, th)
                       * (0.92 + 0.16 * fFine);
            col = mix(col, float3(0.88, 0.82, 0.72),
                      smoothstep(0.74, 0.95, stain) * 0.28);
            return mix(col, float3(0.74, 0.68, 0.60),
                       grout * jointAmt) * vShade;
        }
        case 19u: { // emerald : facettes taillées, éclats
            float facet = cellHash(uv * 2.0, 19.0);
            float3 col = base * (0.68 + 0.64 * facet);
            col = mix(col, base * 1.60,
                      step(0.94, micro) * microFade * 0.65);
            return col;
        }
        case 20u: { // alarm : boîtier rayé, bande sombre
            float band = fract1(uv.y * 2.0);
            float3 col = band < 0.30 ? base * 0.55 : base;
            col *= 0.92 + 0.16 * fFine;
            return col;
        }
        case 21u: { // cameraDark : boîtier, joint de capot
            float seam = 1.0 - smoothstep(0.02, 0.05,
                                          fract1(uv.y / 3.0));
            float3 col = base * (0.85 + 0.35 * fFine) * wear;
            return col * (1.0 - 0.30 * seam * jointAmt);
        }
        case 22u: { // fabric : tissage, rayures, plis doux
            float weave = fract1(uv.x * 6.0) < 0.5 ? 1.08 : 0.92;
            weave *= fract1(uv.y * 6.0) < 0.5 ? 1.05 : 0.95;
            float stripe = fract1(uv.x / 4.0) < 0.5 ? 1.0 : 0.88;
            float fold = 0.94 + 0.12
                * (0.5 + 0.5 * sin(uv.x * 0.8 + stain * 4.0));
            float3 col = base * mix(1.0, weave, microFade)
                       * stripe * fold;
            col = mix(col, base * 1.25,
                      smoothstep(0.70, 0.95, stain) * 0.25);
            return col * vShade;
        }
        case 24u: { // pavement : pavés en appareil, biseau, mousse
            float ry = uv.y / 2.0;
            float row = floor(ry);
            float off = fract1(row * 0.5) < 0.25 ? 0.0 : 2.0;
            float px = (uv.x + off) / 4.0;
            float ph = cellHash(float2(px, row), 24.0);
            float2 cf = float2(fract1(px), fract1(ry));
            float2 cd = min(cf, 1.0 - cf);
            float joint = 1.0 - smoothstep(0.02, 0.055,
                                           min(cd.x * 2.0, cd.y));
            float bevel = smoothstep(0.055, 0.10,
                                     min(cd.x * 2.0, cd.y))
                        * (1.0 - smoothstep(0.10, 0.18,
                                            min(cd.x * 2.0, cd.y)));
            float3 col = mix(base * 0.80, base * 1.14, ph);
            col = mix(col, float3(0.72, 0.66, 0.58),
                      step(0.82, ph) * 0.40);
            col *= 0.90 + 0.20 * fFine;
            col *= 1.0 + 0.10 * bevel * patFade;
            float3 jointCol = mix(float3(0.34, 0.33, 0.31),
                                  float3(0.32, 0.42, 0.26),
                                  smoothstep(0.60, 0.92, stain));
            if (quality > 1.5) { // pavé fissuré, palier haut seul
                float crack = fabs(fract1(px * 1.7 + ry * 2.3
                                          + ph) - 0.5);
                col *= 1.0 - 0.30 * smoothstep(0.48, 0.5, crack)
                       * microFade * step(0.88, ph);
            }
            return mix(col, jointCol, joint * jointAmt) * wear;
        }
        case 25u: { // poolTile : mosaïque aqua, joints, reflets d'eau
            float2 cell = float2(uv.x * 1.0, uv.y * 1.0);
            float th = cellHash(cell, 25.0);
            float2 cf = float2(fract1(cell.x), fract1(cell.y));
            float2 cd = min(cf, 1.0 - cf);
            float grout = 1.0 - smoothstep(0.05, 0.11,
                                           min(cd.x, cd.y));
            float3 col = mix(base * 0.78,
                             float3(0.30, 0.78, 0.86), th);
            if (quality > 0.5) { // caustiques sur le fond, paliers 1-2
                float v = sin(uv.x * 1.0 + time * 1.2)
                        + sin(uv.y * 1.25 - time * 0.9);
                float c = clamp(v * 0.25 + 0.5, 0.0, 1.0);
                col += float3(0.08, 0.11, 0.11) * c * c * patFade;
            }
            return mix(col, float3(0.90, 0.95, 0.97),
                       grout * jointAmt) * vShade;
        }
        case 26u: { // books : dos colorés, titres dorés, tranche sombre
            float spineCell = uv.x * 2.5;
            float spine = cellHash(float2(spineCell, 0.0), 26.0);
            float3 palette = mix(float3(0.65, 0.25, 0.22),
                                 float3(0.25, 0.40, 0.70), spine);
            palette = mix(palette, float3(0.30, 0.55, 0.35),
                          step(0.58, spine));
            palette = mix(palette, float3(0.78, 0.58, 0.28),
                          step(0.78, spine));
            palette = mix(palette, float3(0.45, 0.30, 0.55),
                          step(0.90, spine));
            float gap = 1.0 - smoothstep(0.05, 0.12,
                                         fract1(spineCell));
            float title = (1.0 - smoothstep(0.03, 0.07,
                fabs(fract1(uv.y * 0.5 + spine) - 0.5)))
                * step(0.35, spine);
            float3 col = palette * (0.85 + 0.25 * fFine);
            col = mix(col, float3(0.88, 0.74, 0.42), title * 0.65);
            col *= 1.0 - 0.45 * gap * jointAmt;
            return col * vShade;
        }
        case 28u: { // trunk : écorce en crêtes, fissures, mousse
            float ridge = 0.5 + 0.5 * sin((uv.x * 7.0
                                           + fFine * 2.0) * 3.14159);
            float3 col = base * (0.62 + 0.58 * mix(0.5, ridge,
                                                    microFade));
            col = mix(col, base * 0.42,
                      smoothstep(0.82, 0.96, ridge) * 0.45
                      * microFade);
            col = mix(col, float3(0.32, 0.44, 0.26),
                      smoothstep(0.70, 0.95, stain) * 0.35);
            return col * vShade;
        }
        case 29u: // white : coque/carrosserie claire, joints de tôle
        case 30u: // black : pneus, garnitures, poussière
        case 31u: // red : peinture carrosserie/coque
        case 32u: // blue : peinture carrosserie/coque
        case 33u: { // yellow : peinture carrosserie/coque
            float seamX = fract1(uv.x / 9.0);
            float seamY = fract1(uv.y / 9.0);
            float seam = max(1.0 - smoothstep(0.008, 0.025,
                                              min(seamX, 1.0 - seamX)),
                             1.0 - smoothstep(0.008, 0.025,
                                              min(seamY, 1.0 - seamY)));
            float3 col = base * (0.96 + 0.08 * fFine);
            if (m == 30u) {
                col = mix(col, float3(0.30, 0.28, 0.26),
                          smoothstep(0.62, 0.92, stain) * 0.40);
            } else if (m == 29u) {
                col = mix(col, float3(0.88, 0.84, 0.76),
                          smoothstep(0.70, 0.95, stain) * 0.30);
            } else {
                col *= 0.94 + 0.12 * stain;
            }
            return col * (1.0 - 0.16 * seam * jointAmt);
        }
        case 34u: { // stone : rocher en strates, blocs, lichen, usure
            float strataCell = uv.y * 0.8;
            float strata = cellHash(float2(0.0, strataCell), 34.0);
            float strataLine = 1.0 - smoothstep(0.04, 0.12,
                                                fract1(strataCell));
            float row = floor(uv.y / 1.2);
            float off = fract1(row * 0.5) < 0.25 ? 0.0 : 1.25;
            float bx = (uv.x + off) / 2.5;
            float bh = cellHash(float2(bx, row), 35.0);
            float blockJoint = max(
                1.0 - smoothstep(0.05, 0.11, fract1(uv.y / 1.2)),
                1.0 - smoothstep(0.03, 0.07, fract1(bx)));
            float3 col = mix(base * 0.74, base * 1.16,
                             strata * 0.6 + bh * 0.4);
            col = mix(col, float3(0.58, 0.52, 0.44),
                      step(0.80, strata) * 0.35);
            col *= 0.86 + 0.28 * fFine;
            col = mix(col, float3(0.42, 0.52, 0.34),
                      smoothstep(0.72, 0.95, stain) * 0.30);
            col *= 1.0 - 0.26 * strataLine * jointAmt
                   - 0.30 * blockJoint * jointAmt;
            if (quality > 1.5) { // fissure de rocher, palier haut
                float crack = fabs(fract1(uv.x * 0.37 - uv.y * 0.53
                                          + stain * 0.9) - 0.5);
                col *= 1.0 - 0.32 * smoothstep(0.484, 0.5, crack)
                       * microFade * step(0.5, stain);
            }
            return col * wear;
        }
        case 35u: { // hedge : haie taillée dense, jeunes pousses
            float clump = hash01(int3(floor(p * 0.7)));
            float leaf = mix(0.5, fineNoise, microFade);
            float3 col = mix(base * 0.58, base * 1.30,
                             clump * 0.60 + leaf * 0.40);
            col = mix(col, float3(0.40, 0.62, 0.26),
                      step(0.88, clump) * 0.35);
            col = mix(col, float3(0.92, 0.88, 0.80),
                      step(0.994, micro) * microFade * 0.55);
            return col * vShade;
        }
        case 36u: { // rubble générique : éclats mélangés
            float frag = hash01(int3(floor(p * 2.0)));
            float3 col = mix(base * 0.72, base * 1.30, frag);
            col = mix(col, float3(0.62, 0.42, 0.32),
                      step(0.82, frag) * 0.45);
            col *= 0.84 + 0.32 * fFine;
            return col * vShade;
        }
        case 37u: { // ash : cendre mouchetée, charbons
            float3 col = base * (0.76 + 0.44 * fFine);
            col = mix(col, float3(0.62, 0.60, 0.57),
                      step(0.84, micro) * microFade * 0.55);
            col = mix(col, float3(0.10, 0.09, 0.09),
                      step(0.90, voxelNoise) * 0.45);
            return col;
        }
        default:
            return base * vShade * wear;
    }
}

// ---------------------------------------------------------------------------
// Éclairage partagé — ambiance « Plan de casse »
// ---------------------------------------------------------------------------
// `daylight` n'est pas un simple fondu jour/nuit : c'est l'heure du
// plan. 1 = plein jour (menu, mission 1, sandbox), ~0,55 = fin
// d'après-midi (mission 2, soleil bas, ombres longues), ~0,15 = nuit
// de gala (mission 3, lune acier, feu et alarme portent la scène).
// Trois courbes dérivées pilotent tout le reste du shader, sans
// aucun uniform supplémentaire :
//   sunAmount   : force du soleil direct
//   duskAmount  : cloche autour de 0,5 (papier chaud, ciel acier)
//   nightAmount : lune, étoiles, fog bas, feu plus présent
// L'orange reste réservé au gameplay (feu, alarme, sélection).
float sunAmount(float daylight) {
    return smoothstep(0.08, 0.70, daylight);
}
float duskAmount(float daylight) {
    return smoothstep(0.22, 0.50, daylight)
         * (1.0 - smoothstep(0.52, 0.88, daylight));
}
float nightAmount(float daylight) {
    return 1.0 - smoothstep(0.05, 0.45, daylight);
}
float dayAmount(float daylight) {
    return smoothstep(0.05, 0.90, daylight);
}

// Couleur de la lumière directe : soleil papier le jour, papier
// chaud en fin d'après-midi, lune acier-bleu la nuit (la direction
// envoyée par le contrôleur devient celle de la lune).
float3 sunLightColor(constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    // Soleil doré de jour (référence chaude), crépuscule ambré :
    // la nuit (lune acier ci-dessous) n'est pas touchée.
    float3 sun = float3(1.08, 0.96, 0.79) * 1.22 * sunAmount(daylight);
    sun = mix(sun, sun * float3(1.10, 0.76, 0.55),
              duskAmount(daylight) * 0.80);
    float3 moon = float3(0.52, 0.63, 0.86) * 0.58 * nightAmount(daylight);
    return sun + moon;
}

// Ambiant hémisphérique : ciel acier/papier par le haut, rebond
// chaud neutre du sol par le bas. Plancher nocturne volontaire :
// la mission 3 doit être vraiment nocturne mais rester lisible
// (entrées, caméras, butin), donc jamais un noir bouché.
float3 ambientLight(float3 n, constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float hemi = n.y * 0.5 + 0.5;
    float3 skyDay   = float3(0.34, 0.47, 0.66);
    float3 skyDusk  = float3(0.42, 0.42, 0.46);
    float3 skyNight = float3(0.23, 0.29, 0.42);
    float3 skyAmb = mix(skyNight, skyDay, dayAmount(daylight));
    skyAmb = mix(skyAmb, skyDusk, duskAmount(daylight) * 0.6);
    // Rebond du sol chaud (terre, pavés, bois de quai au soleil) :
    // c'est lui qui dore les dessous et les faces à l'ombre le jour.
    float3 groundAmb = mix(float3(0.10, 0.10, 0.11),
                           float3(0.37, 0.30, 0.21),
                           dayAmount(daylight));
    float3 amb = mix(groundAmb, skyAmb, hemi);
    float level = mix(0.42, 1.0, smoothstep(0.0, 0.85, daylight));
    // Plancher de lisibilité nocturne : un intérieur sans feu reste
    // déchiffrable (formes, entrées) sans cesser d'être la nuit.
    amb += float3(0.055, 0.065, 0.085) * nightAmount(daylight);
    return amb * level;
}

// Couleur d'horizon : papier le jour, papier chaud au crépuscule,
// encre bleutée la nuit. Le fog s'y referme exactement.
float3 horizonColor(constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float3 col = mix(float3(0.045, 0.060, 0.095),
                     float3(0.82, 0.88, 0.94),
                     smoothstep(0.05, 0.95, daylight));
    col = mix(col, float3(0.92, 0.72, 0.58),
              duskAmount(daylight) * 0.55);
    return col;
}

// Couleur du fog dans une direction : horizon + diffusion avant
// vers le soleil (halo papier) ou la lune (halo acier faible).
// Partagée par le fog des surfaces et le bas du ciel, pour que le
// bord du monde fonde dans le ciel sans couture.
float3 fogColor(float3 rd, constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float3 sunDir = normalize(u.sunDirAlarm.xyz);
    float toward = max(dot(rd, sunDir), 0.0);
    float3 glow = float3(1.0, 0.89, 0.72)
        * (pow(toward, 6.0) * 0.20 * sunAmount(daylight)
           + pow(toward, 3.0) * 0.13 * duskAmount(daylight));
    glow += float3(0.55, 0.65, 0.85)
        * pow(toward, 8.0) * 0.06 * nightAmount(daylight);
    return horizonColor(u) + glow;
}

// Facteur de fog : exponentiel en distance (atteint 1 avant la
// distance de vue du palier, donc aucun bord de monde visible,
// même quand la qualité adaptative la réduit), plus une nappe
// basse qui épaissit près du sol, surtout la nuit et au
// crépuscule — le domaine semble posé dans sa brume de plan.
float fogFactor(float distMeters, float hitHeightMeters,
                constant Uniforms &u) {
    float viewDistance = min(u.viewportNearFar.w, u.misc.y);
    float ratio = clamp(distMeters / max(viewDistance, 1.0), 0.0, 1.0);
    float fog = 1.0 - exp(-pow(ratio, 2.8) * 2.0);
    fog = clamp(fog * 1.16, 0.0, 1.0);
    float daylight = u.camForwardDaylight.w;
    float lowMist = exp(-max(hitHeightMeters, 0.0) * 0.30)
        * (0.10 + 0.16 * nightAmount(daylight)
           + 0.10 * duskAmount(daylight))
        * smoothstep(5.0, 22.0, distMeters);
    return clamp(fog + (1.0 - fog) * lowMist, 0.0, 1.0);
}

// Grade final « Plan de casse » : épaule douce sur les hautes
// lumières (feu, alarme, reflets ne crament pas en blanc plat),
// contraste en S doux, saturation et chaleur relevées le jour
// (étalonnage doré de la référence), encre acier la nuit. Appliqué aux voxels, aux boîtes et aux particules pour
// que toutes les surfaces vivent dans le même plan. Le drawable
// est en bgra8Unorm : les couleurs sont déjà en espace écran,
// aucun gamma supplémentaire.
float3 gradeColor(float3 col, constant Uniforms &u) {
    col = col / (1.0 + max(col - 0.85, float3(0.0)) * 0.55);
    float daylight = u.camForwardDaylight.w;
    float day = dayAmount(daylight);
    float3 clamped = clamp(col, 0.0, 1.0);
    float3 sCurve = clamped * clamped * (3.0 - 2.0 * clamped);
    col = mix(col, sCurve, mix(0.16, 0.17, day));
    float lum = dot(col, float3(0.299, 0.587, 0.114));
    // Saturation monde sobre le jour : grandes surfaces calmes,
    // accents réservés à la grue, aux véhicules et au gameplay.
    // Contenue la nuit : mission 3 encre acier, orange non délavé.
    col = mix(float3(lum), col, mix(0.96, 1.04, day));
    float night = nightAmount(daylight);
    // Teinte chaude de jour, pointe acier la nuit, en un seul mix.
    float3 tint = mix(float3(0.93, 0.98, 1.07),
                      float3(1.05, 1.0, 0.92), day);
    col *= mix(float3(1.0), tint, max(night * 0.7, day * 0.85));
    return col;
}

// Spéculaire par matériau (force, brillance) : le métal, l'or, le
// marbre et les carreaux de piscine accrochent le soleil/la lune,
// le végétal et les tissus restent mats comme sur un plan.
float2 materialSpec(uint mRaw) {
    switch (baseMaterial(mRaw)) {
        case 11u: return float2(0.65, 64.0); // gold
        case 29u: case 30u: case 31u: case 32u: case 33u:
            return float2(0.55, 56.0); // peintures carrosserie/coque
        case 19u: return float2(0.50, 48.0); // emerald
        case 12u: return float2(0.55, 52.0); // metal (coque, conteneur)
        case 25u: return float2(0.45, 44.0); // poolTile
        case 10u: return float2(0.38, 44.0); // marble
        case 21u: return float2(0.30, 32.0); // cameraDark
        case 18u: return float2(0.16, 24.0); // terracotta émaillée
        case 24u: return float2(0.16, 28.0); // pavement (pavés polis)
        case 16u: return float2(0.14, 24.0); // asphalt (sheen rasant)
        case 9u:  return float2(0.14, 22.0); // roof
        case 6u:  return float2(0.18, 22.0); // wood (quai/pont)
        case 7u:  return float2(0.14, 20.0); // woodDark
        case 34u: return float2(0.10, 18.0); // stone (rocher/quai)
        case 3u:  return float2(0.08, 16.0); // concrete
        case 4u:  return float2(0.08, 16.0); // wallWhite
        case 23u: return float2(0.08, 16.0); // plaster
        case 1u: case 2u: case 13u: case 15u: case 17u:
        case 22u: case 26u: case 28u: case 35u:
            return float2(0.0, 8.0); // mats : végétal, terre, sable, tissus
        default:  return float2(0.04, 12.0);
    }
}

// Bruit de valeur 2D déterministe (nuages de plan, étoiles).
float hash21(float2 p) {
    int2 ip = int2(floor(p));
    uint h = uint(ip.x) * 374761393u + uint(ip.y) * 668265263u;
    h = (h ^ (h >> 13)) * 1274126177u;
    h = h ^ (h >> 16);
    return float(h & 1023u) / 1023.0;
}

float valueNoise(float2 p) {
    float2 ip = floor(p);
    float2 fp = p - ip;
    float2 w = fp * fp * (3.0 - 2.0 * fp);
    float a = hash21(ip);
    float b = hash21(ip + float2(1.0, 0.0));
    float c = hash21(ip + float2(0.0, 1.0));
    float d = hash21(ip + float2(1.0, 1.0));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

// Ciel réaliste (refonte demandée par Noam) : dégradé
// atmosphérique type Rayleigh selon l'heure du plan — lever du
// soleil doré sur la mer, jour bleu franc, crépuscule ambré, nuit
// profonde — diffusion de Mie autour du soleil, deux couches de
// nuages doux en fbm qui dérivent (basse cumulus éclairée par le
// soleil avec liseré argenté, haute voile cirrus), étoiles fines
// la nuit, disque solaire/lunaire sans anneau dessiné, horizon et
// brume de mer fondus dans la couleur du fog : aucun bord de
// monde visible. Coût borné par le palier qualité (misc.w) :
// octaves nuages 2 au palier bas, 3 au-dessus, cirrus seulement
// aux paliers supérieurs. Aucun uniform nouveau.
float3 skyColor(float3 rd, constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float time = u.cameraPosTime.w;
    float day = dayAmount(daylight);
    float dusk = duskAmount(daylight);
    float night = nightAmount(daylight);
    float3 sunDir = normalize(u.sunDirAlarm.xyz);
    float sunDot = max(dot(rd, sunDir), 0.0);
    float sunAzimuth = max(dot(normalize(float3(rd.x, 0.0, rd.z) + 1e-5),
                               normalize(float3(sunDir.x, 0.0, sunDir.z) + 1e-5)),
                           0.0);

    // Dégradé atmosphérique : zénith, mi-ciel, horizon. Au lever du
    // soleil (daylight ~0,78) et au crépuscule, l'horizon côté
    // soleil vire à l'orange/rose, l'opposé reste bleu-gris.
    float3 zenith = mix(float3(0.008, 0.014, 0.035),
                        float3(0.16, 0.38, 0.78), day);
    zenith = mix(zenith, float3(0.22, 0.30, 0.52), dusk * 0.65);
    float3 midSky = mix(float3(0.03, 0.05, 0.10),
                        float3(0.42, 0.62, 0.88), day);
    midSky = mix(midSky, float3(0.55, 0.48, 0.55), dusk * 0.6);
    float3 horizon = fogColor(rd, u);
    float warm = pow(sunAzimuth, 3.0)
        * (dusk * 0.85 + smoothstep(0.62, 0.82, daylight)
           * (1.0 - smoothstep(0.86, 1.0, daylight)) * 0.75);
    horizon = mix(horizon, float3(1.02, 0.55, 0.28),
                  warm * smoothstep(0.28, 0.0, rd.y));
    horizon = mix(horizon, float3(0.98, 0.72, 0.52),
                  warm * 0.45 * smoothstep(0.45, 0.05, rd.y));
    float h = clamp(rd.y, -0.05, 1.0);
    float3 col = mix(horizon, midSky, smoothstep(0.0, 0.22, h));
    col = mix(col, zenith, smoothstep(0.16, 0.75, h));

    // Diffusion de Mie : halo large et chaud autour du soleil,
    // renforcé quand il est bas (lever/coucher).
    float sunLow = 1.0 - clamp(sunDir.y, 0.0, 1.0);
    float3 mieCol = mix(float3(1.0, 0.88, 0.70),
                        float3(1.05, 0.52, 0.24), sunLow * 0.8);
    col += mieCol * (pow(sunDot, 8.0) * 0.10
                     + pow(sunDot, 64.0) * 0.22
                     + pow(sunDot, 350.0) * 0.45)
         * sunAmount(daylight) * (0.55 + 0.75 * sunLow);
    col += float3(0.55, 0.65, 0.88) * pow(sunDot, 90.0) * 0.08 * night;

    // Nuages : couche basse douce (fbm seuillé en douceur, jamais de
    // contour franc), éclairée côté soleil, ventre gris-bleu ;
    // voile cirrus étiré aux paliers supérieurs. Dérive lente.
    float cloudCover = 0.0;
    if (rd.y > 0.008) {
        float horizonFade = smoothstep(0.008, 0.14, rd.y);
        float2 cuv = rd.xz / (rd.y + 0.16) * 0.72
                   + float2(time * 0.005, time * 0.0018);
        float fbm = valueNoise(cuv) * 0.52
                  + valueNoise(cuv * 2.17 + 7.3) * 0.31;
        if (u.misc.w > 0.5) {
            fbm += valueNoise(cuv * 4.53 + 13.7) * 0.17;
        } else {
            fbm /= 0.83;
        }
        float density = smoothstep(0.50, 0.78, fbm);
        cloudCover = density * horizonFade;
        float lit = clamp(0.35 + 0.65 * pow(sunDot, 2.0)
                          + 0.35 * smoothstep(0.55, 0.85, fbm), 0.0, 1.0);
        float3 cloudLit = mix(float3(0.16, 0.18, 0.24),
                              float3(1.04, 1.0, 0.96), day);
        cloudLit = mix(cloudLit, float3(1.05, 0.66, 0.42),
                       warm * 0.75 + dusk * 0.35);
        float3 cloudShade = mix(float3(0.045, 0.055, 0.085),
                                float3(0.52, 0.60, 0.74), day);
        cloudShade = mix(cloudShade, float3(0.42, 0.36, 0.42),
                         dusk * 0.5);
        float3 cloudCol = mix(cloudShade, cloudLit, lit);
        // Liseré argenté/doré sur les bords minces côté soleil.
        float rim = smoothstep(0.50, 0.60, fbm)
                  * (1.0 - smoothstep(0.60, 0.78, fbm))
                  * pow(sunDot, 3.0);
        cloudCol += mieCol * rim * 0.55 * sunAmount(daylight);
        col = mix(col, cloudCol, cloudCover * 0.88);
        if (u.misc.w > 0.5) {
            float2 cir = float2(cuv.x * 0.35 + cuv.y * 1.4,
                                cuv.y * 2.6 - cuv.x * 0.2)
                       + float2(time * 0.003, 0.0);
            float cirrus = smoothstep(0.58, 0.85, valueNoise(cir))
                         * 0.16 * horizonFade
                         * smoothstep(0.08, 0.35, rd.y);
            float3 cirCol = mix(float3(0.10, 0.12, 0.18),
                                float3(1.0, 0.97, 0.94), day);
            cirCol = mix(cirCol, float3(1.0, 0.70, 0.50), warm * 0.7);
            col = mix(col, cirCol, cirrus * (1.0 - cloudCover));
            cloudCover = clamp(cloudCover + cirrus, 0.0, 1.0);
        }
    }

    // Étoiles fines, deux échelles, scintillement léger, voie
    // lactée suggérée par un voile de bruit la nuit profonde.
    if (night > 0.01 && rd.y > 0.02) {
        float starFade = night * (1.0 - cloudCover)
                       * smoothstep(0.02, 0.22, rd.y);
        for (int layer = 0; layer < 2; layer++) {
            float scale = layer == 0 ? 34.0 : 61.0;
            float2 suv = rd.xz / (rd.y + 0.45) * scale
                       + float(layer) * 19.7;
            float2 cell = floor(suv);
            float starHash = hash21(cell + 31.7);
            float2 starPos = float2(hash21(cell + 3.1),
                                    hash21(cell + 17.9)) * 0.7 + 0.15;
            float starDist = length(fract(suv) - starPos);
            float star = step(0.988, starHash)
                * smoothstep(0.09, 0.01, starDist);
            float twinkle = 0.8 + 0.2 * sin(time * 1.7 + starHash * 80.0);
            col += float3(0.92, 0.94, 0.98) * star * twinkle * starFade
                 * (layer == 0 ? 0.85 : 0.45);
        }
        float milky = valueNoise(rd.xz / (rd.y + 0.5) * 2.2 + 4.0);
        col += float3(0.45, 0.52, 0.70) * smoothstep(0.55, 0.9, milky)
             * 0.05 * starFade;
    }

    // Disque solaire petit et intense / lune pâle à mers sombres
    // suggérées par bruit, aucun anneau dessiné.
    float disc = smoothstep(0.99955, 0.99985, sunDot);
    float3 discCol = mix(float3(0.88, 0.91, 0.96),
                         float3(1.05, 0.94, 0.80),
                         sunAmount(daylight));
    discCol = mix(discCol, float3(1.06, 0.58, 0.30), sunLow * 0.55
                  * sunAmount(daylight));
    float discStrength = mix(0.75 * night, 1.6, sunAmount(daylight));
    float maria = mix(1.0, 0.82 + 0.18 * valueNoise(rd.xz * 90.0),
                      night);
    col += discCol * disc * discStrength * maria
         * (1.0 - cloudCover * 0.9);
    return col;
}

// Matériau d'un voxel dans le stockage creux : index de briques
// 16^3, atlas des briques allouées, recettes sentinelles.
uint brickCode(texture3d<uint, access::read> indexTex, int3 voxel) {
    int3 b = voxel >> 4;
    return indexTex.read(uint3(uint(b.x), uint(b.z), uint(b.y))).x;
}

uint voxelMaterial(texture3d<uint, access::read> atlas,
                   texture3d<uint, access::read> indexTex,
                   constant RecipeGPU *recipes,
                   constant Uniforms &u, int3 voxel) {
    int3 dims = int3(int(u.gridDims.x), int(u.gridDims.y),
                     int(u.gridDims.z));
    if (voxel.x < 0 || voxel.x >= dims.x || voxel.y < 0
        || voxel.y >= dims.y || voxel.z < 0 || voxel.z >= dims.z) {
        return 0u;
    }
    uint code = brickCode(indexTex, voxel);
    if (code == 0u) return 0u;
    int3 local = voxel & 15;
    if (code >= 8192u) {
        RecipeGPU r = recipes[code - 8192u];
        if (r.a.x == 0u) return r.a.y;
        if (r.a.x == 2u) return recipeLayerMaterial(r, local.y);
        int top = int(r.b.x) - 1;
        if (local.y > top) return 0u;
        if (local.y < top) return r.a.y;
        if (r.a.w != 0u
            && local.x >= int(r.b.y & 255u)
            && local.x <= int((r.b.y >> 8) & 255u)
            && local.z >= int(r.b.z & 255u)
            && local.z <= int((r.b.z >> 8) & 255u)) {
            // 255 = overlay d'air (ouverture de bassin dans la
            // couche de surface sentinelle).
            return r.a.w == 255u ? 0u : r.a.w;
        }
        return r.a.z;
    }
    uint slot = code - 1u;
    // Atlas 32 x 16 tuiles : décalages, aucune division/modulo.
    uint layer = slot >> 9;
    uint inLayer = slot & 511u;
    uint tileX = inLayer & 31u;
    uint tileZ = inLayer >> 5;
    return atlas.read(uint3(tileX * 16u + uint(local.x),
                            tileZ * 16u + uint(local.z),
                            layer * 16u + uint(local.y))).x;
}

// Occlusion ambiante voxel : les voisins de la couche juste devant
// la face touchée assombrissent les bords et les coins (plinthes,
// angles de pièce, dessous de toit, tas de gravats). 4 lectures au
// palier bas (arêtes), 8 aux paliers supérieurs (+ coins). Le
// verre, l'eau et le feu n'occluent pas.
bool aoOccupied(texture3d<uint, access::read> atlas,
                texture3d<uint, access::read> indexTex,
                constant RecipeGPU *recipes,
                constant Uniforms &u, int3 voxel) {
    uint m = voxelMaterial(atlas, indexTex, recipes, u, voxel);
    if (m == 0u || m == 27u || m == 14u) return false;
    return baseMaterial(m) != 8u;
}

float voxelAO(texture3d<uint, access::read> atlas,
              texture3d<uint, access::read> indexTex,
              constant RecipeGPU *recipes, int3 voxel,
              float3 normal, float3 hitPosVox, constant Uniforms &u) {
    int3 front = voxel + int3(int(normal.x), int(normal.y),
                              int(normal.z));
    int3 axisU;
    int3 axisV;
    float fu;
    float fv;
    float3 a = fabs(normal);
    if (a.y >= a.x && a.y >= a.z) {
        axisU = int3(1, 0, 0); axisV = int3(0, 0, 1);
        fu = fract1(hitPosVox.x); fv = fract1(hitPosVox.z);
    } else if (a.x >= a.z) {
        axisU = int3(0, 0, 1); axisV = int3(0, 1, 0);
        fu = fract1(hitPosVox.z); fv = fract1(hitPosVox.y);
    } else {
        axisU = int3(1, 0, 0); axisV = int3(0, 1, 0);
        fu = fract1(hitPosVox.x); fv = fract1(hitPosVox.y);
    }
    float occU = (aoOccupied(atlas, indexTex, recipes, u, front - axisU) ? (1.0 - fu) : 0.0)
               + (aoOccupied(atlas, indexTex, recipes, u, front + axisU) ? fu : 0.0);
    float occV = (aoOccupied(atlas, indexTex, recipes, u, front - axisV) ? (1.0 - fv) : 0.0)
               + (aoOccupied(atlas, indexTex, recipes, u, front + axisV) ? fv : 0.0);
    float occ = occU * 0.42 + occV * 0.42;
    if (u.misc.w > 0.5) {
        float occC = (aoOccupied(atlas, indexTex, recipes, u, front - axisU - axisV)
                          ? (1.0 - fu) * (1.0 - fv) : 0.0)
                   + (aoOccupied(atlas, indexTex, recipes, u, front + axisU - axisV)
                          ? fu * (1.0 - fv) : 0.0)
                   + (aoOccupied(atlas, indexTex, recipes, u, front - axisU + axisV)
                          ? (1.0 - fu) * fv : 0.0)
                   + (aoOccupied(atlas, indexTex, recipes, u, front + axisU + axisV)
                          ? fu * fv : 0.0);
        occ += occC * 0.34;
    }
    return clamp(1.0 - occ * 0.58, 0.42, 1.0);
}

// ---------------------------------------------------------------------------
// DDA voxel (Amanatides & Woo).
// ro / rd / dist sont en unités voxel (rd normalisé, échelle uniforme donc
// même direction qu'en mètres). distMeters = dist * voxelSize.
//
// Mode normal : traverse verre/eau en accumulant jusqu'à 3 couches
// semi-transparentes (une couche = une entrée dans le matériau, les voxels
// contigus du même matériau ne comptent qu'une fois), s'arrête au premier
// voxel opaque (feu inclus).
// Mode ombre (shadowMode) : ignore verre/eau/feu, s'arrête au premier
// voxel opaque, n'accumule rien.
// ---------------------------------------------------------------------------
struct TraceResult {
    bool   hit;
    uint   mat;
    int3   voxel;
    float3 normal;
    float  dist;          // distance d'entrée dans le voxel opaque (voxels)
    float3 transColor;    // couleur accumulée des couches transparentes
    float  transmittance; // 1 = rien traversé, 0 = tout absorbé
    float  transDist;     // distance de la 1re couche transparente (voxels)
    bool   hasTrans;
};

bool brickEmpty(texture3d<uint, access::read> indexTex, int3 voxel) {
    return brickCode(indexTex, voxel) == 0u;
}

// Avance l'état DDA jusqu'à la sortie d'un bloc vide aligné
// [blockMin, blockMin + blockSize). Recalcule voxel, t, normale et
// tMax depuis ro/rd : pas de dérive accumulée d'un saut à l'autre.
void skipBox(float3 ro, float3 rd, int3 blockMin, int3 blockMax,
             thread int3 &voxel, thread float3 &tMax,
             float3 tDelta, thread float &t,
             thread float3 &normal) {
    float3 bMin = float3(float(blockMin.x), float(blockMin.y),
                         float(blockMin.z));
    float3 bMax = float3(float(blockMax.x), float(blockMax.y),
                         float(blockMax.z));
    float3 tExitAxis = float3(
        rd.x > 0.0 ? (bMax.x - ro.x) * tDelta.x
            : (rd.x < 0.0 ? (ro.x - bMin.x) * tDelta.x : 1.0e30f),
        rd.y > 0.0 ? (bMax.y - ro.y) * tDelta.y
            : (rd.y < 0.0 ? (ro.y - bMin.y) * tDelta.y : 1.0e30f),
        rd.z > 0.0 ? (bMax.z - ro.z) * tDelta.z
            : (rd.z < 0.0 ? (ro.z - bMin.z) * tDelta.z : 1.0e30f));
    float tExit = min(tExitAxis.x, min(tExitAxis.y, tExitAxis.z));
    if (tExit <= t) {
        // Rayon exactement sur un plan du bloc (origine sur une
        // frontière de brique, direction quasi parallèle) : la sortie
        // calculée est derrière nous et sauter ferait osciller le
        // DDA. Un pas voxel simple garantit la progression.
        if (tMax.x <= tMax.y && tMax.x <= tMax.z) {
            voxel.x += rd.x > 0.0 ? 1 : -1;
            normal = float3(rd.x > 0.0 ? -1.0 : 1.0, 0.0, 0.0);
            tMax.x += tDelta.x;
        } else if (tMax.y <= tMax.z) {
            voxel.y += rd.y > 0.0 ? 1 : -1;
            normal = float3(0.0, rd.y > 0.0 ? -1.0 : 1.0, 0.0);
            tMax.y += tDelta.y;
        } else {
            voxel.z += rd.z > 0.0 ? 1 : -1;
            normal = float3(0.0, 0.0, rd.z > 0.0 ? -1.0 : 1.0);
            tMax.z += tDelta.z;
        }
        return;
    }
    float3 p = ro + rd * (tExit + 0.001f);
    voxel = int3(int(floor(p.x)), int(floor(p.y)), int(floor(p.z)));
    // L'arrondi flottant peut placer le voxel d'atterrissage un cran
    // hors du bloc sur un axe non-sortie (rayon rasant un plan) :
    // on le ramène dans l'emprise du bloc avant de forcer l'axe de
    // sortie, sinon le saut suivant peut repartir en arrière.
    voxel = clamp(voxel, blockMin, blockMax - 1);
    if (tExitAxis.x <= tExitAxis.y && tExitAxis.x <= tExitAxis.z) {
        voxel.x = rd.x > 0.0 ? blockMax.x : blockMin.x - 1;
        normal = float3(rd.x > 0.0 ? -1.0 : 1.0, 0.0, 0.0);
    } else if (tExitAxis.y <= tExitAxis.z) {
        voxel.y = rd.y > 0.0 ? blockMax.y : blockMin.y - 1;
        normal = float3(0.0, rd.y > 0.0 ? -1.0 : 1.0, 0.0);
    } else {
        voxel.z = rd.z > 0.0 ? blockMax.z : blockMin.z - 1;
        normal = float3(0.0, 0.0, rd.z > 0.0 ? -1.0 : 1.0);
    }
    t = tExit;
    tMax = float3(
        rd.x == 0.0 ? 1.0e30f
            : ((rd.x > 0.0 ? (float(voxel.x) + 1.0 - ro.x)
                           : (ro.x - float(voxel.x))) * tDelta.x),
        rd.y == 0.0 ? 1.0e30f
            : ((rd.y > 0.0 ? (float(voxel.y) + 1.0 - ro.y)
                           : (ro.y - float(voxel.y))) * tDelta.y),
        rd.z == 0.0 ? 1.0e30f
            : ((rd.z > 0.0 ? (float(voxel.z) + 1.0 - ro.z)
                           : (ro.z - float(voxel.z))) * tDelta.z));
}

void skipEmptyBlock(float3 ro, float3 rd, int3 blockMin, int blockSize,
                    thread int3 &voxel, thread float3 &tMax,
                    float3 tDelta, thread float &t,
                    thread float3 &normal) {
    skipBox(ro, rd, blockMin, blockMin + blockSize, voxel, tMax,
            tDelta, t, normal);
}

TraceResult traceVoxels(texture3d<uint, access::read> atlas,
                               texture3d<uint, access::read> indexTex,
                               constant RecipeGPU *recipes,
                               float3 ro, float3 rd, float maxDist,
                               int maxSteps, bool shadowMode,
                               constant Uniforms &u) {
    TraceResult res;
    res.hit = false;
    res.mat = 0u;
    res.voxel = int3(0, 0, 0);
    res.normal = float3(0.0, 1.0, 0.0);
    res.dist = maxDist;
    res.transColor = float3(0.0, 0.0, 0.0);
    res.transmittance = 1.0;
    res.transDist = maxDist;
    res.hasTrans = false;

    int3 dims = int3(int(u.gridDims.x), int(u.gridDims.y), int(u.gridDims.z));
    float3 dimsF = float3(float(dims.x), float(dims.y), float(dims.z));

    // Intersection dalle avec la boîte du monde [0, dims] : borne la marche
    // et rejette les rayons qui manquent le monde.
    float tEnter = 0.0;
    float tExit = maxDist;
    // Axe X
    if (rd.x == 0.0) {
        if (ro.x < 0.0 || ro.x > dimsF.x) return res;
    } else {
        float t1 = (0.0 - ro.x) / rd.x;
        float t2 = (dimsF.x - ro.x) / rd.x;
        tEnter = max(tEnter, min(t1, t2));
        tExit = min(tExit, max(t1, t2));
    }
    // Axe Y
    if (rd.y == 0.0) {
        if (ro.y < 0.0 || ro.y > dimsF.y) return res;
    } else {
        float t1 = (0.0 - ro.y) / rd.y;
        float t2 = (dimsF.y - ro.y) / rd.y;
        tEnter = max(tEnter, min(t1, t2));
        tExit = min(tExit, max(t1, t2));
    }
    // Axe Z
    if (rd.z == 0.0) {
        if (ro.z < 0.0 || ro.z > dimsF.z) return res;
    } else {
        float t1 = (0.0 - ro.z) / rd.z;
        float t2 = (dimsF.z - ro.z) / rd.z;
        tEnter = max(tEnter, min(t1, t2));
        tExit = min(tExit, max(t1, t2));
    }
    if (tExit < tEnter || tExit < 0.0) return res;
    float limit = min(maxDist, tExit);

    int3 voxel = int3(int(floor(ro.x)), int(floor(ro.y)), int(floor(ro.z)));
    int3 step = int3(rd.x > 0.0 ? 1 : -1,
                     rd.y > 0.0 ? 1 : -1,
                     rd.z > 0.0 ? 1 : -1);
    float3 tDelta = float3(rd.x == 0.0 ? 1.0e30f : fabs(1.0 / rd.x),
                           rd.y == 0.0 ? 1.0e30f : fabs(1.0 / rd.y),
                           rd.z == 0.0 ? 1.0e30f : fabs(1.0 / rd.z));
    float3 tMax = float3(
        rd.x == 0.0 ? 1.0e30f
            : ((rd.x > 0.0 ? (float(voxel.x) + 1.0 - ro.x)
                           : (ro.x - float(voxel.x))) * tDelta.x),
        rd.y == 0.0 ? 1.0e30f
            : ((rd.y > 0.0 ? (float(voxel.y) + 1.0 - ro.y)
                           : (ro.y - float(voxel.y))) * tDelta.y),
        rd.z == 0.0 ? 1.0e30f
            : ((rd.z > 0.0 ? (float(voxel.z) + 1.0 - ro.z)
                           : (ro.z - float(voxel.z))) * tDelta.z));

    // Normale initiale (caméra dans un voxel solide) : face dominante.
    float3 normal = float3(0.0, 1.0, 0.0);
    float ax = fabs(rd.x);
    float ay = fabs(rd.y);
    float az = fabs(rd.z);
    if (ax >= ay && ax >= az) {
        normal = float3(rd.x > 0.0 ? -1.0 : 1.0, 0.0, 0.0);
    } else if (ay >= az) {
        normal = float3(0.0, rd.y > 0.0 ? -1.0 : 1.0, 0.0);
    } else {
        normal = float3(0.0, 0.0, rd.z > 0.0 ? -1.0 : 1.0);
    }

    float3 sunDir = normalize(u.sunDirAlarm.xyz);
    float t = 0.0;
    uint prevMat = 0u;
    int layers = 0;

    // Caméra hors du monde (orbite menu) : on démarre à l'entrée de
    // la boîte au lieu de marcher voxel par voxel dans le vide.
    if (tEnter > 0.0) {
        float3 p = ro + rd * (tEnter + 0.001f);
        voxel = int3(int(floor(p.x)), int(floor(p.y)), int(floor(p.z)));
        t = tEnter;
        tMax = float3(
            rd.x == 0.0 ? 1.0e30f
                : ((rd.x > 0.0 ? (float(voxel.x) + 1.0 - ro.x)
                               : (ro.x - float(voxel.x))) * tDelta.x),
            rd.y == 0.0 ? 1.0e30f
                : ((rd.y > 0.0 ? (float(voxel.y) + 1.0 - ro.y)
                               : (ro.y - float(voxel.y))) * tDelta.y),
            rd.z == 0.0 ? 1.0e30f
                : ((rd.z > 0.0 ? (float(voxel.z) + 1.0 - ro.z)
                               : (ro.z - float(voxel.z))) * tDelta.z));
    }

    // Cache de brique Phase 0 : une seule lecture d'index par
    // brique traversée, recette/tuile atlas décodées une fois.
    int3 cachedBrick = int3(-1000000, -1000000, -1000000);
    uint cachedCode = 0u;
    RecipeGPU cachedRecipe;
    cachedRecipe.a = uint4(0u);
    cachedRecipe.b = uint4(0u);
    cachedRecipe.c = uint4(0u);
    cachedRecipe.d = uint4(0u);
    uint3 cachedTile = uint3(0u);

    for (int i = 0; i < 1600; i++) {
        if (i >= maxSteps) break;
        if (t > limit) break;

        bool inside = voxel.x >= 0 && voxel.x < dims.x
                   && voxel.y >= 0 && voxel.y < dims.y
                   && voxel.z >= 0 && voxel.z < dims.z;
        bool skipAfter = false;
        int3 skipMin = int3(0);
        int3 skipMax = int3(0);
        if (inside) {
            int3 brick = int3(voxel.x >> 4, voxel.y >> 4, voxel.z >> 4);
            if (brick.x != cachedBrick.x || brick.y != cachedBrick.y
                || brick.z != cachedBrick.z) {
                cachedBrick = brick;
                cachedCode = indexTex.read(
                    uint3(uint(brick.x), uint(brick.z),
                          uint(brick.y))).x;
                if (cachedCode >= 8192u) {
                    cachedRecipe = recipes[cachedCode - 8192u];
                } else if (cachedCode != 0u) {
                    uint slot = cachedCode - 1u;
                    cachedTile = uint3((slot & 31u) * 16u,
                                       ((slot >> 5) & 15u) * 16u,
                                       (slot >> 9) * 16u);
                }
            }
            int3 blockMin = brick * 16;
            int3 blockMax = blockMin + 16;
            int3 local = voxel - blockMin;
            if (cachedCode == 0u) {
                skipEmptyBlock(ro, rd, blockMin, 16, voxel, tMax,
                               tDelta, t, normal);
                prevMat = 0u;
                continue;
            }
            uint m = 0u;
            if (cachedCode >= 8192u) {
                RecipeGPU r = cachedRecipe;
                if (r.a.x == 0u) {
                    // Uniforme : hit/layer immédiat, puis saut de
                    // toute la brique si transparent/feu.
                    m = r.a.y;
                    if (m == 0u) {
                        skipEmptyBlock(ro, rd, blockMin, 16, voxel,
                                       tMax, tDelta, t, normal);
                        prevMat = 0u;
                        continue;
                    }
                    skipAfter = true;
                    skipMin = blockMin;
                    skipMax = blockMax;
                } else if (r.a.x == 1u) {
                    int top = int(r.b.x) - 1;
                    if (local.y > top) {
                        // Air au-dessus des strates : saut O(1) de
                        // la boîte d'air, sortie horizontale ou
                        // descente sur le plan de surface. C'est
                        // le rayon rasant sol qui coûtait 200-500
                        // pas voxel par voxel.
                        int3 airMin = int3(blockMin.x,
                                           blockMin.y + top + 1,
                                           blockMin.z);
                        skipBox(ro, rd, airMin, blockMax, voxel, tMax,
                                tDelta, t, normal);
                        prevMat = 0u;
                        continue;
                    } else if (local.y < top) {
                        m = r.a.y;
                        if (m == 0u) {
                            int3 fillMax = int3(blockMax.x,
                                                blockMin.y + top,
                                                blockMax.z);
                            skipBox(ro, rd, blockMin, fillMax, voxel,
                                    tMax, tDelta, t, normal);
                            prevMat = 0u;
                            continue;
                        }
                        skipAfter = true;
                        skipMin = blockMin;
                        skipMax = int3(blockMax.x, blockMin.y + top,
                                       blockMax.z);
                    } else {
                        bool inRect = r.a.w != 0u
                            && local.x >= int(r.b.y & 255u)
                            && local.x <= int((r.b.y >> 8) & 255u)
                            && local.z >= int(r.b.z & 255u)
                            && local.z <= int((r.b.z >> 8) & 255u);
                        m = inRect
                            ? (r.a.w == 255u ? 0u : r.a.w) : r.a.z;
                        if (m == 0u && inRect) {
                            // Ouverture d'air rectangulaire dans
                            // la couche de surface (bassin).
                            int3 rectMin = int3(
                                blockMin.x + int(r.b.y & 255u),
                                voxel.y,
                                blockMin.z + int(r.b.z & 255u));
                            int3 rectMax = int3(
                                blockMin.x + int((r.b.y >> 8) & 255u) + 1,
                                voxel.y + 1,
                                blockMin.z + int((r.b.z >> 8) & 255u) + 1);
                            skipBox(ro, rd, rectMin, rectMax, voxel,
                                    tMax, tDelta, t, normal);
                            prevMat = 0u;
                            continue;
                        }
                        // Surface homogène sans overlay : après
                        // hit/layer, sauter la couche entière.
                        if (r.a.w == 0u) {
                            skipAfter = true;
                            skipMin = int3(blockMin.x, voxel.y,
                                           blockMin.z);
                            skipMax = int3(blockMax.x, voxel.y + 1,
                                           blockMax.z);
                        }
                    }
                } else if (r.a.x == 2u) {
                    // Couches généralisées : matériau de la couche,
                    // saut de la couche entière après traitement.
                    m = recipeLayerMaterial(r, local.y);
                    skipAfter = true;
                    skipMin = int3(blockMin.x, voxel.y, blockMin.z);
                    skipMax = int3(blockMax.x, voxel.y + 1, blockMax.z);
                    if (m == 0u) {
                        skipBox(ro, rd, skipMin, skipMax, voxel, tMax,
                                tDelta, t, normal);
                        prevMat = 0u;
                        continue;
                    }
                } else {
                    m = voxelMaterial(atlas, indexTex, recipes, u, voxel);
                }
            } else {
                m = atlas.read(uint3(cachedTile.x + uint(local.x),
                                     cachedTile.y + uint(local.z),
                                     cachedTile.z + uint(local.y))).x;
            }
            if (m != 0u) {
                bool isGlassOrWater = (baseMaterial(m) == 8u || m == 14u);
                if (shadowMode) {
                    if (!isGlassOrWater && m != 27u) {
                        res.hit = true;
                        res.mat = m;
                        res.voxel = voxel;
                        res.normal = normal;
                        res.dist = t;
                        return res;
                    }
                } else if (isGlassOrWater) {
                    if (m != prevMat && layers < 3) {
                        layers += 1;
                        if (!res.hasTrans) {
                            res.hasTrans = true;
                            res.transDist = t;
                        }
                        float alpha = materialAlpha(m);
                        float3 hitP = ro + rd * t;
                        float3 base = texturedMaterialColor(
                            m, faceUV(hitP, normal), hitP,
                            t * u.gridDims.w, u.misc.w,
                            u.cameraPosTime.w);
                        // Eau : la normale de surface ondule, le
                        // reflet bouge comme sur la piscine du plan.
                        float3 shadeNormal = normal;
                        if (m == 14u && normal.y > 0.5) {
                            float wtime = u.cameraPosTime.w;
                            shadeNormal = normalize(float3(
                                sin(hitP.x * 2.1 + wtime * 1.7) * 0.09,
                                1.0,
                                cos(hitP.z * 1.9 + wtime * 1.3) * 0.09));
                        }
                        float diffuse = max(dot(shadeNormal, sunDir), 0.0);
                        float3 shaded = base * (ambientLight(shadeNormal, u)
                            + sunLightColor(u) * diffuse * 0.6)
                            + base * 0.15;
                        // Fresnel + reflet du soleil/de la lune :
                        // le verre et l'eau accrochent le ciel en
                        // incidence rasante au lieu d'être un voile
                        // plat. Plus fort la nuit (lune sur la
                        // piscine, vitres de la villa éclairées par
                        // le feu derrière).
                        float fresnel = pow(clamp(1.0 - fabs(dot(rd, shadeNormal)),
                                                  0.0, 1.0), 3.0);
                        float3 skyTint = mix(float3(0.20, 0.26, 0.38),
                                             float3(0.60, 0.76, 0.92),
                                             dayAmount(u.camForwardDaylight.w));
                        shaded += skyTint * fresnel
                            * (baseMaterial(m) == 8u ? 0.62 : 0.48);
                        // Reflet soleil/lune : point dur + chemin
                        // large sur l'eau du bassin (et la piscine),
                        // reflet franc sur les vitres.
                        float refl = max(dot(reflect(rd, shadeNormal),
                                             sunDir), 0.0);
                        float glint = pow(refl, m == 14u ? 90.0 : 70.0);
                        float path = (m == 14u)
                            ? pow(refl, 8.0) * 0.14 : 0.0;
                        shaded += sunLightColor(u) * (glint
                            * (m == 14u ? 1.1 : 0.75) + path);
                        res.transColor += res.transmittance * alpha * shaded;
                        res.transmittance *= (1.0 - alpha);
                    }
                } else {
                    res.hit = true;
                    res.mat = m;
                    res.voxel = voxel;
                    res.normal = normal;
                    res.dist = t;
                    return res;
                }
            }
            if (skipAfter) {
                // Matériau homogène déjà traité (hit opaque serait
                // sorti, transparent/feu accumulé une fois) :
                // sortir de la zone d'un coup.
                skipBox(ro, rd, skipMin, skipMax, voxel, tMax,
                        tDelta, t, normal);
                prevMat = m;
                continue;
            }
            prevMat = m;
        } else {
            prevMat = 0u;
        }

        // Avance vers le voxel suivant (plus petit tMax).
        if (tMax.x < tMax.y && tMax.x < tMax.z) {
            voxel.x += step.x;
            t = tMax.x;
            tMax.x += tDelta.x;
            normal = float3(step.x > 0 ? -1.0 : 1.0, 0.0, 0.0);
        } else if (tMax.y < tMax.z) {
            voxel.y += step.y;
            t = tMax.y;
            tMax.y += tDelta.y;
            normal = float3(0.0, step.y > 0 ? -1.0 : 1.0, 0.0);
        } else {
            voxel.z += step.z;
            t = tMax.z;
            tMax.z += tDelta.z;
            normal = float3(0.0, 0.0, step.z > 0 ? -1.0 : 1.0);
        }
    }
    return res;
}

// ---------------------------------------------------------------------------
// Passe ray-marching plein écran
// ---------------------------------------------------------------------------
constant float2 kFullscreenCorners[3] = {
    float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0)
};

vertex float4 raymarchVertex(uint vid [[vertex_id]]) {
    float2 p = kFullscreenCorners[vid];
    return float4(p.x, p.y, 0.0, 1.0);
}

struct RaymarchOut {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

// Décor périphérique analytique, non destructible : mer continue
// au sud et au-delà des bords, collines lointaines côté terre.
// Aucun voxel, aucune RAM de grille, pas de coupure dans le vide.
float3 decorColor(float3 roMeters, float3 rd, constant Uniforms &u,
                  thread float &distMeters) {
    float daylight = u.camForwardDaylight.w;
    float time = u.cameraPosTime.w;
    // Mer : plan y = 3,15 m, visible au sud de la plage et hors
    // emprise. Reflets soleil/lune, houle douce basse fréquence.
    if (rd.y < -0.001) {
        float t = (3.15 - roMeters.y) / rd.y;
        if (t > 0.0) {
            float3 p = roMeters + rd * t;
            // Mer analytique du plan littéral 1920x1536 :
            // mêmes rects que StreamWorld.coastWaterRects
            // (baie centrale, mers de bord, chenal hangar, caps),
            // île villa exclue par construction des 4 rects.
            bool sea = p.z > 1504.0 || p.x > 1888.0
                || p.x < 32.0 || p.z < 32.0
                || (p.x > 608.0 && p.x < 1312.0 && p.z > 416.0 && p.z < 672.0)
                || (p.x > 608.0 && p.x < 832.0 && p.z > 672.0 && p.z < 864.0)
                || (p.x > 1088.0 && p.x < 1312.0 && p.z > 672.0 && p.z < 864.0)
                || (p.x > 608.0 && p.x < 1312.0 && p.z > 864.0 && p.z < 1120.0)
                || (p.x < 192.0 && p.z > 192.0 && p.z < 384.0)
                || (p.x < 608.0 && p.z > 640.0 && p.z < 672.0)
                || (p.x > 1216.0 && p.x < 1376.0 && p.z > 32.0 && p.z < 128.0)
                || (p.x > 1696.0 && p.x < 1856.0 && p.z > 32.0 && p.z < 160.0);
            if (sea) {
                distMeters = t;
                float wave = sin(p.x * 0.55 + time * 0.9)
                           + sin(p.z * 0.42 - time * 0.7);
                float3 sea = mix(float3(0.015, 0.05, 0.10),
                                 float3(0.05, 0.32, 0.52),
                                 dayAmount(daylight));
                sea = mix(sea, float3(0.55, 0.34, 0.24),
                          duskAmount(daylight) * 0.55);
                sea += float3(0.03, 0.05, 0.05) * wave
                     * dayAmount(daylight);
                float3 sunDir = normalize(u.sunDirAlarm.xyz);
                float3 n = normalize(float3(
                    sin(p.x * 0.8 + time) * 0.06, 1.0,
                    cos(p.z * 0.7 - time * 0.8) * 0.06));
                float glint = pow(max(dot(reflect(rd, n), sunDir),
                                      0.0), 120.0);
                sea += sunLightColor(u) * glint * 1.4;
                float fog = fogFactor(t, 3.15, u);
                return mix(sea, fogColor(rd, u),
                           clamp(fog * 0.85, 0.0, 1.0));
            }
        }
    }
    // Collines côté terre : silhouette basse par azimut, fondue
    // dans la brume, jamais au sud (mer).
    float azimuth = atan2(rd.x, -rd.z);
    float ridge = 0.025 + 0.035 * valueNoise(float2(azimuth * 2.4, 3.7))
                + 0.018 * valueNoise(float2(azimuth * 6.1, 9.2));
    if (rd.z < 0.35 && rd.y > -0.01 && rd.y < ridge) {
        distMeters = 190.0;
        float3 hill = mix(float3(0.03, 0.05, 0.07),
                          float3(0.30, 0.42, 0.34),
                          dayAmount(daylight));
        hill = mix(hill, float3(0.45, 0.34, 0.30),
                   duskAmount(daylight) * 0.5);
        float edge = smoothstep(ridge, ridge - 0.012, rd.y);
        return mix(skyColor(rd, u), mix(hill, fogColor(rd, u), 0.55),
                   edge);
    }
    distMeters = 220.0;
    return skyColor(rd, u);
}

fragment RaymarchOut raymarchFragment(float4 fragPos [[position]],
                                      constant Uniforms &u [[buffer(0)]],
                                      constant float4 *fireLights [[buffer(1)]],
                                      constant RecipeGPU *recipes [[buffer(2)]],
                                      texture3d<uint, access::read> atlas [[texture(0)]],
                                      texture3d<uint, access::read> indexTex [[texture(1)]]) {
    float voxelSize = u.gridDims.w;
    float nearZ = u.viewportNearFar.z;
    float farZ = u.viewportNearFar.w;
    float time = u.cameraPosTime.w;
    float daylight = u.camForwardDaylight.w;

    float2 uv = fragPos.xy / u.viewportNearFar.xy;
    float ndcX = uv.x * 2.0 - 1.0;
    float ndcY = 1.0 - uv.y * 2.0;
    float tanHalf = u.camRightTan.w;
    float aspect = u.camUpAspect.w;
    float3 forward = normalize(u.camForwardDaylight.xyz);
    float3 rd = normalize(forward
        + u.camRightTan.xyz * (ndcX * aspect * tanHalf)
        + u.camUpAspect.xyz * (ndcY * tanHalf));
    float3 ro = u.cameraPosTime.xyz / voxelSize; // en voxels

    float viewDistance = min(farZ, u.misc.y);
    TraceResult hit = traceVoxels(atlas, indexTex, recipes, ro, rd,
                                  viewDistance / voxelSize, 1600, false, u);

    float3 behind;
    float depthDistMeters;
    if (hit.hit) {
        float distMeters = hit.dist * voxelSize;
        float3 n = hit.normal;
        float3 hitPosVox = ro + rd * hit.dist;
        // Texture d'origine, intact ou gravat posé : même fonction.
        float3 base = texturedMaterialColor(hit.mat,
                                            faceUV(hitPosVox, n),
                                            hitPosVox, distMeters,
                                            u.misc.w, time);
        float3 sunDir = normalize(u.sunDirAlarm.xyz);
        float3 col;

        if (hit.mat == 27u) {
            // Feu : émissif orange, cœur clair en bas de voxel,
            // pointe rouge en haut, scintillement qui remonte
            // (hash voxel + temps). C'est la seule source chaude
            // du plan avec l'alarme.
            int tick = int(time * 9.0);
            float flicker = hash01(hit.voxel + int3(tick, tick * 3, 0));
            float rise = fract1(hitPosVox.y);
            float3 fireCol = mix(float3(1.0, 0.72, 0.22),
                                 float3(1.0, 0.30, 0.04), rise);
            fireCol = mix(fireCol, float3(1.0, 0.55, 0.12), flicker);
            col = fireCol * (1.35 + 0.75 * flicker);
        } else {
            // Occlusion ambiante voxel (angles, plinthes, dessous
            // de toit) : elle creuse le plan sans texture.
            // LOD 28 m : AO et ombre secondaires coupées, fog prend le relais.
            float ao = distMeters < 28.0
                ? voxelAO(atlas, indexTex, recipes, hit.voxel, n, hitPosVox, u)
                : 1.0;

            // Diffuse enveloppée : le terminateur soleil/ombre
            // n'est pas un trait de scie, mais le contraste du
            // plan reste franc (exposant > 1).
            float ndotl = dot(n, sunDir);
            float diffuse = pow(clamp((ndotl + 0.22) / 1.22, 0.0, 1.0),
                                1.15);
            float directAmount = max(sunAmount(daylight),
                                     nightAmount(daylight) * 0.8);

            // Ombre portée : second DDA hiérarchique vers le
            // soleil/la lune, distance bornée par le palier
            // qualité (10/13/16 m). Douceur sans second rayon :
            // un occluseur proche assombrit fort (contact), un
            // occluseur loin assombrit peu (pénombre), et
            // l'assombrissement s'éteint avant la limite de
            // distance pour ne jamais montrer de coupure.
            float shadow = 1.0;
            if (ndotl > 0.0 && directAmount > 0.02 && distMeters < 28.0) {
                float3 shadowRo = hitPosVox + n * 0.6 + sunDir * 0.1;
                TraceResult occ = traceVoxels(atlas, indexTex, recipes,
                                              shadowRo, sunDir,
                                              u.misc.z / voxelSize, 360,
                                              true, u);
                if (occ.hit) {
                    float occMeters = occ.dist * voxelSize;
                    float darkness = mix(0.84, 0.42,
                        clamp(occMeters / max(u.misc.z, 1.0), 0.0, 1.0));
                    darkness *= 1.0 - smoothstep(u.misc.z * 0.78,
                                                 u.misc.z, occMeters);
                    darkness *= 0.45 + 0.55 * directAmount;
                    shadow = 1.0 - darkness;
                }
            }
            col = base * (ambientLight(n, u) * ao
                        + sunLightColor(u) * diffuse * shadow
                          * mix(1.0, ao, 0.35));

            // Spéculaire soleil/lune selon le matériau.
            float2 spec = materialSpec(hit.mat);
            if (spec.x > 0.0 && directAmount > 0.02) {
                float3 halfVec = normalize(sunDir - rd);
                float specTerm = pow(max(dot(n, halfVec), 0.0), spec.y);
                // Vernis carrosserie/coque et métal : le reflet
                // monte en incidence rasante (fresnel), comme sur
                // la référence ; les matériaux peu brillants ne
                // paient pas ce calcul.
                float specGain = spec.x;
                if (spec.x > 0.30) {
                    float fres = pow(clamp(1.0 - max(dot(-rd, n), 0.0),
                                           0.0, 1.0), 3.0);
                    specGain *= 0.55 + 0.95 * fres;
                }
                col += sunLightColor(u) * specTerm * specGain * shadow;
            }

            // Lumières de feu (max 8, xyz mètres, w intensité) :
            // le feu éclaire vraiment la pièce, plus loin et plus
            // fort la nuit, avec un scintillement lisse par
            // source (pas le bruit blanc frame à frame) et un
            // diffuse enveloppé pour le rebond sur les murs
            // dos au foyer. L'albédo module : un mur papier
            // rougeoie, une haie reste sombre.
            float3 hitPosMeters = hitPosVox * voxelSize;
            float fireRadius = 6.0 + 3.0 * nightAmount(daylight)
                             + 1.0 * duskAmount(daylight);
            float fireGain = mix(1.35, 2.1, nightAmount(daylight));
            int lightCount = min(int(u.misc.x + 0.5),
                                 u.misc.w < 0.5 ? 4 : 8);
            for (int i = 0; i < 8; i++) {
                if (i >= lightCount) break;
                float4 light = fireLights[i];
                float3 toLight = light.xyz - hitPosMeters;
                float d = length(toLight);
                if (d > 0.0001 && d < fireRadius) {
                    float flicker = 0.84
                        + 0.16 * sin(time * 11.0 + float(i) * 2.7)
                        + 0.09 * sin(time * 23.0 + float(i) * 5.1);
                    float atten = pow(clamp(1.0 - d / fireRadius,
                                            0.0, 1.0), 1.6)
                        * light.w * flicker;
                    float diff = clamp(dot(n, toLight / d) * 0.6 + 0.4,
                                       0.0, 1.0);
                    col += float3(1.0, 0.42, 0.10) * atten * diff
                        * fireGain * (0.35 + 0.65 * base)
                        * mix(1.0, ao, 0.5);
                }
            }

            // Émissifs légers (or/émeraude aussi en gravats, alarme
            // seulement intacte : un tas ne pulse pas). L'alarme
            // pulse en orange franc, plus visible la nuit.
            if (baseMaterial(hit.mat) == 11u) {          // gold
                col += base * 0.25;
            } else if (baseMaterial(hit.mat) == 19u) {   // emerald
                col += base * 0.35;
            } else if (hit.mat == 20u) {   // alarm : orange gameplay
                if (u.sunDirAlarm.w > 0.5) {
                    float pulse = 0.5 + 0.5 * sin(time * 6.0);
                    pulse = pulse * pulse;
                    col += float3(1.0, 0.40, 0.06)
                        * (0.45 + 1.70 * pulse)
                        * (0.8 + 0.5 * nightAmount(daylight));
                } else {
                    col += base * (0.10 + 0.05 * sin(time * 2.0));
                }
            }
        }

        // Liseré encre « plan » sur les arêtes de voxel, uniquement à
        // courte distance (au-delà, il ne ferait que scintiller) et
        // plus discret la nuit.
        if (hit.mat != 27u) {
            float2 euv = faceUV(hitPosVox, n);
            float ex = fract1(euv.x);
            float ey = fract1(euv.y);
            float edgeDist = min(min(ex, 1.0 - ex), min(ey, 1.0 - ey));
            float lineFade = (1.0 - smoothstep(5.0, 14.0, distMeters))
                * mix(0.55, 1.0, smoothstep(0.0, 0.6, daylight));
            float ink = mix(1.0,
                            mix(0.86, 1.0, smoothstep(0.0, 0.07, edgeDist)),
                            lineFade);
            col *= ink;
        }

        // Fog papier/encre : se referme à 1 avant la distance de
        // vue du palier qualité, nappe basse la nuit — la baisse
        // de distance ne montre jamais un bord de monde, seulement
        // la brume du plan, éclairée vers le soleil.
        float fog = fogFactor(distMeters, hitPosVox.y * voxelSize, u);
        behind = mix(col, fogColor(rd, u), fog);
        depthDistMeters = distMeters;
    } else {
        float decorDist = farZ;
        behind = decorColor(u.cameraPosTime.xyz, rd, u, decorDist);
        depthDistMeters = hit.hasTrans
            ? hit.transDist * voxelSize
            : min(decorDist, farZ);
    }

    float3 finalColor = hit.transColor + hit.transmittance * behind;
    // Tête sous l'eau : voile bleu-vert, profondeur qui mange
    // les rouges, aucun coût supplémentaire par pixel opaque.
    if (u.cameraPosTime.y < 3.12) {
        float depthFade = clamp((3.12 - u.cameraPosTime.y) * 0.55,
                                0.25, 0.72);
        finalColor = mix(finalColor,
                         float3(0.02, 0.22, 0.34), depthFade);
    }

    // Cadre du plan : vignette encre très légère, et quand
    // l'alarme sonne, un voile orange pulse depuis les bords de
    // l'écran — la pièce entière semble baignée par les gyrophares
    // du domaine, sans toucher au HUD. Plus présent la nuit.
    float2 centered = float2(ndcX * aspect, ndcY);
    float frameDist = length(centered);
    finalColor *= 1.0 - smoothstep(0.75, 1.55, frameDist) * 0.10;
    if (u.sunDirAlarm.w > 0.5) {
        float pulse = 0.5 + 0.5 * sin(time * 6.0);
        float wash = smoothstep(0.45, 1.45, frameDist)
            * pulse * pulse
            * (0.07 + 0.06 * nightAmount(daylight));
        finalColor += float3(1.0, 0.35, 0.05) * wash;
    }
    finalColor = gradeColor(finalColor, u);

    // Profondeur NDC Metal (z 0..1) depuis la distance vue.
    // Ciel pur : z = 1 exactement, sinon aux coins de l'écran
    // viewZ = far * dot(rd, forward) < far masquerait les boîtes lointaines.
    float z;
    if (!hit.hit && !hit.hasTrans) {
        z = 1.0;
    } else {
        float viewZ = clamp(depthDistMeters * dot(rd, forward), nearZ, farZ);
        z = farZ / (farZ - nearZ)
          - (farZ * nearZ / (farZ - nearZ)) / viewZ;
    }

    RaymarchOut out;
    out.color = float4(finalColor, 1.0);
    out.depth = clamp(z, 0.0, 1.0);
    return out;
}

// ---------------------------------------------------------------------------
// Boîtes instanciées (butin, caméras, charges, outil en main).
// Cube unité [-0.5, 0.5]^3 généré via vertex_id, 36 sommets.
// ---------------------------------------------------------------------------
constant float3 kCubePositions[36] = {
    // +Z
    float3(-0.5, -0.5,  0.5), float3( 0.5, -0.5,  0.5), float3( 0.5,  0.5,  0.5),
    float3(-0.5, -0.5,  0.5), float3( 0.5,  0.5,  0.5), float3(-0.5,  0.5,  0.5),
    // -Z
    float3( 0.5, -0.5, -0.5), float3(-0.5, -0.5, -0.5), float3(-0.5,  0.5, -0.5),
    float3( 0.5, -0.5, -0.5), float3(-0.5,  0.5, -0.5), float3( 0.5,  0.5, -0.5),
    // +X
    float3( 0.5, -0.5,  0.5), float3( 0.5, -0.5, -0.5), float3( 0.5,  0.5, -0.5),
    float3( 0.5, -0.5,  0.5), float3( 0.5,  0.5, -0.5), float3( 0.5,  0.5,  0.5),
    // -X
    float3(-0.5, -0.5, -0.5), float3(-0.5, -0.5,  0.5), float3(-0.5,  0.5,  0.5),
    float3(-0.5, -0.5, -0.5), float3(-0.5,  0.5,  0.5), float3(-0.5,  0.5, -0.5),
    // +Y
    float3(-0.5,  0.5,  0.5), float3( 0.5,  0.5,  0.5), float3( 0.5,  0.5, -0.5),
    float3(-0.5,  0.5,  0.5), float3( 0.5,  0.5, -0.5), float3(-0.5,  0.5, -0.5),
    // -Y
    float3(-0.5, -0.5, -0.5), float3( 0.5, -0.5, -0.5), float3( 0.5, -0.5,  0.5),
    float3(-0.5, -0.5, -0.5), float3( 0.5, -0.5,  0.5), float3(-0.5, -0.5,  0.5)
};

constant float3 kCubeNormals[36] = {
    float3(0.0, 0.0, 1.0),  float3(0.0, 0.0, 1.0),  float3(0.0, 0.0, 1.0),
    float3(0.0, 0.0, 1.0),  float3(0.0, 0.0, 1.0),  float3(0.0, 0.0, 1.0),
    float3(0.0, 0.0, -1.0), float3(0.0, 0.0, -1.0), float3(0.0, 0.0, -1.0),
    float3(0.0, 0.0, -1.0), float3(0.0, 0.0, -1.0), float3(0.0, 0.0, -1.0),
    float3(1.0, 0.0, 0.0),  float3(1.0, 0.0, 0.0),  float3(1.0, 0.0, 0.0),
    float3(1.0, 0.0, 0.0),  float3(1.0, 0.0, 0.0),  float3(1.0, 0.0, 0.0),
    float3(-1.0, 0.0, 0.0), float3(-1.0, 0.0, 0.0), float3(-1.0, 0.0, 0.0),
    float3(-1.0, 0.0, 0.0), float3(-1.0, 0.0, 0.0), float3(-1.0, 0.0, 0.0),
    float3(0.0, 1.0, 0.0),  float3(0.0, 1.0, 0.0),  float3(0.0, 1.0, 0.0),
    float3(0.0, 1.0, 0.0),  float3(0.0, 1.0, 0.0),  float3(0.0, 1.0, 0.0),
    float3(0.0, -1.0, 0.0), float3(0.0, -1.0, 0.0), float3(0.0, -1.0, 0.0),
    float3(0.0, -1.0, 0.0), float3(0.0, -1.0, 0.0), float3(0.0, -1.0, 0.0)
};

struct BoxVarying {
    float4 position [[position]];
    float3 normal;
    float4 color;
    float emissive;
    float viewmodelFlag;
    float3 localPos;
    float3 localNormal;
    float textureMaterial;
    float textureSeed;
    float3 worldPos;
};

vertex BoxVarying boxVertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            constant Uniforms &u [[buffer(0)]],
                            constant BoxInstanceGPU *boxes [[buffer(1)]]) {
    BoxInstanceGPU inst = boxes[iid];
    float4 world = inst.model * float4(kCubePositions[vid], 1.0);
    float3 n = (inst.model * float4(kCubeNormals[vid], 0.0)).xyz;
    float nLen = length(n);
    n = nLen > 0.0001 ? n / nLen : float3(0.0, 1.0, 0.0);

    BoxVarying out;
    out.position = u.viewProj * world;
    out.normal = n;
    out.color = inst.color;
    out.emissive = inst.params.x;
    out.viewmodelFlag = inst.params.y;
    out.localPos = kCubePositions[vid];
    out.localNormal = kCubeNormals[vid];
    out.textureMaterial = inst.params.z;
    out.textureSeed = inst.params.w;
    out.worldPos = world.xyz;
    return out;
}

fragment float4 boxFragment(BoxVarying in [[stage_in]],
                            constant Uniforms &u [[buffer(0)]],
                            constant float4 *fireLights [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    float3 sunDir = normalize(u.sunDirAlarm.xyz);
    float ndotl = dot(n, sunDir);
    float diffuse = pow(clamp((ndotl + 0.22) / 1.22, 0.0, 1.0), 1.15);
    float3 lighting;
    float inkEdge = 1.0;
    if (in.viewmodelFlag > 0.5) {
        // Outil en main : ombrage par face locale, stable quelle
        // que soit l'orientation de la caméra — dessus clair,
        // face caméra nette, côtés en retrait, dessous sombre.
        // Les volumes se lisent d'un coup d'œil, même la nuit.
        float3 ln = in.localNormal;
        float faceShade = 0.62;
        if (ln.y > 0.5) faceShade = 1.08;
        else if (ln.y < -0.5) faceShade = 0.52;
        else if (ln.z < -0.5) faceShade = 0.94;  // face caméra
        else if (ln.x < -0.5) faceShade = 0.78;  // côté centre écran
        else if (ln.x > 0.5) faceShade = 0.68;
        lighting = float3(faceShade) + float3(0.12) * diffuse;
        // Liseré encre « plan » sur les arêtes de chaque pièce :
        // le trait qui sépare les volumes, comme sur la feuille.
        float3 a = fabs(ln);
        float2 euv;
        if (a.z >= a.x && a.z >= a.y) euv = in.localPos.xy;
        else if (a.x >= a.y) euv = in.localPos.zy;
        else euv = in.localPos.xz;
        float edgeDist = min(0.5 - fabs(euv.x), 0.5 - fabs(euv.y));
        inkEdge = mix(0.45, 1.0, smoothstep(0.015, 0.05, edgeDist));
    } else {
        lighting = ambientLight(n, u) + sunLightColor(u) * diffuse;
    }
    float3 baseColor = in.color.rgb;
    if (in.textureMaterial >= 0.0) {
        // Morceau en chute : même texture procédurale que le voxel
        // d'origine, en coordonnées locales (stable pendant la chute,
        // graine propre au morceau), répétée ~3 fois sur la face.
        float3 lp = in.localPos;
        float3 a = fabs(lp);
        float2 uv;
        if (a.z >= a.x && a.z >= a.y) uv = lp.xy;
        else if (a.x >= a.y) uv = lp.zy;
        else uv = lp.xz;
        float2 texUV = (uv + 0.5) * 3.0 + in.textureSeed;
        float boxDist = length(in.worldPos - u.cameraPosTime.xyz);
        baseColor = texturedMaterialColor(
            uint(in.textureMaterial + 0.5), texUV,
            float3(texUV, in.textureSeed), boxDist, u.misc.w,
            u.cameraPosTime.w);
    }
    float3 col = (baseColor * lighting + baseColor * in.emissive) * inkEdge;

    if (in.viewmodelFlag < 0.5) {
        // Le feu éclaire aussi les objets du monde (butin, caméras,
        // débris en chute) : même modèle que les voxels.
        float daylight = u.camForwardDaylight.w;
        float time = u.cameraPosTime.w;
        float fireRadius = 6.0 + 3.0 * nightAmount(daylight)
                         + 1.0 * duskAmount(daylight);
        float fireGain = mix(1.35, 2.1, nightAmount(daylight));
        int lightCount = int(u.misc.x + 0.5);
        for (int i = 0; i < 8; i++) {
            if (i >= lightCount) break;
            float4 light = fireLights[i];
            float3 toLight = light.xyz - in.worldPos;
            float d = length(toLight);
            if (d > 0.0001 && d < fireRadius) {
                float flicker = 0.84
                    + 0.16 * sin(time * 11.0 + float(i) * 2.7)
                    + 0.09 * sin(time * 23.0 + float(i) * 5.1);
                float atten = pow(clamp(1.0 - d / fireRadius,
                                        0.0, 1.0), 1.6)
                    * light.w * flicker;
                float diff = clamp(dot(n, toLight / d) * 0.6 + 0.4,
                                   0.0, 1.0);
                col += float3(1.0, 0.42, 0.10) * atten * diff
                    * fireGain * (0.35 + 0.65 * baseColor);
            }
        }
        // Même fog que les voxels : un objet lointain fond dans la
        // brume du plan au lieu de flotter net devant le fond.
        float3 toCam = in.worldPos - u.cameraPosTime.xyz;
        float dist = length(toCam);
        float3 rd = dist > 0.0001 ? toCam / dist
                                  : float3(0.0, 0.0, -1.0);
        col = mix(col, fogColor(rd, u),
                  fogFactor(dist, in.worldPos.y, u));
    }
    return float4(gradeColor(col, u), in.color.a);
}

// ---------------------------------------------------------------------------
// Particules : quads billboard instanciés, 6 sommets via vertex_id.
// ---------------------------------------------------------------------------
struct ParticleVarying {
    float4 position [[position]];
    float4 color;
    float2 local;
    float3 worldPos;
};

constant float2 kParticleCorners[6] = {
    float2(-1.0, -1.0), float2(1.0, -1.0), float2(1.0, 1.0),
    float2(-1.0, -1.0), float2(1.0,  1.0), float2(-1.0, 1.0)
};

vertex ParticleVarying particleVertex(uint vid [[vertex_id]],
                                      uint iid [[instance_id]],
                                      constant Uniforms &u [[buffer(0)]],
                                      constant ParticleGPU *particles [[buffer(1)]]) {
    ParticleGPU p = particles[iid];
    float2 corner = kParticleCorners[vid];
    // Anti-overdraw feu/fumée : plafond de taille écran (diamètre
    // <= 25 % de la hauteur) et fondu alpha sous 0,6 m, pour les
    // flammes, braises ET fumées. Caméra dans le foyer = plus de
    // centaines de quads plein écran.
    float camDist = max(length(p.posSize.xyz - u.cameraPosTime.xyz),
                        0.001);
    float maxHalf = 0.06 * camDist * u.camRightTan.w; // diamètre <= 12 % écran
    float halfSize = min(p.posSize.w * 0.5, maxHalf);
    float proximityFade = smoothstep(0.12, 0.60, camDist);
    float3 world = p.posSize.xyz
        + u.camRightTan.xyz * (corner.x * halfSize)
        + u.camUpAspect.xyz * (corner.y * halfSize);

    ParticleVarying out;
    out.position = u.viewProj * float4(world, 1.0);
    out.color = float4(p.color.rgb, p.color.a * proximityFade);
    out.local = corner;
    out.worldPos = p.posSize.xyz;
    return out;
}

fragment float4 particleFragment(ParticleVarying in [[stage_in]],
                                 constant Uniforms &u [[buffer(0)]]) {
    // Bord doux mais silhouette encore carrée : la poussière et la
    // fumée gonflent comme des nuages de plan, les éclats restent
    // des éclats. Même fog et même grade que le reste de la scène.
    float m = max(fabs(in.local.x), fabs(in.local.y));
    float edge = 1.0 - smoothstep(0.45, 1.0, m);
    edge = edge * edge * (3.0 - 2.0 * edge);
    float3 col = in.color.rgb;
    float3 toCam = in.worldPos - u.cameraPosTime.xyz;
    float dist = length(toCam);
    float3 rd = dist > 0.0001 ? toCam / dist : float3(0.0, 0.0, -1.0);
    col = mix(col, fogColor(rd, u), fogFactor(dist, in.worldPos.y, u));
    return float4(gradeColor(col, u), in.color.a * edge);
}

// ---------------------------------------------------------------------------
// Cônes de vision des caméras : géométrie générée côté CPU chaque frame.
// ---------------------------------------------------------------------------
struct ConeVarying {
    float4 position [[position]];
    float4 color;
};

vertex ConeVarying coneVertex(uint vid [[vertex_id]],
                              constant Uniforms &u [[buffer(0)]],
                              constant ConeVertexGPU *verts [[buffer(1)]]) {
    ConeVertexGPU v = verts[vid];
    ConeVarying out;
    out.position = u.viewProj * v.position;
    out.color = v.color;
    return out;
}

fragment float4 coneFragment(ConeVarying in [[stage_in]]) {
    return in.color;
}
