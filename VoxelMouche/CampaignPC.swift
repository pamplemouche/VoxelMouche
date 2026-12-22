import UIKit

// MARK: - PC du Hangar Côtier + écran de chargement
//
// Bureau in-game « Plan de casse » : 4 onglets MAILS / CONTRATS /
// ATELIER-BOUTIQUE / MAPS SPÉCIALES, liste + détail en paysage,
// cibles tactiles >= 44 pt, échelle plafonnée sur iPad, safe areas
// respectées. Aucune fonction factice : chaque bouton agit.

final class CampaignPCView: UIView {
    var onClose: (() -> Void)?
    var onAcceptContract: ((ContractDef) -> Void)?
    var onBuy: ((ShopItem) -> Void)?
    var onBuyProperty: ((PropertyDef) -> Void)?
    var onOpenSpecialMaps: (() -> Void)?
    var onOpenOpenWorld: (() -> Void)?
    var onMarkMailRead: ((String) -> Void)?
    var onMapAction: ((String) -> Void)?

    private let store: CampaignStore
    private var tab: Int = 1 // CONTRATS par défaut
    private var selectedMail: String?
    private var selectedContract: String?
    private let headerLabel = UILabel()
    private let tabStack = UIStackView()
    private let listStack = UIStackView()
    private let detailLabel = UILabel()
    private let actionButton = PlanButton(type: .custom)
    private var currentAction: (() -> Void)?

    init(store: CampaignStore) {
        self.store = store
        super.init(frame: .zero)
        backgroundColor = PlanPalette.ink.withAlphaComponent(0.88)
        let grid = PlanGridView()
        grid.isUserInteractionEnabled = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        buildLayout()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    private func label(_ text: String, size: CGFloat,
                       color: UIColor = PlanPalette.paper,
                       weight: UIFont.Weight = .semibold,
                       align: NSTextAlignment = .left) -> UILabel {
        let l = UILabel()
        l.font = .monospacedSystemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.textAlignment = align
        l.numberOfLines = 0
        l.text = text.uppercased(with: Locale(identifier: "fr_FR"))
        return l
    }

    private func button(_ title: String, primary: Bool = false,
                        size: CGFloat = 14) -> PlanButton {
        let b = PlanButton(type: .custom)
        b.isPrimary = primary
        b.setTitle(title.uppercased(with: Locale(identifier: "fr_FR")),
                   for: .normal)
        b.titleLabel?.font = .monospacedSystemFont(ofSize: size, weight: .bold)
        b.titleLabel?.numberOfLines = 0
        b.titleLabel?.textAlignment = .left
        b.contentHorizontalAlignment = .left
        b.contentEdgeInsets = UIEdgeInsets(top: 7, left: 14, bottom: 7, right: 10)
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        b.applyPlanStyle()
        return b
    }

    private func buildLayout() {
        let panel = UIView()
        panel.backgroundColor = PlanPalette.inkPanel
        panel.layer.borderWidth = 1.5
        panel.layer.borderColor = PlanPalette.paper.cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(
                equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 18),
            panel.trailingAnchor.constraint(
                equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -18),
            panel.topAnchor.constraint(
                equalTo: safeAreaLayoutGuide.topAnchor, constant: 14),
            panel.bottomAnchor.constraint(
                equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -14)
        ])
        headerLabel.font = .monospacedSystemFont(ofSize: 15, weight: .black)
        headerLabel.textColor = PlanPalette.orange
        headerLabel.numberOfLines = 1
        let close = button("Éteindre le PC ✕", size: 13)
        close.addTarget(self, action: #selector(closeTapped),
                        for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [headerLabel, close])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 12
        close.widthAnchor.constraint(equalToConstant: 190).isActive = true

        tabStack.axis = .horizontal
        tabStack.spacing = 8
        tabStack.distribution = .fillEqually
        for (i, name) in ["01 / Mails", "02 / Contrats",
                          "03 / Atelier-Boutique",
                          "04 / Propriétés",
                          "05 / Maps spéciales"].enumerated() {
            let b = button(name, size: 13)
            b.tag = i
            b.addTarget(self, action: #selector(tabTapped(_:)),
                        for: .touchUpInside)
            tabStack.addArrangedSubview(b)
        }

