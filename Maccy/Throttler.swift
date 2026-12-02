import Foundation

// Called on the main queue by popup search.
final class Throttler {
  private let minimumDelay: TimeInterval
  private var lastRun: DispatchTime?
  private var workItem: DispatchWorkItem?
  private var pendingBlock: (() -> Void)?

  init(minimumDelay: TimeInterval) {
    self.minimumDelay = minimumDelay
  }

  func throttle(_ block: @escaping () -> Void) {
    let now = DispatchTime.now()
    pendingBlock = block

    if let deadline = lastRun.map({ $0 + minimumDelay }), now < deadline {
      guard workItem == nil else { return }

      let workItem = DispatchWorkItem { [weak self] in self?.runPending() }
      self.workItem = workItem
      DispatchQueue.main.asyncAfter(deadline: deadline, execute: workItem)
    } else {
      workItem?.cancel()
      runPending()
    }
  }

  func cancel() {
    workItem?.cancel()
    workItem = nil
    pendingBlock = nil
    lastRun = nil
  }

  private func runPending() {
    workItem = nil
    let block = pendingBlock
    pendingBlock = nil
    lastRun = .now()
    block?()
  }
}
