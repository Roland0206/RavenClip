import AppKit
import XCTest
@testable import Maccy

@MainActor
final class ApplicationImageTests: XCTestCase {
  func testDeleteClearsCachedIconAndRefreshThrottle() {
    let appURL = URL(fileURLWithPath: "/Applications/Test.app")
    var resolvedURL: URL? = appURL
    var resolutionCount = 0
    let watcherHarness = WatcherHarness()
    let subject = ApplicationImage(
      bundleIdentifier: "com.example.test",
      applicationURLProvider: { _ in
        resolutionCount += 1
        return resolvedURL
      },
      iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
      watcherFactory: watcherHarness.makeWatcher
    )

    _ = subject.nsImage
    resolvedURL = nil
    watcherHarness.send(.delete, toWatcherAt: 0)
    _ = subject.nsImage

    XCTAssertEqual(resolutionCount, 2)
    XCTAssertTrue(watcherHarness.watchers[0].isCancelled)
  }

  func testReinstallLoadsNewIconAndCreatesOneReplacementWatcher() {
    assertReloadsApplication(after: .delete)
  }

  func testReplacementLoadsNewIconAndCreatesOneReplacementWatcher() {
    assertReloadsApplication(after: .rename)
  }

  func testWritesRefreshIconWithoutCreatingMoreWatchers() {
    let appURL = URL(fileURLWithPath: "/Applications/Test.app")
    var currentIcon = NSImage(size: NSSize(width: 16, height: 16))
    let watcherHarness = WatcherHarness()
    let subject = ApplicationImage(
      bundleIdentifier: "com.example.test",
      applicationURLProvider: { _ in appURL },
      iconProvider: { _ in currentIcon },
      watcherFactory: watcherHarness.makeWatcher
    )

    _ = subject.nsImage
    for size in 17...25 {
      currentIcon = NSImage(size: NSSize(width: size, height: size))
      watcherHarness.send(.write, toWatcherAt: 0)
    }

    XCTAssertTrue(subject.nsImage === currentIcon)
    XCTAssertEqual(watcherHarness.watchers.count, 1)
  }

  func testWatcherObservesReplacementEvents() {
    let watcherHarness = WatcherHarness()
    let subject = ApplicationImage(
      bundleIdentifier: "com.example.test",
      applicationURLProvider: { _ in URL(fileURLWithPath: "/Applications/Test.app") },
      iconProvider: { _ in NSImage(size: NSSize(width: 16, height: 16)) },
      watcherFactory: watcherHarness.makeWatcher
    )

    _ = subject.nsImage

    let eventMask = watcherHarness.watchers[0].eventMask
    XCTAssertTrue(eventMask.contains(.write))
    XCTAssertTrue(eventMask.contains(.delete))
    XCTAssertTrue(eventMask.contains(.rename))
    XCTAssertTrue(eventMask.contains(.revoke))
  }

  func testEventsFromCancelledWatcherDoNotInvalidateReplacement() {
    let oldURL = URL(fileURLWithPath: "/Applications/Old.app")
    let newURL = URL(fileURLWithPath: "/Applications/New.app")
    let oldIcon = NSImage(size: NSSize(width: 16, height: 16))
    let newIcon = NSImage(size: NSSize(width: 32, height: 32))
    var resolvedURL = oldURL
    let watcherHarness = WatcherHarness()
    let subject = ApplicationImage(
      bundleIdentifier: "com.example.test",
      applicationURLProvider: { _ in resolvedURL },
      iconProvider: { $0 == oldURL ? oldIcon : newIcon },
      watcherFactory: watcherHarness.makeWatcher
    )

    _ = subject.nsImage
    watcherHarness.send(.delete, toWatcherAt: 0)
    resolvedURL = newURL
    XCTAssertTrue(subject.nsImage === newIcon)
    XCTAssertEqual(watcherHarness.watchers.count, 2)
    guard watcherHarness.watchers.count == 2 else { return }

    watcherHarness.send(.delete, toWatcherAt: 0)

    XCTAssertTrue(subject.nsImage === newIcon)
    XCTAssertEqual(watcherHarness.watchers.count, 2)
    XCTAssertFalse(watcherHarness.watchers[1].isCancelled)
  }

  private func assertReloadsApplication(after event: DispatchSource.FileSystemEvent) {
    let oldURL = URL(fileURLWithPath: "/Applications/Old.app")
    let newURL = URL(fileURLWithPath: "/Applications/New.app")
    let oldIcon = NSImage(size: NSSize(width: 16, height: 16))
    let newIcon = NSImage(size: NSSize(width: 32, height: 32))
    var resolvedURL: URL? = oldURL
    let watcherHarness = WatcherHarness()
    let subject = ApplicationImage(
      bundleIdentifier: "com.example.test",
      applicationURLProvider: { _ in resolvedURL },
      iconProvider: { $0 == oldURL ? oldIcon : newIcon },
      watcherFactory: watcherHarness.makeWatcher
    )

    XCTAssertTrue(subject.nsImage === oldIcon)
    watcherHarness.send(event, toWatcherAt: 0)
    resolvedURL = newURL

    XCTAssertTrue(subject.nsImage === newIcon)
    XCTAssertEqual(watcherHarness.watchers.count, 2)
    guard watcherHarness.watchers.count == 2 else { return }
    XCTAssertTrue(watcherHarness.watchers[0].isCancelled)
    XCTAssertFalse(watcherHarness.watchers[1].isCancelled)
  }
}

private final class WatcherHarness {
  final class Watcher {
    let eventMask: DispatchSource.FileSystemEvent
    let eventHandler: (DispatchSource.FileSystemEvent) -> Void
    var isCancelled = false

    init(
      eventMask: DispatchSource.FileSystemEvent,
      eventHandler: @escaping (DispatchSource.FileSystemEvent) -> Void
    ) {
      self.eventMask = eventMask
      self.eventHandler = eventHandler
    }
  }

  private(set) var watchers: [Watcher] = []

  func makeWatcher(
    appURL _: URL,
    eventMask: DispatchSource.FileSystemEvent,
    eventHandler: @escaping (DispatchSource.FileSystemEvent) -> Void
  ) -> (() -> Void)? {
    let watcher = Watcher(eventMask: eventMask, eventHandler: eventHandler)
    watchers.append(watcher)
    return { watcher.isCancelled = true }
  }

  func send(_ event: DispatchSource.FileSystemEvent, toWatcherAt index: Int) {
    watchers[index].eventHandler(event)
  }
}
