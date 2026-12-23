import Foundation
import simd

// MARK: - VoxelMouche : Les Ruines de Cap-Saphir
//
// Modèle de campagne 100 % original. Les catalogues (contrats,
// mails, boutique, objectifs) vivent dans le code et ne sont jamais
// persistés : la sauvegarde ne contient que des identifiants stables,
// donc ajouter un contrat plus tard ne casse pas une partie en cours.
// Le sandbox et les maps joueur ne lisent ni n'écrivent cet état.

enum ContractState: String, Codable {
    case locked = "Verrouillé"
    case available = "Disponible"
    case accepted = "Accepté"
    case completed = "Terminé"
}

enum ObjectiveKind: String, Codable {
    case reach          // atteindre une zone à pied ou en véhicule
    case driveReach     // atteindre une zone au volant
    case interact       // prompt contextuel près du marqueur
    case collect        // ramasser `count` butins (ou un butin nommé)
    case destroy        // détruire le marqueur voxel / panneau / caméra
    case escape         // zone de fuite finale
    case checkpoint     // point de course chronométrée
}

struct CampaignObjective: Identifiable {
    var id: String
    var title: String
    var kind: ObjectiveKind
    var target: SIMD3<Float>
    var radius: Float = 3.2
    var count: Int = 1
    var lootName: String? = nil
    /// Marqueur voxel à surveiller pour `.destroy` (coordonnées voxel).
    var voxel: (Int, Int, Int)? = nil
}

struct ContractDef: Identifiable {
    var id: String
    var number: String
    var title: String
    var place: String
    var summary: String
    var objectiveLines: [String]
    var reward: Int
    var daylight: Float
    var timeLimit: Float
    var requiredLoot: Int
    var trophy: String
    var briefing: String
}

struct MailDef: Identifiable {
    var id: String
    var sender: String
    var subject: String
    var body: String
    /// Drapeau histoire requis pour recevoir le mail (nil = dès le départ).
    var requiresFlag: String? = nil
}

struct ShopItem: Identifiable {
    var id: String
    var title: String
    var detail: String
    var price: Int
    var repeatable: Bool = true
}

struct VehicleDef: Identifiable {
    var id: String
    var title: String
    var detail: String
    var price: Int
    var length: Int
    var width: Int
    var color: UInt8
    var van: Bool = false
}

/// Commande en ligne PC : délai de livraison en temps réel de jeu.
/// Persistée dans les drapeaux existants (order:<item>:<readyUnix>)
/// pour ne pas casser les anciennes sauvegardes campagne.
struct DeliveryOrder: Identifiable {
    var id: String { "\(itemID)-\(readyAt)" }
    var itemID: String
    var readyAt: Double
    var delivered: Bool
}

struct PropertyDef: Identifiable {
    var id: String
    var title: String
    var detail: String
    var price: Int
}

extension CampaignState {
    func ownsProperty(_ id: String) -> Bool {
        id == "hangar" || hasFlag("property-\(id)")
    }
    var activeHQ: String {
        for p in CampaignCatalog.properties
        where hasFlag("hq-\(p.id)") { return p.id }
        return "hangar"
    }
}

struct CampaignState: Codable {
    var version: Int = 1
    var cash: Int = 600
    /// Munitions et consommables : "charge", "rocket".
    var inventory: [String: Int] = ["charge": 2, "rocket": 0, "bullet": 24]
    /// Améliorations permanentes achetées à l'atelier.
    var upgrades: [String] = []
    var contractStates: [String: String] = [:]
    var attempts: [String: Int] = [:]
    var bestTimes: [String: Float] = [:]
    var records: [String: Int] = [:]
    var readMails: [String] = []
    var flags: [String] = []
    /// Tentatives déjà réglées : le cash ne peut pas être crédité
    /// deux fois, même si l'app est tuée pendant le retour au QG.
    var settledAttempts: [String] = []
    var trophies: [String] = []
    var secrets: [String] = []
    var alertPeak: Int = 0
    var totalEarned: Int = 0
    var totalSpent: Int = 0
    /// Progression open world : acte courant et objectif courant.
    var actIndex: Int = 0
    var actObjectiveIndex: Int = 0
    var raceBest: Float = 0
    var expressDone: Int = 0

