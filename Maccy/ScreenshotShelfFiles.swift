import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ScreenshotShelfFiles {
  static let lifetime: TimeInterval = 60
  private static let maximumImageBytes = 64 * 1024 * 1024
  static let captureAttribute = "com.apple.metadata:kMDItemIsScreenCapture"

  struct Identity: Hashable, Sendable {
    let device: dev_t
    let inode: ino_t
    let created: Date

    init(_ info: stat) {
      device = info.st_dev
      inode = info.st_ino
      created = Date(timeIntervalSince1970: Double(info.st_birthtimespec.tv_sec) +
        Double(info.st_birthtimespec.tv_nsec) / 1_000_000_000)
    }
  }

  struct File: Equatable, Sendable {
    let url: URL
    let identity: Identity
    let type: String
  }

  enum AccessError: Error {
    case unavailable
  }

  static func directoryIdentity(_ directory: URL) throws -> Identity {
    var info = stat()
    guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
      throw AccessError.unavailable
    }
    return Identity(info)
  }

  struct Snapshot: Sendable {
    var confirmed: [File] = []
    var pending: [File] = []
  }

  static func scan(_ directory: URL, identity: Identity, after start: Date, now: Date) throws -> Snapshot {
    guard try directoryIdentity(directory) == identity else { throw AccessError.unavailable }
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    let candidates = names.compactMap { name -> File? in
      let url = directory.appendingPathComponent(name)
      guard let type = imageType(for: url) else { return nil }
      var info = stat()
      guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
      let identity = Identity(info)
      guard identity.created > start, identity.created <= now else { return nil }
      return File(url: url, identity: identity, type: type.identifier)
    }
    return try recheck(candidates, in: directory, identity: identity, now: now)
  }

  static func recheck(_ candidates: [File], in directory: URL, identity: Identity, now: Date) throws -> Snapshot {
    guard try directoryIdentity(directory) == identity else { throw AccessError.unavailable }
    var snapshot = Snapshot()
    for file in candidates where now.timeIntervalSince(file.identity.created) < lifetime {
      switch withFile(at: file.url, identity: file.identity, { descriptor, _ in captureAttributeValue(descriptor) }) {
      case .some(.capture): snapshot.confirmed.append(file)
      case .some(.missing): snapshot.pending.append(file)
      case .some(.notCapture), .none: break
      }
    }
    guard try directoryIdentity(directory) == identity else { throw AccessError.unavailable }
    return snapshot
  }

  static func readImage(_ file: File, in directory: URL, identity: Identity) -> Data? {
    guard (try? directoryIdentity(directory)) == identity else { return nil }
    return withFile(at: file.url, identity: file.identity) { descriptor, info -> Data? in
      guard info.st_size > 0, info.st_size <= maximumImageBytes,
            captureAttributeValue(descriptor) == .capture else { return nil }
      let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
      guard let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size,
            let image = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetType(image) as String? == file.type,
            CGImageSourceGetStatusAtIndex(image, 0) == .statusComplete,
            (try? directoryIdentity(directory)) == identity else { return nil }
      var current = stat()
      guard lstat(file.url.path, &current) == 0, current.st_mode & S_IFMT == S_IFREG,
            Identity(current) == file.identity, current.st_size == info.st_size,
            current.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
            current.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else { return nil }
      return data
    } ?? nil
  }

  static func withFolderAccess<T>(_ url: URL, _ body: () throws -> T) throws -> T {
    guard url.startAccessingSecurityScopedResource() else { throw AccessError.unavailable }
    defer { url.stopAccessingSecurityScopedResource() }
    return try body()
  }

  private static func imageType(for url: URL) -> UTType? {
    guard let type = UTType(filenameExtension: url.pathExtension),
          [.png, .jpeg, .tiff, .heic].contains(type) else { return nil }
    return type
  }

  private static func withFile<T>(at url: URL, identity: Identity, _ body: (Int32, stat) -> T) -> T? {
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
          Identity(info) == identity else { return nil }
    return body(descriptor, info)
  }

  private enum CaptureAttribute {
    case capture, notCapture, missing
  }

  private static func captureAttributeValue(_ descriptor: Int32) -> CaptureAttribute {
    // Read the screenshot tag on this file, not a filename pattern or a Spotlight search of other folders.
    var bytes = [UInt8](repeating: 0, count: 256)
    let length = bytes.withUnsafeMutableBytes {
      fgetxattr(descriptor, captureAttribute, $0.baseAddress, $0.count, 0, 0)
    }
    guard length > 0 else { return .missing }
    guard let value = try? PropertyListSerialization.propertyList(from: Data(bytes.prefix(length)), format: nil),
          let flag = value as? NSNumber else { return .notCapture }
    return flag == 1 ? .capture : .notCapture
  }
}

