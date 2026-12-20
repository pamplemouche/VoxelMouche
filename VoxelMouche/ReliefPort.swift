import Foundation

/// Relief et port de VoxelMouche, construits par `buildWorld` à
/// l'échelle 1 en coordonnées monde, après `buildEstateAdditions`
/// et avant la passe visuelle. Aucune ville : la villa est isolée
/// dans un domaine naturel.
///
/// Plan du secteur :
/// - bande nord (z0-54) : crête montagneuse continue d'ouest en est,
///   chemin de crête, deux escaliers sud, descente est qui rejoint
///   le massif nord-est ;
/// - bande ouest (x0-38) : crête boisée, chemin de crête, escalier
///   depuis l'allée privée, descente sud vers la prairie ;
/// - nord-est (x409-703, z0-300) : massif de petites montagnes
///   (sommets y82, y70, y54), chemin en lacets depuis le portail de
///   l'allée, belvédère sur l'épaule sud, refuge au sommet, ruisseau
///   qui descend vers le port, prairie et chemin de bordure à
///   l'ouest (caméra du chemin des collines en (440, 140)) ;
/// - sud-est : colline du port (y50) percée d'un tunnel voûté,
///   point de vue sur le port, quai nord avec hangar (butin
///   « Argenterie du port » en (580, 450)), grue jaune, conteneurs,
///   bassin d'eau au sud avec bateau, jetée, digue et phare,
///   caméra du port en (520, 430).
///
/// Le relief est plein (colonnes pierre + capuchon herbe/roche/neige) :
/// aucun flottant, effondrement sain, et le RLE de sauvegarde reste
/// dominé par les contours de surface — creuser les collines
/// ajouterait des contours intérieurs sans gain. L'eau du bassin est
/// non solide dans le moteur : fond peu profond (pieds y0,2 m sous
/// une surface à y0,5 m) et escaliers immergés pour ressortir à pied.
extension World {

    func buildReliefAndPort() {
        // Nettoyage des zones resculptées : haies/arbres des bandes
        // nord et ouest, page blanche de l'est (dont la caisse de
        // variante 2 en (560, 420), remplacée par le quai). La haie
        // du domaine x406-408 et ses deux portails sont conservés.
        fill(0, 703, 5, 127, 0, 54, Mat.air)
        fill(0, 38, 5, 127, 28, 317, Mat.air)
        fill(0, 29, 5, 127, 318, 483, Mat.air)
        fill(409, 703, 5, 127, 0, 429, Mat.air)
        fill(409, 703, 5, 127, 430, 543, Mat.air)

        rpSculptNorth()
        rpSculptWest()
        rpSculptEast()
        rpBuildPaths()
        rpBuildStream()
        rpBuildPort()
        rpBuildTunnel()
        rpBuildRefugeAndViewpoints()
        rpVegetation()
    }

    // MARK: - Petits outils numériques (entiers, déterministes)

    /// Pic triangulaire : `a` au centre, 0 à distance `w`.
    private func rpTri(_ v: Int, _ c: Int, _ w: Int, _ a: Int) -> Int {
        let d = abs(v - c)
        if d >= w { return 0 }
        return a * (w - d) / w
    }

    /// Profil par points (position, pour-mille), interpolé en entiers.
    private func rpProfile(_ points: [(Int, Int)], _ v: Int) -> Int {
        if v <= points[0].0 { return points[0].1 }
        var i = 1
        while i < points.count {
            if v <= points[i].0 {
                let v0 = points[i - 1].0
                let f0 = points[i - 1].1
                let v1 = points[i].0
                let f1 = points[i].1
                return f0 + (f1 - f0) * (v - v0) / (v1 - v0)
            }
            i += 1
        }
        return 0
    }

    /// Bruit déterministe par blocs de 8 voxels, -1...1 : casse la
    /// régularité des pentes sans multiplier les runs RLE comme le
    /// ferait un bruit par colonne.
    private func rpNoise(_ x: Int, _ z: Int) -> Int {
        var h = UInt32(x / 8) &* 374761393 &+ UInt32(z / 8) &* 668265263
        h = (h ^ (h >> 13)) &* 1274126177
        return Int((h >> 16) % 3) - 1
    }

    private func rpLerp(_ a: Int, _ b: Int, _ i: Int, _ n: Int) -> Int {
        if n <= 0 { return a }
        return a + (b - a) * i / n
    }

    // MARK: - Hauteurs du relief

    /// Crête de la bande nord : sommets y60 (x90), y52 (x250),
    /// y66 (x390, capuchon neigeux), cols y43-56.
    private func rpNorthCrest(_ x: Int) -> Int {
        let c = 22 + rpTri(x, 90, 110, 30) + rpTri(x, 250, 120, 22)
            + rpTri(x, 390, 130, 40) + rpTri(x, 540, 120, 24)
            + rpTri(x, 660, 100, 30)
        return min(c, 68)
    }

    private func rpNorthHeight(_ x: Int, _ z: Int) -> Int {
        let crest = rpNorthCrest(x)
        // Plateau de crête z0-12, deux ressauts rocheux, pied de
        // pente vers le couloir z53-57 le long des haies/jardins.
        let f = rpProfile([(0, 1000), (12, 1000), (16, 780),
                           (20, 740), (24, 520), (30, 460),
                           (36, 300), (44, 180), (52, 60), (56, 0)], z)
        var h = 4 + (crest - 4) * f / 1000
        if h > 10 { h += rpNoise(x, z) }
        return max(4, h)
    }

    /// Crête de la bande ouest : sommets y54 (z120), y44 (z250),
    /// y62 (z370), puis descente vers la prairie sud (z440-483).
    private func rpWestCrest(_ z: Int) -> Int {
        var c = 20 + rpTri(z, 120, 110, 34) + rpTri(z, 250, 110, 24)
            + rpTri(z, 370, 100, 38)
        c = min(c, 64)
        if z > 440 {
            c = 4 + (c - 4) * (484 - z) / 44
        }
        return c
    }

    private func rpWestHeight(_ x: Int, _ z: Int) -> Int {
        // Au sud (jardins), le pied de pente s'arrête avant la haie
        // x30-32 : le profil est comprimé sur 29 voxels.
        let px = z >= 318 ? x * 40 / 29 : x
        let crest = rpWestCrest(z)
        let f = rpProfile([(0, 1000), (10, 1000), (14, 760),
                           (18, 720), (22, 500), (27, 430),
                           (32, 260), (37, 90), (40, 0)], px)
        var h = 4 + (crest - 4) * f / 1000
        if h > 10 { h += rpNoise(x + 911, z) }
        return max(4, h)
    }

    /// Massif de l'est : somme de cônes elliptiques adoucis.
    /// Sommets : grand sommet (575, 95) y82, sommet est (660, 185)
    /// y70, épaule sud (505, 215) y54, éperon nord-est (680, 55)
    /// y60, mamelon de la caméra (448, 140) y20, colline du port
    /// (645, 355) y50. Le reste retombe en prairie (y4).
    private func rpEastHeight(_ x: Int, _ z: Int) -> Int {
        let cones: [(Int, Int, Int, Int, Int)] = [
            (575, 95, 120, 80, 78),
            (660, 185, 90, 70, 66),
            (505, 215, 80, 65, 50),
            (680, 55, 75, 60, 56),
            (448, 140, 40, 40, 16),
            (645, 355, 115, 62, 46),
        ]
        var h = 4.0
        for cone in cones {
            let dx = Double(x - cone.0) / Double(cone.2)
            let dz = Double(z - cone.1) / Double(cone.3)
            let q = dx * dx + dz * dz
            if q < 1 {
                h += Double(cone.4) * pow(1 - q, 1.8)
            }
        }
        var height = Int(h)
        if height > 10 { height += rpNoise(x, z + 733) }
        return max(4, min(88, height))
    }


    // MARK: - Colonnes de relief

    /// Matériau de surface selon l'altitude : herbe, roche, neige.
    private func rpCapMaterial(_ h: Int) -> UInt8 {
        if h >= 72 { return Mat.white }
        if h >= 56 { return Mat.stone }
        return Mat.grass
    }


