import CarPlay
import VaultUI

/// The CarPlay scene. Declared in Info.plist (`project.yml`): SwiftUI answers `configurationForConnecting` itself and drops
/// what `AppDelegate` says about a scene that is not its own, and CarPlay then ends the app for want of a delegate.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayController?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        controller?.stop()
        controller = CarPlayController(model: VaultApp.shared, interface: interfaceController)
        controller?.start()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        controller?.stop()
        controller = nil
    }
}