    func state(of contract: ContractDef) -> ContractState {
        if let raw = contractStates[contract.id],
           let s = ContractState(rawValue: raw) { return s }
        return contract.id == "c01" ? .available : .locked
    }
    func hasFlag(_ flag: String) -> Bool { flags.contains(flag) }
    func hasUpgrade(_ id: String) -> Bool { upgrades.contains(id) }
    mutating func setFlag(_ flag: String) {
        if !flags.contains(flag) { flags.append(flag) }
    }
}

/// Persistance campagne : JSON versionné dans Documents, écriture
/// atomique, copie de secours de la version précédente. Un fichier
/// corrompu retombe sur la secours, jamais sur une partie vierge
/// silencieuse tant qu'une copie lisible existe.
final class CampaignStore {
    private(set) var state: CampaignState
    private let primaryURL: URL
    private let backupURL: URL

    init() {
        // Documents/VoxelMouche/Sauvegardes, visible dans
        // Fichiers ; anciens fichiers migrés par copie.
        primaryURL = UserStorage.campaignURL
        backupURL = UserStorage.campaignBackupURL
        state = CampaignStore.load(primaryURL)
            ?? CampaignStore.load(backupURL)
            ?? CampaignState()
        // Migration douce depuis l'ancienne progression 3 missions :
        // un joueur ayant fini la Villa garde un coup de pouce cash,
        // sans court-circuiter les contrats Cap-Saphir.
        if state.flags.isEmpty && state.cash == 600 {
            let legacy = UserDefaults.standard.integer(
                forKey: "vm.unlockedMission")
            if legacy > 1 {
                state.cash += 400 * (legacy - 1)
                state.setFlag("legacy-villa")
            }
        }
    }

