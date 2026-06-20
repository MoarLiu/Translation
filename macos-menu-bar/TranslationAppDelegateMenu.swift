import AppKit

extension AppDelegate {
    func configureMenu() {
        mainMenuCoordinator.configureMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        mainMenuCoordinator.menuWillOpen(menu)
    }

    func refreshStatus() {
        mainMenuCoordinator.refreshStatus()
    }

    func rebuildTranslationMenu() {
        mainMenuCoordinator.configureMenu()
    }
}
