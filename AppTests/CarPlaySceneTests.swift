#if os(iOS)
import CarPlay
import Testing
import UIKit
@testable import Vault
@testable import VaultUI

/// What the system gets when the car connects. CarPlay raises an exception, and the app dies, when the scene's
/// delegate has no `templateApplicationScene(_:didConnect:)`.
@MainActor @Suite struct CarPlaySceneTests {
    /// Asked of the application's real delegate: SwiftUI's own, which stands before `AppDelegate`.
    @Test func theCarsSceneHasADelegateThatTakesTheInterface() throws {
        let application = UIApplication.shared
        let delegate = try #require(application.delegate)
        let session = try #require(Self.session(role: .carTemplateApplication))
        let options = try #require(class_createInstance(UIScene.ConnectionOptions.self, 0) as? UIScene.ConnectionOptions)
        let asked = delegate.application?(application, configurationForConnecting: session, options: options)
        #expect(asked?.sceneClass == CPTemplateApplicationScene.self)
        let type = try #require(asked?.delegateClass)
        #expect(class_respondsToSelector(type, NSSelectorFromString("templateApplicationScene:didConnectInterfaceController:")), "\(type)")
    }

    /// CarPlay raises an exception for a template it does not take (too many tabs, a row built wrong): every kind the
    /// app builds is built here, with CarPlay's own classes over a car that only notes what it is given.
    @Test func theAppsTemplatesAreBuilt() async throws {
        let car = try #require(class_createInstance(TestCar.self, 0) as? TestCar)
        _ = Unmanaged.passRetained(car)
        let controller = CarPlayController(model: VaultApp.shared, interface: car)
        controller.start()
        defer { controller.stop() }
        let bar = try #require(TestCar.stack.first as? CPTabBarTemplate)
        #expect(bar.templates.count == 3)
        #expect(bar.templates.count <= CPTabBarTemplate.maximumTabCount)
        #expect(TestCar.unwatched == 0)

        let rows = (0..<40).map { i in
            CarRow(id: "r\(i)", title: "Row \(i)", subtitle: i.isMultiple(of: 2) ? "Artist" : nil,
                   art: i.isMultiple(of: 3) ? CarArt(symbol: "shuffle") : CarArt(key: "k\(i)"),
                   progress: i.isMultiple(of: 5) ? 0.4 : nil, action: .open(.books))
        }
        let page = CarPage(title: "Page", sections: [
            CarSection(rows: Array(rows.prefix(1))),
            CarSection(title: "Shelf", style: .shelf, rows: rows, more: .recentAlbums),
            CarSection(title: "Short", style: .shelf, rows: Array(rows.prefix(1))),
            CarSection(title: "Songs", rows: rows),
        ])
        let home = try #require(controller.tabs.first)
        controller.show(page, on: home)
        #expect(home.template.sectionCount == 4)
        #expect((1...2).contains(controller.tiles.count), "one placeholder for all the rows, one for the shelf")
        controller.show(CarPage(title: "Page", message: "Empty"), on: home)
        #expect(home.template.sectionCount == 0)

        await controller.showNowPlaying()
        #expect(TestCar.stack.last === CPNowPlayingTemplate.shared)
        controller.alert("Message")
        if #available(iOS 27.0, *) {
            controller.openSearch()
            try await Task.sleep(for: .milliseconds(200))
            #expect(TestCar.stack.last is CPSearchTemplate)
        }
        #expect(TestCar.stack.count <= CarPlayController.maxDepth)
        #expect(TestCar.unwatched == 0, "a call without a completion: CarPlay raises an exception when it fails")
    }

    /// A session of the car's role: UIKit makes the real ones only for a connected car. Never released.
    private static func session(role: UISceneSession.Role) -> UISceneSession? {
        let name = "CarSessionForTests"
        let type: AnyClass
        if let known = NSClassFromString(name) { type = known } else {
            guard let made = objc_allocateClassPair(UISceneSession.self, name, 0) else { return nil }
            let answer: @convention(block) (AnyObject) -> NSString = { _ in role.rawValue as NSString }
            class_addMethod(made, #selector(getter: UISceneSession.role), imp_implementationWithBlock(answer), "@@:")
            // as UIKit makes it: what Info.plist declares for the role
            let declared = UISceneConfiguration(name: "CarPlay", sessionRole: role)
            let configuration: @convention(block) (AnyObject) -> UISceneConfiguration = { _ in declared }
            class_addMethod(made, #selector(getter: UISceneSession.configuration), imp_implementationWithBlock(configuration), "@@:")
            objc_registerClassPair(made)
            type = made
        }
        guard let session = class_createInstance(type, 0) as? UISceneSession else { return nil }
        _ = Unmanaged.passRetained(session)
        return session
    }
}

/// The car's screen without a car: UIKit gives no interface controller to make, so its stored parts live in statics.
private final class TestCar: CPInterfaceController {
    static var stack: [CPTemplate] = []
    static var unwatched = 0
    private static func finish(_ completion: ((Bool, (any Error)?) -> Void)?) {
        if let completion { completion(true, nil) } else { unwatched += 1 }
    }

    override var delegate: (any CPInterfaceControllerDelegate)? { get { nil } set {} }
    override var templates: [CPTemplate] { Self.stack }
    override var topTemplate: CPTemplate? { Self.stack.last }
    override var presentedTemplate: CPTemplate? { nil }
    override var carTraitCollection: UITraitCollection { UITraitCollection(displayScale: 2) }
    override func setRootTemplate(_ rootTemplate: CPTemplate, animated: Bool, completion: ((Bool, (any Error)?) -> Void)? = nil) {
        Self.stack = [rootTemplate]
        Self.finish(completion)
    }
    override func pushTemplate(_ templateToPush: CPTemplate, animated: Bool, completion: ((Bool, (any Error)?) -> Void)? = nil) {
        Self.stack.append(templateToPush)
        Self.finish(completion)
    }
    override func popTemplate(animated: Bool, completion: ((Bool, (any Error)?) -> Void)? = nil) {
        Self.stack.removeLast()
        Self.finish(completion)
    }
    override func popToRootTemplate(animated: Bool, completion: ((Bool, (any Error)?) -> Void)? = nil) {
        Self.stack = Array(Self.stack.prefix(1))
        Self.finish(completion)
    }
    override func presentTemplate(_ templateToPresent: CPTemplate, animated: Bool, completion: ((Bool, (any Error)?) -> Void)? = nil) {
        Self.finish(completion)
    }
}
#endif
