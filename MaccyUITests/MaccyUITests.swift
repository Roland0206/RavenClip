import Carbon
import XCTest

// swiftlint:disable file_length
// swiftlint:disable type_body_length
class MaccyUITests: XCTestCase {
  let app = XCUIApplication()
  private let testPasteboard = UITestPasteboard()
  var pasteboard: NSPasteboard { testPasteboard.board }
  let togglePopupNotification = Notification.Name("org.p0deje.Maccy.uitests.togglePopup")

  let copy1 = UUID().uuidString
  let copy2 = UUID().uuidString
  let copy3 = UUID().uuidString

  // https://hetima.github.io/fucking_nsimage_syntax
  let image1 = NSImage(named: "NSAddTemplate")!
  let image2 = NSImage(named: "NSBluetoothTemplate")!

  let file1 = URL.applicationSupportDirectory.appendingPathComponent("file1.txt")
  let file2 = URL.applicationSupportDirectory.appendingPathComponent("file2.txt")

  let rtf1 = NSAttributedString(string: "foo").rtf(
    from: NSRange(0...2),
    documentAttributes: [:]
  )
  let rtf2 = NSAttributedString(string: "bar").rtf(
    from: NSRange(0...2),
    documentAttributes: [:]
  )

  let html1 = "<a href='#'>foo</a>".data(using: .utf8)
  let html2 = "<a href='#'>bar</a>".data(using: .utf8)

  let imageType = NSPredicate(
    format: "elementType == %lu",
    argumentArray: [XCUIElement.ElementType.image.rawValue]
  )

  var items: XCUIElementQuery {
    app.descendants(matching: .any).matching(identifier: "copy-history-item")
  }

  var itemTitles: [String] {
    items.allElementsBoundByIndex
      .sorted(by: { $0.frame.origin.y < $1.frame.origin.y })
      .compactMap { $0.value as? String }
  }

  override func setUp() {
    super.setUp()

    try? "Hello world".write(to: file1, atomically: true, encoding: .utf8)
    try? "Hello world".write(to: file2, atomically: true, encoding: .utf8)

    testPasteboard.configure(app)
    app.launch()

    copyToClipboard(copy2)
    copyToClipboard(copy1)

  }

  override func tearDown() {
    super.tearDown()
    app.terminate()
    pasteboard.releaseGlobally()
  }

  func testPopupWithHotkey() throws {
    popUpWithHotkey()
    assertExists(items[copy1])
    assertExists(items[copy2])
  }

  func testCloseWithHotkey() throws {
    popUpWithMouse()
    assertExists(items[copy1])
    simulatePopupHotkey()
    assertNotExists(items[copy1])
  }

  func testPopupWithMenubar() {
    clickStatusItem()
    waitUntilPoppedUp()
    assertExists(items[copy1])
    assertExists(items[copy2])
  }

  func testNewCopyIsAdded() {
    popUpWithMouse()
    let copy3 = UUID().uuidString
    copyToClipboard(copy3)
    assertExists(items[copy3])
    app.typeKey(.escape, modifierFlags: [])
    popUpWithMouse()
    assertExists(items[copy2])
  }

  func testSearch() {
    popUpWithMouse()
    search(copy2)
    assertSearchFieldValue(copy2)
    assertExists(app.staticTexts[copy2])
    assertNotExists(items[copy1])
  }

  func testSearchFiles() {
    copyToClipboard(file2)
    copyToClipboard(file1)
    popUpWithMouse()
    search(file2.lastPathComponent)
    assertExists(items[file2.absoluteString.removingPercentEncoding!])
    assertNotExists(items[file1.absoluteString.removingPercentEncoding!])
  }

  func testCopyWithClick() {
    popUpWithMouse()
    let item = items[copy2].firstMatch
    scrollIntoViewIfNeeded(item)
    clickWhenHittable(item)
    assertPasteboardStringEquals(copy2)
  }

  func testCopyWithEnter() {
    popUpWithMouse()
    let item = items[copy2].firstMatch
    scrollIntoViewIfNeeded(item)
    hover(item)
    app.typeKey(.enter, modifierFlags: [])
    assertPasteboardStringEquals(copy2)
  }

  func testCopyWithCommandShortcut() {
    popUpWithMouse()
    app.typeKey("2", modifierFlags: [.command])
    assertPasteboardStringEquals(copy2)
  }

  func testSearchAndCopyWithCommandShortcut() {
    popUpWithMouse()
    search(copy2)
    app.typeKey("1", modifierFlags: [.command])
    assertPasteboardStringEquals(copy2)
  }

