import Foundation
import Observation
import Sparkle
import AppUpdates

@MainActor
@Observable
final class UpdateController: NSObject, SPUUpdaterDelegate {
    private(set) var automaticChecks = true
    @ObservationIgnored private var started = false
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var readyToInstall: (() -> Void)?
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
    )

    func start() {
        guard !started else { return }
        started = true
        do {
            try UpdatePolicy.start(controller.updater)
            automaticChecks = controller.updater.automaticallyChecksForUpdates
        } catch {
            started = false
        }
    }

    func setAutomaticChecks(_ enabled: Bool) {
        start()
        controller.updater.automaticallyChecksForUpdates = enabled
        automaticChecks = controller.updater.automaticallyChecksForUpdates
    }

    func check() {
        start()
        controller.checkForUpdates(nil)
    }

    func setWorking(_ working: Bool) {
        isWorking = working
        guard !working, let install = readyToInstall else { return }
        readyToInstall = nil
        install()
    }

    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock install: @escaping () -> Void
    ) -> Bool {
        guard isWorking else { return false }
        readyToInstall = install
        return true
    }
}
