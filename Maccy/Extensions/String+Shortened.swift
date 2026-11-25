extension String {
  // Inline attachment placeholders can hang CoreText's middle truncation on macOS 26.
  var safeLayoutTitle: String {
    let attachment: Unicode.Scalar = "\u{FFFC}"
    guard unicodeScalars.contains(attachment) else { return self }
    return String(String.UnicodeScalarView(unicodeScalars.filter { $0 != attachment }))
  }

  func shortened(to maxLength: Int) -> String {
    guard count > maxLength else {
      return self
    }

    return String(self[...index(startIndex, offsetBy: maxLength)])
  }
}