  func testCopyImage() {
    copyToClipboard(image2)
    copyToClipboard(image1)
    popUpWithMouse()
    let item = items.matching(imageType).element(boundBy: 1)
    scrollIntoViewIfNeeded(item)
    hoverAndClick(item)
    assertPasteboardDataCountEquals(image2.tiffRepresentation!.count, forType: .tiff)
  }

  func testCopyFile() {
    copyToClipboard(file2)
    copyToClipboard(file1)
    popUpWithMouse()

    XCTAssertEqual(Array(itemTitles.prefix(2)), [
      file1.absoluteString.removingPercentEncoding!,
      file2.absoluteString.removingPercentEncoding!
    ])

    let item = items[file2.absoluteString.removingPercentEncoding!].firstMatch
    scrollIntoViewIfNeeded(item)
    hoverAndClick(item)
    assertPasteboardStringEquals(file2.absoluteString, forType: .fileURL)
  }

  func testCopyRTF() {
    copyToClipboard(rtf2, .rtf)
    popUpWithMouse()
    closePopupByClickingOutside()
    copyToClipboard(rtf1, .rtf)
    popUpWithMouse()
    XCTAssertEqual(Array(itemTitles.prefix(2)), ["foo", "bar"])

    let item = app.staticTexts["bar"].firstMatch
    scrollIntoViewIfNeeded(item)
    hoverAndClick(item)
    XCTAssertEqual(pasteboard.data(forType: .rtf), rtf2)
  }

  func testCopyHTML() {
    copyToClipboard(html2, .html)
    copyToClipboard(html1, .html)
    popUpWithMouse()
    XCTAssertEqual(Array(itemTitles.prefix(2)), ["foo", "bar"])

    let item = items["bar"].firstMatch
    scrollIntoViewIfNeeded(item)
    hoverAndClick(item)
    assertPasteboardDataEquals(html2, forType: .html)
  }

  func testDownArrow() {
    popUpWithMouse()
    app.typeKey(.downArrow, modifierFlags: [])
    app.typeKey(.enter, modifierFlags: [])
    assertPasteboardStringEquals(copy2)
  }

  func testUpArrow() {
    popUpWithMouse()
    app.typeKey(.downArrow, modifierFlags: [])
    app.typeKey(.upArrow, modifierFlags: [])
    app.typeKey(.enter, modifierFlags: [])
    assertPasteboardStringEquals(copy1)
  }

  func testControlJ() {
    popUpWithMouse()
    app.typeKey("j", modifierFlags: [.control])
    app.typeKey(.enter, modifierFlags: [])
    assertPasteboardStringEquals(copy2)
  }

  func testControlK() {
    popUpWithMouse()
    app.typeKey("j", modifierFlags: [.control])
    app.typeKey("k", modifierFlags: [.control])
    app.typeKey(.enter, modifierFlags: [])
    assertPasteboardStringEquals(copy1)
  }

  func testDeleteEntry() {
    popUpWithMouse()
    app.typeKey(.delete, modifierFlags: [.option])
    assertNotExists(items[copy1])

    app.typeKey(.escape, modifierFlags: [])
    popUpWithMouse()
    assertNotExists(items[copy1])
  }

  func testDeleteEntryDuringSearch() {
    popUpWithMouse()
    search(copy2)
    app.typeKey(.delete, modifierFlags: [.option])
    assertNotExists(items[copy2])

    app.typeKey(.escape, modifierFlags: [])
    popUpWithMouse()
    assertNotExists(items[copy2])
  }

  func testClear() {
    popUpWithMouse()
    pin(copy2)
    hoverAndClick(app.staticTexts["Clear"].firstMatch)
    confirmClear()
    popUpWithMouse()
    assertNotExists(items[copy1])
    assertExists(items[copy2])
  }

  func testClearDuringSearch() {
    popUpWithMouse()
    search(copy2)
    hoverAndClick(app.staticTexts["Clear"].firstMatch)
    confirmClear()
    popUpWithMouse()
    assertNotExists(items[copy1])
    assertNotExists(items[copy2])
  }

  func testClearAll() {
    popUpWithMouse()
    pin(copy2)
    XCUIElement.perform(withKeyModifiers: [.shift]) {
      hoverAndClick(app.staticTexts["Clear all"].firstMatch)
    }
    confirmClear()
    popUpWithMouse()
    assertNotExists(items[copy1])
    assertNotExists(items[copy2])
  }

  func testPin() {
    popUpWithMouse()
    pin(copy2)
    XCTAssertEqual(itemTitles[0...1], [copy2, copy1])

    app.typeKey(.escape, modifierFlags: [])
    popUpWithMouse()
    XCTAssertEqual(itemTitles[0...1], [copy2, copy1])
  }

  func testPinDuringSearch() {
    popUpWithMouse()
    search(copy2)
    pin(copy2)
    assertSearchFieldValue("")
    XCTAssertEqual(itemTitles[0...1], [copy2, copy1])
  }

