import MixerDSP
import XCTest

@testable import VolumeByApp

final class MixerTests: XCTestCase {
    func testDefaultAndRestore() {
        var levels = Levels(["a": 20, "b": 100, "c": -1])
        XCTAssertEqual(levels["other"], 100)
        XCTAssertEqual(levels.values, ["a": 20])
        levels["a"] = 0
        XCTAssertEqual(levels["a"], 0)
        levels["a"] = 100
        XCTAssertTrue(levels.values.isEmpty)
    }

    func testHelperBelongsToBrowserNotSimilarlyNamedApps() {
        let browser = AudioApp(id: "com.google.Chrome", name: "Chrome", url: nil)
        func owner(_ id: String) -> String {
            AudioApp.owner(of: id, clientURL: nil, owners: [browser.id], apps: [browser.id: browser])
        }
        XCTAssertEqual(owner("com.google.Chrome.helper"), browser.id)
        XCTAssertEqual(owner("com.google.ChromeBeta"), "com.google.ChromeBeta")
    }

    func testStereoScalingRampAndSilence() throws {
        let state = try XCTUnwrap(MixerCreate(0.5, 0, 2))
        defer { MixerDestroy(state) }
        var source: [Float] = [1, -1, 0.5, -0.5]
        var destination = [Float](repeating: 42, count: 6)
        func render() {
            source.withUnsafeMutableBytes { src in
                destination.withUnsafeMutableBytes { dst in
                    var input = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(
                            mNumberChannels: 2, mDataByteSize: UInt32(src.count), mData: src.baseAddress))
                    var output = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(
                            mNumberChannels: 2, mDataByteSize: UInt32(dst.count), mData: dst.baseAddress))
                    MixerRender(state, &input, &output)
                }
            }
        }
        render()
        XCTAssertEqual(destination, [0.5, -0.5, 0.25, -0.25, 0, 0])
        MixerSetGain(state, 0)
        render()
        XCTAssertEqual(destination, [0.25, -0.25, 0, 0, 0, 0])
        render()
        XCTAssertEqual(destination, [Float](repeating: 0, count: 6))
    }
}
