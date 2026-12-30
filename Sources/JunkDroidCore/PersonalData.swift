import Foundation

/// Spots things a person can't get back: passwords, wallets, histories, documents. Nothing holding
/// them is offered as a cache, and leftovers holding them are never called safe.
public enum PersonalData {
    public enum Scope: Sendable {
        /// Don't look. For package managers' caches, which are full of other people's sample files.
        case nothing
        /// An app's cache, where any of this would be a surprise.
        case cache
        /// Settings and data folders.
        case data
    }

    /// What an entry is, most precious first.
    enum Find: Int, Comparable, Sendable {
        case wallet, passwords, keys, environments, history, bookmarks, chats, backups, photos, documents
        static func < (a: Find, b: Find) -> Bool { a.rawValue < b.rawValue }

        var label: String {
            switch self {
            case .wallet: "a crypto wallet"
            case .passwords: "saved passwords"
            case .keys: "sign-in keys"
            case .environments: "Python environments your projects use"
            case .history: "a history of your work"
            case .bookmarks: "bookmarks"
            case .chats: "conversations"
            case .backups: "backups"
            case .photos: "photos or screenshots"
            case .documents: "documents"
            }
        }
    }

    private static let folders: [String: Find] = [
        "localhistory": .history, "history": .history, "virtualenvs": .environments, "keystore": .wallet, "wallets": .wallet,
        "conversations": .chats, "chats": .chats, "backups": .backups, "backup": .backups,
    ]
    private static let files: [String: Find] = [
        "login data": .passwords, "login data for account": .passwords, "logins.json": .passwords, "key4.db": .passwords,
        "key3.db": .passwords, "bookmarks": .bookmarks, "places.sqlite": .bookmarks, "wallet.dat": .wallet, "default_wallet": .wallet,
        "id_rsa": .keys, "id_ed25519": .keys, ".git-credentials": .keys, "auth.json": .keys,
        "history": .history, "history.json": .history, "history.db": .history, "history.sqlite": .history,
        "zsh_history": .history, ".zsh_history": .history, "bash_history": .history, ".bash_history": .history, "fish_history": .history,
    ]
    private static let extensions: [String: Find] = {
        var all: [String: Find] = ["kdbx": .passwords, "keychain-db": .passwords, "1pux": .passwords, "wallet": .wallet,
                                   "p12": .keys, "pfx": .keys, "ovpn": .keys]
        for name in ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pdf", "pages", "numbers", "rtf", "odt", "psd", "ai", "sketch", "fig",
                     "blend", "aep", "prproj", "drp", "logicx", "band", "als", "flp", "fcpbundle", "lrcat", "scriv", "epub", "anki2", "apkg"] {
            all[name] = .documents
        }
        return all
    }()

    static func find(_ name: String, isFolder: Bool, scope: Scope) -> Find? {
        guard scope != .nothing else { return nil }
        let name = name.lowercased()
        if isFolder, let found = folders[name] { return found }
        if !isFolder, let found = files[name] { return found }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ending = String(name[name.index(after: dot)...])
        // Apps cache plenty of pictures. Only names that cameras and screenshot tools give count.
        if ["jpg", "jpeg", "png", "heic", "mov", "mp4", "dng"].contains(ending),
           ["screenshot", "screen shot", "screen recording", "img_", "dsc", "pxl_", "photo-", "photo_"].contains(where: name.hasPrefix) {
            return .photos
        }
        return extensions[ending]
    }

    /// Apps whose data is the user's own and often exists nowhere else. JunkDroid leaves it alone, even
    /// when the app is gone or being uninstalled.
    static func isPrecious(_ entry: String) -> Bool {
        let words = OwnerMatcher.words(entry)
        // "scrivener3" and "onepassword8" are still Scrivener and 1Password.
        if words.contains(where: { word in
            preciousWords.contains(word) || preciousWords.contains(String(word.reversed().drop(while: \.isNumber).reversed()))
        }) { return true }
        let whole = OwnerMatcher.normalized(entry)
        return preciousNames.contains { whole.contains($0) }
    }

    private static let preciousWords: Set<String> = [
        // Passwords and sign-in codes
        "1password", "agilebits", "onepassword", "onepassword7", "bitwarden", "keepassxc", "keepassx", "keepass", "macpass", "strongbox",
        "dashlane", "lastpass", "enpass", "nordpass", "authy", "keybase", "gnupg", "yubico", "ente",
        // Money
        "electrum", "exodus", "bitcoin", "ethereum", "monero", "litecoin", "dogecoin", "trezor", "ledger", "wasabi", "sparrow", "metamask",
        "quicken", "ynab", "moneydance", "gnucash", "banktivity", "turbotax",
        // Messages and mail
        "signal", "telegram", "whatsapp", "viber", "wechat", "threema", "thunderbird", "postbox", "mailspring", "mailmate", "airmail",
        // Notes, study and writing
        "obsidian", "logseq", "joplin", "evernote", "notesnook", "simplenote", "dayone", "zotero", "mendeley", "calibre", "anki", "anki2",
        "scrivener", "ulysses", "devonthink", "bear", "notion",
        // Databases, virtual machines and local models
        "postgres", "postgresapp", "postgresql", "mysql", "mariadb", "redis", "dbeaver", "dbeaverdata", "tableplus", "orbstack", "parallels",
        "vmware", "virtualbox", "utm", "multipass", "colima", "lima", "rancher", "ollama", "gpt4all", "nomic", "lmstudio", "dvc",
        // Creative work and games
        "adobe", "lightroom", "blackmagic", "davinci", "ableton", "serato", "rekordbox", "steinberg", "reaper", "obs", "minecraft",
        "prismlauncher", "steam", "openemu", "retroarch", "ryujinx",
        // Phone backups and file transfer
        "mobilesync", "imazing", "filezilla", "cyberduck",
    ]
    private static let preciousNames = ["lmstudio", "ledgerlive", "protonpass", "keepass", "nativeinstruments", "davinciresolve", "captureone",
                                        "finaldraft", "finalcut", "logicpro", "obsstudio", "virtualbox", "dolphinemu", "standardnotes"]
}
