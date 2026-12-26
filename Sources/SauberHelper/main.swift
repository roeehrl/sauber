import Foundation
import SauberCore

// The root helper. launchd starts it when the app first talks to its Mach service, and it
// quits again once it has had nothing to do for a while.
HelperDaemon.run()