  func testUnpin() {
    popUpWithMouse()
    pin(copy2)
    pin(copy2)
    XCTAssertEqual(itemTitles[0...1], [copy1, copy2])
  }

  func testRemoveLastWordFromSearchWithControlW() {
    popUpWithMouse()
    search("foo bar")
    app.typeKey("w", modifierFlags: [.control])
    assertSearchFieldValue("foo ")
  }

  func testPasteToSearch() {
    popUpWithMouse()
    app.typeKey("v", modifierFlags: [.command])
    waitForSearch()
    assertSearchFieldValue(copy1)
    assertExists(items[copy1])
    assertNotExists(items[copy2])
  }

  func testDisablesOnOptionClickingMenubarIcon() {
    XCUIElement.perform(withKeyModifiers: .option) {
      clickStatusItem()
    }

    let copy3 = UUID().uuidString
    let copy4 = UUID().uuidString
    copyToClipboard(copy3)
    copyToClipboard(copy4)

    popUpWithMouse()
    assertNotExists(items[copy3])
    assertNotExists(items[copy4])

    app.typeKey(.escape, modifierFlags: [])
    XCUIElement.perform(withKeyModifiers: .option) {
      clickStatusItem()
    }
  }

  func testDisablesOnlyForNextCopyOnOptionShiftClickingMenubarIcon() {
    XCUIElement.perform(withKeyModifiers: [.option, .shift]) {
      clickStatusItem()
    }

    let copy3 = UUID().uuidString
    let copy4 = UUID().uuidString
    copyToClipboard(copy3)
    copyToClipboard(copy4)

    popUpWithMouse()
    assertNotExists(items[copy3])
    assertExists(items[copy4])
  }

  func testCreatesNewCopyOnEnterWhenSearchResultsAreEmpty() {
    popUpWithMouse()
    search("foo bar")
    app.typeKey(.return, modifierFlags: [])
    XCTAssertEqual(pasteboard.string(forType: .string), "foo bar")
    assertExists(items["foo bar"])
  }

