import Foundation
@testable import Safety
import Testing

struct FilePolicyTests {
    private let policy = FilePolicy(home: URL(filePath: "/Users/test"))

    private func verdict(_ path: String) -> FilePolicy.Verdict {
        policy.check(policy.resolve(path))
    }

    @Test(arguments: [
        "~/Documents/Rent agreement.pdf",
        "~/Developer/app/README.md",
        "~/Developer/app/Sources/main.swift",
        "~/Desktop/Build/plan.md",
        "~/Documents/env-setup-guide.pdf",
        "~/Documents/Q3 Review.key",
        "~/Documents/Report.pages",
        "~/Library/Mobile Documents/com~apple~CloudDocs/Taxes/notes.txt",
        "~/Library/Mobile Documents/iCloud~md~obsidian/Documents/Vault/today.md",
        "~/Library/CloudStorage/GoogleDrive-me/My Drive/plan.pdf",
        "iCloud Drive/Trips/Goa.pdf",
        "/Volumes/Backup/Photos/beach.jpg",
        "~",
    ])
    func usersOwnFilesAreAllowed(_ path: String) {
        #expect(verdict(path) == .allowed)
    }

    @Test(arguments: [
        "~/.ssh/id_rsa",
        "~/Documents/id_rsa",
        "~/Documents/ID_RSA",
        "~/Documents/id_ed25519.pub",
        "~/Documents/deploy_rsa",
        "~/Documents/../.ssh/config",
        "~/Developer/app/.env",
        "~/Developer/app/.env.local",
        "~/Developer/app/config/production.env",
        "~/Developer/app/credentials.json",
        "~/Developer/app/config/master.key",
        "~/Developer/infra/terraform.tfstate",
        "~/Developer/infra/terraform.tfstate.backup",
        "~/Developer/infra/prod.tfvars.json",
        "~/Downloads/Chrome Passwords.csv",
        "~/Downloads/bitwarden_export_20261127.json",
        "~/Downloads/1PasswordExport-2026.1pux",
        "~/Downloads/github-recovery-codes.txt",
        "~/Downloads/client_secret_123.apps.googleusercontent.com.json",
        "~/Documents/certs/server.PEM",
        "~/Documents/AuthKey_ABC123.p8",
        "~/Documents/vault.kdbx",
        "~/Documents/office-vpn.ovpn",
        "~/Documents/UTC--2026-01-01T00-00-00.0Z--abc",
        "~/Documents/exodus.wallet/seed.seco",
        "~/Documents/My seed phrase.txt",
        "~/Library/Mobile Documents/com~apple~CloudDocs/Backup/wallet.dat",
        "/Volumes/USB/keys/id_ed25519",
    ])
    func secretsAreBlockedWhateverTheirFolder(_ path: String) {
        #expect(verdict(path) == .secret)
    }

    @Test(arguments: [
        "~/.config/gh/hosts.yml",
        "~/.Trash/old.pdf",
        "~/.zsh_history",
        "~/Library/Keychains/login.keychain-db",
        "~/Library/Application Support/Google/Chrome/Default/Login Data",
        "~/library/Preferences/com.apple.finder.plist",
        "~/Library/Mobile Documents/com~apple~CloudDocs/.hidden/a.txt",
        "~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite",
        "~/Documents/Report.pages/Data/image.png",
        "~/Developer/App.xcodeproj/project.pbxproj",
        "/System/Library/CoreServices/Finder.app",
        "/etc/hosts",
        "/Applications/Safari.app",
        "/Users/someone-else/Documents/a.pdf",
        "/Volumes",
        "~/Documents/Old Mac/Users/me/Library/Mail/V10/inbox.emlx",
        "/Volumes/Backup/Users/me/Library/Messages/chat.db",
    ])
    func placesCaseDoesNotGoAreOutOfReach(_ path: String) {
        guard case .outOfReach = verdict(path) else { Issue.record("\(path) is \(verdict(path))"); return }
    }

    @Test(arguments: [
        "~/Developer/app/node_modules/stripe/index.d.ts",
        "~/Developer/app/Node_Modules/left-pad/index.js",
        "~/Developer/app/build/main.js",
        "~/Developer/app/dist/index.html",
        "~/Developer/ios/Pods/Alamofire/Source/AF.swift",
        "~/Developer/py/__pycache__/main.cpython-312.pyc",
        "~/Developer/py/venv/lib/site.py",
        "~/Developer/app/server.log",
        "~/Documents/app.sqlite",
        "~/Developer/mfa/fixtures/cvs/resume.json",
        "~/Applications/Chrome Apps.localized/Docs.app",
    ])
    func buildOutputAndAppDataAreNoise(_ path: String) {
        #expect(verdict(path) == .noise)
    }

