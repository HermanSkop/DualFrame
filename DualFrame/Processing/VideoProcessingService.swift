import Foundation
import AVFoundation
import CoreImage
import CoreVideo

/// Output details for a single processed video file.
public struct ProcessedVideoOutput: Sendable {
    public let aspectRatio: DualAspectRatio
    public let fileURL: URL
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let durationSeconds: Double
}

/// Output details for a dual video export (16:9 Landscape + 9:16 Portrait).
public struct DualVideoOutput: Sendable {
    public let landscape: ProcessedVideoOutput
    public let portrait: ProcessedVideoOutput
}

/// Single-pass, frame-by-frame dual video processor powered by `AVAssetReader`, `AVAssetWriter`,
/// and a Metal-backed `CIContext`.
///
/// Key guarantees:
/// - Reads each source video and audio sample buffer once and writes simultaneously to both 16:9 and 9:16 writers.
/// - Calls `startSession(atSourceTime:)` on both `AVAssetWriter` instances BEFORE accessing `pixelBufferAdaptor.pixelBufferPool`
///   (per Apple AVFoundation documentation, `pixelBufferPool` is `nil` prior to `startSession(atSourceTime:)`).
/// - Identical starting and ending presentation timestamps (`CMSampleBufferGetPresentationTimeStamp`).
/// - Identical duration, frame rate, and synchronized audio across both outputs.
/// - Bounded memory usage (`autoreleasepool` per frame) suitable for long recordings on iPhone 16.
public final class VideoProcessingService: @unchecked Sendable {
    private let cropEngine: CropEngine
    private let ciContext: CIContext

