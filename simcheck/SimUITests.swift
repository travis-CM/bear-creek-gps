import XCTest
final class SimUITests: XCTestCase {
    func shot(_ n: String) { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/simshots/\(n).png")) }
    func testLockScreen() {
        let app = XCUIApplication(); app.launchEnvironment["SIM_ACTIVITY"] = "1"; app.launch()
        sleep(8); shot("phone-ui-app")
        XCUIDevice.shared.press(.home); sleep(3); shot("phone-island-compact")
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        sb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.5); sleep(2); shot("phone-island-expanded")
        XCUIDevice.shared.press(.home); sleep(2)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); sleep(3); shot("phone-lock-off")
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")); sleep(3); shot("phone-lock-1")
        XCUIDevice.shared.press(.home); sleep(3); shot("phone-lock-2")
    }
}
