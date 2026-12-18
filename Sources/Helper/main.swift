import Foundation

/// Runs as root (registered via SMAppService). Does exactly one thing: `pmset disablesleep 0|1`.
final class Service: NSObject, NoctowlHelperProtocol {
    func setSleepDisabled(_ on: Bool, reply: @escaping (Bool) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["disablesleep", on ? "1" : "0"]
        guard (try? p.run()) != nil else { return reply(false) }
        p.waitUntilExit()
        reply(p.terminationStatus == 0)
    }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: NoctowlHelperProtocol.self)
        c.exportedObject = Service()
        // Only accept calls from code signed with the app's identifier.
        c.setCodeSigningRequirement("identifier \"vynex.noctowl.app\"")
        c.resume()
        return true
    }
}

let delegate = Delegate()
let listener = NSXPCListener(machServiceName: helperMachServiceName)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()