        listStack.axis = .vertical
        listStack.spacing = 7
        let listScroll = UIScrollView()
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listStack.translatesAutoresizingMaskIntoConstraints = false
        listScroll.addSubview(listStack)
        NSLayoutConstraint.activate([
            listStack.leadingAnchor.constraint(equalTo: listScroll.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: listScroll.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: listScroll.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: listScroll.bottomAnchor),
            listStack.widthAnchor.constraint(equalTo: listScroll.widthAnchor)
        ])

        detailLabel.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        detailLabel.textColor = PlanPalette.paper
        detailLabel.numberOfLines = 0
        detailLabel.textAlignment = .left
        let detailScroll = UIScrollView()
        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.addSubview(detailLabel)
        NSLayoutConstraint.activate([
            detailLabel.leadingAnchor.constraint(equalTo: detailScroll.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: detailScroll.trailingAnchor),
            detailLabel.topAnchor.constraint(equalTo: detailScroll.topAnchor),
            detailLabel.bottomAnchor.constraint(equalTo: detailScroll.bottomAnchor),
            detailLabel.widthAnchor.constraint(equalTo: detailScroll.widthAnchor)
        ])

        actionButton.isPrimary = true
        actionButton.titleLabel?.font = .monospacedSystemFont(
            ofSize: 16, weight: .black)
        actionButton.contentEdgeInsets = UIEdgeInsets(
            top: 8, left: 16, bottom: 8, right: 16)
        actionButton.heightAnchor.constraint(
            greaterThanOrEqualToConstant: 50).isActive = true
        actionButton.addTarget(self, action: #selector(actionTapped),
                               for: .touchUpInside)
        actionButton.applyPlanStyle()

        let columns = UIStackView(arrangedSubviews: [listScroll, detailScroll])
        columns.axis = .horizontal
        columns.spacing = 16
        columns.distribution = .fillEqually
        columns.alignment = .fill

