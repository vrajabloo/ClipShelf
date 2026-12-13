import AppKit

@MainActor
private final class MenuCommand: NSMenuItem {
    var handler: (() -> Void)?
    @objc func invoke() { handler?() }
}

extension NSMenu {
    @MainActor
    func command(_ title: String, checked: Bool = false, run: @escaping () -> Void) {
        let entry = MenuCommand(title: title, action: #selector(MenuCommand.invoke), keyEquivalent: "")
        entry.handler = run
        entry.target = entry
        entry.state = checked ? .on : .off
        addItem(entry)
    }
}

@MainActor
enum SyncPairing {
    static func show(enabled: Bool, monitor: PasteboardMonitor) {
        do {
            let current = try Vault.load("sync").key.withUnsafeBytes { Data($0).base64EncodedString() }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Encrypted Sync Key"
            alert.informativeText = enabled
                ? "Keep this key private. Turn sync off before entering another Mac’s key."
                : "Enter the same key on each Mac. Save your current key first. Switching keys creates a separate history and leaves the previous files in iCloud."
            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 370, height: 26))
            field.placeholderString = "Paste the other Mac’s key"
            if !enabled { alert.accessoryView = field }
            alert.addButton(withTitle: "Done")
            alert.addButton(withTitle: "Copy Current Key")
            if !enabled { alert.addButton(withTitle: "Use Entered Key") }
            switch alert.runModal() {
            case .alertSecondButtonReturn:
                let board = NSPasteboard.general
                let entry = NSPasteboardItem()
                entry.setString(current, forType: .string)
                entry.setString("", forType: .concealed)
                entry.setString("", forType: .init("org.nspasteboard.TransientType"))
                board.clearContents()
                board.writeObjects([entry])
                monitor.noteOwnWrite(changeCount: board.changeCount)
                monitor.clearSecret(after: board.changeCount)
                return
            case .alertThirdButtonReturn where !enabled: break
            default: return
            }
            guard let data = Data(base64Encoded: field.stringValue), data.count == 32 else {
                let invalid = NSAlert()
                invalid.messageText = "Invalid Sync Key"
                invalid.informativeText = "Use Copy Current Key on the first Mac, then paste the complete key here."
                invalid.runModal()
                return
            }
            _ = try Vault.load("sync", replacing: data)
        } catch { NSAlert(error: error).runModal() }
    }
}