    private static func load(_ url: URL) -> CampaignState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CampaignState.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        if let old = try? Data(contentsOf: primaryURL) {
            try? old.write(to: backupURL, options: .atomic)
        }
        try? data.write(to: primaryURL, options: .atomic)
    }

    func update(_ mutate: (inout CampaignState) -> Void) {
        mutate(&state)
        save()
    }

    /// Recharge depuis le disque après import/cloud.
    func reload() {
        if let loaded = CampaignStore.load(primaryURL)
            ?? CampaignStore.load(backupURL) {
            state = loaded
        }
    }

    // MARK: Règlement idempotent

    /// Crédite la récompense d'une tentative une seule fois.
    /// Retourne le montant réellement crédité (0 si déjà réglé).
    @discardableResult
    func settle(attemptID: String, contract: ContractDef,
                lootMoney: Int, timeBonus: Int,
                success: Bool) -> Int {
        guard !state.settledAttempts.contains(attemptID) else { return 0 }
        var credited = 0
        update { s in
            s.settledAttempts.append(attemptID)
            if success {
                credited = contract.reward + lootMoney + timeBonus
                s.cash += credited
                s.totalEarned += credited
                s.contractStates[contract.id] =
                    ContractState.completed.rawValue
                if !s.trophies.contains(contract.trophy) {
                    s.trophies.append(contract.trophy)
                }
                s.setFlag("done-\(contract.id)")
                CampaignCatalog.unlockNext(after: contract.id, in: &s)
            } else {
                // Échec/abandon : le butin porté est perdu, les
                // munitions consommées le sont aussi, aucune pénalité
                // cash supplémentaire. Le contrat redevient disponible.
                if s.state(of: contract) != .completed {
                    s.contractStates[contract.id] =
                        ContractState.available.rawValue
                }
            }
        }
        return credited
    }

    /// Applique un article (armurier physique immédiat, ou colis
    /// livré récupéré au QG). Ne touche pas au cash.
    func grant(_ item: ShopItem) {
        update { s in
            switch item.id {
            case "charge-pack":
                s.inventory["charge", default: 0] += 4
            case "rocket-pack":
                s.inventory["rocket", default: 0] += 3
            case "bullet-pack":
                s.inventory["bullet", default: 0] += 48
            case "soin", "snack":
                s.inventory[item.id, default: 0] += 1
            default:
                if !s.upgrades.contains(item.id) {
                    s.upgrades.append(item.id)
                }
            }
        }
    }

    /// Achat immédiat (armurier / concessionnaire physiques).
    @discardableResult
    func buy(_ item: ShopItem) -> Bool {
        guard state.cash >= item.price else { return false }
        if !item.repeatable && state.hasUpgrade(item.id) { return false }
        update { s in
            s.cash -= item.price
            s.totalSpent += item.price
        }
        grant(item)
        return true
    }

    /// Délai de livraison en ligne : consommables 90 s, armes et
    /// améliorations 240 s de temps réel, colis au QG ensuite.
    static func deliveryDelay(_ item: ShopItem) -> Double {
        item.repeatable ? 90 : 240
    }

    var pendingOrders: [DeliveryOrder] {
        state.flags.compactMap { flag in
            let parts = flag.split(separator: ":")
            guard parts.count == 3,
                  parts[0] == "order" || parts[0] == "delivered",
                  let ready = Double(parts[2]) else { return nil }
            return DeliveryOrder(itemID: String(parts[1]),
                                 readyAt: ready,
                                 delivered: parts[0] == "delivered")
        }.sorted { $0.readyAt < $1.readyAt }
    }

    /// Commande PC : cash débité de suite, article livré au QG
    /// après le délai, jamais installé instantanément.
    @discardableResult
    func orderOnline(_ item: ShopItem, now: Double) -> Double? {
        guard state.cash >= item.price else { return nil }
        if !item.repeatable && state.hasUpgrade(item.id) { return nil }
        if !item.repeatable && pendingOrders.contains(where: {
            $0.itemID == item.id
        }) { return nil }
        let ready = now + CampaignStore.deliveryDelay(item)
        update { s in
            s.cash -= item.price
            s.totalSpent += item.price
            s.flags.append("order:\(item.id):\(Int(ready))")
        }
        return ready
    }

    /// Marque les commandes arrivées ; retourne les nouvelles.
    func refreshDeliveries(now: Double) -> [DeliveryOrder] {
        // Aucune écriture JSON si rien n'est arrivé.
        guard pendingOrders.contains(where: {
            !$0.delivered && $0.readyAt <= now
        }) else { return [] }
        var arrived: [DeliveryOrder] = []
        update { s in
            s.flags = s.flags.map { flag in
                let parts = flag.split(separator: ":")
                guard parts.count == 3, parts[0] == "order",
                      let ready = Double(parts[2]), ready <= now
                else { return flag }
                arrived.append(DeliveryOrder(
                    itemID: String(parts[1]), readyAt: ready,
                    delivered: true))
                return "delivered:\(parts[1]):\(parts[2])"
            }
        }
        return arrived
    }

    var deliveredOrders: [DeliveryOrder] {
        pendingOrders.filter { $0.delivered }
    }

    /// Récupère tous les colis livrés au QG et les applique.
    @discardableResult
    func collectDeliveries() -> [ShopItem] {
        let ready = deliveredOrders
        guard !ready.isEmpty else { return [] }
        update { s in
            s.flags.removeAll { $0.hasPrefix("delivered:") }
        }
        var items: [ShopItem] = []
        for order in ready {
            if let item = CampaignCatalog.shop.first(where: {
                $0.id == order.itemID
            }) {
                grant(item)
                items.append(item)
            }
        }
        return items
    }
}

