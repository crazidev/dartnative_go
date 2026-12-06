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

/// Captures the active key window as PNG bytes for agentic remote control.
///
/// Uses non-deprecated iOS APIs (`UIWindowScene` key window +
/// `UIGraphicsImageRenderer` + `drawHierarchy(in:afterScreenUpdates:)`, falling
/// back to `layer.render(in:)` if `drawHierarchy` returns false).
private enum DNScreenshotCapturer {
  static func activeKeyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
    let preferredScene =
      scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
      ?? scenes.first
    return preferredScene?.windows.first(where: { $0.isKeyWindow })
      ?? preferredScene?.windows.first
  }

  static func capturePngOnMainThread(afterScreenUpdates: Bool) -> (data: Data, width: Int32, height: Int32)? {
    guard let window = activeKeyWindow() else { return nil }
    let bounds = window.bounds
    guard bounds.width > 0, bounds.height > 0 else { return nil }

    let format = UIGraphicsImageRendererFormat.default()
    format.opaque = false
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    let image = renderer.image { ctx in
      if !window.drawHierarchy(in: bounds, afterScreenUpdates: afterScreenUpdates) {
        window.layer.render(in: ctx.cgContext)
      }
    }
    guard let pngData = image.pngData(), !pngData.isEmpty else { return nil }
    let pixelWidth = Int32((image.size.width * image.scale).rounded())
    let pixelHeight = Int32((image.size.height * image.scale).rounded())
    return (pngData, pixelWidth, pixelHeight)
  }

  static func capturePng() -> (data: Data, width: Int32, height: Int32)? {
    if Thread.isMainThread {
      return capturePngOnMainThread(afterScreenUpdates: false)
    }
    var result: (data: Data, width: Int32, height: Int32)?
    DispatchQueue.main.sync {
      result = capturePngOnMainThread(afterScreenUpdates: true)
    }
    return result
  }
}

@_cdecl("dn_capture_screenshot_png")
public func dnCaptureScreenshotPng(
  _ outBytes: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
  _ outLen: UnsafeMutablePointer<Int32>?,
  _ outWidth: UnsafeMutablePointer<Int32>?,
  _ outHeight: UnsafeMutablePointer<Int32>?
) -> Int32 {
  guard let outBytes = outBytes, let outLen = outLen else { return 0 }
  guard let captured = DNScreenshotCapturer.capturePng() else { return 0 }
  let count = captured.data.count
  guard count > 0, let rawBuf = malloc(count) else { return 0 }
  let typedBuf = rawBuf.assumingMemoryBound(to: UInt8.self)
  captured.data.copyBytes(to: typedBuf, count: count)
  outBytes.pointee = typedBuf
  outLen.pointee = Int32(count)
  outWidth?.pointee = captured.width
  outHeight?.pointee = captured.height
  return 1
}

@_cdecl("dn_capture_screenshot_free")
public func dnCaptureScreenshotFree(_ ptr: UnsafeMutablePointer<UInt8>?) {
  guard let ptr = ptr else { return }
  free(ptr)
}

