//
//  Created by Dimitrios Chatzieleftheriou on 11/11/2020.
//  Copyright © 2020 Decimal. All rights reserved.
//

import Foundation
import AVFoundation

final class FileAudioSource: NSObject, CoreAudioStreamSource {
    weak var delegate: AudioStreamSourceDelegate?

    var underlyingQueue: DispatchQueue

    var position: Int
    var length: Int

    var audioFileHint: AudioFileTypeID {
        audioFileType(fileExtension: url.pathExtension)
    }

    private var isMp4: Bool {
        audioFileHint == kAudioFileM4AType || audioFileHint == kAudioFileMPEG4Type
    }

    private var mp4IsAlreadyOptimized: Bool = false

    private var seekOffset: Int

    private let url: URL
    /// Luma patch: read by `AudioFileStreamProcessor` for the MP4 edit-list priming fallback.
    var fileURL: URL { url }
    private let fileManager: FileManager

    private var readSize: Int
    private var buffer: UnsafeMutablePointer<UInt8>
    private var inputStream: InputStream?

    private var mp4Restructure: Mp4Restructure
    private var mp4ProbeBuffer: Data = Data()
    private var cafLayout: CafStreamLayout?

    init(url: URL,
         fileManager: FileManager = .default,
         underlyingQueue: DispatchQueue,
         readSize: Int = 64 * 1024)
    {
        self.url = url
        self.underlyingQueue = underlyingQueue
        self.fileManager = fileManager
        self.readSize = readSize
        self.mp4Restructure = Mp4Restructure()
        buffer = UnsafeMutablePointer.uint8pointer(of: readSize)
        seekOffset = 0
        position = 0
        length = 0
    }

    deinit {
        buffer.deallocate()
        mp4Restructure.clear()
    }

    func close() {
        guard let inputStream = inputStream else {
            return
        }
        self.inputStream = nil
        CFReadStreamSetDispatchQueue(inputStream, nil)
        inputStream.close()
        inputStream.delegate = nil
    }

    // no-op
    func suspend() {}

    func resume() {
        guard let inputStream = inputStream else {
            return
        }
        CFReadStreamSetDispatchQueue(inputStream, underlyingQueue)
    }

    func seek(at offset: Int) {
        do {
            try performOpen(seek: offset)
        } catch {
            delegate?.errorOccurred(source: self, error: error)
        }
    }

    private func performOpen(seek seekOffset: Int) throws {
        var reopened = false
        let status = inputStream?.streamStatus ?? .closed
        if status == .atEnd || status == .closed || status == .error {
            reopened = true
            close()
            try open()
        }

        var offset = cafLayout?.fileOffset(for: seekOffset) ?? seekOffset
        if isMp4, mp4Restructure.dataOptimized {
            offset = mp4Restructure.seekAdjusted(offset: seekOffset)
        }

        if inputStream?.setProperty(offset, forKey: .fileCurrentOffsetKey) == true {
            position = offset
        } else {
            position = 0
        }

        if !reopened {
            underlyingQueue.async { [weak self] in
                if self?.inputStream?.hasBytesAvailable == true {
                    self?.dataAvailable()
                }
            }
        }
    }

    private func dataAvailable() {
        guard let inputStream = inputStream else { return }
        let available = cafLayout.map { $0.audioChunkEnd - position } ?? readSize
        if available <= 0 {
            delegate?.endOfFileOccurred(source: self)
            return
        }
        let read = inputStream.read(buffer, maxLength: min(readSize, available))
        if read > 0 {
            let data = Data(bytes: buffer, count: read)
            if let cafLayout {
                let offset = position
                position += read
                delegate?.dataAvailable(source: self, data: cafLayout.insertingPacketTable(in: data, fileOffset: offset))
                guard self.inputStream === inputStream, position >= cafLayout.audioChunkEnd else { return }
                delegate?.endOfFileOccurred(source: self)
                return
            } else if isMp4, !mp4IsAlreadyOptimized {
                if !mp4Restructure.dataOptimized {
                    do {
                        mp4ProbeBuffer.append(data)
                        switch try mp4Restructure.checkIsOptimized(data: mp4ProbeBuffer) {
                        case .undetermined:
                            // Not enough bytes yet; wait for more data before deciding
                            break
                        case .optimized:
                            mp4IsAlreadyOptimized = true
                            let prefix = mp4ProbeBuffer
                            mp4ProbeBuffer = Data()
                            delegate?.dataAvailable(source: self, data: prefix)
                        case let .needsRestructure(moovOffset):
                            mp4ProbeBuffer = Data()
                            try performMp4Restructure(inputStream: inputStream, moovOffset: moovOffset)
                        }
                    } catch {
                        delegate?.errorOccurred(source: self, error: error)
                    }
                } else {
                    delegate?.dataAvailable(source: self, data: data)
                }
            } else {
                delegate?.dataAvailable(source: self, data: data)
            }
            position += read
        } else {
            position += getCurrentOffsetFromStream()
        }
    }