// MARK: - Catalogues

enum CampaignCatalog {
    static let contracts: [ContractDef] = [
        ContractDef(
            id: "c01", number: "01", title: "Dernier coup de masse",
            place: "Cabane condamnée, côte ouest",
            summary: "Un client pressé veut un vieux coffre ouvert et une cabane déblayée avant le passage des inspecteurs.",
            objectiveLines: ["Ouvrir le coffre rouillé",
                             "Déblayer la cabane condamnée",
                             "Récupérer l'indice dans les décombres",
                             "Fuir en van par la route côtière"],
            reward: 900, daylight: 0.82, timeLimit: 150, requiredLoot: 1,
            trophy: "Plaque Zénith tordue",
            briefing: "Milo : « Masse, chalumeau, un explosif si tu veux. Le client paie cash et ne pose pas de questions. Moi non plus. »"),
        ContractDef(
            id: "c02", number: "02", title: "Court-circuit au dépôt",
            place: "Entrepôt du dépôt, zone des ateliers",
            summary: "Le tuyau de Milo : deux caisses à récupérer dans un entrepôt surveillé, alarme à couper d'abord.",
            objectiveLines: ["Couper le panneau d'alarme",
                             "Récupérer les deux caisses",
                             "Fuir avant la fin du chrono"],
            reward: 1400, daylight: 0.55, timeLimit: 120, requiredLoot: 2,
            trophy: "Fusible du dépôt",
            briefing: "Milo : « Les caméras voient tout, sauf ce qui brûle. Coupe l'alarme, prends les caisses, disparais. »"),
        ContractDef(
            id: "c03", number: "03", title: "La Villa Côtière",
            place: "Domaine de Viktor Krol",
            summary: "Nora veut les tableaux de Krol et, surtout, ce que sa chambre forte cache derrière la bibliothèque du bureau.",
            objectiveLines: ["S'infiltrer dans le domaine",
                             "Voler 3 tableaux",
                             "Trouver le passage de la bibliothèque",
                             "Prendre le disque dur chiffré",
                             "Fuir par le bateau ou le portail"],
            reward: 3200, daylight: 0.15, timeLimit: 180, requiredLoot: 4,
            trophy: "Cadre doré de Krol",
            briefing: "Nora : « Krol blanchit l'argent de Zénith BTP. Ses tableaux sont la couverture, le disque est la preuve. »"),
        ContractDef(
            id: "c04", number: "04", title: "Brouillage de piste",
            place: "Relais et chantier Zénith, corniche",
            summary: "Détruire le relais de Zénith BTP et neutraliser sa cargaison d'explosifs truqués avant le départ vers la ville.",
            objectiveLines: ["Détruire le relais Zénith",
                             "Neutraliser la cargaison truquée",
                             "Fuir par la corniche"],
            reward: 2600, daylight: 0.72, timeLimit: 150, requiredLoot: 1,
            trophy: "Antenne du relais",
            briefing: "Nora : « Ils préparent un faux effondrement au front de mer. Sans relais ni cargaison, ils sont aveugles et désarmés. »"),
        ContractDef(
            id: "c05", number: "05", title: "Hangar encerclé",
            place: "Hangar Côtier, ton QG",
            summary: "Ils t'ont localisé. Récupère le disque, charge le van ou le ponton, et dégage vers Cap-Saphir.",
            objectiveLines: ["Récupérer le disque dur",
                             "Forcer le barrage ou exploser le mur latéral",
                             "Fuir par la route côtière"],
            reward: 2000, daylight: 0.30, timeLimit: 180, requiredLoot: 1,
            trophy: "Gyrophare fêlé",
            briefing: "Nora, sur le PC : « Ils t'ont localisé. Prends le disque et dégage vers la ville. »")
    ]

    static func contract(_ id: String) -> ContractDef? {
        contracts.first { $0.id == id }
    }