        let root = UIStackView(arrangedSubviews: [
            header, tabStack, columns, actionButton
        ])
        root.axis = .vertical
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
            root.topAnchor.constraint(equalTo: panel.topAnchor, constant: 14),
            root.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),
            columns.heightAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func tabTapped(_ sender: UIButton) {
        tab = sender.tag
        refresh()
    }
    @objc private func actionTapped() { currentAction?() }

    func refresh() {
        let s = store.state
        let unread = CampaignCatalog.visibleMails(state: s)
            .filter { !s.readMails.contains($0.id) }.count
        let hqTitle = CampaignCatalog.properties
            .first { $0.id == s.activeHQ }?.title ?? "Hangar Côtier"
        headerLabel.text = ("PC — \(hqTitle) · Sacha Morel · "
            + "\(s.cash) € · Explosifs \(s.inventory["charge"] ?? 0)"
            + " · Roquettes \(s.inventory["rocket"] ?? 0)"
            + " · Cartouches \(s.inventory["bullet"] ?? 0)"
            + (unread > 0 ? " · \(unread) mail(s) non lu(s)" : ""))
            .uppercased(with: Locale(identifier: "fr_FR"))
        for (i, view) in tabStack.arrangedSubviews.enumerated() {
            guard let b = view as? PlanButton else { continue }
            b.isPrimary = i == tab
            b.applyPlanStyle()
            if i == 0 {
                b.setTitle(unread > 0 ? "01 / MAILS (\(unread))"
                                       : "01 / MAILS", for: .normal)
            }
        }
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        currentAction = nil
        actionButton.isHidden = true
        switch tab {
        case 0: refreshMails()
        case 1: refreshContracts()
        case 2: refreshShop()
        case 3: refreshProperties()
        default: refreshSpecialMaps()
        }
    }

    private func addRow(_ title: String, selected: Bool,
                        enabled: Bool = true,
                        action: @escaping () -> Void) {
        let b = button(title, primary: selected, size: 12.5)
        b.isEnabled = enabled
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        listStack.addArrangedSubview(b)
    }

    private func setDetail(_ text: String) {
        detailLabel.text = text.uppercased(
            with: Locale(identifier: "fr_FR"))
    }

    private func setAction(_ title: String, enabled: Bool,
                           action: @escaping () -> Void) {
        actionButton.isHidden = false
        actionButton.setTitle(
            title.uppercased(with: Locale(identifier: "fr_FR")),
            for: .normal)
        actionButton.isEnabled = enabled
        actionButton.applyPlanStyle()
        currentAction = action
    }

    private func refreshMails() {
        let s = store.state
        let mails = CampaignCatalog.visibleMails(state: s)
        if selectedMail == nil { selectedMail = mails.first?.id }
        for mail in mails {
            let unread = !s.readMails.contains(mail.id)
            addRow("\(unread ? "● " : "")\(mail.sender)\n\(mail.subject)",
                   selected: mail.id == selectedMail) { [weak self] in
                self?.selectedMail = mail.id
                self?.onMarkMailRead?(mail.id)
                self?.refresh()
            }
        }
        if let mail = mails.first(where: { $0.id == selectedMail }) {
            setDetail("De : \(mail.sender)\nObjet : \(mail.subject)\n\n\(mail.body)")
        } else {
            setDetail("Aucun mail.")
        }
    }

    private func refreshContracts() {
        let s = store.state
        if selectedContract == nil {
            selectedContract = CampaignCatalog.contracts.first {
                s.state(of: $0) == .available
            }?.id ?? "c01"
        }
        for contract in CampaignCatalog.contracts {
            let state = s.state(of: contract)
            addRow("\(contract.number) — \(contract.title)\n"
                   + "\(contract.place) · \(contract.reward) € · \(state.rawValue)",
                   selected: contract.id == selectedContract,
                   enabled: state != .locked) { [weak self] in
                self?.selectedContract = contract.id
                self?.refresh()
            }
        }
        if s.hasFlag("open-world") {
            addRow("Cap-Saphir — Open world\nActes I à III, ville persistante",
                   selected: selectedContract == "open-world") { [weak self] in
                self?.selectedContract = "open-world"
                self?.refresh()
            }
        }
        if selectedContract == "open-world" {
            let act = min(s.actIndex, CampaignCatalog.acts.count - 1)
            setDetail("Cap-Saphir — Les Ruines\n\n"
                + "Quatre quartiers : Villa Côtière QG, Docks de l'Anse, "
                + "Zone des Ateliers, Centre-Ville & Front de Mer.\n\n"
                + "Acte courant : \(CampaignCatalog.acts[max(0, act)].title)\n"
                + "Secrets trouvés : \(s.secrets.count)/22\n"
                + "Alerte maximale atteinte : \(s.alertPeak) étoile(s)")
            setAction("Partir pour Cap-Saphir →", enabled: true) { [weak self] in
                self?.onOpenOpenWorld?()
            }
            return
        }
        guard let contract = CampaignCatalog.contracts.first(
            where: { $0.id == selectedContract }) else { return }
        let state = s.state(of: contract)
        let attempts = s.attempts[contract.id] ?? 0
        setDetail("Contrat \(contract.number) — \(contract.title)\n"
            + "Lieu : \(contract.place)\n"
            + "Récompense : \(contract.reward) € + butin + bonus temps\n"
            + "État : \(state.rawValue) · Tentatives : \(attempts)\n\n"
            + "\(contract.summary)\n\nObjectifs :\n"
            + contract.objectiveLines.map { "— \($0)" }.joined(separator: "\n")
            + "\n\n\(contract.briefing)")
        setAction(state == .completed
                  ? "Rejouer le contrat →" : "Accepter le contrat →",
                  enabled: state != .locked) { [weak self] in
            self?.onAcceptContract?(contract)
        }
    }

    private func refreshShop() {
        let s = store.state
        let now = Date().timeIntervalSince1970
        for item in CampaignCatalog.shop {
            let owned = !item.repeatable && s.hasUpgrade(item.id)
            let pending = store.pendingOrders.first {
                $0.itemID == item.id
            }
            let status = owned ? " · installé"
                : pending == nil ? ""
                : pending!.delivered ? " · colis au QG"
                : " · livraison \(max(0, Int(pending!.readyAt - now))) s"
            addRow("\(item.title) — \(item.price) €" + status,
                   selected: false,
                   enabled: !owned
                       && (pending == nil || item.repeatable)
                       && s.cash >= item.price) { [weak self] in
                self?.onBuy?(item)
                self?.refresh()
            }
        }
        let orders = store.pendingOrders.map { order in
            let title = CampaignCatalog.shop.first {
                $0.id == order.itemID
            }?.title ?? order.itemID
            return order.delivered
                ? "— COLIS AU QG : \(title)"
                : "— EN LIVRAISON : \(title) (\(max(0, Int(order.readyAt - now))) s)"
        }.joined(separator: "\n")
        setDetail("Commande en ligne — délai de livraison\n\n"
            + "Consommables livrés au QG en 90 s, armes et "
            + "améliorations en 240 s. L'armurier physique vend "
            + "sans attente.\n"
            + (orders.isEmpty ? "" : orders + "\n\n")
            + "Cash : \(s.cash) €\n"
            + "Explosifs : \(s.inventory["charge"] ?? 0) · "
            + "Roquettes : \(s.inventory["rocket"] ?? 0) · "
            + "Cartouches : \(s.inventory["bullet"] ?? 0)\n\n"
            + CampaignCatalog.shop.map {
                "— \($0.title) (\($0.price) €) : \($0.detail)"
            }.joined(separator: "\n")
            + "\n\nRéparations : le véhicule du QG et les dégâts "
            + "du monde sont remis en état par l'équipe de Milo.")
    }

    private func refreshProperties() {
        let s = store.state
        for property in CampaignCatalog.properties {
            let owned = s.ownsProperty(property.id)
            let active = s.activeHQ == property.id
            addRow("\(property.title) — "
                   + (active ? "QG ACTUEL · PC ICI"
                      : owned ? "possédée · déplacer le QG"
                      : "\(property.price) €"),
                   selected: active,
                   enabled: !active
                       && (owned || s.cash >= property.price)) {
                [weak self] in
                self?.onBuyProperty?(property)
                self?.refresh()
            }
        }
        addRow("Dégager les barrages\nRetire les murs de police temporaires",
               selected: false) { [weak self] in
            self?.onMapAction?("barrages")
        }
        addRow("Réparer la propriété — 800 €\nRebouche les dégâts chez toi",
               selected: false,
               enabled: s.cash >= 800) { [weak self] in
            self?.onMapAction?("repair")
        }
        addRow("Réinitialiser la map\nVille et/ou QG, confirmation demandée",
               selected: false) { [weak self] in
            self?.onMapAction?("reset")
        }
        addRow("Réparer les chunks abîmés\n25 € par chunk modifié, plafond 800 €",
               selected: false) { [weak self] in
            self?.onMapAction?("chunks")
        }
        addRow("Exporter la sauvegarde\nFichier .vmsave partageable",
               selected: false) { [weak self] in
            self?.onMapAction?("export")
        }
        addRow("Importer une sauvegarde\nValidation complète avant écriture",
               selected: false) { [weak self] in
            self?.onMapAction?("import")
        }
        addRow("Game Center\nSuccès, classements, cloud",
               selected: false) { [weak self] in
            self?.onMapAction?("gamecenter")
        }
        addRow("Sauvegarde cloud Game Center\nEnvoyer campagne + deltas",
               selected: false) { [weak self] in
            self?.onMapAction?("cloud-save")
        }
        addRow("Restaurer le cloud Game Center\nRemplace la sauvegarde locale",
               selected: false) { [weak self] in
            self?.onMapAction?("cloud-load")
        }
        addRow("Effacer le cache\nPristine/hashes, sauvegardes intactes",
               selected: false) { [weak self] in
            self?.onMapAction?("clear-cache")
        }
        setDetail("Propriétés — acheter déplace le QG et le PC\n\n"
            + "Cash : \(s.cash) €\n"
            + "QG actuel : \(CampaignCatalog.properties.first { $0.id == s.activeHQ }?.title ?? "Hangar Côtier")\n\n"
            + CampaignCatalog.properties.map {
                "— \($0.title) (\($0.price) €) : \($0.detail)"
            }.joined(separator: "\n")
            + "\n\nStockage : Documents/VoxelMouche ("
            + "\(UserStorage.formattedSize)), visible dans "
            + "Fichiers. \(GameCenterService.shared.statusText)."
            + "\n\nL'ancien QG reste visitable, mais spawn, garage, "
            + "réparations, trophées, mails et contrats suivent le PC "
            + "dans la nouvelle propriété.")
    }

    private func refreshSpecialMaps() {
        let s = store.state
        addRow("Maps spéciales débloquées\nContrats terminés rejouables",
               selected: true) { [weak self] in
            self?.tab = 1
            self?.refresh()
        }
        addRow("Créateur de map / Sandbox\nTes maps, hors campagne",
               selected: false) { [weak self] in
            self?.onOpenSpecialMaps?()
        }
        if s.hasFlag("open-world") {
            addRow("Cap-Saphir — Open world\nVille persistante, actes I à III",
                   selected: false) { [weak self] in
                self?.onOpenOpenWorld?()
            }
        }
        let done = CampaignCatalog.contracts.filter {
            s.state(of: $0) == .completed
        }.count
        setDetail("Maps spéciales\n\n"
            + "Contrats terminés : \(done)/5\n"
            + "Trophées au QG : \(s.trophies.isEmpty ? "aucun" : s.trophies.joined(separator: ", "))\n"
            + "Secrets : \(s.secrets.count)/22\n\n"
            + "Les maps du créateur et le sandbox restent accessibles "
            + "sans toucher au cash ni à l'inventaire de la campagne.")
    }
}

