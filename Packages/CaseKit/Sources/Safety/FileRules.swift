/// The lists behind `FilePolicy`. Built from shhgit's leak signatures, the files macOS info-stealers
/// (Atomic Stealer and others) go after, password-manager and wallet export formats, and the usual
/// build output of each language. Names are compared lowercased unless noted.
enum FileRules {
    // MARK: Secret: never searched, opened or read

    static let secretNames: Set = [
        // SSH and GPG
        "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "id_ecdsa_sk", "id_ed25519_sk", "authorized_keys", "known_hosts",
        "secring.gpg", "pubring.kbx", "trustdb.gpg",
        // Environment and app secrets
        ".env", "secrets.yml", "secrets.yaml", "secrets.json", "secrets.toml", "master.key", "credentials.yml.enc",
        "secret_token.rb", "token.json", "credentials.json", "credentials.xml", "credentials", "client_secrets.json",
        // Credential stores of command-line tools
        ".netrc", "_netrc", ".pgpass", ".git-credentials", ".npmrc", ".yarnrc", ".pypirc", ".dockercfg", ".s3cfg",
        ".boto", ".my.cnf", ".htpasswd", ".vault-token", "kubeconfig",
        // Config files that usually hold passwords
        "wp-config.php", "localsettings.php", "database.yml", "filezilla.xml", "recentservers.xml",
        "sftp-config.json", "sftp.json", "webservers.xml", "dbeaver-data-sources.xml",
        // Crypto wallets
        "wallet.dat", "seed.seco", "passphrase.json",
        // Saved browser passwords
        "logins.json", "key4.db", "login data",
    ]

    static let secretExtensions: Set = [
        // Keys and certificates with private parts. Not ".key": that's also Keynote, so key files are caught
        // by their contents instead (`FilePolicy.containsSecret`).
        "pem", "keypair", "p8", "p12", "pfx", "pkcs12", "ppk", "asc", "gpg", "pgp", "jks", "keystore", "keyring",
        // Password managers and keychains
        "kdb", "kdbx", "psafe3", "agilekeychain", "opvault", "1pux", "1pif", "keychain", "keychain-db", "kwallet",
        // VPN, remote desktop and device profiles
        "ovpn", "tblk", "rdp", "mobileconfig",
        // Crypto wallets, infrastructure state, recovery keys
        "wallet", "tfstate", "bek", "env",
    ]

    /// Secret when the name starts or ends with one of these.
    static let secretPrefixes = [".env.", "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "utc--", "client_secret", "authkey_"]
    static let secretSuffixes = ["_rsa", "_dsa", "_ecdsa", "_ed25519", ".tfstate.backup"]

    /// Secret when the name, with `_ - .` turned into spaces, contains one of these.
    /// Catches exports like "Chrome Passwords.csv", "bitwarden_export_2026.json" or "github-recovery-codes.txt".
    static let secretPhrases = [
        "password", "passwd", "passcode", "passphrase", "recovery code", "recovery key", "backup code", "seed phrase",
        "mnemonic", "private key", "secret key", "client secret", "api key", "apikey", "access key", "access token",
        "auth token", "refresh token", "bitwarden export", "lastpass", "keepass", "1password", "dashlane", "nordpass",
        "credentials", "kubeconfig", "tfstate", "tfvars", "keystore",
    ]

    /// Folders whose whole contents are secret, wherever they are.
    static let secretFolders: Set = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".password-store", ".electrum", ".bitcoin", ".ethereum",
        "keychains", "keystore",
    ]

    // MARK: Out of reach

    /// The only parts of `~/Library` that hold the user's own files: iCloud Drive (with its app folders, like
    /// Pages or Obsidian), and Dropbox, Google Drive and OneDrive.
    static let cloudFolders = [["library", "mobile documents"], ["library", "cloudstorage"]]

    /// Items like apps, photo libraries and Xcode projects are one thing to the user; their insides aren't.
    static let packageExtensions: Set = [
        "app", "appex", "framework", "bundle", "plugin", "kext", "xpc", "prefpane", "qlgenerator", "mdimporter",
        "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band",
        "pages", "numbers", "key", "rtfd", "xcodeproj", "xcworkspace", "xcassets", "playground", "dsym", "xcarchive",
        "sparsebundle", "noindex", "lproj",
    ]

    // MARK: Noise: left out of search because it's never what the user means

    /// Tool output and dependencies, skipped in any letter case.
    static let junkFolders: Set = [
        "node_modules", "bower_components", "jspm_packages", "deriveddata", "pods", "carthage", "__pycache__",
        "site-packages", "dist-packages", "elm-stuff", "zig-cache", "zig-out", "cmake-build-debug", "cmake-build-release",
    ]

    /// Generic names that tools and test suites use in lowercase. "build" is skipped, "Build" (a folder the user made) isn't.
    static let lowercaseBuildFolders: Set = [
        "build", "dist", "out", "target", "bin", "obj", "vendor", "coverage", "venv", "env", "deps", "_build",
        "tmp", "temp", "cache", "logs", "fixtures", "__fixtures__", "testdata", "__snapshots__", "__mocks__",
    ]

    /// Apps (open_app opens those), app data, logs and caches. Databases are app storage, not documents.
    static let noiseExtensions: Set = [
        "app", "log", "lock", "tmp", "swp", "cache", "pyc", "o", "class", "dylib", "so",
        "db", "sqlite", "sqlite3", "sqlitedb", "db-wal", "db-shm", "sqlite-wal", "sqlite-shm", "realm",
    ]
}