    static func unlockNext(after id: String, in s: inout CampaignState) {
        guard let i = contracts.firstIndex(where: { $0.id == id }),
              i + 1 < contracts.count else {
            if id == "c05" { s.setFlag("open-world") }
            return
        }
        let next = contracts[i + 1]
        if s.state(of: next) == .locked {
            s.contractStates[next.id] = ContractState.available.rawValue
        }
    }

    static let mails: [MailDef] = [
        MailDef(id: "m-welcome", sender: "Milo « Le Carrossier »",
                subject: "Le hangar est à toi, Sacha",
                body: "Sacha Morel, ancien démolisseur indépendant, nouveau locataire de mon hangar côtier. L'établi, le garage et le ponton sont à toi. Le vieux PC aussi : contrats, boutique, mails. Je répare ce que tu casses, contre cash. Essaie de ne pas tout casser le premier jour.\n\n— Milo"),
        MailDef(id: "m-c01", sender: "Commanditaire anonyme",
                subject: "Cabane condamnée — paiement cash",
                body: "Un coffre à ouvrir, une cabane à déblayer, avant les inspecteurs. Discrétion exigée. Le contrat 01 est sur ton PC.",
                requiresFlag: nil),
        MailDef(id: "m-after-c01", sender: "Milo « Le Carrossier »",
                subject: "Tu as vu le logo, toi aussi ?",
                body: "La plaque dans les décombres : Zénith BTP. Et un ordre de démolition antidaté. Quelqu'un fait tomber les prix du quartier à coups de faux accidents. Garde ça pour toi pour l'instant.",
                requiresFlag: "done-c01"),
        MailDef(id: "m-nora-1", sender: "Nora Haddad",
                subject: "Message chiffré",
                body: "Tu bosses pour les mauvaises personnes, ou tu vas bientôt finir sous les décombres. Je m'appelle Nora. Je surveille les réseaux côtiers depuis ma péniche. On se reparle quand tu auras prouvé que tu sais écouter.",
                requiresFlag: "done-c02"),
        MailDef(id: "m-nora-c03", sender: "Nora Haddad",
                subject: "Viktor Krol et sa villa",
                body: "Viktor Krol, milliardaire excentrique, blanchit l'argent de Zénith BTP depuis sa Villa Côtière. Tableaux, sauna, pièce secrète, cinéma caché : tout y est. Le vrai trésor est dans la chambre forte, derrière la bibliothèque du bureau. Ramène-moi le disque dur chiffré.",
                requiresFlag: "done-c02"),
        MailDef(id: "m-after-c03", sender: "Nora Haddad",
                subject: "Le disque parle",
                body: "Krol, Zénith BTP et le commissaire Marc Delorme préparent un effondrement volontaire au front de mer. Élise Varenne, directrice de Zénith, tient les docks et les convois. On les affaiblit pièce par pièce, Sacha.",
                requiresFlag: "done-c03"),
        MailDef(id: "m-after-c04", sender: "Alerte réseau",
                subject: "Plaque flashée",
                body: "Une caméra du chantier a flashé la plaque de ton van. Delorme sait où chercher. Prépare le hangar, Sacha. Et garde le disque sur toi.",
                requiresFlag: "done-c04"),
        MailDef(id: "m-alert-c05", sender: "Nora Haddad",
                subject: "ILS T'ONT LOCALISÉ",
                body: "Ils t'ont localisé. Prends le disque et dégage vers la ville. La corniche, au lever du soleil. Je débloque Cap-Saphir pour toi : la ville entière retiendra chaque cratère que tu y laisseras.",
                requiresFlag: "done-c04"),
        MailDef(id: "m-open-world", sender: "Nora Haddad",
                subject: "Cap-Saphir est ouverte",
                body: "Villa reprise à Krol, docks de l'Anse, zone des ateliers, centre-ville et front de mer. Quatre quartiers, trois actes : affaiblir Krol, tenir tête à Varenne, puis tout raser et tout rebâtir. Milo répare, je brouille, tu casses, point. La construction reste au sandbox.",
                requiresFlag: "open-world"),
        MailDef(id: "m-shops", sender: "Milo « Le Carrossier »",
                subject: "Concessionnaire et armurier",
                body: "Deux adresses à retenir : le concessionnaire de la plaine centrale vend les véhicules sur place, l'armurier des ateliers vend armes et cartouches sans attente. Le PC, lui, livre au QG après un délai : commande tôt, ou déplace-toi.",
                requiresFlag: "open-world"),
        MailDef(id: "m-milo-repair", sender: "Milo « Le Carrossier »",
                subject: "Équipe de réparation",
                body: "Un mur percé, un cratère dans ta cour, un van en accordéon : mon équipe remet tout en état, contre cash, depuis l'onglet Atelier du PC. La ville se souvient, mais elle peut aussi pardonner.",
                requiresFlag: "open-world")
    ]