    /// Rangée sculptée avec regroupement des colonnes de même
    /// hauteur en pavés : le lissage du relief donne de longues
    /// séries, la construction reste rapide.
    /// mode : 0 nord, 1 ouest, 2 est (hauteur selon le secteur).
    private func rpRowHeight(_ mode: Int, _ x: Int, _ z: Int) -> Int {
        if mode == 0 {
            var h = rpNorthHeight(x, z)
            if x >= 409 { h = max(h, rpEastHeight(x, z)) }
            return h
        }
        if mode == 1 {
            var h = rpWestHeight(x, z)
            if z <= 55 { h = max(h, rpNorthHeight(x, z)) }
            return h
        }
        var h = rpEastHeight(x, z)
        if z <= 55 { h = max(h, rpNorthHeight(x, z)) }
        return h
    }

    private func rpSculptRow(_ z: Int, _ x0: Int, _ x1: Int,
                             _ mode: Int) {
        var x = x0
        while x <= x1 {
            let h = rpRowHeight(mode, x, z)
            var end = x
            while end < x1 && rpRowHeight(mode, end + 1, z) == h {
                end += 1
            }
            if h <= 4 {
                fill(x, end, 4, 4, z, z, Mat.grass)
            } else {
                if h > 5 {
                    fill(x, end, 5, h - 1, z, z, Mat.stone)
                }
                fill(x, end, h, h, z, z, rpCapMaterial(h))
            }
            x = end + 1
        }
    }

    /// Colonne imposée (chemin, terrasse, escalier) : efface
    /// au-dessus jusqu'à la hauteur de passage, remplit en dessous,
    /// surface `top`. Le flanc de terrasse montre la pierre, comme
    /// un mur de soutènement taillé dans la pente.
    private func rpSetColumn(_ x: Int, _ z: Int, _ h: Int, _ top: UInt8) {
        if h < 4 { return }
        fill(x, x, h + 1, min(127, h + 28), z, z, Mat.air)
        if h > 5 {
            fill(x, x, 5, h - 1, z, z, Mat.stone)
        }
        if h == 5 {
            putRaw(x, 5, z, Mat.stone)
        }
        putRaw(x, h, z, top)
        if h == 4 {
            putRaw(x, 4, z, top)
        }
    }

    private func rpSculptNorth() {
        for z in 0...55 {
            rpSculptRow(z, 0, 703, 0)
        }
    }

    private func rpSculptWest() {
        for z in 28...483 {
            let x1 = z >= 318 ? 29 : 38
            rpSculptRow(z, 0, x1, 1)
        }
    }

    private func rpSculptEast() {
        for z in 0...429 {
            rpSculptRow(z, 409, 703, 2)
        }
    }

    // MARK: - Chemins, escaliers, terrasses

    /// Segment de chemin taillé en terrasse : brosse carrée de
    /// `width` voxels, hauteur interpolée entre les extrémités.
    /// Les pentes restent très inférieures au step-assist (0,55 m) :
    /// au plus ~2 voxels de montée par pas sur les lacets raides.
    private func rpPathSegment(_ x0: Int, _ z0: Int, _ h0: Int,
                               _ x1: Int, _ z1: Int, _ h1: Int,
                               _ width: Int, _ top: UInt8) {
        let steps = max(abs(x1 - x0), abs(z1 - z0))
        let half = width / 2
        var i = 0
        while i <= steps {
            let cx = rpLerp(x0, x1, i, steps)
            let cz = rpLerp(z0, z1, i, steps)
            let h = rpLerp(h0, h1, i, steps)
            for dz in -half...half {
                for dx in -half...half {
                    rpSetColumn(cx + dx, cz + dz, h, top)
                }
            }
            i += 2
        }
        // Extrémité exacte (le pas de 2 peut la sauter).
        for dz in -half...half {
            for dx in -half...half {
                rpSetColumn(x1 + dx, z1 + dz, h1, top)
            }
        }
    }

    /// Escalier extérieur droit le long de z, parapets de pierre
    /// sur les deux bords (largeur utile = largeur - 2).
    private func rpStairZ(_ x0: Int, _ x1: Int, _ z0: Int, _ h0: Int,
                          _ z1: Int, _ h1: Int) {
        let steps = abs(z1 - z0)
        var i = 0
        while i <= steps {
            let z = rpLerp(z0, z1, i, steps)
            let h = rpLerp(h0, h1, i, steps)
            for x in x0...x1 {
                rpSetColumn(x, z, h, Mat.pavement)
            }
            rpSetColumn(x0, z, h + 5, Mat.stone)
            rpSetColumn(x1, z, h + 5, Mat.stone)
            i += 1
        }
    }

    /// Escalier extérieur droit le long de x, parapets de pierre.
    private func rpStairX(_ z0: Int, _ z1: Int, _ x0: Int, _ h0: Int,
                          _ x1: Int, _ h1: Int) {
        let steps = abs(x1 - x0)
        var i = 0
        while i <= steps {
            let x = rpLerp(x0, x1, i, steps)
            let h = rpLerp(h0, h1, i, steps)
            for z in z0...z1 {
                rpSetColumn(x, z, h, Mat.pavement)
            }
            rpSetColumn(x, z0, h + 5, Mat.stone)
            rpSetColumn(x, z1, h + 5, Mat.stone)
            i += 1
        }
    }

    /// Terrasse plane (point de vue, plateforme) : pavé, dégagement
    /// au-dessus, soubassement pierre.
    private func rpPlatform(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                            _ h: Int, _ top: UInt8) {
        fill(x0, x1, h + 1, min(127, h + 30), z0, z1, Mat.air)
        if h > 5 {
            fill(x0, x1, 5, h - 1, z0, z1, Mat.stone)
        }
        fill(x0, x1, h, h, z0, z1, top)
    }

    /// Garde-corps le long de x à hauteur de sol `h` : poteaux tous
    /// les 12 voxels et lisse haute, tous reliés entre eux et au sol.
    private func rpRailingX(_ x0: Int, _ x1: Int, _ z: Int, _ h: Int) {
        fill(x0, x1, h + 8, h + 9, z, z + 1, Mat.woodDark)
        var x = x0
        while x <= x1 {
            fill(x, x + 1, h + 1, h + 8, z, z + 1, Mat.woodDark)
            x += 12
        }
        fill(x1 - 1, x1, h + 1, h + 8, z, z + 1, Mat.woodDark)
    }

    /// Garde-corps le long de z.
    private func rpRailingZ(_ z0: Int, _ z1: Int, _ x: Int, _ h: Int) {
        fill(x, x + 1, h + 8, h + 9, z0, z1, Mat.woodDark)
        var z = z0
        while z <= z1 {
            fill(x, x + 1, h + 1, h + 8, z, z + 1, Mat.woodDark)
            z += 12
        }
        fill(x, x + 1, h + 1, h + 8, z1 - 1, z1, Mat.woodDark)
    }

