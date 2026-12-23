import Foundation
import GameKit
import UIKit

// MARK: - Stockage utilisateur visible (Documents/VoxelMouche)
//
// Sauvegardes, deltas de chunks, maps du créateur et caches vivent
// dans Documents/VoxelMouche, visible dans Fichiers (partage de
// documents activé dans l'Info.plist). Les anciens fichiers à la
// racine de Documents sont migrés par copie, jamais supprimés
// avant que la copie canonique existe.

enum UserStorage {
    static let builderVersion = 32

    static var documents: URL {
        FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var root: URL {
        documents.appendingPathComponent("VoxelMouche",
                                         isDirectory: true)
    }
    static var saves: URL {
        root.appendingPathComponent("Sauvegardes", isDirectory: true)
    }
    static var cache: URL {
        root.appendingPathComponent("Cache", isDirectory: true)
    }
    static var exports: URL {
        root.appendingPathComponent("Exports", isDirectory: true)
    }
    static var maps: URL {
        root.appendingPathComponent("Maps", isDirectory: true)
    }

    static func ensureDirectories() {
        for dir in [root, saves, cache, exports, maps] {
            try? FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
        }
    }

    /// Copie migratoire : si le fichier canonique n'existe pas et
    /// que l'ancien existe, on copie. L'ancien reste en place
    /// (filet de sécurité), le nouveau devient la référence.
    @discardableResult
    static func migrate(legacy: URL, to canonical: URL) -> URL {
        ensureDirectories()
        let fm = FileManager.default
        // Archive .migrated présente = migration déjà faite et
        // archivée : ne jamais recopier l'ancien fichier racine,
        // sinon un delta supprimé (reset) ressuscite au
        // rechargement suivant.
        let archived = canonical
            .appendingPathExtension("migrated")
        if !fm.fileExists(atPath: canonical.path),
           !fm.fileExists(atPath: archived.path),
           fm.fileExists(atPath: legacy.path) {
            try? fm.copyItem(at: legacy, to: canonical)
        }
        return canonical
    }

    static var campaignURL: URL {
        migrate(
            legacy: documents.appendingPathComponent(
                "voxelmouche-campaign.json"),
            to: saves.appendingPathComponent("campagne.json"))
    }
    static var campaignBackupURL: URL {
        migrate(
            legacy: documents.appendingPathComponent(
                "voxelmouche-campaign-backup.json"),
            to: saves.appendingPathComponent(
                "campagne-secours.json"))
    }
    private static func safeKind(_ kind: String) -> String {
        kind.filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }
    /// Ancien emplacement racine Documents, d'avant le stockage
    /// visible : source de la résurrection post-reset, le
    /// fichier y survivait à la suppression du canonique et
    /// `migrate` le recopiait au chargement suivant.
    static func deltaLegacyURL(kind: String) -> URL {
        documents.appendingPathComponent(
            "voxelmouche-\(safeKind(kind))-delta.bin")
    }
    static func deltaCanonicalURL(kind: String) -> URL {
        ensureDirectories()
        return saves.appendingPathComponent(
            "delta-\(safeKind(kind)).bin")
    }
    static func deltaURL(kind: String) -> URL {
        migrate(legacy: deltaLegacyURL(kind: kind),
                to: deltaCanonicalURL(kind: kind))
    }
    /// Suppression complète d'un delta : canonique, archive
    /// .migrated et ancien fichier racine (+ son archive).
    /// Sans le legacy, `deltaURL` recopierait l'ancien ravage
    /// d'avant la mise à jour au rechargement : seul le nouveau
    /// resettait. Cash/progression ne vivent pas ici.
    static func removeDelta(kind: String) {
        let fm = FileManager.default
        for url in [deltaCanonicalURL(kind: kind),
                    deltaLegacyURL(kind: kind)] {
            try? fm.removeItem(at: url)
            try? fm.removeItem(
                at: url.appendingPathExtension("migrated"))
            try? fm.removeItem(
                at: url.appendingPathExtension("pre-literal"))
        }
    }
    /// Tous les deltas par chunk streamé d'un monde.
    static func removeChunkDeltas(kind: String) {
        ensureDirectories()
        let prefix = "chunk-\(safeKind(kind))-"
        if let names = try? FileManager.default
            .contentsOfDirectory(atPath: saves.path) {
            for name in names where name.hasPrefix(prefix) {
                try? FileManager.default.removeItem(
                    at: saves.appendingPathComponent(name))
            }
        }
    }
    /// Delta persistant d'un chunk streamé modifié, dans
    /// Sauvegardes/ pour partir dans l'export .vmsave.
    static func chunkDeltaURL(kind: String, chunkX: Int,
                              chunkZ: Int) -> URL {
        ensureDirectories()
        let safe = kind.filter {
            $0.isLetter || $0.isNumber || $0 == "-"
        }
        return saves.appendingPathComponent(
            "chunk-\(safe)-\(chunkX)-\(chunkZ).bin")
    }
    static func sandboxURL(slot: Int) -> URL {
        migrate(
            legacy: documents.appendingPathComponent(
                "voxelmouche-sandbox-\(slot).bin"),
            to: saves.appendingPathComponent(
                "sandbox-\(slot).bin"))
    }
    /// Suppression complète d'un emplacement sandbox :
    /// canonique, archives et ancien fichier racine.
    static func removeSandbox(slot: Int) {
        let fm = FileManager.default
        for url in [saves.appendingPathComponent(
                        "sandbox-\(slot).bin"),
                    documents.appendingPathComponent(
                        "voxelmouche-sandbox-\(slot).bin")] {
            try? fm.removeItem(at: url)
            try? fm.removeItem(
                at: url.appendingPathExtension("migrated"))
            try? fm.removeItem(
                at: url.appendingPathExtension("pre-literal"))
        }
    }
    /// Fichiers de persistance de la map officielle présents
    /// sur cet appareil (deltas, chunks, sandbox), canoniques
    /// et legacy. Campagne/cash/propriétés n'y vivent pas.
    static func officialMapFileURLs() -> [URL] {
        ensureDirectories()
        let fm = FileManager.default
        var out: [URL] = []
        if let names = try? fm.contentsOfDirectory(
            atPath: saves.path) {
            for name in names
            where name.hasPrefix("delta-")
                || name.hasPrefix("chunk-")
                || name.hasPrefix("sandbox-") {
                out.append(saves.appendingPathComponent(name))
            }
        }
        if let names = try? fm.contentsOfDirectory(
            atPath: documents.path) {
            for name in names
            where (name.hasPrefix("voxelmouche-")
                   && name.contains("-delta.bin"))
                || name.hasPrefix("voxelmouche-sandbox-") {
                out.append(documents.appendingPathComponent(name))
            }
        }
        return out
    }
    /// Efface la persistance de la map officielle sur cet
    /// appareil seulement (mode dev map vide). Ne touche ni
    /// campagne.json (progression, cash, propriétés), ni les
    /// maps du créateur, ni le brouillon d'agencement.
    static func removeOfficialMapPersistence() {
        let fm = FileManager.default
        for url in officialMapFileURLs() {
            try? fm.removeItem(at: url)
        }
        for slot in 1...3 { removeSandbox(slot: slot) }
        clearCache()
    }

    // MARK: État dev map vide (local à cet appareil)
    //
    // Sélectionner l'option dev efface la map officielle sur
    // cet appareil après sauvegarde automatique. L'état et les
    // noms des sauvegardes vivent en UserDefaults : aucun effet
    // repo, aucun effet sur d'autres appareils.

    private static let devBlankKey = "vm.devBlankMapActive"
    private static let devBlankBackupKey = "vm.devBlankBackupFile"
    private static let devBlankLayoutKey = "vm.devBlankLayoutFile"

    static var devBlankMapActive: Bool {
        UserDefaults.standard.bool(forKey: devBlankKey)
    }
    static var devBlankBackupURL: URL? {
        guard let name = UserDefaults.standard.string(
            forKey: devBlankBackupKey),
              !name.contains("/"), name.hasSuffix(".vmsave")
        else { return nil }
        ensureDirectories()
        return exports.appendingPathComponent(name)
    }
    static var devBlankLayoutBackupURL: URL? {
        guard let name = UserDefaults.standard.string(
            forKey: devBlankLayoutKey),
              !name.contains("/"),
              name.hasSuffix(".vmlayout.json")
        else { return nil }
        ensureDirectories()
        return exports.appendingPathComponent(name)
    }
    static func setDevBlankMap(backup: URL, layoutBackup: URL) {
        UserDefaults.standard.set(true, forKey: devBlankKey)
        UserDefaults.standard.set(
            backup.lastPathComponent, forKey: devBlankBackupKey)
        UserDefaults.standard.set(
            layoutBackup.lastPathComponent,
            forKey: devBlankLayoutKey)
    }
    static func clearDevBlankMap() {
        UserDefaults.standard.set(false, forKey: devBlankKey)
        UserDefaults.standard.removeObject(
            forKey: devBlankBackupKey)
        UserDefaults.standard.removeObject(
            forKey: devBlankLayoutKey)
    }
    static var mapsDirectory: URL {
        ensureDirectories()
        let legacy = documents.appendingPathComponent(
            "Maps", isDirectory: true)
        let fm = FileManager.default
        if let names = try? fm.contentsOfDirectory(
            atPath: legacy.path) {
            for name in names where name.hasSuffix(".vmm") {
                _ = migrate(
                    legacy: legacy.appendingPathComponent(name),
                    to: maps.appendingPathComponent(name))
            }
        }
        return maps
    }

    static func pristineCacheURL(kind: String,
                                 trophies: [String]) -> URL {
        ensureDirectories()
        let key = "\(kind)-v\(builderVersion)-"
            + trophies.sorted().joined(separator: "_")
        let safe = key.filter {
            $0.isLetter || $0.isNumber || $0 == "-"
                || $0 == "_"
        }
        return cache.appendingPathComponent(
            "pristine-\(safe).bin")
    }
    static func pristineHashesURL(kind: String,
                                   trophies: [String]) -> URL {
        ensureDirectories()
        let key = "\(kind)-v\(builderVersion)-"
            + trophies.sorted().joined(separator: "_")
        let safe = key.filter {
            $0.isLetter || $0.isNumber || $0 == "-"
                || $0 == "_"
        }
        return cache.appendingPathComponent(
            "hashes-\(safe).bin")
    }

    static func directoryBytes(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let walker = fm.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            let size = (try? file.resourceValues(
                forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }
    static var totalBytes: Int64 {
        ensureDirectories()
        return directoryBytes(root)
    }
    static var formattedSize: String {
        ByteCountFormatter.string(
            fromByteCount: totalBytes, countStyle: .file)
    }

    static func clearCache() {
        ensureDirectories()
        if let names = try? FileManager.default
            .contentsOfDirectory(atPath: cache.path) {
            for name in names {
                try? FileManager.default.removeItem(
                    at: cache.appendingPathComponent(name))
            }
        }
    }

    // MARK: Export / import .vmsave (VMS1)
    //
    // Conteneur versionné : en-tête JSON (manifeste) puis entrées
    // nom/longueur/données, somme FNV-1a par entrée. Import :
    // validation complète avant la moindre écriture, sauvegarde
    // de secours de l'état actuel, écritures atomiques, retour
    // arrière en mémoire si une écriture échoue.

    struct ExportEntry: Codable {
        var path: String
        var size: Int
        var checksum: String // hex, JSON-safe
    }
    struct ExportManifest: Codable {
        var format: String
        var version: Int
        var builderVersion: Int
        var createdAt: Double
        var entries: [ExportEntry]
    }

    static func checksum(_ data: Data) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    private static func exportableFiles() -> [(String, URL)] {
        ensureDirectories()
        _ = campaignURL; _ = campaignBackupURL
        _ = mapsDirectory
        var out: [(String, URL)] = []
        let fm = FileManager.default
        for (prefix, dir) in [("Sauvegardes", saves),
                              ("Maps", maps)] {
            guard let names = try? fm.contentsOfDirectory(
                atPath: dir.path) else { continue }
            for name in names.sorted()
            where !name.hasPrefix(".") {
                out.append(("\(prefix)/\(name)",
                            dir.appendingPathComponent(name)))
            }
        }
        return out
    }

    static func makeExportData(strict: Bool = false) -> Data? {
        var payload: [(String, Data)] = []
        for (path, url) in exportableFiles() {
            guard let data = try? Data(contentsOf: url),
                  data.count <= 64 * 1024 * 1024 else {
                // Mode strict (sauvegarde avant effacement) :
                // aucun fichier sauté en silence.
                if strict { return nil }
                continue
            }
            payload.append((path, data))
        }
        let manifest = ExportManifest(
            format: "VoxelMoucheSave", version: 1,
            builderVersion: builderVersion,
            createdAt: Date().timeIntervalSince1970,
            entries: payload.map {
                ExportEntry(path: $0.0, size: $0.1.count,
                            checksum: String(checksum($0.1), radix: 16))
            })
        guard let manifestData = try? JSONEncoder()
            .encode(manifest) else { return nil }
        var out = Data([0x56, 0x4D, 0x53, 0x31]) // VMS1
        var length = UInt32(manifestData.count).littleEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(manifestData)
        for (_, data) in payload { out.append(data) }
        return out
    }

    static func writeExportFile(
        prefix: String = "voxelmouche") -> URL? {
        ensureDirectories()
        guard let data = makeExportData() else { return nil }
        let safePrefix = prefix.filter {
            $0.isLetter || $0.isNumber || $0 == "-"
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let url = exports.appendingPathComponent(
            "\(safePrefix.isEmpty ? "voxelmouche" : safePrefix)"
            + "-\(stamp).vmsave")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }

    /// Migre les fichiers map legacy racine vers Sauvegardes/
    /// avant sauvegarde d'effacement, pour qu'ils soient dans
    /// le .vmsave. Conflit canonique/legacy différent = refus :
    /// on n'efface jamais un fichier non sauvegardé.
    private static func prepareLegacyOfficialMapFiles()
        -> Bool {
        ensureDirectories()
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(
            atPath: documents.path) else { return false }
        for name in names {
            var archive = ""
            var base = name
            for suffix in [".migrated", ".pre-literal"]
            where base.hasSuffix(suffix) {
                archive = suffix
                base = String(base.dropLast(suffix.count))
            }
            let canonicalName: String?
            if base.hasPrefix("voxelmouche-sandbox-"),
               base.hasSuffix(".bin") {
                canonicalName = "sandbox-"
                    + String(base.dropFirst(
                        "voxelmouche-sandbox-".count)) + archive
            } else if base.hasPrefix("voxelmouche-"),
                      base.hasSuffix("-delta.bin") {
                let kind = String(base
                    .dropFirst("voxelmouche-".count)
                    .dropLast("-delta.bin".count))
                canonicalName = "delta-\(kind).bin" + archive
            } else {
                canonicalName = nil
            }
            guard let canonicalName else { continue }
            let legacy = documents.appendingPathComponent(name)
            let canonical = saves.appendingPathComponent(
                canonicalName)
            if fm.fileExists(atPath: canonical.path) {
                guard let a = try? Data(contentsOf: legacy),
                      let b = try? Data(contentsOf: canonical),
                      a == b else { return false }
            } else {
                do {
                    try fm.copyItem(at: legacy, to: canonical)
                } catch { return false }
            }
        }
        return true
    }

    /// Vérifie un conteneur .vmsave en mémoire : manifeste,
    /// sommes, entrées valides et présence de tous les
    /// chemins requis.
    private static func verifyExportData(
        _ data: Data, requiredPaths: Set<String>) -> Bool {
        guard data.count >= 8,
              Array(data.prefix(4)) == [0x56, 0x4D, 0x53, 0x31]
        else { return false }
        let manifestLength = data.withUnsafeBytes {
            Int(UInt32(littleEndian:
                $0.loadUnaligned(fromByteOffset: 4,
                                 as: UInt32.self)))
        }
        guard manifestLength > 0, manifestLength < 1_000_000,
              8 + manifestLength <= data.count,
              let manifest = try? JSONDecoder().decode(
                ExportManifest.self,
                from: data.subdata(in: 8..<(8 + manifestLength))),
              manifest.format == "VoxelMoucheSave",
              manifest.version == 1,
              manifest.entries.count <= 512
        else { return false }
        var offset = 8 + manifestLength
        var paths = Set<String>()
        for entry in manifest.entries {
            guard allowedImportPath(entry.path),
                  entry.size >= 0,
                  entry.size <= 64 * 1024 * 1024,
                  offset + entry.size <= data.count
            else { return false }
            let slice = data.subdata(
                in: offset..<(offset + entry.size))
            guard String(checksum(slice), radix: 16)
                    == entry.checksum,
                  validateEntry(path: entry.path, data: slice)
            else { return false }
            paths.insert(entry.path)
            offset += entry.size
        }
        return offset == data.count
            && requiredPaths.isSubset(of: paths)
    }

    /// Sauvegarde vérifiée complète avant effacement dev :
    /// legacy migrés, aucun fichier sauté, contenu relu et
    /// contrôlé, présence de toute la persistance map
    /// officielle et de la campagne exigée. Nil = ne pas
    /// effacer.
    static func writeVerifiedExportFile(prefix: String) -> URL? {
        ensureDirectories()
        guard prepareLegacyOfficialMapFiles() else { return nil }
        var required = Set<String>()
        for url in officialMapFileURLs()
        where url.deletingLastPathComponent().path == saves.path {
            required.insert(
                "Sauvegardes/\(url.lastPathComponent)")
        }
        if FileManager.default.fileExists(
            atPath: campaignURL.path) {
            required.insert("Sauvegardes/campagne.json")
        }
        guard let data = makeExportData(strict: true),
              verifyExportData(data, requiredPaths: required)
        else { return nil }
        let safePrefix = prefix.filter {
            $0.isLetter || $0.isNumber || $0 == "-"
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let url = exports.appendingPathComponent(
            "\(safePrefix.isEmpty ? "voxelmouche" : safePrefix)"
            + "-\(stamp).vmsave")
        do {
            try data.write(to: url, options: .atomic)
            guard let written = try? Data(contentsOf: url),
                  verifyExportData(
                    written, requiredPaths: required)
            else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return url
        } catch { return nil }
    }

    enum ImportError: Error {
        case invalid(String)
    }

    private static func allowedImportPath(_ path: String) -> Bool {
        guard !path.contains(".."), !path.hasPrefix("/") else {
            return false
        }
        if path.hasPrefix("Sauvegardes/") {
            let name = String(path.dropFirst("Sauvegardes/".count))
            return !name.contains("/")
                && (name.hasSuffix(".json")
                    || name.hasSuffix(".bin")
                    || name.hasSuffix(".bin.migrated")
                    || name.hasSuffix(".bin.pre-literal"))
        }
        if path.hasPrefix("Maps/") {
            let name = String(path.dropFirst("Maps/".count))
            return !name.contains("/") && name.hasSuffix(".vmm")
        }
        return false
    }

    private static func validateEntry(path: String,
                                      data: Data) -> Bool {
        if path == "Sauvegardes/campagne.json"
            || path == "Sauvegardes/campagne-secours.json" {
            return (try? JSONDecoder().decode(
                CampaignState.self, from: data)) != nil
        }
        if path.hasPrefix("Sauvegardes/delta-")
            || path.hasPrefix("Sauvegardes/chunk-") {
            return data.count >= 4
                && Array(data.prefix(3)) == [0x43, 0x53, 0x44]
        }
        if path.hasPrefix("Sauvegardes/sandbox-") {
            return data.count >= 4
                && Array(data.prefix(3)) == [0x56, 0x4D, 0x57]
        }
        if path.hasPrefix("Maps/") {
            return data.count >= 4
                && Array(data.prefix(3)) == [0x56, 0x4D, 0x4D]
        }
        return true
    }

    /// Entrée de map restaurable sans toucher à la progression :
    /// deltas, chunks et sandbox. campagne.json est exclu.
    private static func isMapEntry(_ path: String) -> Bool {
        // Maps/ du créateur exclu : l'effacement ne les supprime
        // pas, la restauration ne doit pas les revertir.
        path.hasPrefix("Sauvegardes/delta-")
            || path.hasPrefix("Sauvegardes/chunk-")
            || path.hasPrefix("Sauvegardes/sandbox-")
    }

    /// Restauration sélective de la map depuis une sauvegarde
    /// d'avant effacement dev : seuls les fichiers map sont
    /// réécrits, la progression/cash/propriétés actuels sont
    /// préservés. Retourne le nombre de fichiers map restaurés
    /// (0 = map officielle pristine, valide), ou lève sans
    /// avoir désactivé quoi que ce soit.
    @discardableResult
    static func restoreMapBackupData(_ data: Data) throws -> Int {
        try importExportData(data, mapOnly: true)
    }

    /// Import validé puis appliqué. Retourne le nombre de
    /// fichiers restaurés, ou lève sans rien avoir touché.
    /// En mode mapOnly, la persistance officielle actuelle est
    /// d'abord retirée puis remplacée par celle de la
    /// sauvegarde, avec retour arrière complet en cas d'échec.
    @discardableResult
    static func importExportData(_ data: Data,
                                 mapOnly: Bool = false) throws -> Int {
        ensureDirectories()
        guard data.count >= 8,
              Array(data.prefix(4)) == [0x56, 0x4D, 0x53, 0x31]
        else { throw ImportError.invalid("format inconnu") }
        let manifestLength = data.withUnsafeBytes {
            Int(UInt32(littleEndian:
                $0.loadUnaligned(fromByteOffset: 4,
                                 as: UInt32.self)))
        }
        guard manifestLength > 0, manifestLength < 1_000_000,
              8 + manifestLength <= data.count,
              let manifest = try? JSONDecoder().decode(
                ExportManifest.self,
                from: data.subdata(in: 8..<(8 + manifestLength))),
              manifest.format == "VoxelMoucheSave",
              manifest.version == 1,
              manifest.entries.count <= 512
        else { throw ImportError.invalid("manifeste illisible") }
        var offset = 8 + manifestLength
        var staged: [(String, Data)] = []
        for entry in manifest.entries {
            guard allowedImportPath(entry.path),
                  entry.size >= 0,
                  entry.size <= 64 * 1024 * 1024,
                  offset + entry.size <= data.count
            else {
                throw ImportError.invalid(
                    "entrée refusée : \(entry.path)")
            }
            let slice = data.subdata(
                in: offset..<(offset + entry.size))
            guard String(checksum(slice), radix: 16) == entry.checksum,
                  validateEntry(path: entry.path, data: slice)
            else {
                throw ImportError.invalid(
                    "entrée corrompue : \(entry.path)")
            }
            if !mapOnly || isMapEntry(entry.path) {
                staged.append((entry.path, slice))
            }
            offset += entry.size
        }
        guard offset == data.count else {
            throw ImportError.invalid("taille incohérente")
        }
        // Secours de l'état actuel avant écrasement (import
        // complet seulement : la restauration map a déjà son
        // extraction d'agencement automatique côté appelant).
        if !mapOnly { _ = writeExportFile() }
        var previous: [(URL, Data?)] = []
        do {
            if mapOnly {
                for url in officialMapFileURLs() {
                    previous.append(
                        (url, try? Data(contentsOf: url)))
                }
                for (path, _) in staged {
                    let target = root.appendingPathComponent(path)
                    if !previous.contains(
                        where: { $0.0.path == target.path }) {
                        previous.append(
                            (target, try? Data(contentsOf: target)))
                    }
                }
                removeOfficialMapPersistence()
            }
            for (path, slice) in staged {
                let target = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                if !mapOnly {
                    previous.append((target,
                                     try? Data(contentsOf: target)))
                }
                try slice.write(to: target, options: .atomic)
            }
        } catch {
            if mapOnly { removeOfficialMapPersistence() }
            for (target, old) in previous.reversed() {
                if let old = old {
                    try? FileManager.default.createDirectory(
                        at: target.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try? old.write(to: target, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: target)
                }
            }
            throw ImportError.invalid("écriture impossible")
        }
        if mapOnly { clearCache() }
        return staged.count
    }
}

// MARK: - Game Center (gracieux sans capability)
//
// Aucun blocage : sans entitlement Game Center dans le profil de
// signature, sans compte, ou hors ligne, l'authentification
// échoue proprement et le jeu continue. Identifiants à créer
// dans App Store Connect (voir README) :
//   succès : com.pamplemouche.voxelmouche.achievement.*
//   classements : com.pamplemouche.voxelmouche.leaderboard.*

final class GameCenterService {
    static let shared = GameCenterService()
    private(set) var isAuthenticated = false
    private(set) var statusText = "Game Center : non connecté"
    private var authInFlight = false

    static func achievementID(_ suffix: String) -> String {
        "com.pamplemouche.voxelmouche.achievement.\(suffix)"
    }
    static func leaderboardID(_ suffix: String) -> String {
        "com.pamplemouche.voxelmouche.leaderboard.\(suffix)"
    }

    func authenticate(presenting viewController: UIViewController,
                      completion: @escaping (Bool) -> Void) {
        if GKLocalPlayer.local.isAuthenticated {
            isAuthenticated = true
            statusText = "Game Center : "
                + GKLocalPlayer.local.displayName
            completion(true)
            return
        }
        guard !authInFlight else { completion(false); return }
        authInFlight = true
        GKLocalPlayer.local.authenticateHandler = {
            [weak self] authVC, error in
            guard let self = self else { return }
            self.authInFlight = false
            if let authVC = authVC {
                viewController.present(authVC, animated: true)
                completion(false)
                return
            }
            self.isAuthenticated =
                GKLocalPlayer.local.isAuthenticated
            if self.isAuthenticated {
                self.statusText = "Game Center : "
                    + GKLocalPlayer.local.displayName
            } else {
                self.statusText = "Game Center : indisponible"
                    + (error == nil
                       ? " (capability ou compte absent)"
                       : "")
            }
            completion(self.isAuthenticated)
        }
    }

    func reportAchievement(_ suffix: String,
                           percent: Double = 100) {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        let achievement = GKAchievement(
            identifier: GameCenterService.achievementID(suffix))
        achievement.percentComplete = min(100, max(0, percent))
        achievement.showsCompletionBanner = true
        GKAchievement.report([achievement]) { _ in }
    }

    func submitScore(_ score: Int, leaderboard suffix: String) {
        guard GKLocalPlayer.local.isAuthenticated,
              score > 0 else { return }
        GKLeaderboard.submitScore(
            score, context: 0, player: GKLocalPlayer.local,
            leaderboardIDs: [
                GameCenterService.leaderboardID(suffix)
            ]) { _ in }
    }

    /// Sauvegarde cloud Game Center : même conteneur VMS1 que
    /// l'export fichier. Échec silencieux si indisponible.
    func saveToCloud(completion: @escaping (Bool) -> Void) {
        guard GKLocalPlayer.local.isAuthenticated,
              let data = UserStorage.makeExportData() else {
            completion(false)
            return
        }
        GKLocalPlayer.local.saveGameData(
            data, withName: "voxelmouche-campagne") { _, error in
            completion(error == nil)
        }
    }

    func loadFromCloud(completion: @escaping (Bool) -> Void) {
        guard GKLocalPlayer.local.isAuthenticated else {
            completion(false)
            return
        }
        GKLocalPlayer.local.fetchSavedGames { games, error in
            guard error == nil,
                  let game = games?.first(where: {
                      $0.name == "voxelmouche-campagne"
                  }) else {
                completion(false)
                return
            }
            game.loadData { data, loadError in
                guard loadError == nil, let data = data,
                      (try? UserStorage.importExportData(data))
                        != nil else {
                    completion(false)
                    return
                }
                completion(true)
            }
        }
    }

    /// Synchronise succès et classements depuis l'état campagne.
    func syncProgress(state: CampaignState) {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        for contract in CampaignCatalog.contracts
        where state.state(of: contract) == .completed {
            reportAchievement("contract-\(contract.id)")
        }
        if state.hasFlag("open-world") {
            reportAchievement("open-world")
        }
        if state.actIndex >= 1 { reportAchievement("act-1") }
        if state.actIndex >= 2 { reportAchievement("act-2") }
        if state.actIndex >= 3 || state.hasFlag("epilogue") {
            reportAchievement("act-3")
        }
        reportAchievement(
            "secrets",
            percent: Double(state.secrets.count) / 22 * 100)
        submitScore(state.totalEarned, leaderboard: "cash")
        submitScore(state.secrets.count, leaderboard: "secrets")
        if state.raceBest > 0 {
            submitScore(Int(state.raceBest * 100),
                        leaderboard: "race")
        }
        for (id, time) in state.bestTimes {
            submitScore(Int(time * 100),
                        leaderboard: "contract-\(id)")
        }
    }
}