    static func visibleMails(state: CampaignState) -> [MailDef] {
        mails.filter { mail in
            guard let flag = mail.requiresFlag else { return true }
            return state.hasFlag(flag)
        }
    }

    static let shop: [ShopItem] = [
        ShopItem(id: "charge-pack", title: "Explosifs ×4",
                 detail: "Pains à poser, minuteur 3 s. Milo les soude lui-même.",
                 price: 240),
        ShopItem(id: "rocket-pack", title: "Roquettes ×3",
                 detail: "Pour les murs qui ne veulent rien entendre.",
                 price: 420),
        ShopItem(id: "sledge-plus", title: "Masse renforcée",
                 detail: "Tête tungstène : casse plus large, plus vite.",
                 price: 900, repeatable: false),
        ShopItem(id: "torch-plus", title: "Chalumeau haute pression",
                 detail: "Coupe le métal deux fois plus vite.",
                 price: 900, repeatable: false),
        ShopItem(id: "armor", title: "Veste renforcée",
                 detail: "+50 % de santé maximale.",
                 price: 1100, repeatable: false),
        ShopItem(id: "engine", title: "Moteur Milo stage 1",
                 detail: "Tes véhicules accélèrent plus fort.",
                 price: 1300, repeatable: false),
        ShopItem(id: "knife", title: "Couteau de démolition",
                 detail: "Lame courte, silencieux, dégâts de mêlée.",
                 price: 350, repeatable: false),
        ShopItem(id: "pistol", title: "Pistolet 9 mm",
                 detail: "Équilibré, chargeur 12, rechargement rapide.",
                 price: 700, repeatable: false),
        ShopItem(id: "revolver", title: "Revolver lourd",
                 detail: "6 coups très puissants, cadence lente.",
                 price: 1100, repeatable: false),
        ShopItem(id: "auto-pistol", title: "Pistolet mitrailleur",
                 detail: "Rafale rapide, chargeur 24, recul marqué.",
                 price: 1600, repeatable: false),
        ShopItem(id: "bullet-pack", title: "Cartouches ×48",
                 detail: "Munitions communes aux pistolets.",
                 price: 180),
        ShopItem(id: "repair-vehicle", title: "Réparer le véhicule du QG",
                 detail: "Carrosserie, roues et moteur remis à neuf par Milo.",
                 price: 350),
        ShopItem(id: "soin", title: "Kit de soin",
                 detail: "Pansements et antiseptique : +50 santé, tout de suite.",
                 price: 120),
        ShopItem(id: "snack", title: "Snack du café",
                 detail: "Sandwich et café serré : +25 santé, tout de suite.",
                 price: 45),
        ShopItem(id: "repair-world", title: "Équipe réparation Milo",
                 detail: "Reboucher cratères et murs du QG / de la ville.",
                 price: 800)
    ]

