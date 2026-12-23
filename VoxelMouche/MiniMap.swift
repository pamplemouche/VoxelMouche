import UIKit
import simd

/// Point d'intérêt de la mini-map. Le contrôleur construit un
/// instantané léger à 10 Hz ; la vue ne connaît ni la campagne,
/// ni le monde voxel, seulement de la géométrie en mètres.
struct MiniMapPoint {
    enum Kind {
        case objective
        case headquarters
        case shop
        case property
        case police
        case person
        case vehicle
    }

    var pos: SIMD3<Float>
    var kind: Kind
    var label: String = ""
    var active: Bool = false
}

struct MiniMapDistrict {
    var title: String
    var rect: MapRect
}

struct MiniMapSnapshot {
    var playerPos: SIMD3<Float> = SIMD3(8, World.groundMeters, 41)
    var yaw: Float = 0
    /// Rayon affiché en mètres : intérieur resserré, véhicule large.
    var radiusMeters: Float = 140
    var roads: [MapRect] = []
    var buildings: [MapRect] = []
    /// Baies et mer : la forme irrégulière de la côte.
    var waterRects: [MapRect] = []
    var districts: [MiniMapDistrict] = []
    var points: [MiniMapPoint] = []
    var alertLevel: Int = 0
}

/// Mini-map « Plan de casse » : nord fixe en haut, joueur centré,
/// routes et bâtiments en traits de plan, un seul accent orange.
/// Redessinée à 10 Hz maximum par le contrôleur, jamais à chaque
/// frame, pour ne pas coûter le 60 FPS.
final class MiniMapView: UIView {
    var snapshot = MiniMapSnapshot() {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = PlanPalette.ink.withAlphaComponent(0.78)
        layer.borderWidth = 1.5
        layer.borderColor = PlanPalette.paper.cgColor
        layer.cornerRadius = 0
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
        accessibilityLabel = "Mini-map, nord en haut"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) non utilisé")
    }

    override func draw(_ rect: CGRect) {
        guard rect.width > 24, rect.height > 24 else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = max(24, snapshot.radiusMeters)
        let scale = min(rect.width, rect.height) * 0.5
            / CGFloat(radius)

        func point(_ pos: SIMD3<Float>,
                   clampToEdge: Bool = false) -> CGPoint {
            var dx = CGFloat(pos.x - snapshot.playerPos.x) * scale
            var dy = CGFloat(pos.z - snapshot.playerPos.z) * scale
            if clampToEdge {
                let limit = min(rect.width, rect.height) * 0.5 - 8
                let length = hypot(dx, dy)
                if length > limit, length > 0 {
                    dx *= limit / length
                    dy *= limit / length
                }
            }
            return CGPoint(x: center.x + dx, y: center.y + dy)
        }

        func drawRect(_ mapRect: MapRect, fill: UIColor?,
                      stroke: UIColor?, lineWidth: CGFloat = 1) {
            let topLeft = point(SIMD3(mapRect.minX, 0, mapRect.minZ))
            let bottomRight = point(
                SIMD3(mapRect.maxX, 0, mapRect.maxZ))
            let r = CGRect(
                x: topLeft.x, y: topLeft.y,
                width: max(1, bottomRight.x - topLeft.x),
                height: max(1, bottomRight.y - topLeft.y))
            guard r.intersects(rect.insetBy(dx: -24, dy: -24)) else {
                return
            }
            let path = UIBezierPath(rect: r)
            if let fill {
                fill.setFill()
                path.fill()
            }
            if let stroke {
                stroke.setStroke()
                path.lineWidth = lineWidth
                path.stroke()
            }
        }

        // Fond de plan : grille 32 m (un macro-chunk), alignée monde.
        let grid = UIBezierPath()
        let chunkPoints = 32 * scale
        if chunkPoints >= 5 {
            let phaseX = center.x
                - CGFloat(snapshot.playerPos.x) * scale
            let phaseY = center.y
                - CGFloat(snapshot.playerPos.z) * scale
            var gx = phaseX.truncatingRemainder(
                dividingBy: chunkPoints)
            if gx < 0 { gx += chunkPoints }
            while gx < rect.width {
                grid.move(to: CGPoint(x: gx, y: 0))
                grid.addLine(to: CGPoint(x: gx, y: rect.height))
                gx += chunkPoints
            }
            var gy = phaseY.truncatingRemainder(
                dividingBy: chunkPoints)
            if gy < 0 { gy += chunkPoints }
            while gy < rect.height {
                grid.move(to: CGPoint(x: 0, y: gy))
                grid.addLine(to: CGPoint(x: rect.width, y: gy))
                gy += chunkPoints
            }
            grid.lineWidth = 0.5
            PlanPalette.paper.withAlphaComponent(0.13).setStroke()
            grid.stroke()
        }

        // Quartiers : contours fins + nom quand le centre est visible.
        let districtFont = UIFont.monospacedSystemFont(
            ofSize: 7.5, weight: .bold)
        for district in snapshot.districts {
            drawRect(
                district.rect, fill: nil,
                stroke: PlanPalette.paper.withAlphaComponent(0.20))
            let c = point(district.rect.center)
            guard rect.insetBy(dx: 8, dy: 8).contains(c) else {
                continue
            }
            let title = district.title.uppercased(
                with: Locale(identifier: "fr_FR"))
            let size = title.size(withAttributes: [
                .font: districtFont])
            let textRect = CGRect(
                x: min(max(3, c.x - size.width / 2),
                       rect.width - size.width - 3),
                y: min(max(3, c.y - size.height / 2),
                       rect.height - size.height - 3),
                width: size.width, height: size.height)
            title.draw(in: textRect, withAttributes: [
                .font: districtFont,
                .foregroundColor:
                    PlanPalette.paper.withAlphaComponent(0.62)])
        }

        // Eau des baies et de la mer, sous les routes.
        for water in snapshot.waterRects {
            drawRect(
                water,
                fill: PlanPalette.steel.withAlphaComponent(0.55),
                stroke: PlanPalette.paper.withAlphaComponent(0.35))
        }

        // Routes en rubans papier, bâtiments en contours de plan.
        for road in snapshot.roads {
            drawRect(
                road,
                fill: PlanPalette.paper.withAlphaComponent(0.30),
                stroke: nil)
        }
        for building in snapshot.buildings {
            drawRect(
                building,
                fill: PlanPalette.steel.withAlphaComponent(0.38),
                stroke: PlanPalette.paper.withAlphaComponent(0.55),
                lineWidth: 0.75)
        }

        // Croix centrale de repérage, sous le joueur.
        let cross = UIBezierPath()
        cross.move(to: CGPoint(x: center.x - 10, y: center.y))
        cross.addLine(to: CGPoint(x: center.x + 10, y: center.y))
        cross.move(to: CGPoint(x: center.x, y: center.y - 10))
        cross.addLine(to: CGPoint(x: center.x, y: center.y + 10))
        cross.lineWidth = 0.75
        PlanPalette.paper.withAlphaComponent(0.35).setStroke()
        cross.stroke()

        // Points d'intérêt. Objectif et QG restent accrochés au bord
        // quand ils sont hors rayon ; le reste n'apparaît qu'à portée.
        for item in snapshot.points {
            let dx = item.pos.x - snapshot.playerPos.x
            let dz = item.pos.z - snapshot.playerPos.z
            let distance = sqrt(dx * dx + dz * dz)
            // Objectif, QG, commerces et propriétés épinglés au
            // bord hors champ : depuis le QG, la direction de la
            // ville et des quartiers est toujours lisible.
            let pinned = item.kind == .objective
                || item.kind == .headquarters
                || item.kind == .shop
                || item.kind == .property
            guard pinned || distance <= radius * 1.45 else {
                continue
            }
            let p = point(item.pos, clampToEdge: pinned)
            guard rect.insetBy(dx: -6, dy: -6).contains(p) else {
                continue
            }
            switch item.kind {
            case .objective:
                let diamond = UIBezierPath()
                diamond.move(to: CGPoint(x: p.x, y: p.y - 6))
                diamond.addLine(to: CGPoint(x: p.x + 6, y: p.y))
                diamond.addLine(to: CGPoint(x: p.x, y: p.y + 6))
                diamond.addLine(to: CGPoint(x: p.x - 6, y: p.y))
                diamond.close()
                PlanPalette.orange.setFill()
                diamond.fill()
                PlanPalette.paper.setStroke()
                diamond.lineWidth = 1
                diamond.stroke()
            case .headquarters:
                let r = CGRect(x: p.x - 5, y: p.y - 5,
                               width: 10, height: 10)
                PlanPalette.paper.setFill()
                UIBezierPath(rect: r).fill()
                PlanPalette.orange.setStroke()
                let border = UIBezierPath(rect: r)
                border.lineWidth = 2
                border.stroke()
                drawGlyph("QG", at: p, color: PlanPalette.ink,
                          size: 6)
            case .shop:
                let r = CGRect(x: p.x - 4, y: p.y - 4,
                               width: 8, height: 8)
                PlanPalette.orange.setFill()
                UIBezierPath(rect: r).fill()
                drawGlyph("€", at: p, color: PlanPalette.ink,
                          size: 7)
            case .property:
                let r = CGRect(x: p.x - 4, y: p.y - 4,
                               width: 8, height: 8)
                (item.active ? PlanPalette.paper
                    : PlanPalette.steel).setFill()
                UIBezierPath(rect: r).fill()
                drawGlyph("⌂", at: p, color: PlanPalette.ink,
                          size: 7)
            case .police:
                let r = CGRect(x: p.x - 3.5, y: p.y - 3.5,
                               width: 7, height: 7)
                PlanPalette.alert.setFill()
                UIBezierPath(rect: r).fill()
                PlanPalette.paper.setStroke()
                UIBezierPath(rect: r).stroke()
            case .person:
                let r = CGRect(x: p.x - 2, y: p.y - 2,
                               width: 4, height: 4)
                PlanPalette.paper.withAlphaComponent(0.85).setFill()
                UIBezierPath(rect: r).fill()
            case .vehicle:
                let r = CGRect(x: p.x - 3, y: p.y - 2,
                               width: 6, height: 4)
                PlanPalette.steel.setFill()
                UIBezierPath(rect: r).fill()
            }
        }

        // Joueur : flèche orientée selon le regard. Nord = -Z = haut,
        // donc avant écran = (sin(yaw), -cos(yaw)).
        let forward = CGPoint(
            x: CGFloat(sin(snapshot.yaw)),
            y: CGFloat(-cos(snapshot.yaw)))
        let right = CGPoint(x: -forward.y, y: forward.x)
        let tip = CGPoint(
            x: center.x + forward.x * 9,
            y: center.y + forward.y * 9)
        let backLeft = CGPoint(
            x: center.x - forward.x * 6 - right.x * 5,
            y: center.y - forward.y * 6 - right.y * 5)
        let backRight = CGPoint(
            x: center.x - forward.x * 6 + right.x * 5,
            y: center.y - forward.y * 6 + right.y * 5)
        let arrow = UIBezierPath()
        arrow.move(to: tip)
        arrow.addLine(to: backRight)
        arrow.addLine(to: center)
        arrow.addLine(to: backLeft)
        arrow.close()
        PlanPalette.orange.setFill()
        arrow.fill()
        PlanPalette.paper.setStroke()
        arrow.lineWidth = 1.25
        arrow.stroke()

        // Nord + échelle, annotations de plan.
        drawGlyph(
            "N", at: CGPoint(x: rect.width - 11, y: 11),
            color: PlanPalette.paper, size: 10)
        let north = UIBezierPath()
        north.move(to: CGPoint(x: rect.width - 11, y: 18))
        north.addLine(to: CGPoint(x: rect.width - 14, y: 25))
        north.addLine(to: CGPoint(x: rect.width - 8, y: 25))
        north.close()
        PlanPalette.orange.setFill()
        north.fill()

        let scaleMeters = radius >= 220 ? 100
            : (radius >= 110 ? 50 : 25)
        let scaleWidth = CGFloat(scaleMeters) * scale
        let scaleY = rect.height - 9
        let scaleLine = UIBezierPath()
        scaleLine.move(to: CGPoint(x: 7, y: scaleY))
        scaleLine.addLine(to: CGPoint(x: 7 + scaleWidth, y: scaleY))
        scaleLine.move(to: CGPoint(x: 7, y: scaleY - 3))
        scaleLine.addLine(to: CGPoint(x: 7, y: scaleY + 3))
        scaleLine.move(to: CGPoint(x: 7 + scaleWidth, y: scaleY - 3))
        scaleLine.addLine(to: CGPoint(x: 7 + scaleWidth, y: scaleY + 3))
        scaleLine.lineWidth = 1.25
        PlanPalette.paper.setStroke()
        scaleLine.stroke()
        drawGlyph(
            "\(scaleMeters) M",
            at: CGPoint(x: 10 + scaleWidth / 2, y: scaleY - 8),
            color: PlanPalette.paper, size: 7)

        if snapshot.alertLevel > 0 {
            drawGlyph(
                String(repeating: "★", count: snapshot.alertLevel),
                at: CGPoint(x: rect.width / 2, y: 10),
                color: PlanPalette.alert, size: 9)
        }
    }

    private func drawGlyph(_ text: String, at center: CGPoint,
                           color: UIColor, size: CGFloat) {
        let font = UIFont.monospacedSystemFont(
            ofSize: size, weight: .black)
        let measured = text.size(withAttributes: [.font: font])
        text.draw(
            in: CGRect(
                x: center.x - measured.width / 2,
                y: center.y - measured.height / 2,
                width: measured.width, height: measured.height),
            withAttributes: [.font: font, .foregroundColor: color])
    }
}
