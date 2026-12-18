import Foundation

let helperMachServiceName = "vynex.noctowl.helper"
let helperPlistName = "vynex.noctowl.helper.plist"

/// The only thing the root helper can be asked to do.
@objc protocol NoctowlHelperProtocol {
    func setSleepDisabled(_ on: Bool, reply: @escaping (Bool) -> Void)
}
