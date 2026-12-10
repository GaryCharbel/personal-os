import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // Launched at sign-in (--autostart): keep the window hidden and let the
  // Dart side decide whether to show it (the "start minimised" setting), as
  // on Windows and Linux. Only the launch-time ordering is suppressed.
  private let launchedAtLogin = CommandLine.arguments.contains("--autostart")
  private var launchOrderingHandled = false

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    if !launchOrderingHandled {
      launchOrderingHandled = true
      if launchedAtLogin {
        setIsVisible(false)
      }
    }
  }
}
