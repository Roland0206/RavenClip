import XCTest
import Defaults
@testable import Maccy

@MainActor
class HistoryTests: XCTestCase {
  let savedSize = Defaults[.size]
  let savedSortBy = Defaults[.sortBy]
  let history = History.shared

  override func setUp() {
    super.setUp()
    history.clearAll()
    Defaults[.size] = 10
    Defaults[.sortBy] = .firstCopiedAt
  }

  override func tearDown() {
    super.tearDown()
    Defaults[.size] = savedSize
    Defaults[.sortBy] = savedSortBy
  }

  func testDefaultIsEmpty() {
    XCTAssertEqual(history.items, [])
  }

  func testAdding() {
    let first = history.add(historyItem("foo"))
    let second = history.add(historyItem("bar"))
    XCTAssertEqual(history.items, [second, first])
  }

  func testAddingSame() {
    let first = historyItem("foo")
    first.title = "xyz"
    first.application = "iTerm.app"
    let firstDecorator = history.add(first)
    first.pin = "f"

    let secondDecorator = history.add(historyItem("bar"))

    let third = historyItem("foo")
    third.application = "Xcode.app"
    history.add(third)

    XCTAssertEqual(history.items, [firstDecorator, secondDecorator])
    XCTAssertTrue(history.items[0].lastCopiedAt > history.items[0].firstCopiedAt)
    // TODO: This works in reality but fails in tests?!
    // XCTAssertEqual(history.items[0].numberOfCopies, 2)
    XCTAssertEqual(history.items[0].pin, "f")
    XCTAssertEqual(history.items[0].title, "xyz")
    XCTAssertEqual(history.items[0].item?.application, "iTerm.app")
  }

  func testAddingItemThatIsSupersededByExisting() {
    let firstContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.rtf.rawValue,
        value: "two".data(using: .utf8)!
      )
    ]
    let firstItem = HistoryItem()
    Storage.shared.context.insert(firstItem)
    firstItem.application = "Maccy.app"
    firstItem.contents = firstContents
    firstItem.title = firstItem.generateTitle()
    history.add(firstItem)

    let secondContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      )
    ]
    let secondItem = HistoryItem()
    Storage.shared.context.insert(secondItem)
    secondItem.application = "Maccy.app"
    secondItem.contents = secondContents
    secondItem.title = secondItem.generateTitle()
    let second = history.add(secondItem)

    XCTAssertEqual(history.items, [second])
    XCTAssertEqual(Set(history.items[0].item?.contents ?? []), Set(firstContents))
  }

  func testAddingItemWithDifferentModifiedType() {
    let firstContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: "1".data(using: .utf8)!
      )
    ]
    let firstItem = HistoryItem()
    Storage.shared.context.insert(firstItem)
    firstItem.contents = firstContents
    history.add(firstItem)

    let secondContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: "2".data(using: .utf8)!
      )
    ]
    let secondItem = HistoryItem()
    Storage.shared.context.insert(secondItem)
    secondItem.contents = secondContents
    let second = history.add(secondItem)

    XCTAssertEqual(history.items, [second])
    XCTAssertEqual(Set(history.items[0].item?.contents ?? []), Set(firstContents))
  }

  func testAddingItemFromMaccy() {
    let firstContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)
      )
    ]
    let first = HistoryItem()
    Storage.shared.context.insert(first)
    first.application = "Xcode.app"
    first.contents = firstContents
    history.add(first)

    let secondContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fromMaccy.rawValue,
        value: "".data(using: .utf8)
      )
    ]
    let second = HistoryItem()
    Storage.shared.context.insert(second)
    second.application = "Maccy.app"
    second.contents = secondContents
    let secondDecorator = history.add(second)

    XCTAssertEqual(history.items, [secondDecorator])
    XCTAssertEqual(history.items[0].item?.application, "Xcode.app")
    XCTAssertEqual(Set(history.items[0].item?.contents ?? []), Set(firstContents))
  }

  func testModifiedAfterCopying() {
    history.add(historyItem("foo"))

    let modifiedItem = historyItem("bar")
    modifiedItem.contents.append(HistoryItemContent(
      type: NSPasteboard.PasteboardType.modified.rawValue,
      value: String(Clipboard.shared.changeCount).data(using: .utf8)
    ))
    let modifiedItemDecorator = history.add(modifiedItem)

    XCTAssertEqual(history.items, [modifiedItemDecorator])
    XCTAssertEqual(history.items[0].previewText, "bar")
  }

  func testClearingUnpinned() {
    let pinned = history.add(historyItem("foo"))
    pinned.togglePin()
    history.add(historyItem("bar"))
    history.clear()
    XCTAssertEqual(history.items, [pinned])
  }

  func testClearingAll() {
    history.add(historyItem("foo"))
    history.clear()
    XCTAssertEqual(history.items, [])
  }

  func testMaxSize() {
    var items: [HistoryItemDecorator] = []
    for index in 0...10 {
      items.append(history.add(historyItem(String(index))))
    }

    XCTAssertEqual(history.items.count, 10)
    XCTAssertTrue(history.items.contains(items[10]))
    XCTAssertFalse(history.items.contains(items[0]))
  }

  func testMaxSizeIgnoresPinned() {
    var items: [HistoryItemDecorator] = []

    let item = history.add(historyItem("0"))
    items.append(item)
    item.togglePin()

    for index in 1...11 {
      items.append(history.add(historyItem(String(index))))
    }

    XCTAssertEqual(history.items.count, 11)
    XCTAssertTrue(history.items.contains(items[10]))
    XCTAssertTrue(history.items.contains(items[0]))
    XCTAssertFalse(history.items.contains(items[1]))
  }

  func testMaxSizeIsChanged() {
    var items: [HistoryItemDecorator] = []
    for index in 0...10 {
      items.append(history.add(historyItem(String(index))))
    }
    Defaults[.size] = 5
    history.add(historyItem("11"))

    XCTAssertEqual(history.items.count, 5)
    XCTAssertTrue(history.items.contains(items[10]))
    XCTAssertFalse(history.items.contains(items[5]))
  }

  func testRemoving() {
    let foo = history.add(historyItem("foo"))
    let bar = history.add(historyItem("bar"))
    history.delete(foo)
    XCTAssertEqual(history.items, [bar])
  }

  private func historyItem(_ value: String) -> HistoryItem {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.numberOfCopies = 1
    item.title = item.generateTitle()

    return item
  }
}