    /// Banc d'extérieur sur sol `top` (surface), dossier au nord.
    private func rpBench(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 16, top + 4, top + 5, z + 2, z + 6, Mat.wood)
        fill(x + 1, x + 2, top + 1, top + 3, z + 2, z + 5, Mat.woodDark)
        fill(x + 14, x + 15, top + 1, top + 3, z + 2, z + 5, Mat.woodDark)
        fill(x, x + 16, top + 6, top + 10, z, z + 1, Mat.wood)
    }

    /// Longue-vue de point de vue : socle pierre, fourche, tube
    /// métal en escalier de voxels (relié face à face) pointé vers
    /// `dirZ` (+1 sud, -1 nord) en montant.
    private func rpTelescope(_ x: Int, _ z: Int, _ top: Int, _ dirZ: Int) {
        fill(x - 2, x + 2, top + 1, top + 7, z - 2, z + 2, Mat.stone)
        fill(x - 1, x + 1, top + 8, top + 9, z - 1, z + 1, Mat.metal)
        var i = 0
        while i < 12 {
            let ty = top + 10 + i / 2
            let tz = z + dirZ * i
            fill(x - 1, x + 1, ty, ty + 1, tz, tz, Mat.metal)
            i += 1
        }
        let endZ = z + dirZ * 12
        fill(x - 1, x + 1, top + 16, top + 17, endZ, endZ, Mat.glass)
        fill(x - 1, x + 1, top + 9, top + 10, z - dirZ,
             z - dirZ, Mat.black)
    }

    /// Mât de drapeau sur sol `top`.
    private func rpFlag(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 1, top + 1, top + 34, z, z + 1, Mat.metal)
        fill(x + 2, x + 15, top + 27, top + 33, z, z + 1, Mat.red)
        fill(x + 2, x + 15, top + 30, top + 30, z, z + 1, Mat.white)
        putRaw(x, top + 35, z, Mat.gold)
        putRaw(x + 1, top + 35, z + 1, Mat.gold)
    }

    /// Panneau indicateur en bois sur sol `top`.
    private func rpSign(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 1, top + 1, top + 13, z, z + 1, Mat.woodDark)
        fill(x - 5, x + 6, top + 10, top + 14, z, z + 1, Mat.wood)
        fill(x - 4, x + 5, top + 12, top + 12, z, z + 1, Mat.white)
    }

    /// Lampadaire de chemin/quai, base sur sol `top`.
    private func rpLamp(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 1, top + 1, top + 22, z, z + 1, Mat.black)
        fill(x - 1, x + 2, top + 23, top + 25, z - 1, z + 2, Mat.yellow)
        fill(x - 1, x + 2, top + 26, top + 26, z - 1, z + 2, Mat.black)
    }

    /// Mât caméra : poteau, bras et boîtier cameraDark centré sur
    /// l'ancre (cx, cz), sommet du boîtier à `camTopY`.
    private func rpCameraMast(_ cx: Int, _ cz: Int, _ groundTop: Int,
                              _ camTopY: Int) {
        fill(cx - 2, cx - 1, groundTop + 1, camTopY - 2, cz - 2, cz - 1,
             Mat.black)
        fill(cx - 2, cx + 1, camTopY - 3, camTopY - 3, cz - 2, cz + 1,
             Mat.black)
        fill(cx - 1, cx + 1, camTopY - 2, camTopY, cz - 1, cz + 1,
             Mat.cameraDark)
    }

    private func rpBuildPaths() {
        // --- Crête nord : chemin de crête, escaliers, descente est.
        for x in 0...703 {
            let h = max(rpNorthCrest(x),
                        x >= 409 ? rpEastHeight(x, 11) : 4)
            for z in 7...15 {
                rpSetColumn(x, z, h, Mat.sand)
            }
        }
        // Point de vue du sommet nord (x390, y66).
        rpPlatform(376, 404, 3, 18, 64, Mat.pavement)
        rpRailingX(376, 404, 17, 64)
        rpBench(380, 10, 64)
        rpTelescope(396, 8, 64, 1)
        rpFlag(378, 5, 64)
        // Deux escaliers sud vers le couloir des jardins (z53-57,
        // pavé le long de la haie nord du domaine).
        fill(30, 445, 4, 4, 53, 56, Mat.pavement)
        rpStairZ(118, 131, 16, rpNorthCrest(124), 54, 5)
        rpStairZ(328, 341, 16, rpNorthCrest(334), 54, 5)
        rpSign(112, 50, 4)
        rpSign(322, 50, 4)
        // Descente est : la crête nord rejoint le massif nord-est.
        rpPathSegment(690, 11, 48, 660, 60, 56, 11, Mat.sand)
        rpPathSegment(660, 60, 56, 640, 95, 62, 11, Mat.sand)

        // --- Crête ouest : chemin, escalier de l'allée, descente sud.
        for z in 30...483 {
            let h = rpWestCrest(z)
            for x in 4...13 {
                rpSetColumn(x, z, h, Mat.sand)
            }
        }
        // Jonction nord-ouest avec la crête nord.
        rpPathSegment(8, 30, rpWestCrest(30), 8, 11, rpNorthCrest(8),
                      11, Mat.sand)
        // Point de vue ouest (z370, y62) sur les jardins.
        rpPlatform(2, 16, 358, 382, 60, Mat.pavement)
        rpRailingZ(358, 382, 15, 60)
        rpBench(4, 366, 60)
        rpFlag(4, 360, 60)
        // Escalier depuis l'extrémité ouest de l'allée privée.
        fill(39, 52, 4, 4, 284, 301, Mat.pavement)
        rpStairX(286, 299, 38, 5, 12, rpWestCrest(292))
        rpSign(42, 282, 4)
        // Couloir pavé au pied est de la crête, le long de la haie.
        fill(35, 37, 4, 4, 62, 260, Mat.pavement)

        // --- Prairie de l'est : chemin de bordure nord-sud le long
        // de la haie du domaine, du nord au port.
        rpPathSegment(426, 60, 8, 426, 120, 11, 11, Mat.sand)
        rpPathSegment(426, 120, 11, 426, 180, 8, 11, Mat.sand)
        rpPathSegment(426, 180, 8, 426, 295, 5, 11, Mat.sand)
        rpPathSegment(426, 295, 5, 426, 447, 5, 11, Mat.sand)
        rpPathSegment(426, 447, 5, 426, 520, 5, 11, Mat.sand)
        // Branche du mamelon caméra (ancre 440, 140) puis vallée.
        rpPathSegment(426, 144, 11, 440, 144, 16, 11, Mat.sand)
        rpPathSegment(440, 144, 16, 475, 148, 10, 11, Mat.sand)
        rpPathSegment(475, 148, 10, 520, 168, 12, 11, Mat.sand)
        rpPathSegment(520, 168, 12, 545, 180, 20, 11, Mat.sand)
        rpPlatform(432, 452, 128, 140, 16, Mat.pavement)
        rpCameraMast(440, 140, 16, 34)
        rpBench(434, 130, 16)
        rpSign(430, 152, 8)

        // --- Portail de l'allée vers les collines et le port.
        rpPathSegment(412, 295, 4, 465, 288, 5, 13, Mat.sand)
        rpSign(416, 282, 4)
        rpLamp(418, 282, 4)
        // Lacets de l'épaule sud (belvédère y52).
        rpPathSegment(465, 288, 5, 470, 255, 14, 11, Mat.sand)
        rpPathSegment(470, 255, 14, 530, 245, 28, 11, Mat.sand)
        rpPathSegment(530, 245, 28, 475, 228, 36, 11, Mat.sand)
        rpPathSegment(475, 228, 36, 535, 215, 42, 11, Mat.sand)
        rpPathSegment(535, 215, 42, 505, 205, 52, 11, Mat.sand)
        // Descente au col puis lacets du grand sommet (y76).
        rpPathSegment(505, 205, 52, 545, 180, 20, 11, Mat.sand)
        rpPathSegment(545, 180, 20, 600, 168, 28, 11, Mat.sand)
        rpPathSegment(600, 168, 28, 540, 150, 34, 11, Mat.sand)
        rpPathSegment(540, 150, 34, 615, 138, 52, 11, Mat.sand)
        rpPathSegment(615, 138, 52, 555, 122, 66, 11, Mat.sand)
        rpPathSegment(555, 122, 66, 575, 108, 76, 11, Mat.sand)
        // Éperon est : du grand sommet vers le sommet est (y70).
        rpPathSegment(590, 110, 74, 635, 150, 52, 11, Mat.sand)
        rpPathSegment(635, 150, 52, 660, 185, 68, 11, Mat.sand)
        rpPlatform(646, 674, 172, 198, 68, Mat.pavement)
        rpBench(652, 178, 68)
        rpFlag(650, 175, 68)

        // --- Colline du port : chemin de crête et point de vue.
        rpPathSegment(515, 298, 5, 545, 322, 12, 11, Mat.sand)
        rpPathSegment(545, 322, 12, 575, 340, 24, 11, Mat.sand)
        rpPathSegment(575, 340, 24, 600, 350, 38, 11, Mat.sand)
        rpPathSegment(600, 350, 38, 645, 355, 48, 11, Mat.sand)
        rpPathSegment(465, 288, 5, 515, 298, 5, 11, Mat.sand)
        // Descente sud vers le quai, à l'est du tunnel.
        rpPathSegment(645, 355, 48, 652, 385, 24, 11, Mat.sand)
        rpPathSegment(652, 385, 24, 648, 418, 8, 11, Mat.sand)
    }

    // MARK: - Ruisseau des collines vers le port

    /// Ruisseau x452-461 : source en mare au pied de l'épaule sud,
    /// descente en prairie, canal à travers le quai jusqu'au bassin.
    /// Eau y2-3 (surface 0,4 m), fond pierre y1, berges pierre y5.
    /// Les ponts sont posés après, dans le port et ici pour l'allée.
    private func rpBuildStream() {
        // Mare de source et rochers.
        fill(446, 467, 1, 1, 222, 238, Mat.stone)
        fill(448, 465, 2, 3, 224, 236, Mat.water)
        rpRock(448, 226, 4, 4)
        rpRock(464, 234, 4, 5)
        // Chenal nord-sud jusqu'au quai.
        fill(452, 461, 1, 1, 239, 468, Mat.stone)
        fill(452, 461, 2, 3, 239, 468, Mat.water)
        fill(450, 451, 0, 5, 239, 418, Mat.stone)
        fill(462, 463, 0, 5, 239, 418, Mat.stone)
        fill(450, 451, 6, 6, 239, 418, Mat.grass)
        fill(462, 463, 6, 6, 239, 418, Mat.grass)
        // Pont de l'allée (le chemin portail-collines enjambe).
        rpBridgeX(442, 472, 284, 297, 6)
        // Petit pont du chemin de prairie vers la mare.
        rpBridgeX(438, 468, 252, 261, 6)
    }

    /// Pont plat en bois le long de x, tablier à `deckTop`, piles
    /// aux deux rives, rampes d'accès en marches aux extrémités,
    /// garde-corps nord et sud.
    private func rpBridgeX(_ x0: Int, _ x1: Int, _ z0: Int, _ z1: Int,
                           _ deckTop: Int) {
        fill(x0, x1, deckTop - 1, deckTop, z0, z1, Mat.wood)
        var plankX = x0
        while plankX <= x1 {
            fill(plankX, plankX, deckTop, deckTop, z0, z1, Mat.woodDark)
            plankX += 6
        }
        // Piles dans l'eau / sur les berges.
        fill(x0 + 8, x0 + 10, 0, deckTop - 2, z0 + 1, z0 + 3, Mat.woodDark)
        fill(x0 + 8, x0 + 10, 0, deckTop - 2, z1 - 3, z1 - 1, Mat.woodDark)
        fill(x1 - 10, x1 - 8, 0, deckTop - 2, z0 + 1, z0 + 3, Mat.woodDark)
        fill(x1 - 10, x1 - 8, 0, deckTop - 2, z1 - 3, z1 - 1, Mat.woodDark)
        rpRailingX(x0, x1, z0, deckTop)
        rpRailingX(x0, x1, z1 - 1, deckTop)
    }

    // MARK: - Props du port

    /// Caisse en bois à renforts, base `y`.
    private func rpCrate(_ x: Int, _ y: Int, _ z: Int, _ size: Int) {
        fill(x, x + size - 1, y, y + size - 1, z, z + size - 1, Mat.wood)
        fill(x, x + size - 1, y + size - 1, y + size - 1, z, z,
             Mat.woodDark)
        fill(x, x + size - 1, y + size - 1, y + size - 1,
             z + size - 1, z + size - 1, Mat.woodDark)
        fill(x, x, y, y + size - 1, z, z, Mat.woodDark)
        fill(x + size - 1, x + size - 1, y, y + size - 1, z, z,
             Mat.woodDark)
    }

    /// Palette de bois au sol `top`, caisses dessus.
    private func rpPallet(_ x: Int, _ z: Int, _ top: Int) {
        var slat = 0
        while slat < 12 {
            fill(x + slat, x + slat + 1, top + 1, top + 1, z, z + 11,
                 Mat.wood)
            slat += 3
        }
        rpCrate(x + 1, top + 2, z + 1, 5)
        rpCrate(x + 6, top + 2, z + 5, 5)
    }

    /// Baril 5x5 à cerclages métal, base sur sol `top`.
    private func rpBarrel(_ x: Int, _ z: Int, _ top: Int, _ m: UInt8) {
        fill(x + 1, x + 3, top + 1, top + 8, z, z + 4, m)
        fill(x, x + 4, top + 1, top + 8, z + 1, z + 3, m)
        fill(x, x + 4, top + 2, top + 2, z + 1, z + 3, Mat.metal)
        fill(x, x + 4, top + 7, top + 7, z + 1, z + 3, Mat.metal)
        fill(x + 1, x + 3, top + 9, top + 9, z + 1, z + 3, Mat.woodDark)
    }

    /// Bollard d'amarrage sur quai `top`, anneau métal à côté.
    private func rpBollard(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 2, top + 1, top + 4, z, z + 2, Mat.black)
        fill(x - 1, x + 3, top + 5, top + 5, z - 1, z + 3, Mat.metal)
        putRaw(x + 3, top + 1, z + 1, Mat.metal)
        putRaw(x + 4, top + 1, z + 1, Mat.metal)
        putRaw(x + 4, top + 2, z + 1, Mat.metal)
    }

    /// Conteneur maritime le long de x (30 x 14, hauteur 13), base
    /// `baseY` : coque, nervures verticales, portes à l'est.
    private func rpContainer(_ x: Int, _ z: Int, _ baseY: Int, _ m: UInt8) {
        fill(x, x + 29, baseY, baseY + 12, z, z + 13, m)
        fill(x + 1, x + 28, baseY + 1, baseY + 11, z + 1, z + 12, Mat.air)
        var ribX = x + 3
        while ribX < x + 28 {
            fill(ribX, ribX, baseY, baseY + 12, z, z, Mat.black)
            fill(ribX, ribX, baseY, baseY + 12, z + 13, z + 13, Mat.black)
            ribX += 5
        }
        fill(x + 29, x + 29, baseY, baseY + 12, z + 6, z + 7, Mat.black)
        fill(x + 29, x + 29, baseY + 4, baseY + 8, z + 4, z + 4, Mat.metal)
        fill(x + 29, x + 29, baseY + 4, baseY + 8, z + 9, z + 9, Mat.metal)
        fill(x, x + 29, baseY + 12, baseY + 12, z, z + 13, Mat.metal)
    }

    /// Corde d'amarrage en escalier de voxels noirs, reliée face à
    /// face du bollard au taquet du bateau.
    private func rpRope(_ x0: Int, _ y0: Int, _ z0: Int,
                        _ x1: Int, _ y1: Int, _ z1: Int) {
        let steps = max(abs(x1 - x0), abs(z1 - z0), abs(y1 - y0))
        var i = 0
        while i <= steps {
            let x = rpLerp(x0, x1, i, steps)
            let y = rpLerp(y0, y1, i, steps)
            let z = rpLerp(z0, z1, i, steps)
            putRaw(x, y, z, Mat.black)
            putRaw(x, y + 1, z, Mat.black)
            i += 1
        }
    }

    // MARK: - Port sud-est

    /// Quai nord (z420-468, surface y7), bassin (z469-535, eau
    /// y2-4, fond y1), quai ouest, digue est et brise-lames sud.
    /// Le canal du ruisseau traverse le quai nord en x452-461.
    private func rpBuildPort() {
        // Quais pleins béton, surface pavée, liseré jaune de sécurité
        // et bordure pierre côté eau.
        fill(440, 703, 0, 6, 420, 468, Mat.concrete)
        fill(440, 703, 7, 7, 420, 468, Mat.pavement)
        fill(440, 469, 0, 6, 469, 543, Mat.concrete)
        fill(440, 469, 7, 7, 469, 543, Mat.pavement)
        fill(462, 703, 7, 7, 464, 464, Mat.yellow)
        fill(465, 465, 7, 7, 469, 543, Mat.yellow)
        fill(440, 703, 3, 6, 467, 468, Mat.stone)
        fill(467, 469, 3, 6, 469, 543, Mat.stone)
        // Canal du ruisseau à travers le quai + pont des jardins.
        fill(452, 461, 1, 1, 419, 468, Mat.stone)
        fill(452, 461, 2, 4, 419, 468, Mat.water)
        fill(450, 451, 0, 7, 419, 468, Mat.stone)
        fill(462, 463, 0, 7, 419, 468, Mat.stone)
        rpBridgeX(448, 466, 442, 454, 8)
        // Rampe du portail des jardins vers le quai ouest du canal.
        rpPathSegment(412, 447, 4, 438, 447, 7, 13, Mat.pavement)
        rpSign(416, 434, 4)
        rpLamp(418, 434, 4)
        // Rampe sud : prairie vers le quai ouest.
        rpPathSegment(426, 520, 5, 446, 520, 7, 13, Mat.pavement)

        // Bassin : fond peu profond, eau non solide, on y marche et
        // on ressort par les escaliers immergés.
        fill(470, 693, 0, 1, 469, 543, Mat.stone)
        fill(470, 693, 2, 4, 469, 543, Mat.water)
        // Digue est praticable et brise-lames sud, phare au coin.
        fill(694, 703, 0, 7, 469, 543, Mat.stone)
        fill(694, 703, 8, 8, 469, 543, Mat.pavement)
        fill(560, 703, 0, 7, 536, 543, Mat.stone)
        fill(560, 703, 8, 8, 536, 543, Mat.pavement)
        rpRailingZ(469, 543, 701, 8)
        rpBeacon(696, 534, 8)
        rpLamp(697, 485, 8)
        rpLamp(697, 515, 8)
        // Enrochements au pied de la digue et du brise-lames.
        rpRock(690, 490, 3, 5)
        rpRock(690, 525, 3, 6)
        rpRock(600, 532, 3, 5)
        rpRock(655, 532, 3, 6)
        // Escalier immergé de la digue.
        fill(688, 693, 0, 5, 500, 507, Mat.stone)
        fill(684, 687, 0, 3, 500, 507, Mat.stone)
        // Escalier immergé du quai nord, à l'est du bateau.
        fill(640, 655, 0, 5, 469, 471, Mat.stone)
        fill(640, 655, 0, 3, 472, 474, Mat.stone)
        // Escalier immergé du quai ouest.
        fill(470, 472, 0, 5, 515, 530, Mat.stone)
        fill(473, 475, 0, 3, 515, 530, Mat.stone)
        // Défenses pneus sur les faces de quai.
        var fenderX = 480
        while fenderX < 690 {
            fill(fenderX, fenderX + 4, 3, 6, 469, 469, Mat.black)
            fenderX += 36
        }
        var fenderZ = 482
        while fenderZ < 535 {
            fill(470, 470, 3, 6, fenderZ, fenderZ + 4, Mat.black)
            fenderZ += 36
        }

        rpBuildHangar()
        rpBuildCrane()
        rpBuildBoat()
        rpBuildJetty()

        // Caméra du port : mât sur le bord nord du quai, ancre
        // (520, 430), regard sud sur hangar, grue et bassin.
        rpCameraMast(520, 430, 7, 33)
        rpLamp(500, 426, 7)
        rpLamp(620, 426, 7)
        rpLamp(690, 426, 7)
        rpLamp(446, 500, 7)
        rpLamp(446, 535, 7)
        // Conteneurs et stockage sur le quai nord-ouest.
        rpContainer(472, 438, 8, Mat.red)
        rpContainer(472, 438, 21, Mat.blue)
        rpContainer(472, 454, 8, Mat.emerald)
        rpPallet(508, 440, 7)
        rpPallet(508, 454, 7)
        rpBarrel(532, 436, 7, Mat.blue)
        rpBarrel(538, 436, 7, Mat.red)
        rpBarrel(532, 442, 7, Mat.black)
        rpCrate(626, 8, 438, 7)
        rpCrate(626, 15, 438, 6)
        rpCrate(636, 8, 452, 6)
        rpPallet(618, 454, 7)
        rpForklift(478, 424, 7)
        // Bollards le long des quais (gaps : passerelle, jetée, grue).
        var bx = 478
        while bx < 695 {
            if !(bx >= 492 && bx <= 520) && !(bx >= 556 && bx <= 578)
                && !(bx >= 640 && bx <= 690) {
                rpBollard(bx, 465, 7)
            }
            bx += 28
        }
        var bz = 482
        while bz < 538 {
            rpBollard(464, bz, 7)
            bz += 28
        }
        rpBench(486, 424, 7)
        rpSign(466, 426, 7)
    }

    /// Phare de digue : tour rayée rouge/blanc, galerie, lampe.
    private func rpBeacon(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 5, top + 1, top + 8, z, z + 5, Mat.white)
        fill(x, x + 5, top + 9, top + 14, z, z + 5, Mat.red)
        fill(x, x + 5, top + 15, top + 20, z, z + 5, Mat.white)
        fill(x - 1, x + 6, top + 21, top + 21, z - 1, z + 6, Mat.black)
        fill(x + 1, x + 4, top + 22, top + 25, z + 1, z + 4, Mat.yellow)
        fill(x, x + 5, top + 26, top + 27, z, z + 5, Mat.black)
        fill(x + 2, x + 3, top + 28, top + 28, z + 2, z + 3, Mat.black)
    }

    /// Chariot élévateur jaune, fourches et palette chargée.
    private func rpForklift(_ x: Int, _ z: Int, _ top: Int) {
        fill(x + 1, x + 4, top + 1, top + 5, z, z + 3, Mat.black)
        fill(x + 1, x + 4, top + 1, top + 5, z + 9, z + 12, Mat.black)
        fill(x + 11, x + 14, top + 1, top + 5, z, z + 3, Mat.black)
        fill(x + 11, x + 14, top + 1, top + 5, z + 9, z + 12, Mat.black)
        fill(x, x + 15, top + 5, top + 10, z + 1, z + 11, Mat.yellow)
        fill(x + 2, x + 9, top + 11, top + 18, z + 2, z + 10, Mat.black)
        fill(x + 3, x + 8, top + 12, top + 17, z + 3, z + 9, Mat.glass)
        fill(x + 1, x + 10, top + 19, top + 20, z + 1, z + 11, Mat.yellow)
        // Mât de levage et fourches à l'est, palette en l'air reliée.
        fill(x + 16, x + 17, top + 1, top + 24, z + 1, z + 2, Mat.black)
        fill(x + 16, x + 17, top + 1, top + 24, z + 10, z + 11, Mat.black)
        fill(x + 16, x + 17, top + 23, top + 24, z + 1, z + 11, Mat.black)
        fill(x + 18, x + 27, top + 8, top + 8, z + 2, z + 3, Mat.metal)
        fill(x + 18, x + 27, top + 8, top + 8, z + 9, z + 10, Mat.metal)
        fill(x + 18, x + 27, top + 9, top + 9, z + 1, z + 11, Mat.wood)
        rpCrate(x + 19, top + 10, z + 2, 7)
    }

    /// Hangar de quai x548-612, z434-464 : brique et bois, grande
    /// porte sud ouverte, porte ouest, toit en pente, stockage et
    /// butin « Argenterie du port » sur caisse en (580, 450).
    private func rpBuildHangar() {
        fill(548, 612, 8, 29, 434, 435, Mat.brick)
        fill(548, 612, 8, 29, 463, 464, Mat.brick)
        fill(548, 549, 8, 29, 434, 464, Mat.brick)
        fill(611, 612, 8, 29, 434, 464, Mat.brick)
        // Soubassement pierre et chaînages bois.
        fill(548, 612, 8, 11, 434, 435, Mat.stone)
        fill(548, 612, 8, 11, 463, 464, Mat.stone)
        fill(548, 549, 8, 11, 434, 464, Mat.stone)
        fill(611, 612, 8, 11, 434, 464, Mat.stone)
        var postX = 556
        while postX < 612 {
            fill(postX, postX + 1, 8, 29, 434, 435, Mat.woodDark)
            fill(postX, postX + 1, 8, 29, 463, 464, Mat.woodDark)
            postX += 14
        }
        // Grande porte sud ouverte, panneau coulissant garé à l'est.
        fill(565, 595, 8, 26, 463, 464, Mat.air)
        fill(596, 610, 8, 26, 465, 466, Mat.wood)
        fill(596, 610, 16, 17, 465, 466, Mat.woodDark)
        fill(563, 597, 27, 29, 463, 464, Mat.woodDark)
        // Porte ouest vers le pont des jardins.
        fill(548, 549, 8, 24, 444, 454, Mat.air)
        fill(548, 549, 25, 29, 443, 455, Mat.woodDark)
        // Fenêtres hautes nord et sud.
        var winX = 556
        while winX < 604 {
            fill(winX, winX + 7, 19, 26, 434, 435, Mat.glass)
            if winX < 560 || winX > 596 {
                fill(winX, winX + 7, 19, 26, 463, 464, Mat.glass)
            }
            winX += 16
        }
        // Pignons et toit en pente, faîtage le long de x à z449.
        var z = 432
        while z <= 466 {
            let run = z <= 449 ? z - 432 : 466 - z
            let y = 30 + run * 12 / 17
            fill(545, 615, y, y + 1, z, z, Mat.roof)
            z += 1
        }
        fill(545, 615, 43, 43, 448, 450, Mat.woodDark)
        var gz = 436
        while gz <= 462 {
            let run = gz <= 449 ? gz - 432 : 466 - gz
            let roofY = 30 + run * 12 / 17
            if roofY > 30 {
                fill(548, 549, 30, roofY - 1, gz, gz, Mat.brick)
                fill(611, 612, 30, roofY - 1, gz, gz, Mat.brick)
            }
            gz += 1
        }
        // Intérieur : rayonnages, caisses, barils, établi.
        fill(552, 608, 8, 20, 437, 439, Mat.woodDark)
        var shelfX = 554
        while shelfX < 604 {
            fill(shelfX, shelfX + 6, 10, 13, 437, 439, Mat.books)
            fill(shelfX, shelfX + 6, 16, 19, 437, 439, Mat.wood)
            shelfX += 10
        }
        rpCrate(554, 8, 452, 7)
        rpCrate(554, 15, 452, 6)
        rpCrate(596, 8, 446, 7)
        rpBarrel(602, 456, 7, Mat.blue)
        rpBarrel(596, 456, 7, Mat.red)
        fill(600, 608, 8, 13, 440, 446, Mat.wood)
        fill(600, 608, 14, 14, 440, 446, Mat.woodDark)
        // Butin : caisse-présentoir sous l'ancre (580, 450), surface
        // y11, argenterie métal/blanc autour, visible par la porte.
        rpCrate(576, 8, 446, 8)
        fill(577, 583, 11, 11, 447, 453, Mat.red)
        putRaw(577, 12, 448, Mat.metal)
        putRaw(583, 12, 448, Mat.metal)
        putRaw(577, 12, 452, Mat.white)
        putRaw(583, 12, 452, Mat.white)
        rpLamp(556, 458, 7)
        rpLamp(604, 458, 7)
    }

    /// Grue portique jaune x645-685 : quatre jambes, contreventements,
    /// cabine vitrée, flèche treillis vers le sud au-dessus du bassin,
    /// câble, palonnier et conteneur suspendu relié au câble.
    private func rpBuildCrane() {
        let legs = [(646, 434), (680, 434), (646, 458), (680, 458)]
        for leg in legs {
            fill(leg.0, leg.0 + 3, 8, 46, leg.1, leg.1 + 3, Mat.yellow)
            fill(leg.0 - 1, leg.0 + 4, 8, 9, leg.1 - 1, leg.1 + 4,
                 Mat.concrete)
        }
        // Contreventements diagonaux en escalier, faces est et ouest.
        var i = 0
        while i < 24 {
            let y = 10 + i
            let z = 438 + i
            fill(646, 649, y, y + 1, z, z + 1, Mat.yellow)
            fill(680, 683, y, y + 1, z, z + 1, Mat.yellow)
            i += 1
        }
        // Poutres sommitales et chemin de roulement vers le sud.
        fill(644, 686, 47, 50, 432, 437, Mat.yellow)
        fill(644, 686, 47, 50, 456, 461, Mat.yellow)
        fill(644, 649, 47, 50, 432, 496, Mat.yellow)
        fill(680, 685, 47, 50, 432, 496, Mat.yellow)
        // Treillis entre les deux longerons de la flèche.
        var tz = 440
        while tz < 494 {
            fill(650, 679, 48, 49, tz, tz + 1, Mat.yellow)
            tz += 10
        }
        fill(644, 686, 51, 52, 490, 496, Mat.yellow)
        // Cabine de conduite vitrée sous la poutre sud.
        fill(656, 668, 36, 46, 452, 460, Mat.yellow)
        fill(657, 667, 39, 44, 460, 460, Mat.glass)
        fill(656, 656, 39, 44, 453, 459, Mat.glass)
        fill(668, 668, 39, 44, 453, 459, Mat.glass)
        // Chariot, câble, palonnier, conteneur suspendu au-dessus de
        // l'eau (relié par le câble, il tombe si on le coupe).
        fill(660, 672, 44, 47, 480, 490, Mat.black)
        fill(665, 666, 28, 43, 484, 485, Mat.black)
        fill(652, 680, 27, 27, 478, 492, Mat.metal)
        rpContainer(652, 478, 14, Mat.blue)
        rpLamp(648, 464, 7)
    }

    /// Bateau de pêche/barge x520-635, z478-505 : coque galbée en
    /// contact avec l'eau et le fond peu profond, pont bois, cabine
    /// vitrée, cheminée, mât et gréement, caisses sur pont,
    /// passerelle depuis le quai et amarres aux bollards.
    private func rpBuildBoat() {
        // Coque pleine par tranches : poupe droite à l'ouest, étrave
        // effilée à l'est, quille sombre, flancs bleus, liseré blanc.
        var x = 520
        while x <= 635 {
            var halfBeam = 13
            if x > 600 {
                halfBeam = 13 - (x - 600) * 10 / 35
            }
            if x < 528 {
                halfBeam = 10 + (x - 520) * 3 / 8
            }
            let z0 = 491 - halfBeam
            let z1 = 491 + halfBeam
            fill(x, x, 2, 3, z0 + 3, z1 - 3, Mat.black)
            fill(x, x, 4, 7, z0, z1, Mat.blue)
            fill(x, x, 8, 8, z0, z1, Mat.white)
            fill(x, x, 9, 9, z0, z1, Mat.wood)
            x += 1
        }
        // Pavois suivant le galbe de la coque, ouverture de
        // passerelle au nord (x562-571).
        x = 520
        while x <= 635 {
            var halfBeam = 13
            if x > 600 {
                halfBeam = 13 - (x - 600) * 10 / 35
            }
            if x < 528 {
                halfBeam = 10 + (x - 520) * 3 / 8
            }
            let z0 = 491 - halfBeam
            let z1 = 491 + halfBeam
            if !(x >= 562 && x <= 571) {
                fill(x, x, 10, 12, z0, z0 + 1, Mat.blue)
                fill(x, x, 13, 13, z0, z0 + 1, Mat.woodDark)
            }
            fill(x, x, 10, 12, z1 - 1, z1, Mat.blue)
            fill(x, x, 13, 13, z1 - 1, z1, Mat.woodDark)
            x += 1
        }
        fill(520, 521, 10, 12, 482, 500, Mat.blue)
        // Cabine blanche vitrée, porte est, toit débordant.
        fill(540, 572, 10, 25, 482, 483, Mat.white)
        fill(540, 572, 10, 25, 499, 500, Mat.white)
        fill(540, 541, 10, 25, 482, 500, Mat.white)
        fill(571, 572, 10, 25, 482, 500, Mat.white)
        fill(546, 566, 16, 21, 482, 483, Mat.glass)
        fill(546, 566, 16, 21, 499, 500, Mat.glass)
        fill(571, 572, 10, 21, 488, 494, Mat.air)
        fill(571, 572, 22, 25, 487, 495, Mat.woodDark)
        fill(537, 575, 26, 27, 479, 503, Mat.woodDark)
        fill(540, 572, 10, 10, 484, 498, Mat.wood)
        fill(546, 556, 11, 15, 486, 492, Mat.wood)
        fill(560, 568, 11, 13, 494, 497, Mat.fabric)
        // Cheminée, bouée, feux de navigation.
        fill(546, 550, 28, 36, 486, 490, Mat.black)
        fill(545, 551, 37, 37, 485, 491, Mat.red)
        fill(552, 556, 15, 19, 481, 481, Mat.red)
        fill(553, 555, 16, 18, 481, 481, Mat.white)
        putRaw(540, 28, 480, Mat.red)
        putRaw(572, 28, 502, Mat.emerald)
        putRaw(556, 28, 491, Mat.yellow)
        // Mât, bôme, voile ferlée et gréement en escalier relié.
        fill(596, 597, 10, 50, 490, 491, Mat.woodDark)
        var i = 0
        while i < 30 {
            let bx = 598 + i
            let by = 14 + i / 3
            fill(bx, bx, by, by + 1, 490, 491, Mat.woodDark)
            if i > 2 && i < 27 {
                fill(bx, bx, by + 2, by + 4, 490, 491, Mat.fabric)
            }
            i += 1
        }
        rpRope(597, 50, 491, 633, 14, 491)
        rpRope(596, 50, 490, 524, 14, 490)
        // Cargaison de pont : caisses, barils, cordage enroulé.
        rpCrate(578, 10, 484, 7)
        rpCrate(578, 17, 484, 6)
        rpBarrel(588, 496, 9, Mat.blue)
        rpBarrel(582, 496, 9, Mat.red)
        fill(606, 614, 10, 10, 482, 490, Mat.sand)
        fill(608, 612, 11, 11, 484, 488, Mat.sand)
        fill(609, 611, 10, 11, 485, 487, Mat.wood)
        // Passerelle du quai au pont, piles dans l'eau, garde-corps.
        fill(562, 571, 8, 8, 464, 480, Mat.wood)
        fill(562, 563, 0, 7, 470, 472, Mat.woodDark)
        fill(570, 571, 0, 7, 470, 472, Mat.woodDark)
        rpRailingZ(464, 480, 562, 8)
        // Amarres vers les bollards du quai.
        rpRope(532, 11, 478, 534, 12, 466)
        rpRope(622, 11, 482, 626, 12, 466)
    }

    /// Jetée bois x498-515 vers le bassin, plateforme d'extrémité,
    /// petit canot amarré à l'ouest, échelle de remontée.
    private func rpBuildJetty() {
        fill(498, 515, 7, 8, 469, 505, Mat.wood)
        var plankZ = 469
        while plankZ <= 505 {
            fill(498, 515, 8, 8, plankZ, plankZ, Mat.woodDark)
            plankZ += 6
        }
        fill(490, 523, 7, 8, 496, 512, Mat.wood)
        for pile in [(499, 472), (512, 472), (499, 490), (512, 490),
                     (492, 498), (518, 498), (492, 508), (518, 508)] {
            fill(pile.0, pile.0 + 2, 0, 6, pile.1, pile.1 + 2,
                 Mat.woodDark)
        }
        rpRailingZ(469, 495, 498, 8)
        rpRailingZ(469, 495, 514, 8)
        rpRailingX(490, 523, 511, 8)
        rpBollard(494, 500, 8)
        rpBollard(516, 500, 8)
        rpLamp(504, 504, 8)
        rpCrate(510, 9, 498, 6)
        // Marches immergées au bout de la jetée.
        fill(500, 513, 0, 5, 513, 515, Mat.stone)
        fill(500, 513, 0, 3, 516, 518, Mat.stone)
        // Canot : coque rouge en contact avec l'eau, bancs, rames.
        var x = 478
        while x <= 494 {
            var halfBeam = 6
            if x > 488 { halfBeam = 6 - (x - 488) }
            if x < 482 { halfBeam = 4 + (x - 478) / 2 }
            fill(x, x, 2, 5, 495 - halfBeam, 495 + halfBeam, Mat.red)
            fill(x, x, 6, 6, 495 - halfBeam, 495 + halfBeam, Mat.white)
            x += 1
        }
        fill(480, 492, 6, 6, 491, 499, Mat.wood)
        fill(483, 484, 7, 7, 490, 500, Mat.woodDark)
        fill(488, 489, 7, 7, 490, 500, Mat.woodDark)
        rpRope(492, 7, 495, 496, 12, 501)
    }

    // MARK: - Tunnel sous la colline du port

    /// Tunnel nord-sud x618-631, z328-382 : sol pavé y4, voûte
    /// pierre y23-25, couverture de colline de 8 à 24 voxels,
    /// portails pierre, éclairage mural. Relie la prairie de
    /// l'allée au quai sans passer par le col.
    private func rpBuildTunnel() {
        // Abords pavés nord et sud.
        rpPathSegment(600, 302, 5, 624, 330, 4, 13, Mat.pavement)
        rpPathSegment(624, 380, 4, 622, 408, 6, 13, Mat.pavement)
        rpPathSegment(622, 408, 6, 620, 426, 7, 13, Mat.pavement)
        // Percement : air y5-22, parois et voûte pierre.
        fill(618, 631, 5, 22, 328, 382, Mat.air)
        fill(618, 631, 4, 4, 328, 382, Mat.pavement)
        fill(616, 617, 4, 25, 328, 382, Mat.stone)
        fill(632, 633, 4, 25, 328, 382, Mat.stone)
        fill(618, 631, 23, 25, 328, 382, Mat.stone)
        fill(618, 620, 21, 22, 328, 382, Mat.stone)
        fill(629, 631, 21, 22, 328, 382, Mat.stone)
        // Portails : piliers, linteau, bandeau, lampes.
        for pz in [326, 383] {
            fill(614, 617, 4, 28, pz, pz + 1, Mat.stone)
            fill(632, 635, 4, 28, pz, pz + 1, Mat.stone)
            fill(614, 635, 26, 29, pz, pz + 1, Mat.stone)
            fill(614, 635, 30, 30, pz, pz + 1, Mat.woodDark)
            fill(620, 620, 24, 25, pz, pz, Mat.yellow)
            fill(629, 629, 24, 25, pz, pz, Mat.yellow)
        }
        rpSign(610, 320, 4)
        rpSign(610, 390, 5)
        // Éclairage mural intérieur, appliques reliées aux parois.
        var lz = 338
        while lz <= 372 {
            fill(618, 618, 18, 20, lz, lz + 1, Mat.yellow)
            fill(631, 631, 18, 20, lz, lz + 1, Mat.yellow)
            lz += 12
        }
    }

    // MARK: - Refuge du sommet et belvédères

    private func rpBuildRefugeAndViewpoints() {
        // Belvédère de l'épaule sud (y52) : terrasse, pergola, banc,
        // longue-vue vers la villa et le port.
        rpPlatform(490, 520, 192, 218, 52, Mat.pavement)
        rpRailingX(490, 520, 217, 52)
        rpRailingZ(192, 218, 490, 52)
        fill(494, 495, 53, 68, 196, 197, Mat.woodDark)
        fill(510, 511, 53, 68, 196, 197, Mat.woodDark)
        fill(494, 495, 53, 68, 206, 207, Mat.woodDark)
        fill(510, 511, 53, 68, 206, 207, Mat.woodDark)
        var beamX = 492
        while beamX <= 512 {
            fill(beamX, beamX + 1, 69, 70, 194, 209, Mat.woodDark)
            beamX += 5
        }
        rpBench(496, 210, 52)
        rpTelescope(514, 208, 52, 1)
        rpSign(516, 196, 52)

        // Refuge du grand sommet (terrasse y76, sommet sculpté y82
        // taillé en plateforme) : hutte pierre/bois, toit en pente,
        // cheminée, intérieur meublé, longue-vue et drapeau.
        rpPlatform(552, 598, 84, 116, 76, Mat.pavement)
        rpRailingX(552, 598, 115, 76)
        rpRailingZ(84, 116, 597, 76)
        fill(560, 586, 77, 92, 88, 89, Mat.stone)
        fill(560, 586, 77, 92, 107, 108, Mat.stone)
        fill(560, 561, 77, 92, 88, 108, Mat.stone)
        fill(585, 586, 77, 92, 88, 108, Mat.stone)
        fill(570, 576, 77, 90, 107, 108, Mat.air)
        fill(569, 577, 91, 92, 107, 108, Mat.woodDark)
        fill(564, 569, 82, 88, 107, 108, Mat.glass)
        fill(578, 583, 82, 88, 107, 108, Mat.glass)
        fill(564, 569, 82, 88, 88, 89, Mat.glass)
        fill(585, 586, 82, 88, 95, 101, Mat.glass)
        var rz = 86
        while rz <= 110 {
            let run = rz <= 98 ? rz - 86 : 110 - rz
            let y = 93 + run * 9 / 12
            fill(557, 589, y, y + 1, rz, rz, Mat.roof)
            rz += 1
        }
        fill(557, 589, 103, 103, 97, 99, Mat.woodDark)
        fill(562, 565, 93, 106, 92, 95, Mat.brick)
        fill(561, 566, 107, 107, 91, 96, Mat.concrete)
        // Intérieur : table, bancs, lit, cheminée (braises décoratives).
        fill(566, 576, 77, 81, 94, 98, Mat.wood)
        fill(565, 577, 82, 82, 93, 99, Mat.woodDark)
        fill(562, 583, 77, 79, 90, 92, Mat.fabric)
        fill(578, 583, 77, 82, 102, 106, Mat.stone)
        fill(579, 582, 78, 80, 103, 105, Mat.red)
        putRaw(580, 81, 104, Mat.yellow)
        rpBench(588, 110, 76)
        rpTelescope(556, 108, 76, 1)
        rpFlag(554, 88, 76)
        rpSign(592, 110, 76)

        // Point de vue de la colline du port (y48) sur le bassin.
        rpPlatform(632, 664, 340, 370, 48, Mat.pavement)
        rpRailingX(632, 664, 369, 48)
        rpBench(640, 362, 48)
        rpTelescope(656, 360, 48, 1)
        rpFlag(634, 344, 48)
    }

    // MARK: - Végétation et rochers sur le sol réel

    /// Canopée quasi sphérique en couches octogonales (2 pavés par
    /// couche) : même silhouette que les sphères de l'existant, en
    /// beaucoup moins d'écritures.
    private func rpCanopy(_ cx: Int, _ cy: Int, _ cz: Int, _ r: Int,
                          _ m: UInt8) {
        var dy = -r
        while dy <= r {
            let rr = Int(Double(r * r - dy * dy).squareRoot())
            if rr > 0 {
                let narrow = max(1, rr * 2 / 3)
                fill(cx - rr, cx + rr, cy + dy, cy + dy,
                     cz - narrow, cz + narrow, m)
                fill(cx - narrow, cx + narrow, cy + dy, cy + dy,
                     cz - rr, cz + rr, m)
            }
            dy += 1
        }
    }

    /// Pin de montagne : tronc et trois étages de feuillage.
    private func rpPine(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 1, top + 1, top + 13, z, z + 1, Mat.trunk)
        rpCanopy(x, top + 15, z, 7, Mat.leaves)
        rpCanopy(x, top + 21, z, 5, Mat.leaves)
        rpCanopy(x, top + 26, z, 4, Mat.leaves)
    }

    /// Arbre feuillu de prairie/pied de pente.
    private func rpTree(_ x: Int, _ z: Int, _ top: Int) {
        fill(x, x + 1, top + 1, top + 15, z, z + 1, Mat.trunk)
        fill(x - 1, x + 2, top + 1, top + 4, z - 1, z + 2, Mat.trunk)
        rpCanopy(x, top + 20, z, 9, Mat.leaves)
        rpCanopy(x + 6, top + 16, z + 4, 6, Mat.leaves)
    }

    private func rpBush(_ x: Int, _ z: Int, _ top: Int) {
        rpCanopy(x, top + 2, z, 4, Mat.hedge)
    }

    /// Rocher à moitié enterré, surface de sol `groundTop`.
    private func rpRock(_ x: Int, _ z: Int, _ groundTop: Int, _ r: Int) {
        var dy = 0
        while dy <= r {
            let rr = Int(Double(r * r - dy * dy).squareRoot())
            if rr > 0 {
                let narrow = max(1, rr * 2 / 3)
                fill(x - rr, x + rr, groundTop + dy, groundTop + dy,
                     z - narrow, z + narrow, Mat.stone)
                fill(x - narrow, x + narrow, groundTop + dy,
                     groundTop + dy, z - rr, z + rr, Mat.stone)
            }
            dy += 1
        }
    }

    /// Sommet solide réel d'une colonne (après sculpture et chemins),
    /// -1 si rien. Sert à planter sur le sol effectif, jamais sur un
    /// chemin (surface sable/pavé rejetée par les appelants).
    private func rpActualTop(_ x: Int, _ z: Int) -> Int {
        var y = 110
        while y >= 4 {
            if Mat.isSolid(buildVoxel(x, y, z)) {
                return y
            }
            y -= 1
        }
        return -1
    }

    /// Vrai si un chemin (sable/pavé) passe à portée de canopée.
    private func rpNearPath(_ x: Int, _ z: Int, _ top: Int) -> Bool {
        let offsets = [(12, 0), (-12, 0), (0, 12), (0, -12),
                       (9, 9), (9, -9), (-9, 9), (-9, -9)]
        for offset in offsets {
            let nx = x + offset.0
            let nz = z + offset.1
            if nx < 0 || nx > 703 || nz < 0 || nz > 543 { continue }
            let nt = rpActualTop(nx, nz)
            if nt < 0 { continue }
            let m = buildVoxel(nx, nt, nz)
            if (m == Mat.sand || m == Mat.pavement)
                && nt > top - 8 && nt < top + 20 {
                return true
            }
        }
        return false
    }

    /// Zones où rien ne doit pousser : chemins principaux, tunnel,
    /// ruisseau, plateformes, ancres caméra, quai et hangar.
    private func rpExcluded(_ x: Int, _ z: Int) -> Bool {
        if x >= 412 && x <= 440 && z >= 28 && z <= 530 { return true }
        if x >= 405 && x <= 535 && z >= 276 && z <= 314 { return true }
        if x >= 405 && x <= 485 && z >= 432 && z <= 466 { return true }
        if x >= 442 && x <= 472 && z >= 212 && z <= 425 { return true }
        if x >= 608 && x <= 642 && z >= 312 && z <= 396 { return true }
        if x >= 426 && x <= 458 && z >= 122 && z <= 158 { return true }
        if x >= 484 && x <= 526 && z >= 186 && z <= 224 { return true }
        if x >= 546 && x <= 604 && z >= 78 && z <= 122 { return true }
        if x >= 626 && x <= 670 && z >= 334 && z <= 376 { return true }
        if x >= 640 && x <= 680 && z >= 166 && z <= 204 { return true }
        if z >= 414 && x >= 434 { return true }
        if x >= 108 && x <= 142 && z <= 60 { return true }
        if x >= 318 && x <= 352 && z <= 60 { return true }
        if x >= 368 && x <= 412 && z <= 26 { return true }
        if x <= 40 && z >= 278 && z <= 308 { return true }
        if x <= 22 && z >= 350 && z <= 390 { return true }
        return false
    }

    /// Tentative de plantation : sol herbeux réel, pente modérée,
    /// hors chemins. Pin en altitude, feuillu en bas, buisson sinon.
    private func rpTryPlant(_ x: Int, _ z: Int) {
        if rpExcluded(x, z) { return }
        let top = rpActualTop(x, z)
        if top < 5 || top > 54 { return }
        if buildVoxel(x, top, z) != Mat.grass { return }
        if buildVoxel(x, top + 1, z) != Mat.air { return }
        // Pente locale : pas d'arbre sur une face quasi verticale.
        let east = rpActualTop(x + 6, z)
        let south = rpActualTop(x, z + 6)
        if east < 0 || south < 0 { return }
        if abs(east - top) > 7 || abs(south - top) > 7 { return }
        if rpNearPath(x, z, top) { return }
        let pick = nextRandom()
        if top >= 22 || pick < 0.45 {
            rpPine(x, z, top)
        } else if pick < 0.85 {
            rpTree(x, z, top)
        } else {
            rpBush(x, z, top)
        }
    }

    private func rpVegetation() {
        // Massif de l'est et prairies : forêt dense de pentes.
        for _ in 0..<460 {
            let x = 415 + Int(nextRandom() * 284)
            let z = 18 + Int(nextRandom() * 400)
            rpTryPlant(x, z)
        }
        // Pentes nord et ouest.
        for _ in 0..<170 {
            let x = 8 + Int(nextRandom() * 688)
            let z = 18 + Int(nextRandom() * 36)
            rpTryPlant(x, z)
        }
        for _ in 0..<130 {
            let x = 13 + Int(nextRandom() * 22)
            let z = 40 + Int(nextRandom() * 435)
            rpTryPlant(x, z)
        }
        // Rochers de pente et éboulis de pied de falaise.
        for _ in 0..<110 {
            let x = 415 + Int(nextRandom() * 284)
            let z = 18 + Int(nextRandom() * 400)
            if rpExcluded(x, z) { continue }
            let top = rpActualTop(x, z)
            if top < 10 || top > 70 { continue }
            let m = buildVoxel(x, top, z)
            if m != Mat.grass && m != Mat.stone { continue }
            if rpNearPath(x, z, top) { continue }
            rpRock(x, z, top, 3 + Int(nextRandom() * 3))
        }
        for _ in 0..<40 {
            let x = 8 + Int(nextRandom() * 688)
            let z = 20 + Int(nextRandom() * 34)
            if rpExcluded(x, z) { continue }
            let top = rpActualTop(x, z)
            if top < 8 || top > 60 { continue }
            if buildVoxel(x, top, z) != Mat.grass { continue }
            rpRock(x, z, top, 2 + Int(nextRandom() * 3))
        }
        // Fleurs des prairies et pieds de pente, sur herbe réelle.
        for _ in 0..<320 {
            let x = 12 + Int(nextRandom() * 688)
            let z = 30 + Int(nextRandom() * 500)
            if rpExcluded(x, z) { continue }
            let top = rpActualTop(x, z)
            if top < 4 || top > 40 { continue }
            if buildVoxel(x, top, z) != Mat.grass { continue }
            if buildVoxel(x, top + 1, z) != Mat.air { continue }
            let pick = nextRandom()
            if pick < 0.4 {
                putRaw(x, top + 1, z, Mat.red)
            } else if pick < 0.75 {
                putRaw(x, top + 1, z, Mat.yellow)
            } else {
                putRaw(x, top + 1, z, Mat.white)
            }
        }
        // Quelques gravats pré-placés au pied des ressauts nord.
        for _ in 0..<36 {
            let x = 20 + Int(nextRandom() * 660)
            let z = 46 + Int(nextRandom() * 8)
            if rpExcluded(x, z) { continue }
            let top = rpActualTop(x, z)
            if top < 4 || top > 16 { continue }
            if buildVoxel(x, top, z) != Mat.grass { continue }
            putRaw(x, top + 1, z, Mat.rubble)
        }
    }
}
