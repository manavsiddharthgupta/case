import Safety
import Testing
import UniformTypeIdentifiers

struct OpenPolicyTests {
    @Test(arguments: ["pdf", "docx", "xlsx", "pages", "key", "png", "heic", "mp4", "mp3", "zip", "txt", "md", "csv", "json", "html", "eml"])
    func documentsAndMediaOpen(_ fileExtension: String) {
        #expect(OpenPolicy.check(type: UTType(filenameExtension: fileExtension)) == .open)
    }

    @Test(arguments: [
        "sh", "command", "tool", "py", "js", "scpt", "applescript", "jar", // run code
        "dmg", "pkg", "mobileconfig", // install things or change settings
        "webloc", "inetloc", "fileloc", "url", // point somewhere else
        "terminal", "workflow", "shortcut", // run in another app
    ])
    func filesThatRunInstallOrRedirectAreRefused(_ fileExtension: String) {
        #expect(OpenPolicy.check(type: UTType(filenameExtension: fileExtension)) != .open)
    }

    @Test func foldersOpenButAppsDoNot() {
        #expect(OpenPolicy.check(type: .folder, isFolder: true) == .open)
        #expect(OpenPolicy.check(type: .applicationBundle, isFolder: true, isPackage: true) != .open)
    }

    @Test func runnableFilesAreRefusedEvenIfTheyLookLikeText() {
        #expect(OpenPolicy.check(type: .plainText, isExecutable: true) != .open)
        #expect(OpenPolicy.check(type: .unixExecutable) != .open)
        #expect(OpenPolicy.check(type: nil) != .open)
    }
}
