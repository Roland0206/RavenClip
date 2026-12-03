import Cocoa

class About {
  private let familyCredits = NSAttributedString(
    string: "Special thank you to Tonia, Anna & Guy! ❤️",
    attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor]
  )

  private var kossCredits: NSMutableAttributedString {
    let string = NSMutableAttributedString(string: "Kudos to Sasha Koss for help! 🏂",
                                           attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    string.addAttribute(.link, value: "https://koss.nocorp.me", range: NSRange(location: 9, length: 10))
    return string
  }

  private var links: NSMutableAttributedString {
    let string = NSMutableAttributedString()
    let links = [
      ("Source", "https://github.com/Roland0206/RavenClip"),
      ("Releases", "https://github.com/Roland0206/RavenClip/releases"),
      ("MIT License", "https://github.com/Roland0206/RavenClip/blob/master/LICENSE")
    ]
    for (label, url) in links {
      if string.length > 0 { string.append(NSAttributedString(string: " · ")) }
      string.append(NSAttributedString(string: label, attributes: [.link: url]))
    }
    return string
  }

  private var credits: NSMutableAttributedString {
    let credits = NSMutableAttributedString(string: "",
                                            attributes: [NSAttributedString.Key.foregroundColor: NSColor.labelColor])
    credits.append(NSAttributedString(
      string: "Based on Maccy by Alex Rodionov",
      attributes: [.foregroundColor: NSColor.labelColor, .link: "https://maccy.app"]
    ))
    credits.append(NSAttributedString(string: "\n\n"))
    credits.append(links)
    credits.append(NSAttributedString(string: "\n\n"))
    credits.append(kossCredits)
    credits.append(NSAttributedString(string: "\n"))
    credits.append(familyCredits)
    credits.setAlignment(.center, range: NSRange(location: 0, length: credits.length))
    return credits
  }

  @objc
  func openAbout(_ sender: NSMenuItem?) {
    let releaseIdentifier = Bundle.main.object(forInfoDictionaryKey: "MaccyForkReleaseIdentifier") as? String
    NSApp.activate(ignoringOtherApps: true)
    NSApp.orderFrontStandardAboutPanel(options: [
      NSApplication.AboutPanelOptionKey.credits: credits,
      NSApplication.AboutPanelOptionKey.version: releaseIdentifier ?? "Development build"
    ])
  }
}
