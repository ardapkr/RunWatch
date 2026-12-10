import CoreLocation
import CoreMotion
import Foundation
import Observation
import RunCore

/// GPS for outdoor runs. On the treadmill it runs at very coarse accuracy purely to keep RunWatch alive
/// with the screen locked (its fixes are ignored).
@Observable
final class LocationTracker: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored var onFix: ((CLLocation) -> Void)?
    var authorization: CLAuthorizationStatus = .notDetermined
    var accuracy: Double?
    private(set) var running = false

    override init() {
        super.init()
        authorization = manager.authorizationStatus
        manager.delegate = self
    }

    var authorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }

    func requestPermission() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    /// Foreground-only GPS warm-up for the pre-run checklist.
    func warmUp() {
        guard authorized, !running else { return }
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.startUpdatingLocation()
    }

    func coolDown() {
        guard !running else { return }
        manager.stopUpdatingLocation()
    }

    func start(mode: RunMode) {
        running = true
        manager.activityType = .fitness
        manager.desiredAccuracy = mode == .outdoor ? kCLLocationAccuracyBest : kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = kCLDistanceFilterNone
        // Without this iOS decides you're standing still (a treadmill looks exactly like that) and suspends us.
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stop() {
        running = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations {
            accuracy = l.horizontalAccuracy
            onFix?(l)
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        authorization = m.authorizationStatus
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

/// Step counter (cadence, treadmill distance) and barometer (elevation).
final class MotionTracker {
    private let pedometer = CMPedometer()
    private let altimeter = CMAltimeter()
    var onSteps: ((LogEvent) -> Void)?
    var onAltitude: ((LogEvent) -> Void)?

    static var available: Bool { CMPedometer.isStepCountingAvailable() }
    static var denied: Bool {
        let s = CMPedometer.authorizationStatus()
        return s == .denied || s == .restricted
    }

    func start(from date: Date) {
        if CMPedometer.isStepCountingAvailable() {
            pedometer.startUpdates(from: date) { [weak self] data, _ in
                guard let d = data else { return }
                let cadence = d.currentCadence.map { $0.doubleValue * 60 }
                let e = LogEvent.pedometer(steps: d.numberOfSteps.intValue, distance: d.distance?.doubleValue,
                                           cadence: cadence, at: Date())
                DispatchQueue.main.async { self?.onSteps?(e) }
            }
        }
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let d = data else { return }
                self?.onAltitude?(.altitude(d.relativeAltitude.doubleValue, at: Date()))
            }
        }
    }

    /// Asks for Motion permission up front by querying the last minute of steps.
    func requestPermission() {
        guard CMPedometer.isStepCountingAvailable() else { return }
        pedometer.queryPedometerData(from: Date().addingTimeInterval(-60), to: Date()) { _, _ in }
    }

    func stop() {
        pedometer.stopUpdates()
        altimeter.stopRelativeAltitudeUpdates()
    }
}
