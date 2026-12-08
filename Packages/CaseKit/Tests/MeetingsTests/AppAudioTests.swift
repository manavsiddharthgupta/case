@preconcurrency import AVFoundation
import CoreAudio
import Input
@testable import Meetings
import Testing

struct AppAudioTests {
    @Test func theTapIsItsOwnClock() {
        let settings = AppAudio.deviceSettings(tap: UUID())
        #expect(settings[kAudioAggregateDeviceMainSubDeviceKey] == nil, "the headphones must not set the rate: they drop to 16 kHz in a call")
        #expect(settings[kAudioAggregateDeviceSubDeviceListKey] == nil)
        #expect((settings[kAudioAggregateDeviceTapListKey] as? [[String: Any]])?.count == 1)
    }

    @Test func soundIsLabelledAtTheRateItRuns() throws {
        var tap = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                              mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                              mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2,
                                              mBitsPerChannel: 32, mReserved: 0)
        let format = try #require(AppAudio.format(tap, runningAt: 16_000))
        #expect(format.sampleRate == 16_000)
        #expect(format.channelCount == 2)
        #expect(AppAudio.format(tap, runningAt: 0) == nil)
        tap.mSampleRate = 44_100
        #expect(AppAudio.format(tap, runningAt: 48_000)?.sampleRate == 48_000)
    }

    @Test func aCallsTwoChannelsAreMixed() throws {
        let stereo = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 2, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 1600))
        buffer.frameLength = 1600
        for frame in 0 ..< 1600 {
            buffer.floatChannelData![0][frame] = 0
            buffer.floatChannelData![1][frame] = 0.5 * sin(Float(frame) * 0.1)
        }
        let mono = try #require(AudioConverter(to: SpeechAudio.format).convert(buffer))
        let peak = (0 ..< Int(mono.frameLength)).map { abs(mono.floatChannelData![0][$0]) }.max() ?? 0
        #expect(peak > 0.1, "a voice on the right channel only is still heard")
    }
}
