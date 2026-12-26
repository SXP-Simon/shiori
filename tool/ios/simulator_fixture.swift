import AVFoundation
import CoreVideo
import Foundation

// Generate a short, silent clip locally so the smoke test needs no media download.
let width = 320
let height = 180
let fps: Int32 = 24
let writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: CommandLine.arguments[1]), fileType: .mp4)
let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
  AVVideoCodecKey: AVVideoCodecType.h264,
  AVVideoWidthKey: width,
  AVVideoHeightKey: height,
  AVVideoCompressionPropertiesKey: [
    AVVideoProfileLevelKey: AVVideoProfileLevelH264BaselineAutoLevel
  ]
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
  kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
  kCVPixelBufferWidthKey as String: width,
  kCVPixelBufferHeightKey as String: height
])

func fail(_ reason: String) -> Never {
  FileHandle.standardError.write(Data("iOS smoke fixture: \(reason)\n".utf8))
  exit(1)
}

guard writer.canAdd(video) else { fail("cannot create H.264 video track") }
writer.add(video)
guard writer.startWriting() else { fail("cannot start writer: \(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)

var pixelBuffer: CVPixelBuffer?
guard let pool = adaptor.pixelBufferPool,
  CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer) == kCVReturnSuccess,
  let buffer = pixelBuffer
else { fail("cannot allocate video frame") }

CVPixelBufferLockBaseAddress(buffer, [])
let stride = CVPixelBufferGetBytesPerRow(buffer)
guard let base = CVPixelBufferGetBaseAddress(buffer) else { fail("cannot access video frame") }
let pixels = base.assumingMemoryBound(to: UInt8.self)
for y in 0..<height {
  for x in 0..<width {
    let index = y * stride + x * 4
    pixels[index] = x >= 2 * width / 3 ? 210 : 30
    pixels[index + 1] = (width / 3..<2 * width / 3).contains(x) ? 210 : 30
    pixels[index + 2] = x < width / 3 ? 210 : 30
    pixels[index + 3] = 255
  }
}
CVPixelBufferUnlockBaseAddress(buffer, [])

let deadline = Date().addingTimeInterval(20)
for index in 0..<Int64(8 * fps) {
  while !video.isReadyForMoreMediaData {
    guard writer.status == .writing, Date() < deadline else {
      fail("writer stopped accepting video: \(String(describing: writer.error))")
    }
    Thread.sleep(forTimeInterval: 0.005)
  }
  guard adaptor.append(buffer, withPresentationTime: CMTime(value: index, timescale: fps)) else {
    fail("cannot append frame \(index): \(String(describing: writer.error))")
  }
}
video.markAsFinished()
let completed = DispatchSemaphore(value: 0)
writer.finishWriting { completed.signal() }
guard completed.wait(timeout: .now() + 20) == .success, writer.status == .completed else {
  fail("writer did not finish: \(String(describing: writer.error))")
}