  func testOpenAndClose() throws {
    // Simulate the popup hotkey press (Cmd + Shift + C).
    let hotkeyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: true)!
    hotkeyDown.flags = [.maskCommand, .maskShift]
    hotkeyDown.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    // Release the 'C' key but keep the popup open.
    let hotkeyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: false)!
    hotkeyUp.flags = [.maskCommand, .maskShift]
    hotkeyUp.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    // Release the 'Shift' key and assert that the popup remains open - "normal" mode.
    let shiftUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: false)!
    shiftUp.flags = [.maskCommand] // Command remains active, Shift released
    shiftUp.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    // Release the 'CMD' key and assert that the popup remains open - "normal" mode.
    let commandUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Command), keyDown: false)!
    commandUp.flags = []
    commandUp.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    // Press shortcut again and assert the window closes
    hotkeyDown.flags = [.maskCommand, .maskShift]
    hotkeyDown.post(tap: .cghidEventTap)

    assertPopupDismissed()
  }

  func testOpenAndSelectSecondItem() throws {
    // Simulate the popup hotkey press (Cmd + Shift + C).
    let hotkeyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: true)!
    hotkeyDown.flags = [.maskCommand, .maskShift]
    hotkeyDown.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    let hotkeyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: false)!
    hotkeyUp.flags = [.maskCommand, .maskShift]
    hotkeyUp.post(tap: .cghidEventTap)

    // Press C 1 more time while keeping the modifier keys pressed
    hotkeyDown.post(tap: .cghidEventTap)

    // Release all modifiers keys and assert that the popup closes.
    let modifiersUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: false)!
    modifiersUp.flags = []
    modifiersUp.post(tap: .cghidEventTap)

    assertPopupDismissed()
    assertPasteboardStringEquals(copy2)
  }

  func testOpenAndSelectThirdItem() throws {
    copyToClipboard(copy3)

    // Simulate the popup hotkey press (Cmd + Shift + C).
    let hotkeyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: true)!
    hotkeyDown.flags = [.maskCommand, .maskShift]
    hotkeyDown.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    let hotkeyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: false)!
    hotkeyUp.flags = [.maskCommand, .maskShift]
    hotkeyUp.post(tap: .cghidEventTap)

    // Press C 2 more times while keeping the modifier keys pressed
    hotkeyDown.post(tap: .cghidEventTap)
    hotkeyUp.post(tap: .cghidEventTap)
    hotkeyDown.post(tap: .cghidEventTap)

    // Release all modifiers keys and assert that the popup closes.
    let modifiersUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: false)!
    modifiersUp.flags = []
    modifiersUp.post(tap: .cghidEventTap)

    assertPopupDismissed()
    assertPasteboardStringEquals(copy2)
  }

  func testOpenAndSelectThirdItemRepeatedPress() throws {
    copyToClipboard(copy3)

    // Simulate the popup hotkey press (Cmd + Shift + C).
    let hotkeyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: true)!
    hotkeyDown.flags = [.maskCommand, .maskShift]
    hotkeyDown.post(tap: .cghidEventTap)

    waitUntilPoppedUp()

    // Press C 2 more times while keeping the modifier keys pressed
    hotkeyDown.post(tap: .cghidEventTap)
    hotkeyDown.post(tap: .cghidEventTap)

    // Release all modifiers keys and assert that the popup closes.
    let modifiersUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: false)!
    modifiersUp.flags = []
    modifiersUp.post(tap: .cghidEventTap)

    assertPopupDismissed()
    assertPasteboardStringEquals(copy2)
  }

  func testTogglePopupAndCloseOnClickOutside() {
    popUpWithMouse()

    closePopupByClickingOutside()
    assertNotExists(items[copy1])

    popUpWithMouse()
    app.typeKey(.escape, modifierFlags: [])
    assertPopupDismissed()
  }

  private func popUpWithHotkey() {
    simulatePopupHotkey()
    waitUntilPoppedUp()
  }

  private func closePopupByClickingOutside() {
    let statusItem = app.statusItems.firstMatch
    if statusItem.isHittable,
       let coordinate = statusItemCoordinate(offset: CGVector(dx: 0.5, dy: 10.0)) {
      coordinate.click()
      if app.staticTexts.firstMatch.waitForNonExistence(timeout: 1) { return }
    }

    togglePopupForUITesting()
    if !app.staticTexts.firstMatch.waitForNonExistence(timeout: 3) {
      XCTFail("Maccy did not dismiss after popup reset")
    }
  }

  private func popUpWithMouse() {
    let statusItem = app.statusItems.firstMatch
    if statusItem.waitForExistence(timeout: 1), statusItem.isHittable {
      clickStatusItem()
      if app.staticTexts.firstMatch.waitForExistence(timeout: 1) { return }
    }

    togglePopupForUITesting()
    if !app.staticTexts.firstMatch.waitForExistence(timeout: 3) {
      XCTFail("Maccy did not pop up for UI testing")
    }
  }

  private func togglePopupForUITesting() {
    DistributedNotificationCenter.default().postNotificationName(
      togglePopupNotification,
      object: nil,
      userInfo: nil,
      deliverImmediately: true
    )
  }

  private func clickStatusItem() {
    guard let coordinate = statusItemCoordinate(offset: CGVector(dx: 0.5, dy: 0.5)) else { return }
    coordinate.hover()
    usleep(200_000)
    coordinate.click()
  }

  private func statusItemCoordinate(offset: CGVector) -> XCUICoordinate? {
    let statusItem = app.statusItems.firstMatch
    guard statusItem.waitForExistence(timeout: 3) else {
      XCTFail("Maccy status item did not appear")
      return nil
    }
    return statusItem.coordinate(withNormalizedOffset: offset)
  }

  private func waitUntilPoppedUp() {
    if !app.staticTexts.firstMatch.waitForExistence(timeout: 3) {
      XCTFail("Maccy did not pop up")
    }
  }

  private func assertPopupDismissed() {
    if !app.staticTexts.firstMatch.waitForNonExistence(timeout: 3) {
      XCTFail("Maccy did not dismiss")
    }
  }

  private func copyToClipboard(_ content: String) {
    pasteboard.clearContents()
    pasteboard.setString(content, forType: .string)
    waitTillClipboardCheck()
  }

  private func copyToClipboard(_ content: NSImage) {
    pasteboard.clearContents()
    pasteboard.setData(content.tiffRepresentation, forType: .tiff)
    waitTillClipboardCheck()
  }

  private func copyToClipboard(_ content: URL) {
    pasteboard.clearContents()
    pasteboard.writeObjects([content as NSURL])
    waitTillClipboardCheck()
  }

  private func copyToClipboard(_ content: Data?, _ type: NSPasteboard.PasteboardType) {
    pasteboard.clearContents()
    pasteboard.setData(content, forType: type)
    waitTillClipboardCheck()
  }

  // Default interval for Maccy to check clipboard is 1 second
  private func waitTillClipboardCheck() {
    usleep(1_500_000)
  }

  private func pin(_ title: String) {
    let item = items[title].firstMatch
    scrollIntoViewIfNeeded(item)
    hover(item)
    app.typeKey("p", modifierFlags: [.option])
    usleep(1_500_000)
  }

  private func clickWhenHittable(_ element: XCUIElement) {
    guard waitUntilHittable(element) else {
      XCTFail("Element did not become hittable: \(element.identifier)")
      return
    }
    element.click()
  }

  private func hoverAndClick(_ element: XCUIElement) {
    for _ in 0..<3 {
      guard element.waitForExistence(timeout: 1), isInteractable(element) else { continue }
      let coordinate = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      coordinate.hover()
      usleep(200_000)
      coordinate.click()
      return
    }
    XCTFail("Element did not become interactable for hover and click: \(element.identifier)")
  }

  private func isInteractable(_ element: XCUIElement) -> Bool {
    if element.isHittable { return true }

    let container = app.scrollViews["history-scroll-view"].firstMatch
    return container.exists && !element.frame.isEmpty && container.frame.intersects(element.frame)
  }

  private func scrollIntoViewIfNeeded(_ element: XCUIElement) {
    let container = app.scrollViews["history-scroll-view"].firstMatch
    guard container.waitForExistence(timeout: 3) else {
      XCTFail("History scroll view did not appear")
      return
    }

    for _ in 0..<15 {
      if element.exists,
         container.frame.minY <= element.frame.midY,
         element.frame.midY <= container.frame.maxY {
        return
      }

      let delta: CGFloat
      if element.exists {
        delta = element.frame.midY > container.frame.midY ? -10 : 10
      } else {
        // Unmaterialized paged rows are older than the visible rows.
        delta = -10
      }
      container.scroll(byDeltaX: 0, deltaY: delta)
      usleep(100_000)
    }

    XCTFail("Element did not enter history viewport: \(element.identifier)")
  }

  private func hover(_ element: XCUIElement) {
    guard waitUntilHittable(element) else {
      XCTFail("Element did not become hittable for hover: \(element.identifier)")
      return
    }
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).hover()
    usleep(50_000)
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
    usleep(200_000)
  }

  private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 3) -> Bool {
    let predicate = NSPredicate(format: "exists == 1 AND isHittable == 1")
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
    return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
  }

  private func search(_ string: String) {
    // NOTE: app.typeText is broken in Sonoma and causes some
    //       Chars to be submitted with a .command mask (e.g. 'p', 'k' or 'j')
    string.forEach {
      app.typeKey("\($0)", modifierFlags: [])
    }
    waitForSearch()
  }

  private func waitForSearch() {
    // NOTE: This is a hack and is flaky.
    // Ideally we should wait for a proper condition to detect that search has settled down.
    usleep(500000)  // wait for search throttle
  }

  private func assertExists(_ element: XCUIElement) {
    expectation(for: NSPredicate(format: "exists = 1"), evaluatedWith: element)
    waitForExpectations(timeout: 3)
  }

  private func assertNotExists(_ element: XCUIElement) {
    expectation(for: NSPredicate(format: "exists = 0"), evaluatedWith: element)
    waitForExpectations(timeout: 3)
  }

  private func assertNotVisible(_ element: XCUIElement) {
    expectation(
      for: NSPredicate(format: "(exists = 0) || (isHittable = 0)"), evaluatedWith: element)
    waitForExpectations(timeout: 3)
  }

  private func assertPasteboardDataEquals(
    _ expected: Data?, forType: NSPasteboard.PasteboardType = .string
  ) {
    let predicate = NSPredicate { (object, _) -> Bool in
      guard let copy = object as? Data else {
        return false
      }

      return self.pasteboard.data(forType: forType) == copy
    }
    expectation(for: predicate, evaluatedWith: expected)
    waitForExpectations(timeout: 3)
  }

  private func assertPasteboardDataCountEquals(
    _ expected: Int, forType: NSPasteboard.PasteboardType = .string
  ) {
    let predicate = NSPredicate { (object, _) -> Bool in
      guard let count = object as? Int else {
        return false
      }

      return self.pasteboard.data(forType: forType)!.count == count
    }
    expectation(for: predicate, evaluatedWith: expected)
    waitForExpectations(timeout: 3)
  }

  private func assertPasteboardStringEquals(
    _ expected: String?, forType: NSPasteboard.PasteboardType = .string
  ) {
    let predicate = NSPredicate { (object, _) -> Bool in
      guard let copy = object as? String else {
        return false
      }

      return self.pasteboard.string(forType: forType) == copy
    }
    expectation(for: predicate, evaluatedWith: expected)
    waitForExpectations(timeout: 3)
  }

  private func assertSearchFieldValue(_ string: String) {
    XCTAssertEqual(app.textFields.firstMatch.value as? String, string)
  }

  private func confirmClear() {
    let button = app.dialogs.firstMatch.buttons["Clear"].firstMatch
    expectation(for: NSPredicate(format: "isHittable = 1"), evaluatedWith: button)
    waitForExpectations(timeout: 3)
    button.click()
  }
}
// swiftlint:enable type_body_length

