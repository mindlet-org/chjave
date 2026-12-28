import UIKit
import XCTest

/// The iPhone app, touched like a person would: the first launch over SSH, a
/// space joined, an entry read, made, changed and sent, the lock. It runs on
/// the bench of scripts/phone-bench.sh, in the simulator or on an iPhone, and
/// takes the pictures of the App Store on the way.
///
/// What only a person can give is left to them: a face, a camera, AutoFill.
final class PhoneTests: XCTestCase {
    private let bench = Bench()
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTheVaultFromTheFirstLaunch() throws {
        // Set now: once the app is in front, this one can no longer write it.
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: bench.key]], options: [.localOnly: true])
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(bench.language))", "-AppleLocale", bench.language == "fr" ? "fr_FR" : "en_US"]
        app.launch()

        try cloneOverSSH()
        importKey()
        openKey()
        try joinStudio()
        readEntry()
        try makeEntry()
        changeEntry()
        showFolders()
        lockAndOpen()
    }

    // MARK: First launch

    @MainActor
    private func cloneOverSSH() throws {
        let address = app.textFields.firstMatch
        XCTAssert(address.waitForExistence(timeout: 20), "The first launch did not show.")
        address.tap()
        address.typeText(bench.store)
        letIn(try publicKey())
        dismissKeyboard()
        retry("Fetch the vault", "Récupérer le coffre", until: element("Bring your private key.", "Apporte ta clé privée."))
    }

    @MainActor
    private func importKey() {
        // The paste button of iOS: its name is the system's.
        let paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "Coller"])).firstMatch
        XCTAssert(paste.waitForExistence(timeout: 10))
        paste.tap()
        XCTAssert(app.secureTextFields.firstMatch.waitForExistence(timeout: 20), "The key was not read.")
    }

    @MainActor
    private func openKey() {
        // A face is a person's to give: this run opens with the passphrase.
        let faceID = app.switches.firstMatch
        if faceID.value as? String == "1" { faceID.switches.firstMatch.tap() }
        let passphrase = app.secureTextFields.firstMatch
        passphrase.tap()
        passphrase.typeText(bench.passphrase + "\n")
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["Open my vault", "Ouvrir mon coffre", "Open the vault", "Ouvrir le coffre"])).firstMatch
        XCTAssert(done.waitForExistence(timeout: 30), "The key did not open.")
        done.tap()
        XCTAssert(row("github.com").waitForExistence(timeout: 20), "The entries are not here.")
    }

    // MARK: The vault

    @MainActor
    private func joinStudio() throws {
        tab(1)
        touch(button("Join a space", "Rejoindre un espace"))
        let address = app.textFields.element(boundBy: 0)
        XCTAssert(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(bench.studio)
        letIn(try publicKey())
        dismissKeyboard()
        let done = button("Done", "Terminé", "OK")
        retry("Join the space", "Rejoindre l’espace", until: done)
        done.tap()
        XCTAssert(row("studio").waitForExistence(timeout: 20), "The space is not here.")
    }

    @MainActor
    private func readEntry() {
        tab(0)
        touch(row("github.com"))
        let copy = button("Copy the password", "Copier le mot de passe")
        XCTAssert(copy.waitForExistence(timeout: 20), "The entry did not open.")
        picture("2-entry")
        copy.tap()
        touch(button("Clear", "Effacer"))
        back()
        // The list sorts itself again when the app comes back, not under the
        // finger: the entry just used is then the first one.
        XCUIDevice.shared.press(.home)
        app.activate()
        goToTop()
        XCTAssert(row("github.com").waitForExistence(timeout: 10))
        XCTAssertLessThan(row("github.com").frame.minY, row("domain").frame.minY, "The entry used does not come first.")
        sleep(1)
        picture("1-list")
    }

    @MainActor
    private func makeEntry() throws {
        touch(button("New entry", "Nouvelle entrée"))
        let name = app.textFields.matching(NSPredicate(format: "placeholderValue == 'github'")).firstMatch
        XCTAssert(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("essai-iphone")
        touch(button("Generate", "Générer"))
        let use = button("Use this password", "Utiliser ce mot de passe", "Use", "Utiliser")
        XCTAssert(use.waitForExistence(timeout: 10), app.debugDescription)
        picture("4-generator")
        use.tap()
        save()
        find(row("essai-iphone"), "The new entry is not in the list.")
    }

    @MainActor
    private func changeEntry() {
        touch(row("essai-iphone"))
        touch(button("Edit", "Modifier"))
        let username = app.textFields.matching(NSPredicate(format: "placeholderValue IN %@", ["Email or login", "E-mail ou identifiant", "Email ou identifiant"])).firstMatch
        XCTAssert(username.waitForExistence(timeout: 10), app.debugDescription)
        username.tap()
        username.typeText("camille")
        save()
        XCTAssert(element("camille").waitForExistence(timeout: 30), "The change was not kept.")
        nothingFromIOS()
        let history = button("History", "Historique")
        touch(history)
        XCTAssert(element("v2", "V2").waitForExistence(timeout: 20), "The history does not have two versions.")
        back()
        back()
    }

    @MainActor
    private func showFolders() {
        tab(1)
        picture("3-spaces")
        tab(0)
        let search = app.searchFields.firstMatch
        touch(search)
        search.typeText("aur")
        sleep(1)
        picture("5-search")
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Annuler", "Close", "Fermer", "close"])).firstMatch
        if cancel.exists { cancel.tap() }
    }

    @MainActor
    private func lockAndOpen() {
        tab(2)
        touch(button("Licences"))
        touch(row(bench.language == "fr" ? "Bibliothèques" : "Libraries"))
        XCTAssert(element("The libraries inside Chjave").waitForExistence(timeout: 10), "The licences do not show.")
        back()
        back()
        touch(button("Lock now", "Verrouiller maintenant"))
        let passphrase = app.secureTextFields.firstMatch
        XCTAssert(passphrase.waitForExistence(timeout: 10), "The vault did not lock.")
        XCTAssertFalse(row("github.com").exists, "An entry shows while the vault is locked.")
        passphrase.tap()
        passphrase.typeText(bench.passphrase + "\n")
        XCTAssert(app.tabBars.firstMatch.waitForExistence(timeout: 30), "The vault did not open again.")
        nothingFromIOS()
    }

    // MARK: Hands

    /// A name shown on the screen, in English or in French.
    @MainActor
    private func element(_ names: String...) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label IN %@", names)).firstMatch
    }

    @MainActor
    private func button(_ names: String...) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", names)).firstMatch
    }

    /// A line of a list: its name is the start of what VoiceOver says.
    @MainActor
    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// Waits for it to show, further down if need be: a list only knows the
    /// lines in sight.
    @MainActor
    private func find(_ element: XCUIElement, _ missing: String = "Not on the screen.") {
        if !element.waitForExistence(timeout: 6) {
            goToTop()
            for _ in 0..<5 where !element.exists { app.swipeUp() }
        }
        XCTAssert(element.waitForExistence(timeout: 10), "\(missing) \(element)\n\(app.debugDescription)")
    }

    @MainActor
    private func touch(_ element: XCUIElement) {
        find(element)
        // Under the bar of the tabs, it is on the screen but out of reach.
        if !element.isHittable { app.swipeUp(velocity: .slow) }
        element.tap()
        settle()
    }

    /// A screen slides, a sheet closes: a second touch meanwhile would be lost.
    @MainActor
    private func settle() {
        sleep(1)
    }

    /// iOS once offered to keep the password in Apple Passwords, a few seconds
    /// after the form closed. Its sheet belongs to another process: the tests
    /// only see that the app is out of reach.
    @MainActor
    private func nothingFromIOS() {
        sleep(6)
        XCTAssert(app.tabBars.firstMatch.buttons.element(boundBy: 0).isHittable, "A sheet of iOS covers the app.")
    }

    /// Saves the entry: its sheet closes once the change is written.
    @MainActor
    private func save() {
        let save = button("Save", "Enregistrer")
        touch(save)
        XCTAssert(save.waitForNonExistence(timeout: 30), "The entry was not saved.")
        settle()
    }

    /// Touches the hour: iOS then shows the top of the list.
    @MainActor
    private func goToTop() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.03)).tap()
        settle()
    }

    @MainActor
    private func tab(_ index: Int) {
        app.tabBars.firstMatch.buttons.element(boundBy: index).tap()
        settle()
    }

    @MainActor
    private func back() {
        app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
        settle()
    }

    @MainActor
    private func dismissKeyboard() {
        let screen = app.scrollViews.firstMatch
        if app.keyboards.firstMatch.exists { screen.swipeDown(velocity: .slow) }
    }

    /// The SSH key the app made, as it shows it.
    @MainActor
    private func publicKey() throws -> String {
        let key = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ssh-ed25519 '")).firstMatch
        XCTAssert(key.waitForExistence(timeout: 10), "No SSH key shown.")
        return key.label
    }

    /// Tells the Mac to let this key in: phone-tests.sh reads what is printed.
    private func letIn(_ key: String) {
        print("BENCH LET IN \(key)")
        sleep(2)
    }

    /// Touches the button again when the first try only made iOS ask whether
    /// the app may use the local network.
    @MainActor
    private func retry(_ english: String, _ french: String, until next: XCUIElement) {
        for _ in 0..<6 {
            let go = button(english, french)
            if go.exists, go.isHittable { go.tap() }
            allowLocalNetwork()
            if next.waitForExistence(timeout: 8) { return }
        }
        XCTFail("« \(english) » leads nowhere.\n\(app.debugDescription)")
    }

    @MainActor
    private func allowLocalNetwork() {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Autoriser", "OK"])).firstMatch
        if allow.waitForExistence(timeout: 1) { allow.tap() }
    }

    @MainActor
    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .original)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// What scripts/phone-tests.sh says of the bench, in the environment.
private struct Bench {
    let store, studio, passphrase, language, key: String

    init() {
        let read = { (name: String) in ProcessInfo.processInfo.environment["BENCH_" + name] ?? "" }
        store = read("STORE")
        studio = read("STUDIO")
        passphrase = read("PASSPHRASE")
        language = read("LANGUAGE")
        key = Data(base64Encoded: read("KEY")).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
