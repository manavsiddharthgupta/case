enum FileRules {
    // MARK: Secret: never searched, opened or read

    static let secretNames: Set = [
        "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "id_ecdsa_sk", "id_ed25519_sk", "authorized_keys", "known_hosts",
        "secring.gpg", "pubring.kbx", "trustdb.gpg",
        ".env", "secrets.yml", "secrets.yaml", "secrets.json", "secrets.toml", "master.key", "credentials.yml.enc",
        "secret_token.rb", "token.json", "credentials.json", "credentials.xml", "credentials", "client_secrets.json",
        ".netrc", "_netrc", ".pgpass", ".git-credentials", ".npmrc", ".yarnrc", ".pypirc", ".dockercfg", ".s3cfg",
        ".boto", ".my.cnf", ".htpasswd", ".vault-token", "kubeconfig",
        "wp-config.php", "localsettings.php", "database.yml", "filezilla.xml", "recentservers.xml",
        "sftp-config.json", "sftp.json", "webservers.xml", "dbeaver-data-sources.xml",
        "wallet.dat", "seed.seco", "passphrase.json",
        "logins.json", "key4.db", "login data",
    ]

    static let secretExtensions: Set = [
        "pem", "keypair", "p8", "p12", "pfx", "pkcs12", "ppk", "asc", "gpg", "pgp", "jks", "keystore", "keyring",
        "kdb", "kdbx", "psafe3", "agilekeychain", "opvault", "1pux", "1pif", "keychain", "keychain-db", "kwallet",
        "ovpn", "tblk", "rdp", "mobileconfig",
        "wallet", "tfstate", "bek", "env",
    ]

    static let secretPrefixes = [".env.", "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "utc--", "client_secret", "authkey_"]
    static let secretSuffixes = ["_rsa", "_dsa", "_ecdsa", "_ed25519", ".tfstate.backup"]

    static let secretPhrases = [
        "password", "passwd", "passcode", "passphrase", "recovery code", "recovery key", "backup code", "seed phrase",
        "mnemonic", "private key", "secret key", "client secret", "api key", "apikey", "access key", "access token",
        "auth token", "refresh token", "bitwarden export", "lastpass", "keepass", "1password", "dashlane", "nordpass",
        "credentials", "kubeconfig", "tfstate", "tfvars", "keystore",
    ]

    static let secretFolders: Set = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".password-store", ".electrum", ".bitcoin", ".ethereum",
        "keychains", "keystore",
    ]

    // MARK: Out of reach

    static let cloudFolders = [["library", "mobile documents"], ["library", "cloudstorage"]]

    static let packageExtensions: Set = [
        "app", "appex", "framework", "bundle", "plugin", "kext", "xpc", "prefpane", "qlgenerator", "mdimporter",
        "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band",
        "pages", "numbers", "key", "rtfd", "xcodeproj", "xcworkspace", "xcassets", "playground", "dsym", "xcarchive",
        "sparsebundle", "noindex", "lproj",
    ]

    // MARK: Noise: left out of search because it's never what the user means

    static let junkFolders: Set = [
        "node_modules", "bower_components", "jspm_packages", "deriveddata", "pods", "carthage", "__pycache__",
        "site-packages", "dist-packages", "elm-stuff", "zig-cache", "zig-out", "cmake-build-debug", "cmake-build-release",
    ]

    static let lowercaseBuildFolders: Set = [
        "build", "dist", "out", "target", "bin", "obj", "vendor", "coverage", "venv", "env", "deps", "_build",
        "tmp", "temp", "cache", "logs", "fixtures", "__fixtures__", "testdata", "__snapshots__", "__mocks__",
    ]

    static let noiseExtensions: Set = [
        "app", "log", "lock", "tmp", "swp", "cache", "pyc", "o", "class", "dylib", "so",
        "db", "sqlite", "sqlite3", "sqlitedb", "db-wal", "db-shm", "sqlite-wal", "sqlite-shm", "realm",
    ]
}
