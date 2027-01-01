import XCTest

/// Drives the app the way a person does, against Tools/server.py on the same Mac.
final class FlowTests: XCTestCase {
    let app = XCUIApplication(), base = "http://127.0.0.1:8099/"
    override func setUp() { continueAfterFailure = false; addUIInterruptionMonitor(withDescription: "permission") { a in for t in ["Allow", "السماح", "سماح", "Allow Paste", "OK"] where a.buttons[t].exists { a.buttons[t].tap(); return true }; return false } }

    private func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    private func allow() { let s = XCUIApplication(bundleIdentifier: "com.apple.springboard"); let b = s.alerts.buttons.element(boundBy: 1); if b.waitForExistence(timeout: 2) { b.tap() } }
    private func enter(_ u: String) {
        app.buttons["إضافة رابط"].firstMatch.tap()
        let f = app.textFields["الرابط"]; XCTAssert(f.waitForExistence(timeout: 5)); f.tap(); f.typeText(u)
        app.buttons["موافق"].tap()
    }

    func testFile() {
        app.launch(); enter(base + "big.zip")
        XCTAssert(app.staticTexts["معلومات ملف التحميل"].waitForExistence(timeout: 5)); sleep(1); shot("file-info")
        app.buttons["بدء التحميل"].tap(); allow()
        XCTAssert(app.staticTexts["اكتمل التحميل"].waitForExistence(timeout: 40)); shot("file-done")
        app.buttons["إغلاق"].tap()
        // Stop in the middle, go on, finish.
        enter(base + "slow.iso"); XCTAssert(app.buttons["بدء التحميل"].waitForExistence(timeout: 5)); app.buttons["بدء التحميل"].tap()
        XCTAssert(app.buttons["إيقاف مؤقت"].waitForExistence(timeout: 5)); sleep(2); app.buttons["إيقاف مؤقت"].tap()
        XCTAssert(app.buttons["استئناف"].firstMatch.waitForExistence(timeout: 5)); shot("paused")
        app.buttons.matching(identifier: "استئناف").allElementsBoundByIndex.last!.tap()
        XCTAssert(app.staticTexts["اكتمل التحميل"].waitForExistence(timeout: 60)); shot("resumed-done")
    }

    /// A video that arrives in pieces: yt-dlp fetches it, then the app joins it and iOS has to play it.
    func testVideo() {
        app.launch(); enter(base + "clip.m3u8")
        XCTAssert(app.buttons["فيديو داخل الصفحة"].waitForExistence(timeout: 5)); app.buttons["فيديو داخل الصفحة"].tap()
        XCTAssert(app.staticTexts["معلومات الفيديو"].waitForExistence(timeout: 5)); XCTAssert(app.staticTexts["clip"].waitForExistence(timeout: 60)); app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "أفضل جودة")).firstMatch.tap(); shot("video-info") // The window remembers the last choice.
        app.buttons["بدء التحميل"].tap(); allow()
        XCTAssert(app.staticTexts["اكتمل التحميل"].waitForExistence(timeout: 60)); shot("video-done")
        app.buttons["حفظ في الصور"].firstMatch.tap(); allow(); XCTAssert(app.staticTexts["حُفظ في تطبيق الصور."].waitForExistence(timeout: 10)); shot("photos")
        app.buttons["فتح"].firstMatch.tap(); sleep(3); shot("player")
    }

    /// What the share sheet sends.
    @available(iOS 16.4, *)
    func testShare() {
        app.launch(); app.open(URL(string: "saqr://add?text=" + (base + "clip.m3u8").addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)!)
        XCTAssert(app.buttons["فيديو داخل الصفحة"].waitForExistence(timeout: 10)); shot("shared")
    }

    func testBackgroundAndMp3() {
        app.launch(); enter(base + "clip.m3u8"); app.buttons["فيديو داخل الصفحة"].tap()
        XCTAssert(app.staticTexts["clip"].waitForExistence(timeout: 60)); app.buttons["صوت MP3"].tap(); app.buttons["بدء التحميل"].tap(); allow()
        XCTAssert(app.staticTexts["اكتمل التحميل"].waitForExistence(timeout: 60)); shot("mp3-done"); app.buttons["إغلاق"].tap()
        // Leaves the app while a file is arriving. Nothing may stop.
        enter(base + "slow.iso?again"); XCTAssert(app.buttons["بدء التحميل"].waitForExistence(timeout: 5)); app.buttons["بدء التحميل"].tap(); sleep(1)
        XCUIDevice.shared.press(.home); sleep(25); app.activate()
        XCTAssert(app.staticTexts["مكتمل"].firstMatch.waitForExistence(timeout: 4)); shot("background-done")
    }

    func testBrowser() {
        app.launch(); app.buttons["المتصفح"].tap(); XCTAssert(app.staticTexts["افتح موقعاً"].waitForExistence(timeout: 5)); shot("browser")
        let f = app.textFields["العنوان"]; f.tap(); f.typeText(base + "page.html\n")
        let l = app.webViews.links.firstMatch; XCTAssert(l.waitForExistence(timeout: 20)); l.tap()
        XCTAssert(app.staticTexts["معلومات ملف التحميل"].waitForExistence(timeout: 10)); shot("browser-file")
        app.buttons["بدء التحميل"].tap(); allow() // Needs the cookie that the page gave the browser.
        XCTAssert(app.staticTexts["اكتمل التحميل"].waitForExistence(timeout: 40))
    }
}