    /// Objectifs open world par acte, coordonnées du plan
    /// littéral 1920×1536 (quartiers translatés, voir
    /// World.LiteralLayout).
    static let acts: [(title: String, objectives: [CampaignObjective])] = [
        ("Acte I — Permis de casser", [
            CampaignObjective(id: "a1-villa", title: "Reprendre la Villa Côtière : atteindre le hall",
                              kind: .reach, target: SIMD3(944, 4.1, 751), radius: 5),
            CampaignObjective(id: "a1-club", title: "Voler le van blindé du CLUB",
                              kind: .driveReach, target: SIMD3(960, 3.3, 780), radius: 7),
            CampaignObjective(id: "a1-circuit", title: "Course d'intimidation : un tour de circuit",
                              kind: .checkpoint, target: SIMD3(920, 3.3, 716), radius: 8),
            CampaignObjective(id: "a1-sauna", title: "Saboter les bonbonnes du sauna",
                              kind: .destroy, target: SIMD3(958, 4.1, 753), radius: 4),
            CampaignObjective(id: "a1-rampe", title: "Franchir le ravin côtier par la rampe de chantier",
                              kind: .reach, target: SIMD3(958, 3.3, 812), radius: 5)
        ]),
        ("Acte II — Terrain glissant", [
            CampaignObjective(id: "a2-docks", title: "Docks de l'Anse : atteindre la péniche de Nora",
                              kind: .reach, target: SIMD3(156, 3.3, 1272), radius: 6),
            CampaignObjective(id: "a2-convoi", title: "Intercepter le convoi blindé des ateliers",
                              kind: .destroy, target: SIMD3(828, 3.3, 1278), radius: 6),
            CampaignObjective(id: "a2-echafaudage", title: "Faire tomber l'échafaudage du chantier suspendu",
                              kind: .destroy, target: SIMD3(836, 3.3, 1250), radius: 6,
                              voxel: (8321, 50, 12461)),
            CampaignObjective(id: "a2-milo", title: "Libérer Milo aux docks, de nuit",
                              kind: .interact, target: SIMD3(146, 3.3, 1260), radius: 4),
            CampaignObjective(id: "a2-serveur", title: "Saisir le serveur comptable de Varenne",
                              kind: .collect, target: SIMD3(844, 3.3, 1308),
                              radius: 4, lootName: "Serveur comptable")
        ]),
        ("Acte III — Tout raser, tout rebâtir", [
            CampaignObjective(id: "a3-banque", title: "Banque centrale : passer par les fondations",
                              kind: .reach, target: SIMD3(1600, 3.3, 616), radius: 6),
            CampaignObjective(id: "a3-preuves", title: "Braquer la réserve de preuves",
                              kind: .collect, target: SIMD3(1604, 3.3, 620),
                              radius: 4, lootName: "Réserve de preuves"),
            CampaignObjective(id: "a3-galerie", title: "Poursuite dans la galerie marchande",
                              kind: .driveReach, target: SIMD3(1584, 3.3, 616), radius: 8),
            CampaignObjective(id: "a3-radio", title: "Tour radio : lancer la diffusion de Nora",
                              kind: .interact, target: SIMD3(1620, 3.3, 616), radius: 5),
            CampaignObjective(id: "a3-hotel", title: "Hôtel de ville : faire tomber les piliers porteurs",
                              kind: .destroy, target: SIMD3(1612, 3.3, 628), radius: 7,
                              voxel: (16065, 50, 6257))
        ])
    ]