    public init(cropEngine: CropEngine = CropEngine()) {
        self.cropEngine = cropEngine
        self.ciContext = CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false
        ])
    }

    /// Exports both 16:9 Landscape and 9:16 Portrait MP4 files from a single recorded source movie.
    public func processDualVideo(
        sourceURL: URL,
        landscapeDestinationURL: URL,
        portraitDestinationURL: URL,
        landscapeConfig: CropConfiguration = .centerLandscape,
        portraitConfig: CropConfiguration = .centerPortrait,
        progressHandler: (@Sendable (Double) -> Void)? = nil
    ) async throws -> DualVideoOutput {
        let asset = AVURLAsset(url: sourceURL)

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw DualFrameError.videoTrackUnavailable
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
        let assetDuration = try await asset.load(.duration)
        let durationSeconds = max(0.001, CMTimeGetSeconds(assetDuration))

        // Determine upright video dimensions and crop rects (even dimensions for hardware H.264/HEVC encoders)
        let (uprightSize, _) = cropEngine.uprightVideoGeometry(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform
        )
        let landscapeRect = try cropEngine.cropRect(
            for: uprightSize,
            configuration: landscapeConfig,
            ensureEvenDimensions: true
        )
        let portraitRect = try cropEngine.cropRect(
            for: uprightSize,
            configuration: portraitConfig,
            ensureEvenDimensions: true
        )

        // Remove any stale destination files
        try? FileManager.default.removeItem(at: landscapeDestinationURL)
        try? FileManager.default.removeItem(at: portraitDestinationURL)

        let engine = self.cropEngine
        let context = self.ciContext
        let effectiveFrameRate: Float = nominalFrameRate > 0 ? nominalFrameRate : 30.0
        let landscapeSize = landscapeRect.size
        let portraitSize = portraitRect.size

        // Execute streaming frame-by-frame transcode on a dedicated background worker task
        try await Task.detached(priority: .userInitiated) {
            try await Self.runStreamingDualTranscode(
                sourceURL: sourceURL,
                naturalSize: naturalSize,
                preferredTransform: preferredTransform,
                nominalFrameRate: effectiveFrameRate,
                durationSeconds: durationSeconds,
                landscapeDestinationURL: landscapeDestinationURL,
                portraitDestinationURL: portraitDestinationURL,
                landscapeSize: landscapeSize,
                portraitSize: portraitSize,
                landscapeConfig: landscapeConfig,
                portraitConfig: portraitConfig,
                cropEngine: engine,
                ciContext: context,
                progressHandler: progressHandler
            )
        }.value

        let landscapeOut = ProcessedVideoOutput(
            aspectRatio: .landscape16x9,
            fileURL: landscapeDestinationURL,
            pixelWidth: Int(landscapeRect.width),
            pixelHeight: Int(landscapeRect.height),
            durationSeconds: durationSeconds
        )
        let portraitOut = ProcessedVideoOutput(
            aspectRatio: .portrait9x16,
            fileURL: portraitDestinationURL,
            pixelWidth: Int(portraitRect.width),
            pixelHeight: Int(portraitRect.height),
            durationSeconds: durationSeconds
        )

        return DualVideoOutput(landscape: landscapeOut, portrait: portraitOut)
    }

    // MARK: - Single-Pass Dual AVAssetReader / AVAssetWriter Pipeline

    private static func runStreamingDualTranscode(
        sourceURL: URL,
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        nominalFrameRate: Float,
        durationSeconds: Double,
        landscapeDestinationURL: URL,
        portraitDestinationURL: URL,
        landscapeSize: CGSize,
        portraitSize: CGSize,
        landscapeConfig: CropConfiguration,
        portraitConfig: CropConfiguration,
        cropEngine: CropEngine,
        ciContext: CIContext,
        progressHandler: (@Sendable (Double) -> Void)?
    ) async throws {
        let localAsset = AVURLAsset(url: sourceURL)
        let localVideoTracks = try await localAsset.loadTracks(withMediaType: .video)
        guard let videoTrack = localVideoTracks.first else {
            throw DualFrameError.videoTrackUnavailable
        }
        let localAudioTracks = try? await localAsset.loadTracks(withMediaType: .audio)
        let audioTrack = localAudioTracks?.first

        let reader = try AVAssetReader(asset: localAsset)

        // Decode video frames as 32BGRA for direct GPU Core Image rendering
        let videoReaderSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let videoReaderOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReaderSettings)
        videoReaderOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoReaderOutput) else {
            throw DualFrameError.videoProcessingFailed("Cannot attach video reader output.")
        }
        reader.add(videoReaderOutput)

        // Decode audio as uncompressed Linear PCM so identical sample buffers can be fed to both writers
        var audioReaderOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let audioReadSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: audioReadSettings)
            trackOutput.alwaysCopiesSampleData = false
            if reader.canAdd(trackOutput) {
                reader.add(trackOutput)
                audioReaderOutput = trackOutput
            }
        }

        // Configure both writers (Landscape 16:9 and Portrait 9:16)
        let landscapeWriter = try makeWriterContext(
            destinationURL: landscapeDestinationURL,
            videoSize: landscapeSize,
            frameRate: nominalFrameRate,
            includeAudio: audioReaderOutput != nil
        )
        let portraitWriter = try makeWriterContext(
            destinationURL: portraitDestinationURL,
            videoSize: portraitSize,
            frameRate: nominalFrameRate,
            includeAudio: audioReaderOutput != nil
        )

        guard reader.startReading() else {
            throw DualFrameError.videoProcessingFailed(reader.error?.localizedDescription ?? "Failed to start AVAssetReader.")
        }
        guard landscapeWriter.writer.startWriting() else {
            throw DualFrameError.videoProcessingFailed(landscapeWriter.writer.error?.localizedDescription ?? "Failed to start landscape writer.")
        }
        guard portraitWriter.writer.startWriting() else {
            throw DualFrameError.videoProcessingFailed(portraitWriter.writer.error?.localizedDescription ?? "Failed to start portrait writer.")
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var sessionStartPTS: CMTime?

        // 1. Stream and crop video frames one by one
        while reader.status == .reading {
            guard let sampleBuffer = videoReaderOutput.copyNextSampleBuffer() else {
                break
            }

            try autoreleasepool {
                let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                if sessionStartPTS == nil {
                    // Must call startSession(atSourceTime:) before accessing pixelBufferAdaptor.pixelBufferPool
                    landscapeWriter.writer.startSession(atSourceTime: presentationTime)
                    portraitWriter.writer.startSession(atSourceTime: presentationTime)
                    sessionStartPTS = presentationTime
                }

                guard let sourcePixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    return
                }

                // Wait until both hardware encoder inputs are ready for the next frame
                while !landscapeWriter.videoInput.isReadyForMoreMediaData || !portraitWriter.videoInput.isReadyForMoreMediaData {
                    if landscapeWriter.writer.status == .failed {
                        throw DualFrameError.videoProcessingFailed(landscapeWriter.writer.error?.localizedDescription ?? "Landscape encoder failed.")
                    }
                    if portraitWriter.writer.status == .failed {
                        throw DualFrameError.videoProcessingFailed(portraitWriter.writer.error?.localizedDescription ?? "Portrait encoder failed.")
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }

                // Convert CVPixelBuffer -> upright CIImage
                let rawCI = CIImage(cvPixelBuffer: sourcePixelBuffer)
                let uprightCI = cropEngine.applyVideoOrientation(
                    to: rawCI,
                    naturalSize: naturalSize,
                    preferredTransform: preferredTransform
                )

                // Crop and render 16:9 Landscape frame
                let landscapeCI = try cropEngine.cropCIImage(
                    uprightCI,
                    configuration: landscapeConfig,
                    ensureEvenDimensions: true
                )
                try appendCroppedFrame(
                    ciImage: landscapeCI,
                    adaptor: landscapeWriter.pixelBufferAdaptor,
                    at: presentationTime,
                    ciContext: ciContext,
                    colorSpace: colorSpace
                )

                // Crop and render 9:16 Portrait frame with the exact same presentation timestamp
                let portraitCI = try cropEngine.cropCIImage(
                    uprightCI,
                    configuration: portraitConfig,
                    ensureEvenDimensions: true
                )
                try appendCroppedFrame(
                    ciImage: portraitCI,
                    adaptor: portraitWriter.pixelBufferAdaptor,
                    at: presentationTime,
                    ciContext: ciContext,
                    colorSpace: colorSpace
                )

                let elapsed = CMTimeGetSeconds(presentationTime)
                if elapsed.isFinite && durationSeconds > 0 {
                    let progress = min(0.95, max(0.0, elapsed / durationSeconds))
                    progressHandler?(progress)
                }
            }
        }

        let effectiveStartPTS = sessionStartPTS ?? .zero
        if sessionStartPTS == nil {
            landscapeWriter.writer.startSession(atSourceTime: .zero)
            portraitWriter.writer.startSession(atSourceTime: .zero)
        }

        landscapeWriter.videoInput.markAsFinished()
        portraitWriter.videoInput.markAsFinished()

        // 2. Stream synchronized audio samples to both writers (clamped to effectiveStartPTS)
        if let audioReaderOutput,
           let landscapeAudioInput = landscapeWriter.audioInput,
           let portraitAudioInput = portraitWriter.audioInput {
            while reader.status == .reading {
                guard let audioSample = audioReaderOutput.copyNextSampleBuffer() else {
                    break
                }
                let audioPTS = CMSampleBufferGetPresentationTimeStamp(audioSample)
                if CMTimeCompare(audioPTS, effectiveStartPTS) < 0 {
                    // Skip audio priming packets prior to the first video frame timestamp
                    continue
                }
                while !landscapeAudioInput.isReadyForMoreMediaData || !portraitAudioInput.isReadyForMoreMediaData {
                    if landscapeWriter.writer.status == .failed || portraitWriter.writer.status == .failed {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }
                if landscapeWriter.writer.status == .writing {
                    landscapeAudioInput.append(audioSample)
                }
                if portraitWriter.writer.status == .writing {
                    portraitAudioInput.append(audioSample)
                }
            }
            landscapeAudioInput.markAsFinished()
            portraitAudioInput.markAsFinished()
        }

        if reader.status == .failed {
            throw DualFrameError.videoProcessingFailed(reader.error?.localizedDescription ?? "Reader failed during transcode.")
        }

        // 3. Finalize both MP4 containers asynchronously
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            landscapeWriter.writer.finishWriting {
                continuation.resume()
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            portraitWriter.writer.finishWriting {
                continuation.resume()
            }
        }

        if landscapeWriter.writer.status != .completed {
            throw DualFrameError.videoProcessingFailed(
                landscapeWriter.writer.error?.localizedDescription ?? "Failed finalizing 16:9 video."
            )
        }
        if portraitWriter.writer.status != .completed {
            throw DualFrameError.videoProcessingFailed(
                portraitWriter.writer.error?.localizedDescription ?? "Failed finalizing 9:16 video."
            )
        }

        progressHandler?(1.0)
    }

    // MARK: - Writer Configuration Helpers

    private struct WriterContext {
        let writer: AVAssetWriter
        let videoInput: AVAssetWriterInput
        let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor
        let audioInput: AVAssetWriterInput?
    }

    private static func makeWriterContext(
        destinationURL: URL,
        videoSize: CGSize,
        frameRate: Float,
        includeAudio: Bool
    ) throws -> WriterContext {
        let writer = try AVAssetWriter(outputURL: destinationURL, fileType: .mp4)

        let width = Int(videoSize.width)
        let height = Int(videoSize.height)
        let targetBitrate = max(6_000_000, Int(Double(width * height) * Double(frameRate) * 0.25))

        let compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalKey: Int(max(1, frameRate)),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compressionProperties
        ]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let sourcePixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: sourcePixelBufferAttributes
        )

        guard writer.canAdd(videoInput) else {
            throw DualFrameError.videoProcessingFailed("Cannot add video input to writer.")
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if includeAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44_100,
                AVEncoderBitRateKey: 128_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = false
            if writer.canAdd(aInput) {
                writer.add(aInput)
                audioInput = aInput
            }
        }

        return WriterContext(
            writer: writer,
            videoInput: videoInput,
            pixelBufferAdaptor: adaptor,
            audioInput: audioInput
        )
    }

    private static func appendCroppedFrame(
        ciImage: CIImage,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        at presentationTime: CMTime,
        ciContext: CIContext,
        colorSpace: CGColorSpace
    ) throws {
        guard let pool = adaptor.pixelBufferPool else {
            throw DualFrameError.videoProcessingFailed("Video pixel buffer pool is unavailable.")
        }

        var outputPixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outputPixelBuffer)
        guard status == kCVReturnSuccess, let dstBuffer = outputPixelBuffer else {
            throw DualFrameError.videoProcessingFailed("Failed to allocate pixel buffer from pool (\(status)).")
        }

        ciContext.render(ciImage, to: dstBuffer, bounds: ciImage.extent, colorSpace: colorSpace)

        guard adaptor.append(dstBuffer, withPresentationTime: presentationTime) else {
            throw DualFrameError.videoProcessingFailed("Failed appending video frame at \(CMTimeGetSeconds(presentationTime))s.")
        }
    }
}