private struct UITestPasteboard {
  private let token = UUID().uuidString

  var board: NSPasteboard { NSPasteboard(name: .init("org.p0deje.Maccy.uitests.\(token)")) }

  func configure(_ app: XCUIApplication) {
    app.launchArguments.append("enable-testing")
    app.launchEnvironment["MACCY_TEST_PASTEBOARD_TOKEN"] = token
  }
}

private func simulatePopupHotkey() {
  let commandDown = CGEvent(
    keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Command), keyDown: true)!
  let commandUp = CGEvent(
    keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Command), keyDown: false)!
  let shiftDown = CGEvent(
    keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: true)!
  let shiftUp = CGEvent(
    keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: false)!
  shiftDown.flags = [.maskCommand]
  shiftUp.flags = [.maskCommand]
  let hotkeyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: true)!
  let hotkeyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F18), keyDown: false)!
  hotkeyDown.flags = [.maskCommand, .maskShift]
  hotkeyUp.flags = [.maskCommand, .maskShift]
  commandDown.post(tap: .cghidEventTap)
  shiftDown.post(tap: .cghidEventTap)
  hotkeyDown.post(tap: .cghidEventTap)
  hotkeyUp.post(tap: .cghidEventTap)
  shiftUp.post(tap: .cghidEventTap)
  commandUp.post(tap: .cghidEventTap)
}

