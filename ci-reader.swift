import ApplicationServices
import Foundation

// reader <pid> <file>: an accessibility client in a process of its own; writes what it saw every pass.
let pid = pid_t(CommandLine.arguments[1]) ?? 0
let file = CommandLine.arguments[2]
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)
AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
var texts: Set<String> = []
var elements = 0
var passes = 0
func walk(_ element: AXUIElement, _ depth: Int) {
    guard depth < 60, kill(pid, 0) == 0 else { return }
    elements += 1
    for name in ["AXIdentifier", "AXValue", "AXTitle", "AXDescription", "AXRole"] {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let text = value as? String {
            texts.insert(text)
        }
    }
    var children: CFTypeRef?
    AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &children)
    for child in children as? [AXUIElement] ?? [] { walk(child, depth + 1) }
}
while kill(pid, 0) == 0 {
    walk(app, 0)
    passes += 1
    let head = "passes \(passes) elements \(elements) trusted \(AXIsProcessTrusted())"
    try? ([head] + texts.sorted()).joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
    usleep(20_000)
}
