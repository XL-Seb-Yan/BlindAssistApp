//
//  Untitled.swift
//  BlindAssistAI
//
//  Created by Jason Huang on 16/11/2026.
//
import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import UIKit

// Camera state seen by SwiftUI is confined to the main actor.
@MainActor
final class LiveCameraManager {
    var onFrame: ((UIImage) -> Void)?
    var onError: ((String) -> Void)?

    private var run = RecognitionRun()
    private var shouldRun = false

    private lazy var worker = CameraWorker(
        onData: { [weak self] token, jpegData in
            Task { @MainActor [weak self] in
                guard let self,
                      self.shouldRun, self.run.accepts(token),
                      let image = UIImage(data: jpegData) else { return }
                self.onFrame?(image)
            }
        },
        onError: { [weak self] token, message in
            Task { @MainActor [weak self] in
                guard let self, self.shouldRun, self.run.accepts(token) else { return }
                self.onError?(message)
            }
        }
    )

    var session: AVCaptureSession { worker.session }

    func start() {
        run.invalidate()
        let token = run.token
        shouldRun = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            worker.start(token)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                Task { @MainActor [weak self] in
                    guard let self, self.shouldRun, self.run.accepts(token) else { return }
                    if allowed {
                        self.worker.start(token)
                    } else {
                        self.onError?("未取得相机权限，请在设置中允许使用相机。")
                    }
                }
            }
        default:
            onError?("相机权限已被拒绝，请前往设置开启权限。")
        }
    }

    func requestNextFrame() {
        guard shouldRun else { return }
        worker.requestNextFrame(run.token)
    }

    func stop() {
        run.invalidate()
        shouldRun = false
        worker.stop()
    }
}

// The session's mutable state lives exclusively on sessionQueue.
nonisolated private final class CameraWorker: @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "blindassist.camera.session")
    private let frameQueue = DispatchQueue(label: "blindassist.camera.frames")
    private let sampler: VideoFrameSampler
    private let onError: @Sendable (Int, String) -> Void
    private var configured = false  // Only read/written on sessionQueue.

    init(onData: @escaping @Sendable (Int, Data) -> Void,
         onError: @escaping @Sendable (Int, String) -> Void) {
        self.onError = onError
        self.sampler = VideoFrameSampler(queue: frameQueue, onData: onData)
    }

    func start(_ token: Int) {
        sessionQueue.async { [self] in
            if !configured && !configureSession(token) { return }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        sampler.cancelPendingFrame()
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func requestNextFrame(_ token: Int) {
        sampler.requestOneFrame(token)
    }

    private func configureSession(_ token: Int) -> Bool {
        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera, for: .video, position: .back
        ), let input = try? AVCaptureDeviceInput(device: camera) else {
            onError(token, "无法打开后置摄像头。")
            return false
        }

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]

        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else {
            session.sessionPreset = .medium
        }

        guard session.canAddInput(input) else {
            session.commitConfiguration()
            onError(token, "无法配置摄像头输入。")
            return false
        }
        session.addInput(input)

        guard session.canAddOutput(output) else {
            session.removeInput(input)
            session.commitConfiguration()
            onError(token, "无法配置摄像头视频输出。")
            return false
        }
        session.addOutput(output)
        output.setSampleBufferDelegate(sampler, queue: frameQueue)
        session.commitConfiguration()

        // This classroom MVP supports a portrait-oriented camera experience.
        if let connection = output.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        configured = true
        return true
    }
}

// One explicitly requested frame at a time. No frame backlog.
nonisolated private final class VideoFrameSampler:
    NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {

    private let queue: DispatchQueue
    private let onData: @Sendable (Int, Data) -> Void
    private let context = CIContext()
    private var requestedRun: Int?  // Only accessed on queue.

    init(queue: DispatchQueue, onData: @escaping @Sendable (Int, Data) -> Void) {
        self.queue = queue
        self.onData = onData
    }

    func requestOneFrame(_ token: Int) {
        queue.async { [weak self] in self?.requestedRun = token }
    }

    func cancelPendingFrame() {
        queue.async { [weak self] in self?.requestedRun = nil }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let token = requestedRun,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent),
              let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.65)
        else { return }

        requestedRun = nil
        onData(token, data)
    }
}