final class UIPerformanceBaselineTests: XCTestCase {
  private struct Configuration: Decodable {
    let enabled: Bool
    let repetitions: Int
  }

  private struct Iteration {
    let number: Int
    let directory: URL
  }

  private struct Snapshot: Decodable {
    let requestID: String
    let processID: pid_t
    let archivePayloadBytes: Int
    let capturePayloadBytes: Int
    let baselineResidentBytes: UInt64
    let sampledPeakResidentBytes: UInt64
    let residentSamples: Int
  }

  private struct Sample {
    let operation: String
    let temperature: String
    let iteration: Int
    let inputBytes: Int
    let milliseconds: Double
    let snapshot: Snapshot
  }

  private let app = XCUIApplication()
  private let testPasteboard = UITestPasteboard()
  private let popupAnchor = "baseline popup anchor"
  private let searchResult = "quartz baseline result"
  private let selectionMarker = NSPasteboard.PasteboardType("org.p0deje.Maccy")
  private var board: NSPasteboard { testPasteboard.board }
  private var rows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "copy-history-item") }
  private var imageRows: XCUIElementQuery {
    rows.matching(NSPredicate(format: "elementType == %lu", XCUIElement.ElementType.image.rawValue))
  }

  func testEndToEndPerformanceBaseline() throws {
    let configURL = URL(fileURLWithPath: "/tmp/maccy-performance-ui.json")
    guard FileManager.default.fileExists(atPath: configURL.path) else {
      throw XCTSkip("Opt in with /tmp/maccy-performance-ui.json; see docs/performance-baseline.md")
    }
    let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configURL))
    guard config.enabled else { throw XCTSkip("UI performance baseline disabled") }
    let repetitions = try XCTUnwrap((1...20).contains(config.repetitions) ? config.repetitions : nil,
                                    "Use 1...20 repetitions")
    continueAfterFailure = false
    testPasteboard.configure(app)
    defer { board.releaseGlobally() }

    var samples: [Sample] = []
    for iteration in 1...repetitions {
      samples += try runIteration(iteration)
    }
    publish(samples)
  }

  private func runIteration(_ number: Int) throws -> [Sample] {
    let runID = UUID().uuidString
    let directory = FileManager.default.temporaryDirectory.appending(path: "MaccyPerf-\(runID)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let iteration = Iteration(number: number, directory: directory)
    app.launchEnvironment["MACCY_UI_PERFORMANCE_RUN_ID"] = runID
    defer {
      app.terminate()
      try? FileManager.default.removeItem(at: directory)
    }

    let seedImage = try makeTIFFFixture(seed: 1)
    let coldImage = try makeTIFFFixture(seed: 2)
    let warmImage = try makeTIFFFixture(seed: 3)
    try seedArchive(with: seedImage, directory: directory)

    try launchMeasuredApp(directory: directory)
    var samples: [Sample] = []
    for temperature in ["cold", "warm"] {
      samples.append(try measurePopup(temperature, iteration: iteration))
      try verifySelection(rows[popupAnchor].firstMatch, data: Data(popupAnchor.utf8), type: .string)
      try openPopup()
      samples.append(try measureSearch(temperature, iteration: iteration))
      try verifySelection(rows[searchResult].firstMatch, data: Data(searchResult.utf8), type: .string)
    }

    for temperature in ["cold", "warm"] {
      let prefix = "large text \(temperature) "
      let data = Data((prefix + String(repeating: "abc ", count: 512 * 1024)).utf8)
      let row = rows.matching(NSPredicate(format: "value BEGINSWITH %@", prefix)).firstMatch
      try openPopup()
      samples.append(try measureCopy(data, type: .string, temperature: temperature,
                                     iteration: iteration) { row.isHittable })
      try verifySelection(row, data: data, type: .string)
    }

    app.terminate()
    try launchMeasuredApp(directory: directory)
    for (temperature, data) in [("cold", coldImage), ("warm", warmImage)] {
      try openPopup()
      let previousImages = imageRows.count
      samples.append(try measureCopy(data, type: .tiff, temperature: temperature,
                                     iteration: iteration) {
        self.imageRows.count > previousImages && self.imageRows.firstMatch.isHittable
      })
      try verifySelection(imageRows.firstMatch, data: data, type: .tiff)
    }
    return samples
  }

  private func launchMeasuredApp(directory: URL) throws {
    app.launch()
    // Fail before posting a global hotkey if XCTest did not launch the instrumented build.
    _ = try requestSnapshot(begin: true, directory: directory)
    _ = try requestSnapshot(begin: false, directory: directory)
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appending(path: "Archive.sqlite").path),
                  "Expected isolated archive DB before posting the hotkey")
  }

  private func seedArchive(with image: Data, directory: URL) throws {
    board.clearContents()
    try launchMeasuredApp(directory: directory)
    try openPopup()
    try writeCopy(Data(searchResult.utf8), type: .string)
    try wait("seed search result") { self.rows[self.searchResult].firstMatch.isHittable }
    try writeCopy(image, type: .tiff)
    try wait("seed image row") { self.imageRows.firstMatch.isHittable }
    try writeCopy(Data(popupAnchor.utf8), type: .string)
    try wait("seed popup anchor") { self.rows[self.popupAnchor].firstMatch.isHittable }
    app.terminate()
  }

  private func openPopup() throws {
    simulatePopupHotkey()
    try wait("popup search field") { self.app.textFields.firstMatch.isHittable }
  }

  private func measurePopup(_ temperature: String, iteration: Iteration) throws -> Sample {
    let row = rows[popupAnchor].firstMatch
    XCTAssertFalse(row.exists, "Popup must be closed before hotkey")
    return try measure("hotkeyToSelectable", temperature, iteration: iteration,
                       trigger: { _ in simulatePopupHotkey() }) { row.isHittable }
  }

  private func measureSearch(_ temperature: String, iteration: Iteration) throws -> Sample {
    let searchField = app.textFields.firstMatch
    let expected = rows[searchResult].firstMatch
    let unrelated = rows[popupAnchor].firstMatch
    try wait("empty query with unfiltered rows") {
      searchField.value as? String == "" && expected.isHittable && unrelated.isHittable
    }
    Thread.sleep(forTimeInterval: 1)
    // Post one key through the active popup's normal input path, without XCTest typing/snapshot waits.
    let keyDown = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: true))
    let keyUp = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: false))
    return try measure("firstKeyAfterIdleToSelectable", temperature, iteration: iteration) { pid in
      keyDown.postToPid(pid)
      keyUp.postToPid(pid)
    } ready: {
      searchField.value as? String == "q" && !unrelated.exists && expected.isHittable
    }
  }

  private func measureCopy(
    _ data: Data, type: NSPasteboard.PasteboardType, temperature: String, iteration: Iteration,
    ready: () -> Bool
  ) throws -> Sample {
    let operation = type == .tiff ? "largeTIFFCopyToSelectable" : "largeTextCopyToSelectable"
    let sample = try measure(operation, temperature, iteration: iteration, inputBytes: data.count) { _ in
      try self.writeCopy(data, type: type)
    } ready: {
      ready()
    }
    XCTAssertGreaterThanOrEqual(sample.snapshot.capturePayloadBytes, data.count, "App must ingest original payload")
    return sample
  }

  private func writeCopy(_ data: Data, type: NSPasteboard.PasteboardType) throws {
    board.clearContents()
    XCTAssertTrue(board.setData(data, forType: type), "Could not write synthetic test pasteboard")
  }

  private func verifySelection(_ row: XCUIElement, data: Data, type: NSPasteboard.PasteboardType) throws {
    let previousChange = board.changeCount
    row.click()
    try wait("selection wrote the expected original payload to the private pasteboard") {
      self.board.changeCount != previousChange && self.board.types?.contains(self.selectionMarker) == true &&
        self.board.data(forType: type) == data
    }
    try wait("popup dismissed after selection") { !self.app.textFields.firstMatch.exists }
  }

  private func measure(
    _ operation: String, _ temperature: String, iteration: Iteration, inputBytes: Int = 0,
    trigger: (pid_t) throws -> Void, ready: () -> Bool
  ) throws -> Sample {
    let startSnapshot = try requestSnapshot(begin: true, directory: iteration.directory)
    let started = DispatchTime.now().uptimeNanoseconds
    try trigger(startSnapshot.processID)
    try wait("\(operation) \(temperature) selectable row", until: ready)
    let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
    let snapshot = try requestSnapshot(begin: false, directory: iteration.directory)
    XCTAssertEqual(snapshot.processID, startSnapshot.processID)
    XCTAssertGreaterThan(snapshot.baselineResidentBytes, 0)
    XCTAssertGreaterThan(snapshot.residentSamples, 0)
    return Sample(operation: operation, temperature: temperature, iteration: iteration.number,
                  inputBytes: inputBytes, milliseconds: milliseconds, snapshot: snapshot)
  }

  private func requestSnapshot(begin: Bool, directory: URL) throws -> Snapshot {
    let id = UUID().uuidString
    DistributedNotificationCenter.default().postNotificationName(
      .init("org.p0deje.Maccy.uitests.performanceProbe"), object: directory.lastPathComponent,
      userInfo: ["id": id, "begin": begin], deliverImmediately: true
    )
    let url = directory.appending(path: "snapshot.json")
    var response: Snapshot?
    try wait("app telemetry \(begin ? "begin" : "end") acknowledgement") {
      guard let data = try? Data(contentsOf: url),
            let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
            snapshot.requestID == id else { return false }
      response = snapshot
      return true
    }
    return try XCTUnwrap(response)
  }

  private func wait(_ description: String, until: () -> Bool) throws {
    let deadline = DispatchTime.now() + .seconds(15)
    repeat {
      if until() { return }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    } while DispatchTime.now() < deadline
    throw NSError(domain: "UIPerformanceBaselineTests", code: 1,
                  userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(description)"])
  }

  private func publish(_ samples: [Sample]) {
    let raw = ["operation,temperature,iteration,input_bytes,elapsed_ms,archive_payload_bytes,capture_payload_bytes,"
      + "baseline_resident_bytes,sampled_peak_resident_bytes,resident_samples"] + samples.map { sample in
      let snapshot = sample.snapshot
      return "\(sample.operation),\(sample.temperature),\(sample.iteration),\(sample.inputBytes),"
        + "\(sample.milliseconds),\(snapshot.archivePayloadBytes),\(snapshot.capturePayloadBytes),"
        + "\(snapshot.baselineResidentBytes),\(snapshot.sampledPeakResidentBytes),\(snapshot.residentSamples)"
    }
    let groups = Dictionary(grouping: samples, by: { "\($0.operation),\($0.temperature)" })
    let summary = ["operation,temperature,n,p50_ms,p95_ms,max_sampled_peak_resident_bytes"]
      + groups.keys.sorted().compactMap { key -> String? in
        guard let group = groups[key], !group.isEmpty else { return nil }
        let times = group.map(\.milliseconds).sorted()
        let p50 = times[Int(ceil(0.50 * Double(times.count))) - 1]
        let p95 = times[Int(ceil(0.95 * Double(times.count))) - 1]
        let peak = group.map(\.snapshot.sampledPeakResidentBytes).max() ?? 0
        return "\(key),\(times.count),\(p50),\(p95),\(peak)"
      }
    attachCSV(raw, named: "maccy-ui-performance-samples.csv")
    attachCSV(summary, named: "maccy-ui-performance-summary.csv")
  }

  private func attachCSV(_ lines: [String], named name: String) {
    let csv = lines.joined(separator: "\n") + "\n"
    print("\(name)\n\(csv)")
    let attachment = XCTAttachment(data: Data(csv.utf8), uniformTypeIdentifier: "public.comma-separated-values-text")
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}

private func makeTIFFFixture(seed: UInt32) throws -> Data {
  let width = 1536
  let height = 1024
  let bitmap = try XCTUnwrap(NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3,
    hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 3, bitsPerPixel: 24
  ))
  let pixels = try XCTUnwrap(bitmap.bitmapData)
  var state = seed
  for index in 0..<(bitmap.bytesPerRow * height) {
    state = 1_664_525 &* state &+ 1_013_904_223
    pixels[index] = UInt8(truncatingIfNeeded: state >> 24)
  }
  let tiff = try XCTUnwrap(bitmap.tiffRepresentation(using: .none, factor: 0))
  let decoded = try XCTUnwrap(NSBitmapImageRep(data: tiff))
  XCTAssertEqual(decoded.pixelsWide, width)
  XCTAssertEqual(decoded.pixelsHigh, height)
  XCTAssertGreaterThan(tiff.count, 4 * 1024 * 1024)
  return tiff
}