struct ScreenshotShelfEntries {
  struct Entry: Identifiable, Equatable {
    let file: ScreenshotShelfFiles.File
    let expiresAt: ContinuousClock.Instant
    var id: URL { file.url }
  }

  private(set) var visible: [Entry] = []
  private var retired: [ScreenshotShelfFiles.Identity: ContinuousClock.Instant] = [:]

  mutating func update(_ files: [ScreenshotShelfFiles.File], wallTime: Date, now: ContinuousClock.Instant) {
    let current = Dictionary(files.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
    let previous = visible
    for entry in previous where current[entry.id] != entry.file || entry.expiresAt <= now {
      retired[entry.file.identity] = max(now, entry.expiresAt) + .seconds(60)
    }
    retired = retired.filter { $0.value > now }
    let existing = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
    var identities = Set<ScreenshotShelfFiles.Identity>()
    visible = files.sorted {
      if $0.identity.created == $1.identity.created { return $0.url.path < $1.url.path }
      return $0.identity.created > $1.identity.created
    }.compactMap { file in
      guard retired[file.identity] == nil, identities.insert(file.identity).inserted else { return nil }
      if let entry = existing[file.url], entry.file == file { return entry }
      let age = wallTime.timeIntervalSince(file.identity.created)
      guard age >= 0, age < ScreenshotShelfFiles.lifetime else { return nil }
      return Entry(file: file, expiresAt: now + .seconds(ScreenshotShelfFiles.lifetime - age))
    }
  }

  mutating func expire(at now: ContinuousClock.Instant) {
    for entry in visible where entry.expiresAt <= now {
      retired[entry.file.identity] = now + .seconds(60)
    }
    visible.removeAll { $0.expiresAt <= now }
  }
}

final class ScreenshotShelfFolderEvents: Sendable {
  let identity: ScreenshotShelfFiles.Identity
  let changes: AsyncStream<Void>
  private let source: any DispatchSourceFileSystemObject

  init(scopedURL: URL, directory: URL, startAccess: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }) throws {
    guard startAccess(scopedURL) else { throw ScreenshotShelfFiles.AccessError.unavailable }
    let descriptor = open(directory.path, O_EVTONLY | O_NOFOLLOW)
    var info = stat()
    guard descriptor >= 0, fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
      if descriptor >= 0 { close(descriptor) }
      scopedURL.stopAccessingSecurityScopedResource()
      throw ScreenshotShelfFiles.AccessError.unavailable
    }
    identity = ScreenshotShelfFiles.Identity(info)
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    changes = stream
    source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: [.write, .attrib, .rename, .delete, .revoke], queue: .global(qos: .utility)
    )
    source.setEventHandler { continuation.yield() }
    source.setCancelHandler {
      close(descriptor)
      scopedURL.stopAccessingSecurityScopedResource()
      continuation.finish()
    }
    source.activate()
  }

  func cancel() {
    source.cancel()
  }

  deinit {
    source.cancel()
  }
}
