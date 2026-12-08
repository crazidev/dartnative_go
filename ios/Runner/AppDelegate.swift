import UIKit
import AVFoundation
import CoreLocation
import CoreMotion
import UserNotifications
import dartnative_ios

@main
@objc class AppDelegate: DartNativeAppDelegate {
  // Your app starts in lib/main.dart. Add native customizations here if
  // needed — see DartNativeAppDelegate for the overridable hooks.

  override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
    super.motionEnded(motion, with: event)
    if motion == .motionShake {
      DNShakeDetector.shared.recordShake()
    }
  }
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

/// Physical shake detector modeled after Expo Go (`1.33g` threshold,
/// 3 alternating directional spikes, `600ms` cooldown).
///
/// Uses `CMMotionManager` (`userAcceleration` with gravity already removed in
/// 3D, falling back to raw `accelerometerData`) so physical shakes are caught
/// regardless of which UIKit view is first responder, and also accepts
/// `AppDelegate.motionEnded(_:with:)` for iOS Simulator `⌘⌃Z`.
///
/// Exposes a monotonic `Int32` counter (`dn_shake_detector_count`) polled by
/// Dart so there is zero Objective-C swizzling and zero `NativeCallable` usage.
private final class DNShakeDetector {
  static let shared = DNShakeDetector()

  private let lock = NSLock()
  private let motionManager = CMMotionManager()
  private lazy var motionQueue: OperationQueue = {
    let q = OperationQueue()
    q.name = "com.dartnativego.shake"
    q.maxConcurrentOperationCount = 1
    return q
  }()

  private var shakeCount: Int32 = 0
  private var lastShakeTime: TimeInterval = 0
  private var lastSampleTime: TimeInterval = 0
  private var accelerationX: Double = 0
  private var accelerationY: Double = 0
  private var accelerationZ: Double = 0
  private var numShakes: Int = 0
  private var isRunning = false

  private let requiredForceG: Double = 1.33
  private let minRecordedShakes: Int = 3
  private let cooldownSeconds: TimeInterval = 0.6
  private let windowSeconds: TimeInterval = 1.5

  func start() -> Bool {
    lock.lock()
    if isRunning {
      lock.unlock()
      return true
    }
    isRunning = true
    resetLocked()
    lock.unlock()

    if motionManager.isDeviceMotionAvailable {
      motionManager.deviceMotionUpdateInterval = 0.05
      motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] data, _ in
        guard let acc = data?.userAcceleration else { return }
        self?.processAcceleration(x: acc.x, y: acc.y, z: acc.z)
      }
      return true
    }

    if motionManager.isAccelerometerAvailable {
      motionManager.accelerometerUpdateInterval = 0.05
      motionManager.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
        guard let acc = data?.acceleration else { return }
        self?.processAcceleration(x: acc.x, y: acc.y, z: acc.z + 1.0)
      }
      return true
    }

    return true
  }

  func stop() {
    lock.lock()
    let wasRunning = isRunning
    isRunning = false
    resetLocked()
    lock.unlock()

    if wasRunning {
      if motionManager.isDeviceMotionActive {
        motionManager.stopDeviceMotionUpdates()
      }
      if motionManager.isAccelerometerActive {
        motionManager.stopAccelerometerUpdates()
      }
    }
  }

  func recordShake() {
    let now = ProcessInfo.processInfo.systemUptime
    lock.lock()
    defer { lock.unlock() }
    if now - lastShakeTime < cooldownSeconds {
      return
    }
    lastShakeTime = now
    resetLocked()
    shakeCount &+= 1
  }

  func count() -> Int32 {
    lock.lock()
    defer { lock.unlock() }
    return shakeCount
  }

  private func processAcceleration(x: Double, y: Double, z: Double) {
    let now = ProcessInfo.processInfo.systemUptime
    lock.lock()
    defer { lock.unlock() }

    if !isRunning { return }
    if now - lastShakeTime < cooldownSeconds {
      return
    }
    if numShakes > 0 && lastSampleTime > 0 && (now - lastSampleTime) > windowSeconds {
      resetLocked()
    }

    if abs(x) > requiredForceG && x * accelerationX <= 0 {
      numShakes += 1
      accelerationX = x
      lastSampleTime = now
    } else if abs(y) > requiredForceG && y * accelerationY <= 0 {
      numShakes += 1
      accelerationY = y
      lastSampleTime = now
    } else if abs(z) > requiredForceG && z * accelerationZ <= 0 {
      numShakes += 1
      accelerationZ = z
      lastSampleTime = now
    }

    if numShakes >= minRecordedShakes {
      resetLocked()
      lastShakeTime = now
      shakeCount &+= 1
    }
  }

  private func resetLocked() {
    numShakes = 0
    accelerationX = 0
    accelerationY = 0
    accelerationZ = 0
    lastSampleTime = 0
  }
}

@_cdecl("dn_shake_detector_start")
public func dnShakeDetectorStart() -> Int32 {
  return DNShakeDetector.shared.start() ? 1 : 0
}

@_cdecl("dn_shake_detector_stop")
public func dnShakeDetectorStop() -> Int32 {
  DNShakeDetector.shared.stop()
  return 1
}

@_cdecl("dn_shake_detector_count")
public func dnShakeDetectorCount() -> Int32 {
  return DNShakeDetector.shared.count()
}
