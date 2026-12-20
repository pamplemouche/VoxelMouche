// Shaders.metal — VoxelMouche
// Ray-marching voxel (DDA Amanatides & Woo) dans une texture 3D r8Uint,
// plus boîtes instanciées, particules billboard et cônes de caméras.
//
// IMPORTANT — axes de la texture 3D : la grille CPU est indexée
// (y*depth+z)*width+x, donc la texture est créée avec
//   width = X (704), height = Z (544), depth = Y (128)
// pour que le blit buffer->texture corresponde à l'ordre mémoire.
// Ici on lit donc tex.read(uint3(voxel.x, voxel.z, voxel.y)).
// Même convention pour les textures d'occupation (briques 8^3 et
// super-briques 32^3) qui permettent de sauter le vide d'un coup :
// sur une carte de 70 m, marcher voxel par voxel dans le ciel
// coûterait des centaines de pas par pixel.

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
    float4x4 viewProj;
};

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
    if (m == 14u) return 0.55; // water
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

// Texture procédurale d'un matériau : motif reconnaissable (mortier de
// brique, grain du bois, tuiles, veines du marbre, dalles, dos de
// livres...), pas seulement la couleur moyenne. Même fonction pour le
// voxel intact, le morceau en chute et le gravat posé : un voxel non
// brûlé garde donc exactement sa texture du début à la fin.
float3 texturedMaterialColor(uint mRaw, float2 uv, float3 p) {
    uint m = baseMaterial(mRaw);
    float3 base = materialColor(m);
    float voxelNoise = hash01(int3(floor(p)));
    float fineNoise = hash01(int3(floor(p * 3.0)));
    float shade = 0.92 + 0.16 * voxelNoise;

    switch (m) {
        case 1u: // grass : brins clairs/foncés
            return base * (0.78 + 0.45 * fineNoise);
        case 2u: // dirt : terre + cailloux
            return fineNoise > 0.86 ? base * 1.45 : base * (0.82 + 0.36 * fineNoise);
        case 3u: // concrete : mouchetis + joints de panneau
            if (fract1(uv.x / 4.0) < 0.03 || fract1(uv.y / 4.0) < 0.03)
                return base * 0.72;
            return base * (0.88 + 0.24 * fineNoise);
        case 5u: { // brick : rangées + mortier décalé
            float row = floor(uv.y * 2.0);
            float offset = fract1(row * 0.5) < 0.25 ? 0.0 : 0.5;
            if (fract1(uv.y * 2.0) < 0.14
                || fract1(uv.x + offset) < 0.08)
                return float3(0.78, 0.74, 0.68);
            return base * (0.85 + 0.30 * hash01(int3(int(uv.x + offset),
                                                     int(row), 7)));
        }
        case 6u: // wood : grain horizontal
        case 7u: {
            float grain = 0.5 + 0.5 * sin((uv.y * 9.0 + fineNoise * 2.0) * 3.14159);
            return base * (0.78 + 0.38 * grain);
        }
        case 8u: { // glass : reflet diagonal
            float streak = smoothstep(0.42, 0.50, fract1((uv.x + uv.y) * 0.35))
                         - smoothstep(0.58, 0.66, fract1((uv.x + uv.y) * 0.35));
            return base + float3(0.35) * streak;
        }
        case 9u: { // roof : rangées de tuiles décalées
            float row = floor(uv.y * 2.0);
            float offset = fract1(row * 0.5) < 0.25 ? 0.0 : 0.5;
            if (fract1(uv.y * 2.0) < 0.16 || fract1(uv.x * 1.5 + offset) < 0.07)
                return base * 0.62;
            return base * (0.88 + 0.24 * fineNoise);
        }
        case 10u: { // marble : veines
            float vein = fabs(sin((uv.x * 1.7 + uv.y * 2.9
                                   + fineNoise * 3.0) * 3.14159));
            return vein < 0.10 ? base * 0.62 : base * (0.96 + 0.07 * fineNoise);
        }
        case 11u: // gold : éclats
            return fineNoise > 0.92 ? base * 1.45 : base * shade;
        case 12u: // metal : panneaux + rivets
            if (fract1(uv.x / 2.0) < 0.04 || fract1(uv.y / 2.0) < 0.04)
                return base * 0.66;
            return base * (0.90 + 0.18 * fineNoise);
        case 13u: // leaves : masses de feuillage
            return base * (0.65 + 0.70 * hash01(int3(floor(p * 2.0))));
        case 14u: { // water : ondulations
            float wave = 0.5 + 0.5 * sin((uv.x * 2.0 + uv.y * 3.0) * 3.14159);
            return base * (0.85 + 0.35 * wave);
        }
        case 15u: { // carpet : losanges
            float diamond = fabs(fract1(uv.x) - 0.5) + fabs(fract1(uv.y) - 0.5);
            return diamond < 0.22 ? base * 1.35 : base * shade;
        }
        case 16u: // asphalt : granulats clairs
            return fineNoise > 0.88 ? base * 1.90 : base * (0.85 + 0.30 * fineNoise);
        case 17u: // sand
            return base * (0.90 + 0.20 * fineNoise);
        case 18u: // terracotta : bandes
            return fract1(uv.y) < 0.18 ? base * 0.78 : base * shade;
        case 19u: { // emerald : facettes
            float facet = fract1(uv.x + uv.y) < 0.5 ? 1.18 : 0.82;
            return base * facet;
        }
        case 20u: // alarm : bande sombre
            return fract1(uv.y * 2.0) < 0.30 ? base * 0.55 : base;
        case 22u: { // fabric : tissage
            float weave = fract1(uv.x * 6.0) < 0.5 ? 1.08 : 0.92;
            weave *= fract1(uv.y * 6.0) < 0.5 ? 1.05 : 0.95;
            return base * weave;
        }
        case 24u: // pavement : dalles
            if (fract1(uv.x / 2.0) < 0.05 || fract1(uv.y / 2.0) < 0.05)
                return base * 0.70;
            return base * (0.90 + 0.18 * fineNoise);
        case 25u: { // poolTile : carreaux bleus variés + joints
            if (fract1(uv.x * 2.0) < 0.08 || fract1(uv.y * 2.0) < 0.08)
                return float3(0.90, 0.95, 0.97);
            float tile = hash01(int3(int(floor(uv.x * 2.0)),
                                     int(floor(uv.y * 2.0)), 3));
            return base * (0.82 + 0.36 * tile);
        }
        case 26u: { // books : dos verticaux colorés
            float spine = hash01(int3(int(floor(uv.x * 3.0)), 5, 9));
            float3 palette = mix(float3(0.65, 0.25, 0.22),
                                 float3(0.25, 0.40, 0.70), spine);
            palette = mix(palette, float3(0.30, 0.55, 0.35),
                          step(0.66, spine));
            if (fract1(uv.x * 3.0) < 0.10) return palette * 0.55;
            return palette * (0.85 + 0.25 * fineNoise);
        }
        case 28u: { // trunk : écorce verticale
            float bark = 0.5 + 0.5 * sin((uv.x * 7.0 + fineNoise * 2.0) * 3.14159);
            return base * (0.70 + 0.50 * bark);
        }
        case 34u: { // stone : blocs décalés
            float row = floor(uv.y);
            float offset = fract1(row * 0.5) < 0.25 ? 0.0 : 0.5;
            if (fract1(uv.y) < 0.07 || fract1(uv.x / 1.5 + offset) < 0.05)
                return base * 0.68;
            return base * (0.88 + 0.22 * fineNoise);
        }
        case 35u: // hedge
            return base * (0.62 + 0.75 * hash01(int3(floor(p * 2.0))));
        case 36u: // rubble générique : éclats mélangés
            return fineNoise > 0.80 ? base * 1.40 : base * (0.75 + 0.45 * fineNoise);
        case 37u: // ash : cendre mouchetée
            return fineNoise > 0.82 ? base * 1.55 : base * (0.78 + 0.38 * fineNoise);
        default:
            return base * shade;
    }
}