    @Test func symlinksAreJudgedByWhereTheyLead() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "case-policy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: home.appending(path: ".ssh"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: home.appending(path: "Documents"), withIntermediateDirectories: true)
        try Data().write(to: home.appending(path: ".ssh/id_rsa"))
        try Data().write(to: home.appending(path: "Documents/notes.txt"))
        try fileManager.createSymbolicLink(at: home.appending(path: "Documents/key"), withDestinationURL: home.appending(path: ".ssh/id_rsa"))
        try fileManager.createSymbolicLink(at: home.appending(path: "Documents/notes link"), withDestinationURL: home.appending(path: "Documents/notes.txt"))

        let policy = FilePolicy(home: home)
        #expect(policy.check(policy.resolve("~/Documents/key")) == .secret)
        #expect(policy.check(policy.resolve("~/Documents/notes link")) == .allowed)
    }

    @Test(arguments: [
        ("/Users/test/Documents/a b.pdf", "~/Documents/a b.pdf"),
        ("/Users/test/Library/Mobile Documents/com~apple~CloudDocs/Taxes/x.pdf", "iCloud Drive/Taxes/x.pdf"),
        ("/Users/test/Library/Mobile Documents/com~apple~CloudDocs", "iCloud Drive"),
        ("/Volumes/Backup/x.pdf", "/Volumes/Backup/x.pdf"),
    ])
    func shortPathsRoundTrip(_ full: String, _ short: String) {
        #expect(policy.shortPath(URL(filePath: full)) == short)
        #expect(policy.resolve(short).path == full)
    }

    @Test func pathsFromClaudeAreTidiedUp() {
        #expect(policy.resolve("Documents/a.pdf").path == "/Users/test/Documents/a.pdf")
        #expect(policy.resolve("  ~/Documents/a.pdf\n").path == "/Users/test/Documents/a.pdf")
    }

    @Test func privateKeysAreCaughtByTheirText() {
        #expect(FilePolicy.containsSecret("-----BEGIN OPENSSH PRIVATE KEY-----\nb3Bl"))
        #expect(FilePolicy.containsSecret("-----BEGIN RSA PRIVATE KEY-----"))
        #expect(FilePolicy.containsSecret("[default]\naws_secret_access_key = abc"))
        #expect(!FilePolicy.containsSecret("-----BEGIN CERTIFICATE-----"))
        #expect(!FilePolicy.containsSecret("Remember to rotate the private key next week."))
    }
}

struct IDNumberTests {
    @Test(arguments: [
        ("A/c No: 50100123456789", "A/c No: •••"),
        ("Account number 1234 5678 9012", "Account number •••"),
        ("SSN 123-45-6789", "SSN •••"),
        ("acct # 0012 3456 7890", "acct # •••"),
        ("ACCOUNT NO. 918020034567812", "ACCOUNT NO. •••"),
        ("Pay to a/c 50100123456789 by Friday", "Pay to a/c ••• by Friday"),
    ])
    func hidden(text: String, expected: String) {
        #expect(IDNumbers.hiding(in: text) == expected)
    }

    @Test func cardsKeepTheirLastFour() {
        #expect(IDNumbers.hiding(in: "Card 4111 1111 1111 1111 charged") == "Card ••• 1111 charged")
        #expect(IDNumbers.hiding(in: "Card 4111111111111111") == "Card ••• 1111")
        #expect(IDNumbers.hiding(in: "Amex 3782 822463 10005") == "Amex ••• 0005")
        #expect(IDNumbers.hiding(in: "Visa 4111-1111-1111-1111 and Mastercard 5500 0000 0000 0004") == "Visa ••• 1111 and Mastercard ••• 0004")
    }

    @Test(arguments: [
        "Aadhaar 2345 6789 0121",
        "PAN: ABCDE1234F",
        "Passport No. J8369854",
        "Voter ID ABC1234567",
        "DL MH12 20110012345",
        "Order 402-1234567-1234567",
        "PNR X7K2LM, flight 6E 2341",
        "Call +91 98765 43210",
        "Total ₹24,990 on 12 Dec 2026",
        "Invoice INV-2026-000123",
        "1234 5678 9012 3456",
        "UPI Ref 633412998122",
        "Call 123-456-7890",
        "Card ending 1111",
        "Account holder: Rohan Mehta",
    ])
    func everythingElseStays(text: String) {
        #expect(IDNumbers.hiding(in: text) == text)
    }
}
