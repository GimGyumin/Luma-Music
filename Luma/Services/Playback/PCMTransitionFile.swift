// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AudioToolbox
import Foundation

/// Selects the PCM engine using the local file's encoded format, before the renderer starts.
nonisolated enum PCMTransitionFile {
    /// `maximumSampleRate` rises for a song the Lossless tier plays converted:
    /// the engine resamples it to 44.1 kHz.
    static func supportsMixing(at url: URL, maximumSampleRate: Double = 48_000) -> Bool {
        guard url.isFileURL, ["flac", "alac", "m4a", "mp4", "aac", "mp3", "wav", "caf", "aiff", "aif"]
            .contains(url.pathExtension.lowercased()) else { return false }
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return false }
        defer { AudioFileClose(file) }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format) == noErr,
              (1...2).contains(format.mChannelsPerFrame), format.mSampleRate > 0,
              format.mSampleRate <= maximumSampleRate else { return false }
        switch format.mFormatID {
        case kAudioFormatLinearPCM, kAudioFormatAppleLossless, kAudioFormatFLAC, kAudioFormatMPEGLayer3,
             kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2:
            return true
        default:
            return false
        }
    }

    /// A local FLAC, ALAC or PCM file with one or two channels.
    static func isStereoLossless(at url: URL) -> Bool {
        guard url.isFileURL else { return false }
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return false }
        defer { AudioFileClose(file) }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format) == noErr,
              (1...2).contains(format.mChannelsPerFrame) else { return false }
        return [kAudioFormatFLAC, kAudioFormatAppleLossless, kAudioFormatLinearPCM].contains(format.mFormatID)
    }
}