// MARK: - Boutique physique (concessionnaire / armurier)
//
// Même DA Plan de casse que le PC, mais achat immédiat sur place :
// aucun délai, contrairement aux commandes en ligne du PC.

final class PhysicalShopView: UIView {
    var onClose: (() -> Void)?
    var onBuyItem: ((ShopItem) -> Void)?
    var onBuyVehicle: ((VehicleDef) -> Void)?

    private let store: CampaignStore
    private var titleText = ""
    private var subtitleText = ""
    private var items: [ShopItem] = []
    private var vehicles: [VehicleDef] = []
    private let headerLabel = UILabel()
    private let listStack = UIStackView()
    private let detailLabel = UILabel()

    init(store: CampaignStore) {
        self.store = store
        super.init(frame: .zero)
        backgroundColor = PlanPalette.ink.withAlphaComponent(0.88)
        let grid = PlanGridView()
        grid.isUserInteractionEnabled = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        let panel = UIView()
        panel.backgroundColor = PlanPalette.inkPanel
        panel.layer.borderWidth = 1.5
        panel.layer.borderColor = PlanPalette.paper.cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        headerLabel.font = .monospacedSystemFont(ofSize: 16, weight: .black)
        headerLabel.textColor = PlanPalette.orange
        headerLabel.numberOfLines = 0
        detailLabel.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        detailLabel.textColor = PlanPalette.paper
        detailLabel.numberOfLines = 0
        let close = PlanButton(type: .custom)
        close.setTitle("FERMER", for: .normal)
        close.titleLabel?.font = .monospacedSystemFont(
            ofSize: 14, weight: .bold)
        close.heightAnchor.constraint(
            greaterThanOrEqualToConstant: 44).isActive = true
        close.applyPlanStyle()
        close.addAction(UIAction { [weak self] _ in
            self?.onClose?()
        }, for: .touchUpInside)
        let scroll = UIScrollView()
        listStack.axis = .vertical
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(listStack)
        for v in [headerLabel, scroll, detailLabel, close] {
            v.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(v)
        }
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(
                equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 18),
            panel.trailingAnchor.constraint(
                equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -18),
            panel.topAnchor.constraint(
                equalTo: safeAreaLayoutGuide.topAnchor, constant: 14),
            panel.bottomAnchor.constraint(
                equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -14),
            headerLabel.leadingAnchor.constraint(
                equalTo: panel.leadingAnchor, constant: 16),
            headerLabel.topAnchor.constraint(
                equalTo: panel.topAnchor, constant: 12),
            headerLabel.trailingAnchor.constraint(
                equalTo: close.leadingAnchor, constant: -12),
            close.trailingAnchor.constraint(
                equalTo: panel.trailingAnchor, constant: -16),
            close.topAnchor.constraint(
                equalTo: panel.topAnchor, constant: 12),
            close.widthAnchor.constraint(equalToConstant: 120),
            scroll.leadingAnchor.constraint(
                equalTo: panel.leadingAnchor, constant: 16),
            scroll.topAnchor.constraint(
                equalTo: headerLabel.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(
                equalTo: panel.bottomAnchor, constant: -16),
            scroll.widthAnchor.constraint(
                equalTo: panel.widthAnchor, multiplier: 0.52),
            listStack.leadingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.leadingAnchor),
            listStack.trailingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.trailingAnchor),
            listStack.topAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.topAnchor),
            listStack.bottomAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.bottomAnchor),
            listStack.widthAnchor.constraint(
                equalTo: scroll.frameLayoutGuide.widthAnchor),
            detailLabel.leadingAnchor.constraint(
                equalTo: scroll.trailingAnchor, constant: 18),
            detailLabel.trailingAnchor.constraint(
                equalTo: panel.trailingAnchor, constant: -16),
            detailLabel.topAnchor.constraint(
                equalTo: scroll.topAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    func show(title: String, subtitle: String,
              items: [ShopItem], vehicles: [VehicleDef]) {
        titleText = title
        subtitleText = subtitle
        self.items = items
        self.vehicles = vehicles
        refresh()
    }

    func refresh() {
        let s = store.state
        headerLabel.text = "\(titleText) · \(s.cash) € · ACHAT IMMÉDIAT"
            .uppercased(with: Locale(identifier: "fr_FR"))
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        func row(_ text: String, enabled: Bool,
                 action: @escaping () -> Void) {
            let b = PlanButton(type: .custom)
            b.setTitle(text.uppercased(
                with: Locale(identifier: "fr_FR")), for: .normal)
            b.titleLabel?.font = .monospacedSystemFont(
                ofSize: 13, weight: .bold)
            b.titleLabel?.numberOfLines = 0
            b.contentHorizontalAlignment = .left
            b.contentEdgeInsets = UIEdgeInsets(
                top: 7, left: 14, bottom: 7, right: 10)
            b.heightAnchor.constraint(
                greaterThanOrEqualToConstant: 44).isActive = true
            b.isEnabled = enabled
            b.applyPlanStyle()
            b.addAction(UIAction { _ in action() }, for: .touchUpInside)
            listStack.addArrangedSubview(b)
        }
        for vehicle in vehicles {
            let owned = s.hasFlag("vehicle-\(vehicle.id)")
            row("\(vehicle.title) — \(vehicle.price) €"
                + (owned ? " · au garage, respawn" : ""),
                enabled: s.cash >= vehicle.price) { [weak self] in
                self?.onBuyVehicle?(vehicle)
                self?.refresh()
            }
        }
        for item in items {
            let owned = !item.repeatable && s.hasUpgrade(item.id)
            row("\(item.title) — \(item.price) €"
                + (owned ? " · installé" : ""),
                enabled: !owned && s.cash >= item.price) { [weak self] in
                self?.onBuyItem?(item)
                self?.refresh()
            }
        }
        let lines = vehicles.map {
            "— \($0.title) (\($0.price) €) : \($0.detail)"
        } + items.map {
            "— \($0.title) (\($0.price) €) : \($0.detail)"
        }
        detailLabel.text = (subtitleText + "\n\n"
            + lines.joined(separator: "\n")
            + "\n\nSur place : aucun délai. Le PC livre au QG "
            + "après 90 à 240 s.")
            .uppercased(with: Locale(identifier: "fr_FR"))
    }
}

