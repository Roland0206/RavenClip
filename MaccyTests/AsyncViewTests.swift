import SwiftUI
import XCTest
@testable import Maccy

@MainActor
final class AsyncViewTests: XCTestCase {
  func testIdentityChangeRestartsOperation() async {
    let operations = ControlledAsyncOperations()
    let host = makeHost(identity: 1, operations: operations)

    let firstOperationStarted = await operationStarted(1, in: operations)
    XCTAssertTrue(firstOperationStarted)

    host.rootView = AsyncPreviewProbe(identity: 2, operations: operations)
    host.layoutSubtreeIfNeeded()

    let secondOperationStarted = await operationStarted(2, in: operations)
    XCTAssertTrue(secondOperationStarted)
    await operations.complete(2, with: "second preview")
    let secondPreviewRendered = await eventually { self.renderedValues(in: host).contains("second preview") }
    XCTAssertTrue(secondPreviewRendered)

    await operations.complete(1, with: "first preview")
    let firstOperationReturned = await operationReturned(1, in: operations)
    XCTAssertTrue(firstOperationReturned)
  }

  func testLateResultFromPreviousIdentityCannotReplaceCurrentValue() async {
    let operations = ControlledAsyncOperations()
    let host = makeHost(identity: 1, operations: operations)

    let firstOperationStarted = await operationStarted(1, in: operations)
    XCTAssertTrue(firstOperationStarted)

    host.rootView = AsyncPreviewProbe(identity: 2, operations: operations)
    host.layoutSubtreeIfNeeded()
    let secondOperationStarted = await operationStarted(2, in: operations)
    XCTAssertTrue(secondOperationStarted)

    await operations.complete(2, with: "current preview")
    let currentPreviewRendered = await eventually { self.renderedValues(in: host).contains("current preview") }
    XCTAssertTrue(currentPreviewRendered)

    await operations.complete(1, with: "stale preview")
    let staleOperationReturned = await operationReturned(1, in: operations)
    XCTAssertTrue(staleOperationReturned)
    try? await Task.sleep(for: .milliseconds(50))
    let renderedValues = renderedValues(in: host)
    XCTAssertTrue(renderedValues.contains("current preview"))
    XCTAssertFalse(renderedValues.contains("stale preview"))
  }

  func testRapidImageAndTextChangesKeepFinalSelectionRendered() async {
    let operations = ControlledAsyncOperations()
    let host = NSHostingView(
      rootView: MixedPreviewProbe(selection: .image(1), operations: operations)
    )
    host.frame = NSRect(x: 0, y: 0, width: 320, height: 200)
    host.layoutSubtreeIfNeeded()
    let firstOperationStarted = await operationStarted(1, in: operations)
    XCTAssertTrue(firstOperationStarted)

    host.rootView = MixedPreviewProbe(selection: .text("intermediate text"), operations: operations)
    host.rootView = MixedPreviewProbe(selection: .image(2), operations: operations)
    host.layoutSubtreeIfNeeded()
    let secondOperationStarted = await operationStarted(2, in: operations)
    XCTAssertTrue(secondOperationStarted)

    host.rootView = MixedPreviewProbe(selection: .text("final text"), operations: operations)
    host.layoutSubtreeIfNeeded()
    await operations.complete(2, with: "stale second image")
    await operations.complete(1, with: "stale first image")
    let firstOperationReturned = await operationReturned(1, in: operations)
    let secondOperationReturned = await operationReturned(2, in: operations)
    XCTAssertTrue(firstOperationReturned)
    XCTAssertTrue(secondOperationReturned)

    try? await Task.sleep(for: .milliseconds(50))
    let renderedValues = renderedValues(in: host)
    XCTAssertTrue(renderedValues.contains("final text"))
    XCTAssertFalse(renderedValues.contains("stale first image"))
    XCTAssertFalse(renderedValues.contains("stale second image"))
  }

  private func makeHost(
    identity: Int,
    operations: ControlledAsyncOperations
  ) -> NSHostingView<AsyncPreviewProbe> {
    let host = NSHostingView(rootView: AsyncPreviewProbe(identity: identity, operations: operations))
    host.frame = NSRect(x: 0, y: 0, width: 320, height: 200)
    host.layoutSubtreeIfNeeded()
    return host
  }

  private func operationStarted(_ identity: Int, in operations: ControlledAsyncOperations) async -> Bool {
    await eventually {
      await operations.hasStarted(identity)
    }
  }

  private func operationReturned(_ identity: Int, in operations: ControlledAsyncOperations) async -> Bool {
    await eventually {
      await operations.hasReturned(identity)
    }
  }

  private func eventually(_ condition: @escaping @MainActor () async -> Bool) async -> Bool {
    for _ in 0..<100 {
      if await condition() {
        return true
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return false
  }

  private func renderedValues(in host: NSView) -> [String] {
    host.layoutSubtreeIfNeeded()
    let ownValue = (host as? AsyncPreviewProbeLabel).map { [$0.stringValue] } ?? []
    return ownValue + host.subviews.flatMap(renderedValues)
  }
}

private actor ControlledAsyncOperations {
  private var continuations: [Int: CheckedContinuation<String, Never>] = [:]
  private var started: Set<Int> = []
  private var returned: Set<Int> = []

  func value(for identity: Int) async -> String {
    started.insert(identity)
    let value = await withCheckedContinuation { continuation in
      continuations[identity] = continuation
    }
    returned.insert(identity)
    return value
  }

  func complete(_ identity: Int, with value: String) {
    continuations.removeValue(forKey: identity)?.resume(returning: value)
  }

  func hasStarted(_ identity: Int) -> Bool {
    started.contains(identity)
  }

  func hasReturned(_ identity: Int) -> Bool {
    returned.contains(identity)
  }
}

private struct AsyncPreviewProbe: View {
  let identity: Int
  let operations: ControlledAsyncOperations

  var body: some View {
    AsyncView<String, AsyncPreviewProbeLabelView, AsyncPreviewProbeLabelView>(
      id: identity,
      operation: {
        await operations.value(for: identity)
      },
      content: { value in
        AsyncPreviewProbeLabelView(value: value)
      },
      placeholder: {
        AsyncPreviewProbeLabelView(value: "loading")
      }
    )
  }
}

private enum MixedPreviewSelection {
  case image(Int)
  case text(String)
}

private struct MixedPreviewProbe: View {
  let selection: MixedPreviewSelection
  let operations: ControlledAsyncOperations

  @ViewBuilder
  var body: some View {
    switch selection {
    case .image(let identity):
      AsyncView<String, AsyncPreviewProbeLabelView, AsyncPreviewProbeLabelView>(
        id: identity,
        operation: {
          await operations.value(for: identity)
        },
        content: { value in
          AsyncPreviewProbeLabelView(value: value)
        },
        placeholder: {
          AsyncPreviewProbeLabelView(value: "loading")
        }
      )
    case .text(let value):
      AsyncPreviewProbeLabelView(value: value)
    }
  }
}

private struct AsyncPreviewProbeLabelView: NSViewRepresentable {
  let value: String

  func makeNSView(context: Context) -> AsyncPreviewProbeLabel {
    AsyncPreviewProbeLabel(labelWithString: value)
  }

  func updateNSView(_ label: AsyncPreviewProbeLabel, context: Context) {
    label.stringValue = value
  }
}

private final class AsyncPreviewProbeLabel: NSTextField {
}
