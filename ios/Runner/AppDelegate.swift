import UIKit
import CoreLocation
import dartnative_ios

@main
@objc class AppDelegate: DartNativeAppDelegate {
  // Your app starts in lib/main.dart. Add native customizations here if
  // needed — see DartNativeAppDelegate for the overridable hooks.
}

/// Background-location keep-alive used by the DartNative Go shell's
/// "Background location" setting.
///
/// The shell requests always-location permission through
/// `dartnative_permissions`, then calls `dn_keepalive_location_start()` via
/// `dlsym`. Starting location updates (with the `location` background mode)
/// keeps the process alive so the dev server can still reach the app.
private final class DNKeepAliveLocation: NSObject, CLLocationManagerDelegate {
  static let shared = DNKeepAliveLocation()

  private let manager = CLLocationManager()
  private var started = false
  private var wanted = false

  private override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    manager.distanceFilter = 100
    manager.pausesLocationUpdatesAutomatically = false
  }

  func start() -> Bool {
    wanted = true
    if started { return true }
    manager.allowsBackgroundLocationUpdates = true
    let status = manager.authorizationStatus
    if status == .notDetermined {
      manager.requestAlwaysAuthorization()
    }
    guard status == .authorizedAlways || status == .authorizedWhenInUse else {
      // The Dart side already requested permission; if it is not granted yet,
      // the authorization callback below starts updates once it is.
      return status == .notDetermined ? true : false
    }
    manager.startUpdatingLocation()
    started = true
    return true
  }

  func stop() {
    wanted = false
    if !started { return }
    manager.stopUpdatingLocation()
    started = false
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard wanted else { return }
    let status = manager.authorizationStatus
    if status == .authorizedAlways || status == .authorizedWhenInUse {
      manager.startUpdatingLocation()
      started = true
    }
  }
}

@_cdecl("dn_keepalive_location_start")
public func dnKeepAliveLocationStart() -> Int32 {
  return DNKeepAliveLocation.shared.start() ? 1 : 0
}

@_cdecl("dn_keepalive_location_stop")
public func dnKeepAliveLocationStop() -> Int32 {
  DNKeepAliveLocation.shared.stop()
  return 1
}
