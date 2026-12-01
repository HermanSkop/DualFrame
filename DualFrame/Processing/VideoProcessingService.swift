import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import CoreAudio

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

/// Hardware-accelerated, frame-by-frame dual video processor powered by `AVAssetReader`,
/// `AVAssetWriter`, and a Metal-backed `CIContext`.
///
/// Architecture (per Apple AVFoundation Programming Guide):
/// - Uses demand-driven `AVAssetWriterInput.requestMediaDataWhenReady(on:using:)` with
///   independent serial DispatchQueues for video and audio so `AVAssetWriter` interleaves
///   both tracks smoothly without ever deadlocking `isReadyForMoreMediaData`.
/// - Uses native YUV (`kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`) hardware decoding
///   for low memory bandwidth on iPhone 16 4K captures.
/// - Uses zero-copy compressed audio passthrough (`outputSettings: nil` + `sourceFormatHint`)
///   when the source audio is AAC, with an explicit channel-layout-aware AAC fallback.
/// - Processes 16:9 Landscape (0% -> 50%) and 9:16 Portrait (50% -> 100%) from the exact
///   same recorded source file so both outputs share identical timestamps, duration, and audio sync.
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
        let effectiveFrameRate: Float = nominalFrameRate > 0 ? nominalFrameRate : 30.0

        // Compute upright dimensions and even-aligned crop rects required by hardware H.264/HEVC encoders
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

        // Pass 1: Export 16:9 Landscape (Progress 0.0 -> 0.5)
        try await exportSingleCroppedVideo(
            sourceURL: sourceURL,
            destinationURL: landscapeDestinationURL,
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            nominalFrameRate: effectiveFrameRate,
            durationSeconds: durationSeconds,
            outputSize: landscapeRect.size,
            cropConfig: landscapeConfig,
            progressHandler: { passProgress in
                progressHandler?(passProgress * 0.5)
            }
        )

        // Pass 2: Export 9:16 Portrait (Progress 0.5 -> 1.0)
        try await exportSingleCroppedVideo(
            sourceURL: sourceURL,
            destinationURL: portraitDestinationURL,
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            nominalFrameRate: effectiveFrameRate,
            durationSeconds: durationSeconds,
            outputSize: portraitRect.size,
            cropConfig: portraitConfig,
            progressHandler: { passProgress in
                progressHandler?(0.5 + passProgress * 0.5)
            }
        )

        progressHandler?(1.0)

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

    // MARK: - Demand-Driven Single-Variant Export Pipeline

    private func exportSingleCroppedVideo(
        sourceURL: URL,
        destinationURL: URL,
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        nominalFrameRate: Float,
        durationSeconds: Double,
        outputSize: CGSize,
        cropConfig: CropConfiguration,
        progressHandler: (@Sendable (Double) -> Void)?
    ) async throws {
        // Remove any existing file at destinationURL (AVAssetWriter fails if file already exists)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }

        let localAsset = AVURLAsset(url: sourceURL)
        let videoTracks = try await localAsset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw DualFrameError.videoTrackUnavailable
        }

        let audioTracks = (try? await localAsset.loadTracks(withMediaType: .audio)) ?? []
        let audioTrack = audioTracks.first
        let audioFormatDescriptions: [CMFormatDescription]
        if let audioTrack {
            audioFormatDescriptions = (try? await audioTrack.load(.formatDescriptions)) ?? []
        } else {
            audioFormatDescriptions = []
        }

        let reader = try AVAssetReader(asset: localAsset)
        let writer = try AVAssetWriter(outputURL: destinationURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        // 1. Video Reader Output (native YUV 4:2:0 for fast iPhone 16 hardware decode & low memory bandwidth)
        let videoReaderSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let videoReaderOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReaderSettings)
        videoReaderOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoReaderOutput) else {
            throw DualFrameError.videoProcessingFailed("Cannot attach video reader output.")
        }
        reader.add(videoReaderOutput)

        // 2. Video Writer Input + Pixel Buffer Adaptor
        let width = Int(outputSize.width)
        let height = Int(outputSize.height)
        let targetBitrate = max(6_000_000, min(28_000_000, Int(Double(width * height) * Double(nominalFrameRate) * 0.18)))

        let compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoExpectedSourceFrameRateKey: nominalFrameRate,
            AVVideoMaxKeyFrameIntervalKey: Int(max(1, nominalFrameRate)),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]

        let videoWriterSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compressionProperties
        ]

        let videoWriterInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriterSettings)
        videoWriterInput.expectsMediaDataInRealTime = false

        let adaptorAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoWriterInput,
            sourcePixelBufferAttributes: adaptorAttributes
        )

        guard writer.canAdd(videoWriterInput) else {
            throw DualFrameError.videoProcessingFailed("Cannot add video writer input.")
        }
        writer.add(videoWriterInput)

        // 3. Audio Track Setup (Prefer zero-copy compressed AAC passthrough; fallback to channel-matched AAC)
        var audioReaderOutput: AVAssetReaderTrackOutput?
        var audioWriterInput: AVAssetWriterInput?

        if let audioTrack {
            let sourceFormatDesc = audioFormatDescriptions.first
            let isMP4CompatibleAAC: Bool = {
                guard let desc = sourceFormatDesc else { return false }
                let subtype = CMFormatDescriptionGetMediaSubType(desc)
                return subtype == kAudioFormatMPEG4AAC
            }()

            if isMP4CompatibleAAC, let formatHint = sourceFormatDesc {
                // Zero-copy audio passthrough: exact bit-for-bit audio with zero decode/encode overhead
                let passthroughReader = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                passthroughReader.alwaysCopiesSampleData = false
                let passthroughWriter = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: nil,
                    sourceFormatHint: formatHint
                )
                passthroughWriter.expectsMediaDataInRealTime = false

                if reader.canAdd(passthroughReader) && writer.canAdd(passthroughWriter) {
                    reader.add(passthroughReader)
                    writer.add(passthroughWriter)
                    audioReaderOutput = passthroughReader
                    audioWriterInput = passthroughWriter
                }
            }

            // Fallback: decode LPCM and re-encode AAC matching the source audio track's exact channel count & sample rate
            if audioReaderOutput == nil {
                let pcmReaderSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let pcmReader = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmReaderSettings)
                pcmReader.alwaysCopiesSampleData = false

                let aacSettings = Self.makeChannelMatchedAACSettings(from: sourceFormatDesc)
                let aacWriter = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
                aacWriter.expectsMediaDataInRealTime = false

                if reader.canAdd(pcmReader) && writer.canAdd(aacWriter) {
                    reader.add(pcmReader)
                    writer.add(aacWriter)
                    audioReaderOutput = pcmReader
                    audioWriterInput = aacWriter
                }
            }
        }

        // 4. Start Reader & Writer + Start Session at .zero (populates pixelBufferAdaptor.pixelBufferPool)
        guard reader.startReading() else {
            throw DualFrameError.videoProcessingFailed(
                reader.error?.localizedDescription ?? "Failed to start AVAssetReader."
            )
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw DualFrameError.videoProcessingFailed(
                writer.error?.localizedDescription ?? "Failed to start AVAssetWriter."
            )
        }
        writer.startSession(atSourceTime: .zero)

        // 5. Pump Video and Audio concurrently on independent serial queues using requestMediaDataWhenReady
        let engine = self.cropEngine
        let context = self.ciContext
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let videoQueue = DispatchQueue(label: "com.dualframe.export.video.\(cropConfig.aspectRatio.rawValue)", qos: .userInitiated)
            let audioQueue = DispatchQueue(label: "com.dualframe.export.audio.\(cropConfig.aspectRatio.rawValue)", qos: .userInitiated)
            let dispatchGroup = DispatchGroup()

            let errorLock = NSLock()
            var capturedError: Error?
            func recordError(_ error: Error) {
                errorLock.lock()
                if capturedError == nil {
                    capturedError = error
                }
                errorLock.unlock()
                reader.cancelReading()
            }

            // Video Track Demand Loop
            var isVideoFinished = false
            var frameCounter = 0
            dispatchGroup.enter()

            videoWriterInput.requestMediaDataWhenReady(on: videoQueue) {
                while videoWriterInput.isReadyForMoreMediaData && !isVideoFinished {
                    guard reader.status == .reading, writer.status == .writing else {
                        isVideoFinished = true
                        videoWriterInput.markAsFinished()
                        dispatchGroup.leave()
                        return
                    }

                    guard let sampleBuffer = videoReaderOutput.copyNextSampleBuffer() else {
                        isVideoFinished = true
                        videoWriterInput.markAsFinished()
                        dispatchGroup.leave()
                        return
                    }

                    autoreleasepool {
                        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                        guard let sourcePixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                            return
                        }

                        do {
                            let rawCI = CIImage(cvPixelBuffer: sourcePixelBuffer)
                            let uprightCI = engine.applyVideoOrientation(
                                to: rawCI,
                                naturalSize: naturalSize,
                                preferredTransform: preferredTransform
                            )
                            let croppedCI = try engine.cropCIImage(
                                uprightCI,
                                configuration: cropConfig,
                                ensureEvenDimensions: true
                            )

                            guard let pool = pixelBufferAdaptor.pixelBufferPool else {
                                throw DualFrameError.videoProcessingFailed("Pixel buffer pool unavailable.")
                            }

                            var dstBuffer: CVPixelBuffer?
                            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &dstBuffer)
                            guard status == kCVReturnSuccess, let outputBuffer = dstBuffer else {
                                throw DualFrameError.videoProcessingFailed("Failed allocating pixel buffer (\(status)).")
                            }

                            context.render(croppedCI, to: outputBuffer, bounds: croppedCI.extent, colorSpace: colorSpace)

                            if !pixelBufferAdaptor.append(outputBuffer, withPresentationTime: pts) {
                                let reason = writer.error?.localizedDescription ?? "Failed appending video frame."
                                throw DualFrameError.videoProcessingFailed(reason)
                            }

                            frameCounter += 1
                            if frameCounter % 3 == 0 {
                                let elapsed = CMTimeGetSeconds(pts)
                                if elapsed.isFinite && durationSeconds > 0 {
                                    let fraction = min(0.98, max(0.0, elapsed / durationSeconds))
                                    progressHandler?(fraction)
                                }
                            }
                        } catch {
                            recordError(error)
                            isVideoFinished = true
                            videoWriterInput.markAsFinished()
                            dispatchGroup.leave()
                        }
                    }
                }
            }

            // Audio Track Demand Loop (runs concurrently on its own serial queue -> zero interleaving deadlock!)
            if let audioReader = audioReaderOutput, let audioInput = audioWriterInput {
                var isAudioFinished = false
                dispatchGroup.enter()

                audioInput.requestMediaDataWhenReady(on: audioQueue) {
                    while audioInput.isReadyForMoreMediaData && !isAudioFinished {
                        guard reader.status == .reading, writer.status == .writing else {
                            isAudioFinished = true
                            audioInput.markAsFinished()
                            dispatchGroup.leave()
                            return
                        }

                        guard let audioSample = audioReader.copyNextSampleBuffer() else {
                            isAudioFinished = true
                            audioInput.markAsFinished()
                            dispatchGroup.leave()
                            return
                        }

                        // Skip negative-PTS AAC priming packets prior to session start (.zero)
                        let audioPTS = CMSampleBufferGetPresentationTimeStamp(audioSample)
                        if audioPTS.isValid && CMTimeCompare(audioPTS, .zero) < 0 {
                            continue
                        }

                        if !audioInput.append(audioSample) {
                            let reason = writer.error?.localizedDescription ?? "Failed appending audio sample."
                            recordError(DualFrameError.videoProcessingFailed(reason))
                            isAudioFinished = true
                            audioInput.markAsFinished()
                            dispatchGroup.leave()
                            return
                        }
                    }
                }
            }

            // Finalize MP4 container once both video and audio inputs finish
            dispatchGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                errorLock.lock()
                let pendingError = capturedError
                errorLock.unlock()

                if let pendingError {
                    writer.cancelWriting()
                    continuation.resume(throwing: pendingError)
                    return
                }

                if reader.status == .failed {
                    writer.cancelWriting()
                    continuation.resume(throwing: DualFrameError.videoProcessingFailed(
                        reader.error?.localizedDescription ?? "AVAssetReader failed during export."
                    ))
                    return
                }

                writer.finishWriting {
                    if writer.status == .completed {
                        progressHandler?(1.0)
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: DualFrameError.videoProcessingFailed(
                            writer.error?.localizedDescription ?? "AVAssetWriter failed finalizing MP4."
                        ))
                    }
                }
            }
        }
    }

    // MARK: - Channel-Matched Audio Settings Helper

    private static func makeChannelMatchedAACSettings(from formatDescription: CMFormatDescription?) -> [String: Any] {
        var sampleRate: Double = 48_000
        var channels: UInt32 = 1

        if let desc = formatDescription,
           let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
            let asbd = asbdPtr.pointee
            if asbd.mSampleRate > 0 {
                sampleRate = asbd.mSampleRate
            }
            if asbd.mChannelsPerFrame > 0 {
                channels = min(asbd.mChannelsPerFrame, 2)
            }
        }

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = (channels == 1)
            ? kAudioChannelLayoutTag_Mono
            : kAudioChannelLayoutTag_Stereo

        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels),
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            AVEncoderBitRateKey: (channels == 1) ? 96_000 : 128_000
        ]
    }
}
