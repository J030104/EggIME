import AppKit

final class AboutWindowController: NSWindowController {
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 355), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "關於蛋注音"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        guard let content = window.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        if let image = NSImage(named: NSImage.applicationIconName) {
            let icon = NSImageView(image: image)
            icon.contentTintColor = nil
            icon.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(icon)
            icon.widthAnchor.constraint(equalToConstant: 56).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 56).isActive = true
        }
        let name = NSTextField(labelWithString: "蛋注音 EggIME")
        name.font = .systemFont(ofSize: 24, weight: .semibold)
        stack.addArrangedSubview(name)
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let versionLabel = NSTextField(labelWithString: "版本 \(version)")
            versionLabel.font = .systemFont(ofSize: 12)
            versionLabel.textColor = .secondaryLabelColor
            stack.addArrangedSubview(versionLabel)
        }
        let description = NSTextField(wrappingLabelWithString: "中文與英文，自然接在一起。\n\n輸入內容在這台 Mac 處理。\n兩項自動空格預設關閉，可在偏好設定調整。")
        description.alignment = .center
        description.font = .systemFont(ofSize: 13)
        stack.addArrangedSubview(description)
        description.widthAnchor.constraint(equalToConstant: 370).isActive = true
        let credit = NSTextField(wrappingLabelWithString: "以 McBopomofo 小麥注音的開源核心為基礎。\n感謝 OpenVanilla 與各開源專案的貢獻。")
        credit.font = .systemFont(ofSize: 11)
        credit.textColor = .secondaryLabelColor
        credit.alignment = .center
        stack.addArrangedSubview(credit)
        credit.widthAnchor.constraint(equalToConstant: 370).isActive = true
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 25),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -25),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }
    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