// MARK: - Écran de chargement Plan de casse

final class CampaignLoadingView: UIView {
    private let titleLabel = UILabel()
    private let stepLabel = UILabel()
    private let barFill = UIView()
    private var barWidth: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = PlanPalette.ink
        let grid = PlanGridView()
        grid.isUserInteractionEnabled = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        titleLabel.font = .monospacedSystemFont(ofSize: 26, weight: .black)
        titleLabel.textColor = PlanPalette.paper
        titleLabel.numberOfLines = 0
        titleLabel.textAlignment = .center
        stepLabel.font = .monospacedSystemFont(ofSize: 14, weight: .bold)
        stepLabel.textColor = PlanPalette.orange
        stepLabel.numberOfLines = 0
        stepLabel.textAlignment = .center
        let barBg = UIView()
        barBg.backgroundColor = PlanPalette.inkSoft
        barBg.layer.borderWidth = 1
        barBg.layer.borderColor = PlanPalette.line.cgColor
        barFill.backgroundColor = PlanPalette.orange
        for v in [titleLabel, stepLabel, barBg, barFill] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        barWidth = barFill.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -70),
            titleLabel.widthAnchor.constraint(
                lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor,
                multiplier: 0.86),
            stepLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            stepLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 18),
            stepLabel.widthAnchor.constraint(
                lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor,
                multiplier: 0.86),
            barBg.centerXAnchor.constraint(equalTo: centerXAnchor),
            barBg.topAnchor.constraint(equalTo: stepLabel.bottomAnchor, constant: 22),
            barBg.widthAnchor.constraint(equalToConstant: 460),
            barBg.heightAnchor.constraint(equalToConstant: 18),
            barFill.leadingAnchor.constraint(equalTo: barBg.leadingAnchor),
            barFill.topAnchor.constraint(equalTo: barBg.topAnchor),
            barFill.bottomAnchor.constraint(equalTo: barBg.bottomAnchor),
            barWidth
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    func show(title: String, objective: String,
              step: String, progress: Float) {
        titleLabel.text = "\(title)\n\(objective)".uppercased(
            with: Locale(identifier: "fr_FR"))
        stepLabel.text = step.uppercased(with: Locale(identifier: "fr_FR"))
        let clamped = max(0, min(1, progress))
        barWidth.constant = 460 * CGFloat(clamped)
        layoutIfNeeded()
    }
}