@MainActor
final class PopupSearchSchedulingTests: XCTestCase {
  func testThrottlerRunsFirstAndPostIdleWorkImmediatelyAndKeepsLatestPendingInput() async throws {
    let throttler = Throttler(minimumDelay: 0.2)
    let pending = expectation(description: "Latest pending input runs")
    var executed: [String] = []

    throttler.throttle { executed.append("first") }
    XCTAssertEqual(executed, ["first"])
    throttler.throttle { executed.append("superseded") }
    throttler.throttle {
      executed.append("latest")
      pending.fulfill()
    }
    XCTAssertEqual(executed, ["first"])

    await fulfillment(of: [pending], timeout: 2)
    XCTAssertEqual(executed, ["first", "latest"])
    try await Task.sleep(for: .milliseconds(250))
    throttler.throttle { executed.append("post-idle") }
    XCTAssertEqual(executed, ["first", "latest", "post-idle"])
  }

  func testThrottlerCancelDropsPendingWorkAndResetsCooldown() async throws {
    let throttler = Throttler(minimumDelay: 0.2)
    var executed: [String] = []

    throttler.throttle { executed.append("first") }
    throttler.throttle { executed.append("cancelled") }
    throttler.cancel()
    throttler.throttle { executed.append("new") }
    XCTAssertEqual(executed, ["first", "new"])
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertEqual(executed, ["first", "new"])
  }

  func testClearingSearchImmediatelyCancelsLatestPendingQuery() async throws {
    let history = makeHistory(with: ["first", "latest"])
    history.searchQuery = "first"
    history.searchQuery = "latest"
    XCTAssertEqual(history.searchStatus, .searching)
    history.searchQuery = ""

    XCTAssertEqual(history.searchStatus, .idle)
    XCTAssertEqual(history.items, history.all)
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertEqual(history.searchStatus, .idle)
    XCTAssertEqual(history.items, history.all)
  }

  func testCancelSearchUsedByEscapeClearsNonemptyQueryBeforeAllowingClose() async throws {
    let savedSearchMode = Defaults[.searchMode]
    Defaults[.searchMode] = .exact
    defer { Defaults[.searchMode] = savedSearchMode }

    let history = makeHistory(with: ["keep", "unique search needle"])
    history.searchQuery = "needle"
    let deadline = ContinuousClock.now + .seconds(2)
    while history.searchStatus == .searching && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertEqual(history.searchStatus, .succeeded)
    XCTAssertEqual(history.items.map(\.title), ["unique search needle"])

    XCTAssertTrue(history.cancelSearch())
    XCTAssertEqual(history.searchQuery, "")
    XCTAssertEqual(history.searchStatus, .idle)
    XCTAssertEqual(history.items, history.all)
    XCTAssertTrue(history.items.allSatisfy { $0.attributedTitle == nil })
    XCTAssertFalse(history.cancelSearch())
  }

  private func makeHistory(with titles: [String]) -> History {
    let legacyStore = SwiftDataHistoryStore()
    let popupStore = SwiftDataPopupHistoryStore(historyStore: legacyStore)
    let history = History(historyStore: legacyStore, popupHistoryStore: popupStore)
    history.all = titles.map { title in
      let item = HistoryItem(contents: [HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: Data(title.utf8)
      )])
      item.title = title
      return HistoryItemDecorator(item)
    }
    history.items = history.all
    return history
  }
}