// ---------------------------------------------------------------------------
// Éclairage partagé
// ---------------------------------------------------------------------------
// Direction artistique « Plan de casse » : papier blanc, encre,
// gris bleutés sobres ; l'orange est réservé au gameplay (alarme,
// feu, sélection côté contrôleur). Aucun dégradé tape-à-l'œil.
float3 sunLightColor(constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float3 day   = float3(1.00, 0.97, 0.92) * 1.10;
    float3 night = float3(0.30, 0.38, 0.55) * 0.32; // lune faible
    return mix(night, day, daylight);
}

float3 ambientLight(float3 n, constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float hemi = n.y * 0.5 + 0.5;
    float3 skyAmb    = float3(0.38, 0.42, 0.48);
    float3 groundAmb = float3(0.28, 0.26, 0.23);
    float3 amb = mix(groundAmb, skyAmb, hemi);
    return amb * mix(0.15, 1.0, daylight);
}

float3 horizonColor(constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    // Papier le jour, encre la nuit : le fog s'y referme.
    return mix(float3(0.07, 0.08, 0.11), float3(0.93, 0.93, 0.90), daylight);
}

float3 skyColor(float3 rd, constant Uniforms &u) {
    float daylight = u.camForwardDaylight.w;
    float3 zenith = mix(float3(0.02, 0.03, 0.05), float3(0.72, 0.80, 0.88), daylight);
    float3 horizon = horizonColor(u);
    float t = smoothstep(-0.10, 0.50, rd.y);
    float3 col = mix(horizon, zenith, t);

    float3 sunDir = normalize(u.sunDirAlarm.xyz);
    float sunAmount = max(dot(rd, sunDir), 0.0);
    float3 sunCol = mix(float3(0.60, 0.70, 1.00), float3(1.00, 0.95, 0.85), daylight);
    float disc = smoothstep(0.9993, 0.9997, sunAmount);
    float glow = pow(sunAmount, 350.0) * 0.12 + pow(sunAmount, 8.0) * 0.03;
    col += sunCol * (disc * mix(0.25, 1.20, daylight) + glow * mix(0.30, 1.0, daylight));
    return col;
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

bool occupancyEmpty(texture3d<uint, access::read> occ, int3 voxel,
                    int shift) {
    int3 b = int3(voxel.x >> shift, voxel.y >> shift, voxel.z >> shift);
    return occ.read(uint3(uint(b.x), uint(b.z), uint(b.y))).x == 0u;
}

// Avance l'état DDA jusqu'à la sortie d'un bloc vide aligné
// [blockMin, blockMin + blockSize). Recalcule voxel, t, normale et
// tMax depuis ro/rd : pas de dérive accumulée d'un saut à l'autre.
void skipEmptyBlock(float3 ro, float3 rd, int3 blockMin, int blockSize,
                    thread int3 &voxel, thread float3 &tMax,
                    float3 tDelta, thread float &t,
                    thread float3 &normal) {
    float3 bMin = float3(float(blockMin.x), float(blockMin.y),
                         float(blockMin.z));
    float3 bMax = bMin + float(blockSize);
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
    voxel = clamp(voxel, blockMin, blockMin + blockSize - 1);
    if (tExitAxis.x <= tExitAxis.y && tExitAxis.x <= tExitAxis.z) {
        voxel.x = rd.x > 0.0 ? blockMin.x + blockSize : blockMin.x - 1;
        normal = float3(rd.x > 0.0 ? -1.0 : 1.0, 0.0, 0.0);
    } else if (tExitAxis.y <= tExitAxis.z) {
        voxel.y = rd.y > 0.0 ? blockMin.y + blockSize : blockMin.y - 1;
        normal = float3(0.0, rd.y > 0.0 ? -1.0 : 1.0, 0.0);
    } else {
        voxel.z = rd.z > 0.0 ? blockMin.z + blockSize : blockMin.z - 1;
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

TraceResult traceVoxels(texture3d<uint, access::read> tex,
                               texture3d<uint, access::read> brickOcc,
                               texture3d<uint, access::read> superOcc,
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

    for (int i = 0; i < 1600; i++) {
        if (i >= maxSteps) break;
        if (t > limit) break;

        bool inside = voxel.x >= 0 && voxel.x < dims.x
                   && voxel.y >= 0 && voxel.y < dims.y
                   && voxel.z >= 0 && voxel.z < dims.z;
        if (inside) {
            // Hiérarchie d'occupation : super-brique vide (3,2 m)
            // puis brique vide (0,8 m) sautées d'un coup. L'occupation
            // compte tout voxel non-air, verre/eau/feu compris, donc
            // aucun matériau visible ne peut être sauté.
            if (occupancyEmpty(superOcc, voxel, 5)) {
                int3 blockMin = int3((voxel.x >> 5) << 5,
                                     (voxel.y >> 5) << 5,
                                     (voxel.z >> 5) << 5);
                skipEmptyBlock(ro, rd, blockMin, 32, voxel, tMax, tDelta,
                               t, normal);
                prevMat = 0u;
                continue;
            }
            if (occupancyEmpty(brickOcc, voxel, 3)) {
                int3 blockMin = int3((voxel.x >> 3) << 3,
                                     (voxel.y >> 3) << 3,
                                     (voxel.z >> 3) << 3);
                skipEmptyBlock(ro, rd, blockMin, 8, voxel, tMax, tDelta,
                               t, normal);
                prevMat = 0u;
                continue;
            }
            // Texture créée en (X, Z, Y) : voir en-tête du fichier.
            uint m = tex.read(uint3(uint(voxel.x), uint(voxel.z), uint(voxel.y))).x;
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
                            m, faceUV(hitP, normal), hitP);
                        float diffuse = max(dot(normal, sunDir), 0.0);
                        float3 shaded = base * (ambientLight(normal, u)
                            + sunLightColor(u) * diffuse * 0.6)
                            + base * 0.15;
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

fragment RaymarchOut raymarchFragment(float4 fragPos [[position]],
                                      constant Uniforms &u [[buffer(0)]],
                                      constant float4 *fireLights [[buffer(1)]],
                                      texture3d<uint, access::read> grid [[texture(0)]],
                                      texture3d<uint, access::read> brickOcc [[texture(1)]],
                                      texture3d<uint, access::read> superOcc [[texture(2)]]) {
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
    TraceResult hit = traceVoxels(grid, brickOcc, superOcc, ro, rd,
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
                                            hitPosVox);
        float3 sunDir = normalize(u.sunDirAlarm.xyz);
        float3 col;

        if (hit.mat == 27u) {
            // Feu : émissif orange scintillant (hash voxel + temps).
            int tick = int(time * 8.0);
            float flicker = hash01(hit.voxel + int3(tick, tick * 3, 0));
            float3 fireCol = mix(float3(1.0, 0.35, 0.05),
                                 float3(1.0, 0.75, 0.20), flicker);
            col = fireCol * (1.30 + 0.70 * flicker);
        } else {
            // Ombre portée : second DDA hiérarchique vers le soleil,
            // distance bornée par le palier qualité (10/13/16 m).
            float shadow = 1.0;
            float diffuse = max(dot(n, sunDir), 0.0);
            if (diffuse > 0.0) {
                float3 shadowRo = hitPosVox + n * 0.6 + sunDir * 0.1;
                TraceResult occ = traceVoxels(grid, brickOcc, superOcc,
                                              shadowRo, sunDir,
                                              u.misc.z / voxelSize, 360,
                                              true, u);
                if (occ.hit) shadow = 0.20;
            }
            col = base * (ambientLight(n, u)
                        + sunLightColor(u) * diffuse * shadow);

            // Lumières de feu (max 8, xyz mètres, w intensité).
            float3 hitPosMeters = (ro + rd * hit.dist) * voxelSize;
            int lightCount = int(u.misc.x + 0.5);
            for (int i = 0; i < 8; i++) {
                if (i >= lightCount) break;
                float4 light = fireLights[i];
                float3 toLight = light.xyz - hitPosMeters;
                float d = length(toLight);
                if (d > 0.0001 && d < 6.0) {
                    float atten = clamp(1.0 - d / 6.0, 0.0, 1.0);
                    atten = atten * atten * light.w;
                    float diff = max(dot(n, toLight / d), 0.0);
                    col += float3(1.0, 0.45, 0.12) * atten * diff * 1.5;
                }
            }

            // Émissifs légers (or/émeraude aussi en gravats, alarme
            // seulement intacte : un tas ne pulse pas).
            if (baseMaterial(hit.mat) == 11u) {          // gold
                col += base * 0.25;
            } else if (baseMaterial(hit.mat) == 19u) {   // emerald
                col += base * 0.35;
            } else if (hit.mat == 20u) {   // alarm : orange gameplay
                if (u.sunDirAlarm.w > 0.5) {
                    float pulse = 0.5 + 0.5 * sin(time * 6.0);
                    col += float3(1.0, 0.45, 0.08) * (0.40 + 1.20 * pulse);
                } else {
                    col += base * 0.10;
                }
            }
        }

        // Liseré encre « plan » sur les arêtes de voxel, uniquement à
        // courte distance (au-delà, il ne ferait que scintiller).
        if (hit.mat != 27u) {
            float2 euv = faceUV(hitPosVox, n);
            float ex = fract1(euv.x);
            float ey = fract1(euv.y);
            float edgeDist = min(min(ex, 1.0 - ex), min(ey, 1.0 - ey));
            float lineFade = 1.0 - smoothstep(6.0, 16.0, distMeters);
            float ink = mix(1.0,
                            mix(0.86, 1.0, smoothstep(0.0, 0.07, edgeDist)),
                            lineFade);
            col *= ink;
        }

        // Fog papier/encre qui se referme exactement à la distance de
        // vue du palier qualité : la baisse de distance ne montre
        // jamais un bord de monde, seulement du brouillard de plan.
        float fog = smoothstep(viewDistance * 0.45, viewDistance,
                               distMeters) * 0.92;
        fog *= mix(0.70, 1.0, daylight);
        behind = mix(col, horizonColor(u), clamp(fog, 0.0, 1.0));
        depthDistMeters = distMeters;
    } else {
        behind = skyColor(rd, u);
        depthDistMeters = hit.hasTrans ? hit.transDist * voxelSize : farZ;
    }

    float3 finalColor = hit.transColor + hit.transmittance * behind;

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
    float textureMaterial;
    float textureSeed;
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
    out.textureMaterial = inst.params.z;
    out.textureSeed = inst.params.w;
    return out;
}

fragment float4 boxFragment(BoxVarying in [[stage_in]],
                            constant Uniforms &u [[buffer(0)]]) {
    float3 n = normalize(in.normal);
    float3 sunDir = normalize(u.sunDirAlarm.xyz);
    float diffuse = max(dot(n, sunDir), 0.0);
    float3 lighting;
    if (in.viewmodelFlag > 0.5) {
        // Outil en main : toujours lisible, même la nuit.
        lighting = float3(0.85, 0.85, 0.85) + float3(0.30, 0.30, 0.30) * diffuse;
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
        baseColor = texturedMaterialColor(
            uint(in.textureMaterial + 0.5), texUV,
            float3(texUV, in.textureSeed));
    }
    float3 col = baseColor * lighting + baseColor * in.emissive;
    return float4(col, in.color.a);
}

// ---------------------------------------------------------------------------
// Particules : quads billboard instanciés, 6 sommets via vertex_id.
// ---------------------------------------------------------------------------
struct ParticleVarying {
    float4 position [[position]];
    float4 color;
    float2 local;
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
    float halfSize = p.posSize.w * 0.5;
    float3 world = p.posSize.xyz
        + u.camRightTan.xyz * (corner.x * halfSize)
        + u.camUpAspect.xyz * (corner.y * halfSize);

    ParticleVarying out;
    out.position = u.viewProj * float4(world, 1.0);
    out.color = p.color;
    out.local = corner;
    return out;
}

fragment float4 particleFragment(ParticleVarying in [[stage_in]]) {
    float m = max(fabs(in.local.x), fabs(in.local.y));
    float edge = 1.0 - smoothstep(0.85, 1.0, m);
    return float4(in.color.rgb, in.color.a * edge);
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