    /// Concessionnaire physique : achat immédiat, véhicule livré
    /// sur le parvis puis au garage du QG actif.
    static let dealerVehicles: [VehicleDef] = [
        VehicleDef(id: "break-milo", title: "Break familial",
                   detail: "Solide, coffre énorme, parfait pour les contrats.",
                   price: 1800, length: 47, width: 17, color: Mat.blue),
        VehicleDef(id: "sportive-rouge", title: "Sportive rouge",
                   detail: "Basse, rapide, fragile. Le circuit l'attend.",
                   price: 4200, length: 45, width: 18, color: Mat.red),
        VehicleDef(id: "van-travail", title: "Van de travail",
                   detail: "Le préféré des démolisseurs : il casse les murs.",
                   price: 2600, length: 53, width: 21, color: Mat.white,
                   van: true),
        VehicleDef(id: "sportive-jaune", title: "Sportive jaune",
                   detail: "Édition corniche, jaune impossible à manquer.",
                   price: 5600, length: 45, width: 18, color: Mat.yellow),
        VehicleDef(id: "van-blinde", title: "Van blindé",
                   detail: "Carrosserie renforcée, lent mais presque increvable.",
                   price: 7500, length: 53, width: 21, color: Mat.black,
                   van: true)
    ]

    /// Propriétés achetables : acheter déplace le QG et le PC.
    /// Possession et QG actif vivent dans les drapeaux existants
    /// (property-<id>, hq-<id>) : aucune migration de sauvegarde.
    static let properties: [PropertyDef] = [
        PropertyDef(id: "hangar", title: "Hangar Côtier",
                    detail: "Ton QG de départ : hangar, garage, ponton.",
                    price: 0),
        PropertyDef(id: "villa", title: "Villa Côtière",
                    detail: "Le domaine de Krol devient ton QG : hall, garage 4 voitures, piscine, circuit.",
                    price: 12000),
        PropertyDef(id: "maison-amis", title: "Maison d'amis de la Villa",
                    detail: "Petite maison sud-ouest du domaine, garage et jardin.",
                    price: 4500),
        PropertyDef(id: "loft-docks", title: "Loft des Docks de l'Anse",
                    detail: "Loft au-dessus des entrepôts, vue péniche de Nora.",
                    price: 6000),
        PropertyDef(id: "atelier-est", title: "Atelier de l'Est",
                    detail: "Grand atelier zone des ateliers, cour et piste drift à côté.",
                    price: 7500),
        PropertyDef(id: "penthouse-centre", title: "Penthouse du Centre-Ville",
                    detail: "Dernier étage face au front de mer, garage souterrain.",
                    price: 15000),
        PropertyDef(id: "ferme-campagne", title: "Ferme de la plaine",
                    detail: "Ferme isolée dans la plaine de l'ouest, grange et champs.",
                    price: 5000),
        PropertyDef(id: "villa-sud", title: "Villa du Sud",
                    detail: "Villa neuve face à la plage du sud, ponton privé.",
                    price: 18000),
        PropertyDef(id: "villa-cap", title: "Villa du Cap du Phare",
                    detail: "Au pied du phare nord, QG et PC face à la mer.",
                    price: 24000),
        PropertyDef(id: "villa-cap-lointain",
                    title: "Villa du Cap Lointain",
                    detail: "Second phare, côte nord-est de Cap-Saphir : QG et PC face à la mer.",
                    price: 32000)
    ]

    static let epilogueObjectives: [CampaignObjective] = [
        CampaignObjective(id: "epi-race-1", title: "Course chronométrée : départ circuit",
                          kind: .checkpoint, target: SIMD3(884, 3.3, 724), radius: 8),
        CampaignObjective(id: "epi-race-2", title: "Course : docks de l'Anse",
                          kind: .checkpoint, target: SIMD3(156, 3.3, 1268), radius: 8),
        CampaignObjective(id: "epi-race-3", title: "Course : centre-ville",
                          kind: .checkpoint, target: SIMD3(1600, 3.3, 620), radius: 8),
        CampaignObjective(id: "epi-zero", title: "Contrat express « Zéro trace » : détruire la cible sans alerte",
                          kind: .destroy, target: SIMD3(828, 3.3, 1250), radius: 6,
                          voxel: (8240, 50, 12460))
    ]
}
