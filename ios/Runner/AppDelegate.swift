import UIKit
import AVFoundation
import CoreLocation
import ObjectiveC
import UserNotifications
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

/// Configures the iOS `AVAudioSession` for silent-audio background keep-alive.
///
/// `.ambient` is suspended by iOS as soon as the app backgrounds; `.playback`
/// with `.mixWithOthers` keeps the audio session active in the background
/// without interrupting other apps' audio.
@_cdecl("dn_keepalive_audio_session_start")
public func dnKeepAliveAudioSessionStart() -> Int32 {
  let session = AVAudioSession.sharedInstance()
  do {
    try session.setCategory(.playback, options: [.mixWithOthers])
    try session.setActive(true)
    return 1
  } catch {
    return 0
  }
}

/// Captures all visible windows of the active `UIWindowScene` as PNG bytes for
/// agentic remote control.
///
/// Flushes `CATransaction` and uses `drawHierarchy(in:afterScreenUpdates: true)`
/// in the foreground so `CARenderServer` composites iOS 26 Liquid Glass
/// (`UIGlassEffect` / `UIGlassContainerEffect`), `UIVisualEffectView`, floating
/// `UITabBar`, and presented sheets accurately. Falls back to `layer.render(in:)`
/// only if `drawHierarchy` returns false.
private enum DNScreenshotCapturer {
  static func activeScene() -> UIWindowScene? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
    return scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
      ?? scenes.first
  }

  static func visibleWindows(in scene: UIWindowScene) -> [UIWindow] {
    return scene.windows
      .filter { !$0.isHidden && $0.alpha > 0.01 && $0.bounds.width > 0 && $0.bounds.height > 0 }
      .sorted { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
  }

  static func capturePngOnMainThread() -> (data: Data, width: Int32, height: Int32)? {
    guard let scene = activeScene() else { return nil }
    let windows = visibleWindows(in: scene)
    guard let baseWindow = windows.first(where: { $0.isKeyWindow }) ?? windows.first else {
      return nil
    }
    let bounds = baseWindow.bounds
    guard bounds.width > 0, bounds.height > 0 else { return nil }

    let isBackground = UIApplication.shared.applicationState == .background
    let afterScreenUpdates = !isBackground
    if afterScreenUpdates {
      CATransaction.flush()
    }

    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    let image = renderer.image { ctx in
      for window in windows {
        let targetRect = window.frame.isEmpty ? bounds : window.frame
        if !window.drawHierarchy(in: targetRect, afterScreenUpdates: afterScreenUpdates) {
          ctx.cgContext.saveGState()
          ctx.cgContext.translateBy(x: targetRect.origin.x, y: targetRect.origin.y)
          window.layer.render(in: ctx.cgContext)
          ctx.cgContext.restoreGState()
        }
      }
    }
    guard let pngData = image.pngData(), !pngData.isEmpty else { return nil }
    let pixelWidth = Int32((image.size.width * image.scale).rounded())
    let pixelHeight = Int32((image.size.height * image.scale).rounded())
    return (pngData, pixelWidth, pixelHeight)
  }

  static func capturePng() -> (data: Data, width: Int32, height: Int32)? {
    if Thread.isMainThread {
      return capturePngOnMainThread()
    }
    var result: (data: Data, width: Int32, height: Int32)?
    DispatchQueue.main.sync {
      result = capturePngOnMainThread()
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

/// Schedules a local iOS notification with a `UNNotificationAttachment` image.
///
/// Leaves `UNUserNotificationCenter.current().delegate` untouched so
/// `dartnative_notifications`'s delegate continues handling foreground display
/// and tap payloads.
private enum DNRichNotification {
  private static let allowedExtensions: Set<String> = [
    "png", "jpg", "jpeg", "gif", "heic",
  ]

  static func sanitizeExtension(_ raw: String?) -> String {
    guard let raw = raw else { return "png" }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    return allowedExtensions.contains(trimmed) ? trimmed : "png"
  }

  static func show(
    id: String,
    title: String,
    body: String,
    imageData: Data,
    extension rawExt: String?
  ) -> Bool {
    guard !imageData.isEmpty else { return false }
    let identifier = id.isEmpty ? UUID().uuidString : id
    let ext = sanitizeExtension(rawExt)
    let fileURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("dn_notify_\(UUID().uuidString).\(ext)")

    do {
      try imageData.write(to: fileURL, options: .atomic)
    } catch {
      return false
    }

    let attachment: UNNotificationAttachment
    do {
      attachment = try UNNotificationAttachment(
        identifier: identifier,
        url: fileURL,
        options: nil
      )
    } catch {
      try? FileManager.default.removeItem(at: fileURL)
      return false
    }

    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    content.attachments = [attachment]
    content.userInfo = ["payload": "dev-server"]

    let request = UNNotificationRequest(
      identifier: identifier,
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request)
    return true
  }
}

@_cdecl("dn_show_rich_notification")
public func dnShowRichNotification(
  _ idPtr: UnsafePointer<CChar>?,
  _ titlePtr: UnsafePointer<CChar>?,
  _ bodyPtr: UnsafePointer<CChar>?,
  _ imageBytes: UnsafePointer<UInt8>?,
  _ imageLen: Int32,
  _ extPtr: UnsafePointer<CChar>?
) -> Int32 {
  guard let imageBytes = imageBytes, imageLen > 0 else { return 0 }
  // Copy all C buffers synchronously so Dart can free them immediately after
  // this FFI call returns.
  let id = idPtr.map { String(cString: $0) } ?? ""
  let title = titlePtr.map { String(cString: $0) } ?? ""
  let body = bodyPtr.map { String(cString: $0) } ?? ""
  let ext = extPtr.map { String(cString: $0) }
  let imageData = Data(bytes: imageBytes, count: Int(imageLen))
  return DNRichNotification.show(
    id: id,
    title: title,
    body: body,
    imageData: imageData,
    extension: ext
  ) ? 1 : 0
}

/// Physical shake detector modeled after Expo Go / React Native
/// (`UIEvent.EventSubtype.motionShake`).
///
/// Swizzles `UIWindow.motionEnded(_:with:)` once so shakes are caught anywhere
/// in the app (including when a text field or modal is first responder, and on
/// the iOS Simulator via Device → Shake / ⌘⌃Z) without replacing the root
/// view controller or polling CoreMotion.
private final class DNShakeDetector {
  static let shared = DNShakeDetector()

  typealias ShakeCallback = @convention(c) () -> Void

  private let lock = NSLock()
  private var callback: ShakeCallback?
  private var isSwizzled = false
  private var lastShakeTime: TimeInterval = 0
  private let cooldownSeconds: TimeInterval = 0.6

  func start(callback: ShakeCallback?) -> Bool {
    lock.lock()
    self.callback = callback
    let needsSwizzle = !isSwizzled
    isSwizzled = true
    lock.unlock()

    if needsSwizzle {
      let install = {
        UIWindow.dnInstallShakeSwizzle()
      }
      if Thread.isMainThread {
        install()
      } else {
        DispatchQueue.main.sync(execute: install)
      }
    }
    return true
  }

  func stop() {
    lock.lock()
    callback = nil
    lock.unlock()
  }

  func notifyShake() {
    let now = ProcessInfo.processInfo.systemUptime
    lock.lock()
    guard let cb = callback else {
      lock.unlock()
      return
    }
    if now - lastShakeTime < cooldownSeconds {
      lock.unlock()
      return
    }
    lastShakeTime = now
    lock.unlock()
    cb()
  }
}

private extension UIWindow {
  static func dnInstallShakeSwizzle() {
    let originalSelector = #selector(UIResponder.motionEnded(_:with:))
    let swizzledSelector = #selector(UIWindow.dn_motionEnded(_:with:))
    guard
      let originalMethod = class_getInstanceMethod(UIWindow.self, originalSelector),
      let swizzledMethod = class_getInstanceMethod(UIWindow.self, swizzledSelector)
    else {
      return
    }
    let didAdd = class_addMethod(
      UIWindow.self,
      originalSelector,
      method_getImplementation(swizzledMethod),
      method_getTypeEncoding(swizzledMethod)
    )
    if didAdd {
      class_replaceMethod(
        UIWindow.self,
        swizzledSelector,
        method_getImplementation(originalMethod),
        method_getTypeEncoding(originalMethod)
      )
    } else {
      method_exchangeImplementations(originalMethod, swizzledMethod)
    }
  }

  @objc dynamic func dn_motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
    // Dispatches via objc_msgSend to the original UIResponder.motionEnded(_:with:)
    // implementation installed under this selector during swizzling.
    dn_motionEnded(motion, with: event)
    if motion == .motionShake {
      DNShakeDetector.shared.notifyShake()
    }
  }
}

@_cdecl("dn_shake_detector_start")
public func dnShakeDetectorStart(
  _ callback: (@convention(c) () -> Void)?
) -> Int32 {
  return DNShakeDetector.shared.start(callback: callback) ? 1 : 0
}

@_cdecl("dn_shake_detector_stop")
public func dnShakeDetectorStop() -> Int32 {
  DNShakeDetector.shared.stop()
  return 1
}
