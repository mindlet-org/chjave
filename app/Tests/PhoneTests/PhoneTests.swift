import UIKit
import XCTest

/// The iPhone app, touched like a person would: the first launch over SSH, a
/// space joined, an entry read, made, changed and sent, the lock. It runs on
/// the bench of scripts/phone-bench.sh, in the simulator or on an iPhone, and
/// takes the pictures of the App Store on the way.
///
/// What only a person can give is left to them: a face, a camera, and the
/// suggestions above the keyboard, which the simulator does not have.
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
        useRecoveryCode()
        try receiveCode()
        showFolders()
        lockAndOpen()
    }

    /// AutoFill, on the real app: the copy the other test drives has none.
    /// Turned on in the settings of iOS, then used in Safari.
    @MainActor
    func testAutoFill() throws {
        try XCTSkipUnless(bench.hasAutoFill, "scripts/phone-tests.sh --autofill installs the real app.")
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: bench.key]], options: [.localOnly: true])
        app = XCUIApplication(bundleIdentifier: "app.chjave")
        app.launchArguments = ["-AppleLanguages", "(\(bench.language))", "-AppleLocale", bench.language == "fr" ? "fr_FR" : "en_US"]
        app.launch()
        try cloneOverSSH()
        importKey()
        openKey()

        tab(2)
        touch(button("Turn AutoFill on", "Activer le remplissage automatique"))
        let settings = button("Open the AutoFill settings", "Ouvrir les réglages du remplissage")
        if settings.waitForExistence(timeout: 5) { settings.tap() }
        let ios = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let chjave = ios.switches.matching(NSPredicate(format: "label BEGINSWITH 'Chjave'")).firstMatch
        XCTAssert(chjave.waitForExistence(timeout: 20), ios.debugDescription)
        let turn = chjave.switches.firstMatch.exists ? chjave.switches.firstMatch : chjave
        turn.tap()

        // The screen of Chjave that iOS then shows: it lives in Settings.
        let read = ios.buttons.matching(NSPredicate(format: "label IN %@", ["Read the sites", "Lire les sites"])).firstMatch
        // Settings ignores a touch while it is still sliding in.
        if !read.waitForExistence(timeout: 8), turn.value as? String == "0" { turn.tap() }
        XCTAssert(read.waitForExistence(timeout: 20), ios.debugDescription)
        sleep(1)
        picture("8-first")
        read.tap()
        enterPassphrase(in: ios)
        XCTAssert(read.waitForNonExistence(timeout: 20), "The first screen of AutoFill stays.")
        sleep(1)
        ios.swipeUp()
        sleep(1)
        // Chjave is among the apps that keep the codes, and can be chosen.
        let codes = ios.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Set Up Codes In' OR label BEGINSWITH 'Configurer les codes dans'")).firstMatch
        XCTAssert(codes.waitForExistence(timeout: 10), ios.debugDescription)
        codes.tap()
        let choice = ios.buttons["Chjave"].firstMatch
        XCTAssert(choice.waitForExistence(timeout: 10), ios.debugDescription)
        choice.tap()
        XCTAssert(ios.buttons.matching(NSPredicate(format: "label CONTAINS 'odes' AND label CONTAINS 'Chjave'")).firstMatch.waitForExistence(timeout: 10), ios.debugDescription)
        picture("9-settings")

        // From the home screen: Safari then has no way back to Settings beside the hour.
        XCUIDevice.shared.press(.home)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        safari.open(URL(string: "https://github.com/login")!)
        let password = safari.secureTextFields.firstMatch
        XCTAssert(password.waitForExistence(timeout: 30), safari.debugDescription)
        password.tap()
        sleep(2)
        picture("0-keyboard")
        let key = safari.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'passwords' OR label CONTAINS[c] 'mots de passe'")).firstMatch
        XCTAssert(key.waitForExistence(timeout: 10), safari.debugDescription)
        key.tap()
        // With the app of Apple still on, iOS asks which one.
        let ours = safari.buttons["Chjave"].firstMatch
        if ours.waitForExistence(timeout: 5) { ours.tap() }
        let offer = safari.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'github.com' AND label CONTAINS[c] 'dev'")).firstMatch
        XCTAssert(offer.waitForExistence(timeout: 20), safari.debugDescription)
        sleep(1)
        picture("6-autofill")
        offer.tap()
        enterPassphrase(in: safari)
        XCTAssert(offer.waitForNonExistence(timeout: 20), "The sheet of AutoFill stays.")
        sleep(1)
        XCTAssertNotEqual(password.value as? String, "", "Nothing was filled.")
        picture("7-filled")
    }

    /// A picture shows a code that has just begun, not the last second of one.
    private func waitForAFreshCode() {
        let age = Int(Date.now.timeIntervalSince1970) % 30
        if age > 14 { sleep(UInt32(31 - age)) }
    }

    @MainActor
    private func enterPassphrase(in host: XCUIApplication) {
        let passphrase = host.secureTextFields.matching(NSPredicate(format: "placeholderValue IN %@", ["Passphrase", "Phrase secrète", "Phrase de passe"])).firstMatch
        XCTAssert(passphrase.waitForExistence(timeout: 15), host.debugDescription)
        passphrase.tap()
        passphrase.typeText(bench.passphrase + "\n")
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
        waitForAFreshCode()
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

    /// The codes of a site are typed as it numbers them. One is copied, and is
    /// crossed out with the same touch; the box puts it back.
    @MainActor
    private func useRecoveryCode() {
        touch(row("essai-iphone"))
        touch(button("Edit", "Modifier"))
        let codes = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue IN %@", ["Paste them all, as the site shows them", "Colle-les tous, comme le site les montre"])).firstMatch
        touch(codes)
        codes.typeText("1. 1111-aaaa\n2. 2222-bbbb")
        find(element("2 CODES FOUND", "2 CODES TROUVÉS"), "The codes are not recognized.")
        picture("8-codes")
        save()
        find(element("2 of 2 left", "Encore 2 sur 2"), "The codes were not kept.")
        touch(button("Copy this code and cross it out", "Copier ce code et le rayer"))
        find(element("1 of 2 left", "Encore 1 sur 2"), "The code used is not crossed out.")
        touch(button("Reveal the recovery codes", "Afficher les codes de secours"))
        picture("9-recovery")
        touch(button("Put code 1 back", "Remettre le code 1"))
        find(element("2 of 2 left", "Encore 2 sur 2"), "The code was not put back.")
        back()
    }

    /// A site sends the setup of a code, as iOS does for the app chosen under
    /// "Set Up Codes In". The vault may be locked: the code waits.
    @MainActor
    private func receiveCode() throws {
        app.open(URL(string: "otpauth://totp/Aurore:camille?secret=JBSWY3DPEHPK3PXP&issuer=Aurore")!)
        let recognized = element("Recognized", "Reconnu", "RECOGNIZED", "RECONNU")
        let passphrase = app.secureTextFields.firstMatch
        if !recognized.waitForExistence(timeout: 8), passphrase.exists {
            passphrase.tap()
            passphrase.typeText(bench.passphrase + "\n")
        }
        XCTAssert(element("Aurore · camille").waitForExistence(timeout: 20), app.debugDescription)
        let search = app.searchFields.matching(NSPredicate(format: "value == 'Aurore'")).firstMatch
        XCTAssert(search.waitForExistence(timeout: 5), "The name of the site is not searched.")
        // Of the two entries of Aurore, the one that has no code yet.
        picture("6-received")
        // The list of the vault, behind the sheet, has the same rows: only the one in front can be touched.
        settle()
        let name = bench.language == "fr" ? "domaine" : "domain"
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex
        try XCTUnwrap(rows.first(where: \.isHittable), "\(name) is out of reach.").tap()
        XCTAssert(element("Type this code on the site to finish.", "Tape ce code sur le site pour terminer.").waitForExistence(timeout: 20), app.debugDescription)
        waitForAFreshCode()
        picture("7-added")
        touch(button("Done", "Terminé", "OK"))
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
    let hasAutoFill: Bool

    init() {
        let read = { (name: String) in ProcessInfo.processInfo.environment["BENCH_" + name] ?? "" }
        store = read("STORE")
        studio = read("STUDIO")
        passphrase = read("PASSPHRASE")
        language = read("LANGUAGE")
        hasAutoFill = !read("AUTOFILL").isEmpty
        key = Data(base64Encoded: read("KEY")).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
