import Security
import Cocoa
import FlutterMacOS
import window_manager

// FlutterView accepts the first mouse event even when its window is inactive.
// This view lets AppKit activate the window without forwarding that event.
private final class InactiveMouseBlockerView: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard window?.isKeyWindow == false else {
      return nil
    }
    return super.hitTest(point)
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    return false
  }
}

class MainFlutterWindow: NSWindow {
  private let inactiveMouseBlocker = InactiveMouseBlockerView()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.backgroundColor = NSColor.clear
    flutterViewController.backgroundColor = NSColor.clear
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    if let contentView = self.contentView {
      inactiveMouseBlocker.translatesAutoresizingMaskIntoConstraints = false
      contentView.addSubview(
        inactiveMouseBlocker,
        positioned: .above,
        relativeTo: nil
      )
      NSLayoutConstraint.activate([
        inactiveMouseBlocker.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
        inactiveMouseBlocker.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        inactiveMouseBlocker.topAnchor.constraint(equalTo: contentView.topAnchor),
        inactiveMouseBlocker.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
      ])
    }

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerNasVault(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}

// Device-local: not synchronized, exported or migrated by the app.
private func registerNasVault(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.anikumo.app/nas_vault", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
        let failure = FlutterError(code: "NAS_VAULT", message: "Credential vault unavailable", details: nil)
        guard let args = call.arguments as? [String: Any], let id = args["id"] as? String,
              id.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else {
            result(failure)
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.anikumo.app.nas-vault",
            kSecAttrAccount as String: id,
        ]
        switch call.method {
        case "read":
            var lookup = query
            lookup[kSecReturnData as String] = true
            lookup[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &item)
            if status == errSecItemNotFound { result(nil) }
            else if status == errSecSuccess, let data = item as? Data,
                    let text = String(data: data, encoding: .utf8) { result(text) }
            else { result(failure) }
        case "write":
            guard let value = args["value"] as? String else { result(failure); return }
            let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
            var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                let newItem = query.merging(attributes) { first, _ in first }
                status = SecItemAdd(newItem as CFDictionary, nil)
            }
            if status == errSecSuccess { result(nil) } else { result(failure) }
        case "delete":
            let status = SecItemDelete(query as CFDictionary)
            if status == errSecSuccess || status == errSecItemNotFound { result(nil) } else { result(failure) }
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}