    func performMp4Restructure(inputStream: InputStream, moovOffset: Int) throws {
        let offsetAccepted = inputStream.setProperty(moovOffset, forKey: .fileCurrentOffsetKey)
        if !offsetAccepted {
            delegate?.errorOccurred(source: self, error: inputStream.streamError ?? AudioSystemError.playerStartError)
            return
        }

        // Read moov header (8 bytes)
        var header = [UInt8](repeating: 0, count: 8)
        let headerRead = inputStream.read(&header, maxLength: 8)
        guard headerRead == 8 else {
            delegate?.errorOccurred(source: self, error: AudioSystemError.playerStartError)
            return
        }

        // Parse size and type (big endian)
        let size32 = Data(header[0 ..< 4]).withUnsafeBytes { $0.load(as: UInt32.self) }.bigEndian
        let type32 = Data(header[4 ..< 8]).withUnsafeBytes { $0.load(as: UInt32.self) }.bigEndian
        guard Int(type32) == Atoms.moov else {
            delegate?.errorOccurred(source: self, error: Mp4RestructureError.missingMoovAtom)
            return
        }

        var moovSize = Int(size32)
        var moovData = Data(header)

        // Extended size (64-bit)
        if moovSize == 1 {
            var ext = [UInt8](repeating: 0, count: 8)
            let extRead = inputStream.read(&ext, maxLength: 8)
            guard extRead == 8 else {
                delegate?.errorOccurred(source: self, error: AudioSystemError.playerStartError)
                return
            }
            let ext64 = Data(ext).withUnsafeBytes { $0.load(as: UInt64.self) }.bigEndian
            moovSize = Int(ext64)
            moovData.append(contentsOf: ext)
        }

        let remaining = moovSize - moovData.count
        if remaining < 0 {
            delegate?.errorOccurred(source: self, error: AudioSystemError.playerStartError)
            return
        }
        if remaining > 0 {
            var buffer = [UInt8](repeating: 0, count: remaining)
            var total = 0
            while total < remaining {
                let readBytes = buffer.withUnsafeMutableBytes { ptr -> Int in
                    let base = ptr.baseAddress!.assumingMemoryBound(to: UInt8.self).advanced(by: total)
                    return inputStream.read(base, maxLength: remaining - total)
                }
                guard readBytes > 0 else {
                    delegate?.errorOccurred(source: self, error: AudioSystemError.playerStartError)
                    return
                }
                total += readBytes
            }
            moovData.append(contentsOf: buffer)
        }

        let moovResult = try mp4Restructure.restructureMoov(data: moovData)
        delegate?.dataAvailable(source: self, data: moovResult.initialData)
        if !inputStream.setProperty(moovResult.mdatOffset, forKey: .fileCurrentOffsetKey) {
            delegate?.errorOccurred(source: self, error: AudioSystemError.playerStartError)
        }
    }

    private func open() throws {
        guard let inputStream = InputStream(url: url) else {
            throw AudioSystemError.playerStartError
        }
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let byteCount = (attributes[.size] as? Int) ?? 0
        cafLayout = audioFileHint == kAudioFileCAFType ? try CafStreamLayout.read(from: url, byteCount: byteCount) : nil
        length = cafLayout?.streamLength ?? byteCount
        self.inputStream = inputStream
        CFReadStreamSetDispatchQueue(inputStream, underlyingQueue)
        inputStream.delegate = self
        inputStream.open()
    }

    private func getCurrentOffsetFromStream() -> Int {
        guard let stream = inputStream else {
            return 0
        }
        return (stream.property(forKey: .fileCurrentOffsetKey) as? Int) ?? 0
    }
}

extension FileAudioSource: StreamDelegate {
    func stream(_ stream: Stream, handle eventCode: Stream.Event) {
        guard stream === inputStream else { return }
        switch eventCode {
        case .hasBytesAvailable:
            dataAvailable()
        case .endEncountered:
            delegate?.endOfFileOccurred(source: self)
        case .errorOccurred:
            delegate?.errorOccurred(source: self, error: AudioPlayerError.codecError)
        default:
            break
        }
    }
}
